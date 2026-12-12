package ofl

import "core:os"
import "core:strings"
import "core:testing"
import "core:time"

// Writes the files under root, making their folders. Paths in files are
// relative to root.
@(private = "file")
tree_make :: proc(t: ^testing.T, root: string, files: []struct {
		path, text: string,
	}) {
	os.remove_all(root)
	for f in files {
		full := path_join({root, f.path}, context.temp_allocator)
		derr := os.make_directory_all(dir_of(full))
		testing.expect(t, derr == nil || derr == .Exist)
		testing.expect_value(t, os.write_entire_file(full, transmute([]u8)f.text), nil)
	}
}

@(private = "file")
dir_of :: proc(path: string) -> string {
	i := strings.last_index_byte(path, '/')
	return path[:i] if i > 0 else "."
}

@(test)
program_skip_list :: proc(t: ^testing.T) {
	testing.expect(t, program_ok("game.exe"))
	testing.expect(t, program_ok("start.bat"))
	testing.expect(t, !program_ok("vcredist_x64.exe"))
	testing.expect(t, !program_ok("unins000.exe"))
	testing.expect(t, !program_ok("directx_jun2010_redist_setup.exe"))
	testing.expect(t, !program_ok("ue4prereqsetup_x64.exe"))
	testing.expect(t, !program_ok("crashpad_handler.exe"))
	testing.expect(t, !program_ok("unitycrashhandler64.exe"))
	testing.expect(t, !program_ok("readme.txt"))
}

@(test)
scan_finds_programs_and_fix :: proc(t: ^testing.T) {
	root := "build/test_scan"
	defer os.remove_all(root)
	tree_make(t, root, {
		{"Game.exe", ""},
		{"vcredist.exe", ""},
		{"Bin/Launcher.exe", ""},
		{"Bin/onlinefix.json", "{}"},
		{"OnlineFix64.dll", ""},
		{"winmm.dll", ""},
		{"steam_api64.dll", ""},
		{"winmm.txt", "C:\\fix\\Foo.dll\r\nnotes\n"},
		{"OnlineFix.ini", "[Main]\nRealAppId=123\nFakeAppId=480\n[Misc]\nExtraProtection=true\n"},
		{"OFME Prefix/pfx/drive_c/windows/notepad.exe", ""},
	})
	// A link back up must not make the search endless (issue #37).
	testing.expect_value(t, os.symlink("..", path_join({root, "Bin/up"}, context.temp_allocator)), nil)

	sc := scan_folder(root, context.temp_allocator)
	testing.expect(t, !sc.cut)
	testing.expect_value(t, len(sc.programs), 2)
	if len(sc.programs) != 2 {
		return
	}
	testing.expect(t, strings.has_suffix(sc.programs[0], "/test_scan/Game.exe"))
	testing.expect(t, strings.has_suffix(sc.programs[1], "/test_scan/Bin/Launcher.exe"))
	testing.expect_value(t, program_auto(sc.programs[:]), 1)
	testing.expect_value(t, program_game_name(sc.programs[1]), "Bin")
	testing.expect_value(t, program_game_name(sc.programs[0]), "Game")

	fix := fix_read(sc.fixes[:], context.temp_allocator)
	testing.expect_value(t, fix.real_id, "123")
	testing.expect_value(t, fix.fake_id, "480")
	for want in ([]string{"onlinefix64=n", "winmm=n,b", "steam_api64=n", "foo=n"}) {
		testing.expectf(t, strings.contains(fix.overrides, want), "%q lacks %q", fix.overrides, want)
	}
	testing.expect(t, !strings.has_suffix(fix.overrides, ";"))
	testing.expect_value(t, strings.count(fix.overrides, "winmm="), 1)

	ini, err := ini_load(path_join({root, "OnlineFix.ini"}, context.temp_allocator))
	defer ini_destroy(&ini)
	testing.expect_value(t, err, nil)
	v, _ := ini_get(&ini, ini_find(&ini, "Misc"), "ExtraProtection")
	testing.expect_value(t, v, "false")
}

@(test)
fix_freetp_patch :: proc(t: ^testing.T) {
	root := "build/test_freetp"
	defer os.remove_all(root)
	tree_make(t, root, {{"steamfix.ini", "[Main]\nRealAppId=111\nFakeAppId=480\n"}, {"SteamFix64.dll", ""}})
	sc := scan_folder(root, context.temp_allocator)
	fix := fix_read(sc.fixes[:], context.temp_allocator)
	testing.expect_value(t, fix.real_id, "111")
	testing.expect(t, strings.has_suffix(fix.fix_path, root))
	testing.expect_value(t, fix.overrides, "steamfix64=n")

	ini, err := ini_load(path_join({root, "steamfix.ini"}, context.temp_allocator))
	defer ini_destroy(&ini)
	testing.expect_value(t, err, nil)
	main_id, _ := ini_get(&ini, ini_find(&ini, "Main"), "RealAppId")
	linux_id, _ := ini_get(&ini, ini_find(&ini, "OnlineFix Linux"), "RealAppId")
	testing.expect_value(t, main_id, "480")
	testing.expect_value(t, linux_id, "111")

	// Read again: the patch is not applied twice.
	fix = fix_read(sc.fixes[:], context.temp_allocator)
	testing.expect_value(t, fix.real_id, "111")
}

@(test)
fix_photon_patch :: proc(t: ^testing.T) {
	root := "build/test_photon"
	defer os.remove_all(root)
	tree_make(t, root, {
		{"Own/Launcher.exe", ""},
		{"Own/onlinefix.json", "{}"},
		{"Own/Libs/Newtonsoft.Json.dll", "game's"},
		{"Bare/Launcher.exe", ""},
		{"Bare/launch_data.of", ""},
		{"Done/Launcher.exe", ""},
		{"Done/onlinefix.json", "{}"},
		{"Done/Newtonsoft.Json.dll", "kept"},
		{"Lone/onlinefix.json", "{}"},
	})
	sc := scan_folder(path_join({root, "Own"}, context.temp_allocator), context.temp_allocator)
	testing.expect(t, strings.has_suffix(sc.newton, "Libs/Newtonsoft.Json.dll"))
	testing.expect_value(t, photon_patch(sc.fixes[:], sc.newton), 1)
	fi, err := os.lstat(path_join({root, "Own/Newtonsoft.Json.dll"}, context.temp_allocator), context.temp_allocator)
	testing.expect_value(t, err, nil)
	testing.expect_value(t, fi.type, os.File_Type.Symlink)

	sc = scan_folder(root, context.temp_allocator)
	// Own is patched already, Done has its own, Lone has no launcher:
	// only Bare gets the bundled copy.
	testing.expect_value(t, photon_patch(sc.fixes[:], ""), 1)
	data, rerr := os.read_entire_file(path_join({root, "Bare/Newtonsoft.Json.dll"}, context.temp_allocator), context.temp_allocator)
	testing.expect_value(t, rerr, nil)
	testing.expect_value(t, len(data), 721320)
	testing.expect(t, !os.exists(path_join({root, "Lone/Newtonsoft.Json.dll"}, context.temp_allocator)))
}

// The first bytes of a PE program for machine: an MZ header pointing at
// the PE signature at 0x40.
@(private = "file")
pe_head :: proc(machine: u16) -> string {
	head: [0x46]u8
	head[0], head[1] = 'M', 'Z'
	head[0x3C] = 0x40
	copy(head[0x40:], "PE\x00\x00")
	head[0x44], head[0x45] = u8(machine), u8(machine >> 8)
	return strings.clone(string(head[:]), context.temp_allocator)
}

@(test)
pe_arch_reads_machine :: proc(t: ^testing.T) {
	testing.expect_value(t, pe_arch_of(transmute([]u8)pe_head(0x014c)), Pe_Arch.X86)
	testing.expect_value(t, pe_arch_of(transmute([]u8)pe_head(0x8664)), Pe_Arch.X64)
	testing.expect_value(t, pe_arch_of(transmute([]u8)pe_head(0xaa64)), Pe_Arch.Unknown)
	testing.expect_value(t, pe_arch_of(transmute([]u8)string("@echo off\n")), Pe_Arch.Unknown)
	// A PE offset past the bytes read is not followed.
	far := transmute([]u8)pe_head(0x8664)
	far[0x3C] = 0xF0
	testing.expect_value(t, pe_arch_of(far), Pe_Arch.Unknown)
}

// Door Kickers 2's layout: the 64-bit game on top, a 32-bit fallback of
// the same name in runtime_win32.
@(test)
exe_wider_finds_64_bit_build :: proc(t: ^testing.T) {
	root := "build/test_wider"
	defer os.remove_all(root)
	tree_make(t, root, {
		{"DK2.exe", pe_head(0x8664)},
		{"runtime_win32/DK2.exe", pe_head(0x014c)},
		{"runtime_win32/Other.exe", pe_head(0x014c)},
		{"start.bat", "@echo off\n"},
	})
	low := path_join({root, "runtime_win32/DK2.exe"}, context.temp_allocator)
	top := path_join({root, "DK2.exe"}, context.temp_allocator)
	testing.expect_value(t, exe_wider(low, context.temp_allocator), top)
	testing.expect_value(t, exe_wider(top, context.temp_allocator), "")
	testing.expect_value(t, exe_wider(path_join({root, "runtime_win32/Other.exe"}, context.temp_allocator), context.temp_allocator), "")
	testing.expect_value(t, exe_wider(path_join({root, "missing.exe"}, context.temp_allocator), context.temp_allocator), "")

	sc := scan_folder(root, context.temp_allocator)
	testing.expect_value(t, len(sc.arches), len(sc.programs))
	// The 32-bit fallback, even listed first, gives way to the 64-bit game.
	testing.expect_value(t, program_auto([]string{low, top}), 1)
	// The search gives full paths; the form shows them inside the folder.
	testing.expect_value(t, len(sc.programs), 4)
	if len(sc.programs) != 4 {
		return
	}
	a := Adding{folder = strings.trim_suffix(sc.programs[0], "/DK2.exe"), scan = sc}
	shown := []string{"DK2.exe (64-bit)", "start.bat", "runtime_win32/DK2.exe (32-bit)", "runtime_win32/Other.exe (32-bit)"}
	for want, i in shown {
		testing.expect_value(t, add_shown(&a, i), want)
	}
}

// The search runs on its own thread and fills the scan once done.
@(test)
add_search_on_thread :: proc(t: ^testing.T) {
	root := "build/test_search"
	defer os.remove_all(root)
	tree_make(t, root, {{"Game.exe", ""}, {"Bin/Other.exe", ""}})
	a: Adding
	defer adding_clear(&a)
	add_search_start(&a, root)
	testing.expect(t, a.pending)
	done := false
	for _ in 0 ..< 500 {
		if add_search_done(&a) {
			done = true
			break
		}
		time.sleep(10 * time.Millisecond)
	}
	testing.expect(t, done)
	testing.expect(t, a.search == nil)
	testing.expect_value(t, len(a.scan.programs), 2)
}

// Clearing while the search runs waits for it, so nothing it writes is
// freed under it.
@(test)
add_clear_waits_for_search :: proc(t: ^testing.T) {
	root := "build/test_search_clear"
	defer os.remove_all(root)
	tree_make(t, root, {{"Game.exe", ""}})
	a: Adding
	add_search_start(&a, root)
	adding_clear(&a)
	testing.expect(t, a.search == nil)
	testing.expect(t, !a.pending)
}
