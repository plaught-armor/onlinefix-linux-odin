package ofl

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:time"

// Starting, watching and stopping a game, and Steam, which the fixes
// talk to. One game runs at a time, as in the original launcher.

STEAM_WAIT_MOST :: 7 * time.Minute // the original launcher waits as long
STEAM_POLL :: 500 * time.Millisecond // how often the sign-in is looked for
PROC_ENTRIES_MOST :: 65536
QUICK_EXIT :: 15 * time.Second // a game closing sooner likely failed to start
LOG_HEAD_MARK :: "ofl:" // starts the lines game_start heads a game's log with
STOP_WAIT_MOST :: 10 * time.Second // wineserver -k is given as long
FLATPAK_STEAM :: "com.valvesoftware.Steam"

Running :: struct {
	section: int, // the game's section in Games.ini
	process: os.Process,
	started: time.Time,
	prefix:  string, // for wineserver -k
	wine_dir: string, // the Proton build's files/bin
	log:     string, // the game's output; empty for the command line's runs
	debug:   bool, // a debug run, whose log opens when it ends
	settle:  Maybe(os.Process), // wineserver -w, once the game has ended
	ended:   bool, // the game's process has ended and its time is counted
	exit_code: int, // the game's process's, once it has ended
	stopped: bool, // Close was pressed: the game did not end by itself
}

// wineserver -k, started by Close, and when it was started.
Stopping :: struct {
	process: os.Process,
	since:   time.Time,
}

// Why a game cannot start, for the window's status line.
Start_Error :: enum {
	None,
	No_Executable,
	No_Proton,
	Spawn_Failed,
	No_Log,
}

START_ERROR_TEXT := [Start_Error]string {
	.None          = "",
	.No_Executable = "The game's executable is missing. Pick it again in the game's settings.",
	.No_Proton     = "The game's Proton build is not in the Proton folder.",
	.Spawn_Failed  = "The game's process could not be started.",
	.No_Log        = "The debug log file cannot be written.",
}

// True when Steam's overlay can work in a game started now: its library
// is in the Steam folder steam, and Steam runs.
overlay_ready :: proc(steam: string) -> bool {
	lib := path_join({steam, "ubuntu12_64", "gameoverlayrenderer.so"}, context.temp_allocator)
	return os.is_file(lib) && steam_running()
}

// True when a process named steam runs: what `pidof steam` tells.
steam_running :: proc() -> bool {
	infos, err := os.read_directory_by_path("/proc", PROC_ENTRIES_MOST, context.temp_allocator)
	if err != nil {
		return false
	}
	for fi in infos {
		if _, ok := strconv.parse_int(fi.name); !ok {
			continue
		}
		comm, cerr := os.read_entire_file(path_join({fi.fullpath, "comm"}, context.temp_allocator), context.temp_allocator)
		if cerr == nil && strings.trim_space(string(comm)) == "steam" {
			return true
		}
	}
	return false
}

// The time Steam last wrote loginusers.vdf; Steam writes it once it has
// signed in, which the original launcher waits for.
steam_signed_in_at :: proc(steam: string) -> time.Time {
	t, _ := os.modification_time_by_path(path_join({steam, "config/loginusers.vdf"}, context.temp_allocator))
	return t
}

// The command that starts Steam quietly: the Flatpak's when steam, the
// Steam folder in use, is the Flatpak's (issue #65), else `steam`.
steam_command :: proc(steam: string) -> []string {
	@(static, rodata) native := [?]string{"steam", "-silent"}
	@(static, rodata) flatpak := [?]string{"flatpak", "run", FLATPAK_STEAM, "-silent"}
	if strings.contains(steam, "/.var/app/" + FLATPAK_STEAM + "/") {
		return flatpak[:]
	}
	return native[:]
}

// Starts Steam, whose folder is steam, and leaves it running.
steam_start :: proc(steam: string) -> bool {
	p, err := os.process_start({command = steam_command(steam), stdout = os.stdout, stderr = os.stderr})
	if err != nil {
		return false
	}
	_ = p // Steam outlives the launcher; its handle is not waited on
	return true
}

// Starts the game of section; the plan's paths are checked first. The
// game's output goes to log when one is given, else to the terminal. A
// debug run sets WINEDEBUG to debug and needs a log.
game_start :: proc(games: ^Ini, section: int, paths: Paths, installed: []string, debug := "", log := "") -> (r: Running, e: Start_Error) {
	assert(debug == "" || log != "")
	g := game_read(games, section)
	g.debug = debug
	if !os.is_file(g.executable) {
		return r, .No_Executable
	}
	pdir := proton_dir(paths, g.proton, installed, context.temp_allocator)
	if pdir == "" {
		return r, .No_Proton
	}
	f := Found{steam = paths.steam, proton_dir = pdir}
	if g.umu {
		f.umu_run = umu_find(paths.home, context.temp_allocator)
		if f.umu_run == "" {
			fmt.eprintln("umu-run is not installed; starting in the Steam Linux Runtime instead.")
		}
	}
	if (g.runtime || g.umu) && f.umu_run == "" {
		f.runtime_run = runtime_find(paths.steam, pdir, context.temp_allocator)
		if f.runtime_run == "" {
			fmt.eprintln("The Steam Linux Runtime this Proton needs is not installed; starting without it.")
		}
	}
	plan := launch_plan(g, f, context.temp_allocator)
	prefix := game_prefix(g)
	if err := os.make_directory_all(prefix); err != nil && err != .Exist {
		delete(prefix)
		return r, .Spawn_Failed
	}
	base, _ := os.environ(context.temp_allocator)
	env := env_merge(base, plan.env[:], context.temp_allocator)
	fmt.eprintln("ofl: run", plan.argv[:])
	out := os.stdout
	if log != "" {
		f, ferr := os.open(log, {.Write, .Create, .Trunc}, os.Permissions_Default_File)
		if ferr != nil {
			delete(prefix)
			return r, .No_Log
		}
		out = f
		// How the game was started heads its log, so a report shows it.
		header := fmt.tprintf("%s run %s\n%s env %s\n", LOG_HEAD_MARK, strings.join(plan.argv[:], " ", context.temp_allocator), LOG_HEAD_MARK, strings.join(plan.env[:], " ", context.temp_allocator))
		_, _ = os.write_string(f, header)
	}
	p, err := os.process_start({working_dir = plan.dir, command = plan.argv[:], env = env, stdout = out, stderr = log != "" ? out : os.stderr})
	if log != "" {
		os.close(out)
	}
	if err != nil {
		delete(prefix)
		return r, .Spawn_Failed
	}
	r = Running {
		section  = section,
		process  = p,
		started  = time.now(),
		prefix   = prefix,
		wine_dir = path_join({pdir, "files/bin"}),
		log      = strings.clone(log),
		debug    = debug != "",
	}
	return r, .None
}

// True once the game has ended; its handle is then freed and its exit
// code kept in r.
game_ended :: proc(r: ^Running) -> bool {
	state, err := os.process_wait(r.process, 0)
	if err == .Timeout || (err == nil && !state.exited) {
		return false
	}
	r.exit_code = err == nil ? state.exit_code : 0
	return true
}

// True when a game that ended by itself likely failed: it closed within
// QUICK_EXIT of starting, or with an exit code other than 0.
exit_unusual :: proc(ran: time.Duration, code: int, stopped: bool) -> bool {
	return !stopped && (ran < QUICK_EXIT || code != 0)
}

// Adds the time r ran to the game's timeSpent, in seconds, as the
// original launcher counts it, and saves Games.ini.
game_count_time :: proc(games: ^Ini, r: ^Running) -> os.Error {
	ran := i64(time.duration_seconds(time.since(r.started)))
	had_text, _ := ini_get(games, r.section, "timeSpent")
	had, _ := strconv.parse_i64(had_text)
	ini_set(games, r.section, "timeSpent", fmt.tprintf("%d", had + ran))
	return ini_save(games)
}

// Starts ending every Wine process of the game's prefix, as the Stop
// button of the original launcher does; stop_ended tells when it is
// done. It is not waited on, so the window keeps drawing meanwhile.
game_stop_start :: proc(r: ^Running) -> (s: Stopping, ok: bool) {
	wineserver := path_join({r.wine_dir, "wineserver"}, context.temp_allocator)
	env := []string{fmt.tprintf("WINEPREFIX=%s/pfx", r.prefix)}
	base, _ := os.environ(context.temp_allocator)
	p, err := os.process_start({command = {wineserver, "-k"}, env = env_merge(base, env, context.temp_allocator)})
	if err != nil {
		return {}, false
	}
	r.stopped = true
	return Stopping{p, time.now()}, true
}

// Whether wineserver -k has ended, and whether it worked. It counts as
// failed once it has run STOP_WAIT_MOST; its handle is then left.
stop_ended :: proc(s: Stopping) -> (ended, ok: bool) {
	state, err := os.process_wait(s.process, 0)
	if err == .Timeout || (err == nil && !state.exited) {
		return time.since(s.since) > STOP_WAIT_MOST, false
	}
	return true, err == nil && state.exit_code == 0
}

// Starts `wineserver -w` on the game's prefix, which ends once every
// Wine process of it has: the original launcher shows Wait meanwhile.
// False when it cannot start; there is then nothing to wait for.
game_settle_start :: proc(r: ^Running) -> bool {
	wineserver := path_join({r.wine_dir, "wineserver"}, context.temp_allocator)
	env := []string{fmt.tprintf("WINEPREFIX=%s/pfx", r.prefix)}
	base, _ := os.environ(context.temp_allocator)
	p, err := os.process_start({command = {wineserver, "-w"}, env = env_merge(base, env, context.temp_allocator)})
	if err != nil {
		return false
	}
	r.settle = p
	return true
}

// True once wineserver -w has ended, or when it never started.
game_settled :: proc(r: ^Running) -> bool {
	p, on := r.settle.?
	if !on {
		return true
	}
	state, err := os.process_wait(p, 0)
	return !(err == .Timeout || (err == nil && !state.exited))
}

running_free :: proc(r: ^Running) {
	delete(r.prefix)
	delete(r.wine_dir)
	delete(r.log)
}

// Seconds as the original launcher's game menu shows them: whole
// minutes under an hour, whole hours from then on.
time_in_game_text :: proc(seconds: i64) -> string {
	if seconds < 3600 {
		return fmt.tprintf(tr("%d m"), (seconds + 30) / 60)
	}
	return fmt.tprintf(tr("%d h"), (seconds + 1800) / 3600)
}

// Seconds as "12h 05m" or "5m".
played_text :: proc(seconds: i64) -> string {
	h, m := seconds / 3600, seconds / 60 % 60
	if h > 0 {
		return fmt.tprintf("%dh %02dm", h, m)
	}
	return fmt.tprintf("%dm", m)
}

// The first file named name in a folder of PATH, or "".
program_find :: proc(name: string, allocator := context.allocator) -> string {
	PATH_FOLDERS_MOST :: 64
	rest := os.get_env("PATH", context.temp_allocator)
	for _ in 0 ..< PATH_FOLDERS_MOST {
		if rest == "" {
			break
		}
		folder := rest
		if i := strings.index_byte(rest, ':'); i >= 0 {
			folder, rest = rest[:i], rest[i + 1:]
		} else {
			rest = ""
		}
		if folder == "" {
			continue
		}
		path := path_join({folder, name}, context.temp_allocator)
		if os.is_file(path) {
			return strings.clone(path, allocator)
		}
	}
	return ""
}
