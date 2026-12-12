package ofl

import "core:os"
import "core:strings"
import "core:testing"

@(test)
archives_offered :: proc(t: ^testing.T) {
	testing.expect(t, archive_ok("game.rar"))
	testing.expect(t, archive_ok("game.part1.rar"))
	testing.expect(t, archive_ok("game.part001.rar"))
	testing.expect(t, !archive_ok("game.part2.rar"))
	testing.expect(t, !archive_ok("game.part010.rar"))
	testing.expect(t, archive_ok("game.partial.rar"))
	testing.expect(t, !archive_ok("game.zip"))
	testing.expect_value(t, archive_game_name("/d/Some Game.part01.rar"), "Some Game")
	testing.expect_value(t, archive_game_name("/d/Some Game.RAR"), "Some Game")
	stem, part := archive_part("x.Part3.rar")
	testing.expect_value(t, stem, "x")
	testing.expect_value(t, part, 3)
}

@(test)
archive_listing :: proc(t: ^testing.T) {
	programs, root := listing_read("Game\nGame/bin\nGame/bin/game.exe\nGame/vcredist_x64.exe\nGame/start.bat\r\n../evil.exe\n", context.temp_allocator)
	testing.expect_value(t, root, "Game")
	testing.expect_value(t, len(programs), 2)
	if len(programs) == 2 {
		testing.expect_value(t, programs[0], "Game/start.bat")
		testing.expect_value(t, programs[1], "Game/bin/game.exe")
	}
	// Two top entries, or a lone file, give no root.
	_, root = listing_read("Game/game.exe\nreadme.txt\n", context.temp_allocator)
	testing.expect_value(t, root, "")
	programs, root = listing_read("game.exe\n", context.temp_allocator)
	testing.expect_value(t, root, "")
	testing.expect_value(t, len(programs), 1)
}

// The unpack script with a stand-in unrar that takes only OnlineFix's
// password and fails with 5 (a write error) on "bad".
@(test)
unpack_script_passwords :: proc(t: ^testing.T) {
	ROOT :: "build/test_unpack"
	root := ROOT
	os.remove_all(root)
	defer os.remove_all(root)
	testing.expect_value(t, os.make_directory_all(ROOT + "/bin"), nil)
	fake := `#!/bin/sh
case "$4" in
-ponline-fix.me) touch unpacked; exit 0 ;;
-pbad) exit 5 ;;
*) exit 11 ;;
esac
`
	testing.expect_value(t, os.write_entire_file(ROOT + "/bin/unrar", transmute([]u8)fake), nil)
	testing.expect_value(t, os.chmod(ROOT + "/bin/unrar", {.Read_User, .Write_User, .Execute_User}), nil)
	cwd, _ := os.get_working_directory(context.temp_allocator)
	bin := path_join({cwd, root, "bin"}, context.temp_allocator)
	env := []string{strings.concatenate({"PATH=", bin, ":", os.get_env("PATH", context.temp_allocator)}, context.temp_allocator)}
	run :: proc(t: ^testing.T, env: []string, args: ..string) -> int {
		argv := make([dynamic]string, context.temp_allocator)
		append(&argv, "sh", "-c", UNPACK_SCRIPT, "ofl-unpack")
		append(&argv, ..args)
		state, _, _, err := os.process_exec({command = argv[:], env = env}, context.temp_allocator)
		testing.expect_value(t, err, nil)
		return state.exit_code
	}
	dest := path_join({cwd, root, "out"}, context.temp_allocator)
	testing.expect_value(t, run(t, env, "a.rar", dest, "-", ARCHIVE_PASSWORD, "-"), 0)
	testing.expect(t, os.is_file(path_join({dest, "unpacked"}, context.temp_allocator)))
	testing.expect_value(t, run(t, env, "a.rar", dest, "bad", ARCHIVE_PASSWORD), 5)
	testing.expect_value(t, run(t, env, "a.rar", dest, "-", "nope"), 11)
}
