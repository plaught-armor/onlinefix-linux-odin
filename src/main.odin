package ofl

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:time"

// ofl: the OnlineFix Linux Launcher in Odin.
//   ofl               the window
//   ofl list          the games of Games.ini and the Proton builds
//   ofl install       copies ofl (or its AppImage) to ~/.local/bin with
//                     an app menu entry; `ofl uninstall` removes them
//   ofl run <game>    starts a game by its name and waits for it; the
//                     original launcher's desktop shortcuts pass the name
//                     the same way
//   ofl --icon <in> <out.png>
//                     a picture, or a Windows program's icon, as a PNG;
//                     the art script runs it, see icon.odin

USAGE :: "usage: ofl [list | install | uninstall | run <game> | <game>]"

main :: proc() {
	context.assertion_failure_proc = assert_logged
	os.exit(ofl(os.args[1:]))
}

ofl :: proc(args: []string) -> int {
	home, found := os.lookup_env("HOME", context.allocator)
	if !found || home == "" {
		fmt.eprintln("ofl: HOME is not set")
		return 1
	}
	log_begin(home)
	defer log_end()
	if len(args) == 3 && args[0] == "--icon" {
		return cli_icon(args[1], args[2])
	}
	if len(args) == 1 && (args[0] == "install" || args[0] == "uninstall") {
		return cli_install(home, args[0] == "install")
	}
	paths := paths_make(home)
	launcher, lerr := ini_load(paths.launcher)
	if lerr != nil {
		fmt.eprintfln("ofl: %s cannot be read: %v", paths.launcher, lerr)
		return 1
	}
	paths_protons(&paths, &launcher)
	games, gerr := ini_load(paths.games)
	if gerr != nil {
		fmt.eprintfln("ofl: %s cannot be read: %v", paths.games, gerr)
		return 1
	}
	installed := protons_installed(paths)

	switch {
	case len(args) == 0:
		locale_begin()
		defer locale_end()
		return window(&games, &launcher, paths, installed)
	case args[0] == "list":
		return cli_list(&games, paths, installed)
	case args[0] == "run" && len(args) == 2:
		return cli_run(&games, paths, installed, args[1])
	case len(args) == 1 && args[0][0] != '-':
		return cli_run(&games, paths, installed, args[0])
	}
	fmt.eprintln(USAGE)
	return 2
}

cli_list :: proc(games: ^Ini, paths: Paths, installed: []string) -> int {
	fmt.println("Games:")
	for name, s in games.sections {
		proton, _ := ini_get(games, s, "proton")
		fmt.printfln("  %s  [%s]", name, proton)
	}
	fmt.println("Proton builds:")
	for dir in installed {
		fmt.printfln("  %s  (%s)", filepath.base(dir), dir)
	}
	return 0
}

// Starts the game named and waits for it; Steam is started first when
// it is not running, as the original launcher does.
cli_run :: proc(games: ^Ini, paths: Paths, installed: []string, name: string) -> int {
	s := ini_find(games, name)
	if s < 0 {
		fmt.eprintfln("ofl: no game named %q in %s", name, paths.games)
		return 1
	}
	proton, _ := ini_get(games, s, "proton")
	paths, installed := paths, installed
	if !cli_proton(&paths, &installed, proton) {
		return 1
	}
	if !steam_running() && !cli_steam_wait(paths.steam) {
		return 1
	}
	r, e := game_start(games, s, paths, installed)
	if e != .None {
		fmt.eprintln("ofl:", START_ERROR_TEXT[e])
		return 1
	}
	defer running_free(&r)
	exe, _ := ini_get(games, s, "executable")
	if wide := exe_wider(exe, context.temp_allocator); wide != "" {
		fmt.eprintfln("ofl: %s is 32-bit; %s may be the game's 64-bit build", filepath.base(exe), wide)
	}
	state, werr := os.process_wait(r.process)
	if err := game_count_time(games, &r); err != nil {
		fmt.eprintfln("ofl: the time played could not be saved: %v", err)
	}
	if werr != nil {
		fmt.eprintfln("ofl: lost the game's process: %v", werr)
		return 1
	}
	return state.exit_code
}

// Starts Steam and waits, at most STEAM_WAIT_MOST, until it signs in.
cli_steam_wait :: proc(steam: string) -> bool {
	before := steam_signed_in_at(steam)
	if !steam_start(steam) {
		fmt.eprintln("ofl: Steam could not be started; is it installed?")
		return false
	}
	fmt.eprintln("ofl: waiting for Steam to sign in")
	for _ in 0 ..< int(STEAM_WAIT_MOST / STEAM_POLL) {
		if steam_signed_in_at(steam) != before {
			return true
		}
		time.sleep(STEAM_POLL)
	}
	fmt.eprintln("ofl: Steam did not sign in in time")
	return false
}
