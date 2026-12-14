package ofl

import "core:os"
import "core:strings"
import "core:testing"
import "core:time"

@(test)
steam_command_follows_flatpak :: proc(t: ^testing.T) {
	native := steam_command("/home/u/.steam/steam")
	testing.expect_value(t, len(native), 2)
	testing.expect_value(t, native[0], "steam")
	flatpak := steam_command("/home/u/.var/app/com.valvesoftware.Steam/.local/share/Steam")
	testing.expect_value(t, len(flatpak), 4)
	testing.expect_value(t, flatpak[0], "flatpak")
	testing.expect_value(t, flatpak[2], FLATPAK_STEAM)
}

@(test)
exit_unusual_cases :: proc(t: ^testing.T) {
	testing.expect(t, exit_unusual(2 * time.Second, 0, false))
	testing.expect(t, exit_unusual(time.Hour, 3, false))
	testing.expect(t, !exit_unusual(time.Hour, 0, false))
	// Close was pressed: neither a quick end nor a code is told.
	testing.expect(t, !exit_unusual(2 * time.Second, 1, true))
}

// game_ended keeps the code the process ended with.
@(test)
game_ended_keeps_exit_code :: proc(t: ^testing.T) {
	p, err := os.process_start({command = {"sh", "-c", "exit 3"}})
	testing.expect_value(t, err, nil)
	if err != nil {
		return
	}
	r := Running{process = p, started = time.now()}
	ended := false
	for _ in 0 ..< 500 {
		if game_ended(&r) {
			ended = true
			break
		}
		time.sleep(10 * time.Millisecond)
	}
	testing.expect(t, ended)
	testing.expect_value(t, r.exit_code, 3)
}

// Without Steam's overlay library the overlay is never ready, whether
// or not Steam runs.
@(test)
overlay_not_ready_without_steam :: proc(t: ^testing.T) {
	testing.expect(t, !overlay_ready("/nonexistent/steam"))
	testing.expect(t, !overlay_ready(""))
}

// A Proton whose first process ends while the game goes on, as Door
// Kickers 2's does: the game has ended only once wineserver -w returns.
@(test)
game_outlives_its_first_process :: proc(t: ^testing.T) {
	dir :: "build/test_run"
	os.remove_all(dir)
	defer os.remove_all(dir)
	cwd, _ := os.get_working_directory(context.temp_allocator)
	root := path_join({cwd, dir}, context.temp_allocator)
	proton := path_join({root, "fakeproton"}, context.temp_allocator)
	testing.expect(t, os.make_directory_all(path_join({proton, "files/bin"}, context.temp_allocator)) == nil)
	script :: proc(path, text: string) -> bool {
		return os.write_entire_file(path, transmute([]u8)text) == nil && os.chmod(path, {.Read_User, .Write_User, .Execute_User}) == nil
	}
	// The game is a child that lives on 1.5 s after the script ends.
	testing.expect(t, script(path_join({proton, "proton"}, context.temp_allocator), "#!/bin/sh\ntouch \"$STEAM_COMPAT_DATA_PATH/alive\"\n(sleep 1.5; rm -f \"$STEAM_COMPAT_DATA_PATH/alive\") >/dev/null 2>&1 &\nexit 0\n"))
	testing.expect(t, script(path_join({proton, "files/bin/wineserver"}, context.temp_allocator), "#!/bin/sh\n[ \"$1\" = -w ] || exit 0\nwhile [ -e \"${WINEPREFIX%/pfx}/alive\" ]; do sleep 0.05; done\n"))
	exe := path_join({root, "game.exe"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(exe, nil) == nil)
	ini_text := strings.concatenate({"[Game]\nexecutable=", exe, "\nprefixPath=", root, "/prefix\nproton=fakeproton\n"}, context.temp_allocator)
	ini_path := path_join({root, "Games.ini"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(ini_path, transmute([]u8)ini_text) == nil)
	games, err := ini_load(ini_path)
	testing.expect(t, err == nil)
	defer ini_destroy(&games)
	log := path_join({root, "game.log"}, context.temp_allocator)
	r, e := game_start(&games, 0, Paths{home = root, steam = root}, {proton}, "", log)
	testing.expect_value(t, e, Start_Error.None)
	if e != .None {
		return
	}
	// The window decides the game has ended once its Wine processes have,
	// not when the process it started does.
	w := Window{games = &games}
	defer crash_free(&w.crash)
	w.running = r
	deadline := time.time_add(time.now(), 5 * time.Second)
	first_ended := false
	for w.running != nil && time.diff(time.now(), deadline) > 0 {
		window_watch(&w)
		if rr, on := &w.running.?; on && rr.ended && !first_ended {
			first_ended = true
			testing.expect(t, time.since(rr.started) < time.Second)
			testing.expect_value(t, rr.exit_code, 0)
		}
		time.sleep(20 * time.Millisecond)
	}
	testing.expect(t, first_ended)
	testing.expect(t, w.running == nil)
	// It ran for the child's 1.5 s, not the script's moment, so its
	// time and the crash told count from then.
	testing.expect_value(t, w.crash.seconds, 1)
	spent, _ := ini_get(&games, 0, "timeSpent")
	testing.expect_value(t, spent, "1")
	testing.expect(t, strings.has_prefix(log_head(log, context.temp_allocator), "ofl: run "))
}
