package ofl

import "core:os"
import "core:strings"
import "core:testing"
import mu "vendor:microui"

@(test)
ini_remove_section_moves_later :: proc(t: ^testing.T) {
	ini: Ini
	defer ini_destroy(&ini)
	testing.expect(t, ini_parse(&ini, GAMES_SAMPLE))
	ini_remove_section(&ini, 0)
	testing.expect_value(t, len(ini.sections), 1)
	testing.expect_value(t, ini.sections[0], "Other Game")
	exe, found := ini_get(&ini, 0, "executable")
	testing.expect(t, found)
	testing.expect_value(t, exe, "/g/Other/other.exe")
	for e in ini.entries {
		testing.expect_value(t, e.section, 0)
	}
}

@(test)
ini_rename_section_rules :: proc(t: ^testing.T) {
	ini: Ini
	defer ini_destroy(&ini)
	testing.expect(t, ini_parse(&ini, GAMES_SAMPLE))
	testing.expect(t, ini_rename_section(&ini, 0, "Door Kickers 2"))
	testing.expect(t, !ini_rename_section(&ini, 0, "Other Game"))
	testing.expect(t, !ini_rename_section(&ini, 0, ""))
	testing.expect(t, !ini_rename_section(&ini, 0, "a]b"))
	testing.expect(t, !ini_rename_section(&ini, 0, " padded"))
	testing.expect(t, ini_rename_section(&ini, 0, "DK2"))
	testing.expect_value(t, ini.sections[0], "DK2")
	testing.expect_value(t, ini_find(&ini, "Door Kickers 2"), -1)
}

@(test)
env_shown_round_trip :: proc(t: ^testing.T) {
	stored := `DXVK_HUD====fps\\\\MANGOHUD====1`
	shown := env_shown(stored, context.temp_allocator)
	testing.expect_value(t, shown, "DXVK_HUD=fps; MANGOHUD=1")
	testing.expect_value(t, env_stored(shown, context.temp_allocator), stored)
	// A pair with no name or no "=" is dropped; a value may hold "=".
	testing.expect_value(t, env_stored(" A=b=c ;junk; =x;", context.temp_allocator), "A====b=c")
	testing.expect_value(t, env_stored("", context.temp_allocator), "")
}

@(test)
round_corners_clears_corners :: proc(t: ^testing.T) {
	SIDE :: 20
	rgba := make([]u8, SIDE * SIDE * 4, context.temp_allocator)
	for i in 0 ..< SIDE * SIDE {
		rgba[i * 4 + 3] = 255
	}
	round_corners(rgba, SIDE, SIDE, 6)
	alpha :: proc(rgba: []u8, x, y: int) -> u8 {return rgba[(y * SIDE + x) * 4 + 3]}
	testing.expect_value(t, alpha(rgba, 0, 0), 0)
	testing.expect_value(t, alpha(rgba, SIDE - 1, SIDE - 1), 0)
	testing.expect_value(t, alpha(rgba, SIDE / 2, SIDE / 2), 255)
	testing.expect_value(t, alpha(rgba, SIDE / 2, 0), 255)
	testing.expect_value(t, alpha(rgba, 0, SIDE / 2), 255)
}

@(test)
time_in_game_rounds :: proc(t: ^testing.T) {
	testing.expect_value(t, time_in_game_text(0), "0 m")
	testing.expect_value(t, time_in_game_text(89), "1 m")
	testing.expect_value(t, time_in_game_text(90), "2 m")
	testing.expect_value(t, time_in_game_text(3600), "1 h")
	testing.expect_value(t, time_in_game_text(5399), "1 h")
	testing.expect_value(t, time_in_game_text(5400), "2 h")
}

@(test)
desktop_entry_quotes :: proc(t: ^testing.T) {
	text := desktop_entry(`Game "1" 100%`, "/opt/ofl", "/i.png", "/opt", "", context.temp_allocator)
	testing.expect(t, !strings.contains(text, "StartupWMClass"))
	dk2 := desktop_entry("DK2", "/opt/ofl", "/i.png", "/opt", "1239080", context.temp_allocator)
	testing.expect(t, strings.contains(dk2, "Path=/opt\nStartupWMClass=steam_app_1239080\nType=Application\n"))
	testing.expect(t, strings.contains(text, "Name=Game \"1\" 100%\n"))
	testing.expect(t, strings.contains(text, `Exec="/opt/ofl" "Game \\"1\\" 100%%"`))
	testing.expect(t, strings.contains(text, "Icon=/i.png\n"))
	testing.expect(t, strings.has_prefix(text, "[Desktop Entry]\n"))
	testing.expect_value(t, exec_quote(`a\b$`, context.temp_allocator), `"a\\\\b\\$"`)
}

@(test)
path_removable_guards :: proc(t: ^testing.T) {
	home :: []string{"/home/u"}
	testing.expect(t, path_removable("/home/u/Games/DK2", home))
	testing.expect(t, path_removable("/mnt/g/OFME Prefix", home))
	testing.expect(t, !path_removable("", home))
	testing.expect(t, !path_removable("relative/dir", home))
	testing.expect(t, !path_removable("/", home))
	testing.expect(t, !path_removable("/home/u", home))
	testing.expect(t, !path_removable("/home/u/", home))
	testing.expect(t, !path_removable("/home", home))
	testing.expect(t, !path_removable("/home/u/Games/..", home))
	// Issue #67: a shared prefix, the prefixes folder, or a folder
	// holding another game's prefix is kept.
	keep := []string{"/home/u", "", "/p/base", "/p/base/Other", "/g/Other"}
	testing.expect(t, path_removable("/p/base/Mine", keep))
	testing.expect(t, !path_removable("/p/base", keep))
	testing.expect(t, !path_removable("/p/base/Other/", keep))
	testing.expect(t, !path_removable("/p", keep))
	testing.expect(t, !path_removable("/g", keep))
	testing.expect(t, path_removable("/g/Other2", keep))
}

@(test)
letters_past_ascii :: proc(t: ^testing.T) {
	l: Letters
	l.data = font_read(FONT_PLACES[:])
	if l.data == nil {
		return // no system font to bake
	}
	defer delete(l.data)
	pixels := make([]u8, LETTERS_SIDE * LETTERS_SIDE)
	defer delete(pixels)
	testing.expect(t, letters_bake(&l, 18, pixels, LETTERS_SIDE))
	testing.expect(t, l.high > 0 && l.high < LETTERS_SIDE) // 18 px letters leave rows unused
	for b in l.chars {
		testing.expect(t, i32(b.y1) <= l.high)
	}
	q := letters_width(mu.Font(&l), "?")
	testing.expect(t, letters_width(mu.Font(&l), "é") > 0)
	testing.expect(t, letters_width(mu.Font(&l), "Жизнь") > 0)
	testing.expect(t, letters_width(mu.Font(&l), "—") != q)
	testing.expect_value(t, letters_width(mu.Font(&l), "中"), q)
}

@(test)
prefix_shared_finds_other_games :: proc(t: ^testing.T) {
	ini: Ini
	defer ini_destroy(&ini)
	SAMPLE :: "[A]\nexecutable=/g/A/a.exe\nprefixPath=/p/Shared\n[B]\nexecutable=/g/B/b.exe\nprefixPath=/p/Shared/\n[C]\nexecutable=/g/C/c.exe\nprefixPath=/p/C\n"
	testing.expect(t, ini_parse(&ini, SAMPLE))
	testing.expect(t, prefix_shared(&ini, 0, "/p/Shared"))
	testing.expect(t, prefix_shared(&ini, 1, "/p/Shared/"))
	testing.expect(t, !prefix_shared(&ini, 2, "/p/C"))
	testing.expect(t, !prefix_shared(&ini, 0, ""))
}

@(test)
proton_users_counts_games :: proc(t: ^testing.T) {
	ini: Ini
	defer ini_destroy(&ini)
	SAMPLE :: "[A]\nexecutable=/g/A/a.exe\nproton=GE-Proton10-3\n[B]\nexecutable=/g/B/b.exe\n[C]\nexecutable=/g/C/c.exe\nproton=GE-Proton9-1\n"
	testing.expect(t, ini_parse(&ini, SAMPLE))
	installed := []string{"/p/GE-Proton10-3", "/p/GE-Proton9-1", "/p/GE-Proton8-1"}
	p := Paths{protons = "/p", default_proton = "GE-Proton10-3"}
	testing.expect_value(t, proton_users(&ini, p, installed, "/p/GE-Proton10-3"), 2)
	testing.expect_value(t, proton_users(&ini, p, installed, "/p/GE-Proton9-1"), 1)
	testing.expect_value(t, proton_users(&ini, p, installed, "/p/GE-Proton8-1"), 0)
}

@(test)
self_install_round_trip :: proc(t: ^testing.T) {
	home := "build/test_install"
	os.remove_all(home)
	defer os.remove_all(home)
	source := "build/test_install_src"
	testing.expect_value(t, os.write_entire_file(source, transmute([]u8)string("#!/bin/sh\n")), nil)
	defer os.remove(source)
	failed, err := self_install(home, source)
	testing.expectf(t, err == nil, "%s: %v", failed, err)
	f := install_files(home, context.temp_allocator)
	for path in ([3]string{f.bin, f.icon, f.entry}) {
		testing.expectf(t, os.exists(path), "%s missing", path)
	}
	entry, _ := os.read_entire_file(f.entry, context.temp_allocator)
	testing.expect(t, strings.contains(string(entry), "Exec=\"build/test_install/.local/bin/ofl\"\n"))
	failed, err = self_uninstall(home)
	testing.expectf(t, err == nil, "%s: %v", failed, err)
	testing.expect(t, !os.exists(f.bin) && !os.exists(f.entry))
}
