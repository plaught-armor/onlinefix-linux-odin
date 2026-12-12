package ofl

import "core:os"
import "core:strings"
import "core:testing"

@(test)
repair_listing :: proc(t: ^testing.T) {
	testing.expect(t, listing_has_fix("OnlineFix.ini\nruntime_win32\nruntime_win32/steam_api.dll\n"))
	testing.expect(t, !listing_has_fix("Game\nGame/game.exe\nreadme.txt\r\n"))
}

// The folder a fix repair goes over is the one already holding most of
// its files.
@(test)
repair_folder :: proc(t: ^testing.T) {
	ROOT :: "build/test_repair_folder"
	os.remove_all(ROOT)
	defer os.remove_all(ROOT)
	testing.expect_value(t, os.make_directory_all(ROOT + "/game/runtime_win32"), nil)
	for f in ([]string{"game/OnlineFix.ini", "game/runtime_win32/OnlineFix.ini", "game/runtime_win32/steam_api.dll"}) {
		testing.expect_value(t, os.write_entire_file(path_join({ROOT, f}, context.temp_allocator), []u8{}), nil)
	}
	listing := "OnlineFix.ini\nOnlineFix64.dll\nruntime_win32\nruntime_win32/OnlineFix.ini\nruntime_win32/steam_api.dll\n../OnlineFix.ini\n"
	best, hits := repair_target(listing, {ROOT + "/game", ROOT + "/game/runtime_win32", ROOT, ""})
	testing.expect_value(t, best, ROOT + "/game")
	testing.expect_value(t, hits, 4)
	_, hits = repair_target(listing, {ROOT})
	testing.expect_value(t, hits, 0)
}

// The repair script with a stand-in unrar: replaced files are backed up,
// new ones are added, links are replaced and not written through, and
// its folder is gone after.
@(test)
repair_script_backs_up :: proc(t: ^testing.T) {
	ROOT :: "build/test_repair"
	os.remove_all(ROOT)
	defer os.remove_all(ROOT)
	testing.expect_value(t, os.make_directory_all(ROOT + "/bin"), nil)
	testing.expect_value(t, os.make_directory_all(ROOT + "/game/sub"), nil)
	fake := `#!/bin/sh
[ "$4" = -ponline-fix.me ] || exit 11
mkdir -p sub && echo new > OnlineFix.ini && echo new > sub/steam_api.dll && echo new > link.dll && echo new > added.of
`
	testing.expect_value(t, os.write_entire_file(ROOT + "/bin/unrar", transmute([]u8)fake), nil)
	testing.expect_value(t, os.chmod(ROOT + "/bin/unrar", {.Read_User, .Write_User, .Execute_User}), nil)
	testing.expect_value(t, os.write_entire_file(ROOT + "/game/OnlineFix.ini", transmute([]u8)string("old\n")), nil)
	testing.expect_value(t, os.write_entire_file(ROOT + "/game/sub/steam_api.dll", transmute([]u8)string("old\n")), nil)
	testing.expect_value(t, os.write_entire_file(ROOT + "/target.dll", transmute([]u8)string("keep\n")), nil)
	cwd, _ := os.get_working_directory(context.temp_allocator)
	game := path_join({cwd, ROOT, "game"}, context.temp_allocator)
	testing.expect_value(t, os.symlink(path_join({cwd, ROOT, "target.dll"}, context.temp_allocator), path_join({game, "link.dll"}, context.temp_allocator)), nil)
	bin := path_join({cwd, ROOT, "bin"}, context.temp_allocator)
	env := []string{strings.concatenate({"PATH=", bin, ":", os.get_env("PATH", context.temp_allocator)}, context.temp_allocator)}
	keep := path_join({game, BACKUP_DIR}, context.temp_allocator)
	argv := []string{"sh", "-c", REPAIR_SCRIPT, "ofl-repair", "a.rar", game, keep, "-", ARCHIVE_PASSWORD, "-"}
	state, _, _, err := os.process_exec({command = argv, env = env}, context.temp_allocator)
	testing.expect_value(t, err, nil)
	testing.expect_value(t, state.exit_code, 0)
	read :: proc(path: string) -> string {
		b, _ := os.read_entire_file(path, context.temp_allocator)
		return string(b)
	}
	testing.expect_value(t, read(ROOT + "/game/OnlineFix.ini"), "new\n")
	testing.expect_value(t, read(ROOT + "/game/sub/steam_api.dll"), "new\n")
	testing.expect_value(t, read(ROOT + "/game/added.of"), "new\n")
	testing.expect_value(t, read(ROOT + "/target.dll"), "keep\n")
	testing.expect(t, !os.exists(ROOT + "/game/" + REPAIR_DIR))
	dates, _ := os.read_directory_by_path(keep, 4, context.temp_allocator)
	testing.expect_value(t, len(dates), 1)
	if len(dates) == 1 {
		d := dates[0].fullpath
		testing.expect_value(t, read(path_join({d, "OnlineFix.ini"}, context.temp_allocator)), "old\n")
		testing.expect_value(t, read(path_join({d, "sub/steam_api.dll"}, context.temp_allocator)), "old\n")
		testing.expect(t, !os.exists(path_join({d, "added.of"}, context.temp_allocator)))
	}
	// A wrong password changes nothing and leaves no folder behind.
	argv[7] = "nope"
	argv[8] = "nope"
	state, _, _, err = os.process_exec({command = argv, env = env}, context.temp_allocator)
	testing.expect_value(t, state.exit_code, 11)
	testing.expect(t, !os.exists(ROOT + "/game/" + REPAIR_DIR))
}

// A crack is missing, lacks a DLL its overrides load, or was undone by
// the original coming back over the DLL OnlineFix kept as .of.
@(test)
repair_crack_check :: proc(t: ^testing.T) {
	ROOT :: "build/test_crack"
	os.remove_all(ROOT)
	defer os.remove_all(ROOT)
	testing.expect_value(t, os.make_directory_all(ROOT), nil)
	put :: proc(name, text: string) -> string {
		path := path_join({ROOT, name}, context.temp_allocator)
		_ = os.write_entire_file(path, transmute([]u8)text)
		return path
	}
	ini := put("OnlineFix.ini", "")
	dll := put("OnlineFix64.dll", "x")
	api := put("steam_api64.dll", "cracked")
	of := put("steam_api64.of", "valve")
	p, f := fix_check({api}, "steam_api64=n")
	testing.expect_value(t, p, Fix_Problem.No_Crack)
	p, f = fix_check({ini, dll, api, of}, "onlinefix=n;steam_api64=n;dinput8=n,b")
	testing.expect_value(t, p, Fix_Problem.None)
	p, f = fix_check({ini, api, of}, "onlinefix=n;steam_api64=n")
	testing.expect_value(t, p, Fix_Problem.Missing)
	testing.expect_value(t, f, "onlinefix.dll")
	put("steam_api64.dll", "valve")
	p, f = fix_check({ini, dll, api, of}, "onlinefix=n")
	testing.expect_value(t, p, Fix_Problem.Restored)
	testing.expect_value(t, f, "steam_api64.dll")
}
