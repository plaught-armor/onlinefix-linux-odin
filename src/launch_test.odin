package ofl

import "core:slice"
import "core:strings"
import "core:testing"

GAMES_SAMPLE :: `[Door Kickers 2]
fakeSteamID=480
steamID=1239080
overrides=onlinefix=n;steam_api=n;steam_api64=n;onlinefix64=n
executable=/g/DK2/DoorKickers2.exe
prefixPath=/p/DK2
proton=GE-Proton11-12-x86_64
steamRuntime=1
steamOverlay=1
wined3d=
nativeWayland=
fixPath=

[Other Game]
executable=/g/Other/other.exe
proton=GE-Proton Latest
environment=DXVK_HUD====fps\\\\MANGOHUD====1
argsBefore=gamemoderun
argsAfter=-windowed  -nosplash

`

@(test)
ini_round_trip :: proc(t: ^testing.T) {
	ini: Ini
	defer ini_destroy(&ini)
	testing.expect(t, ini_parse(&ini, GAMES_SAMPLE))
	testing.expect_value(t, len(ini.sections), 2)
	testing.expect_value(t, ini_text(&ini, context.temp_allocator), GAMES_SAMPLE)
}

// IniStorage writes "\r\n"; a file read with it is written back with it.
@(test)
ini_round_trip_crlf :: proc(t: ^testing.T) {
	ini: Ini
	defer ini_destroy(&ini)
	crlf, _ := strings.replace_all(GAMES_SAMPLE, "\n", "\r\n", context.temp_allocator)
	testing.expect(t, ini_parse(&ini, crlf))
	testing.expect_value(t, len(ini.sections), 2)
	value, _ := ini_get(&ini, 0, "executable")
	testing.expect(t, !strings.contains(value, "\r"))
	testing.expect_value(t, ini_text(&ini, context.temp_allocator), crlf)
}

@(test)
ini_get_set :: proc(t: ^testing.T) {
	ini: Ini
	defer ini_destroy(&ini)
	ini_parse(&ini, GAMES_SAMPLE)
	s := ini_find(&ini, "Other Game")
	testing.expect_value(t, s, 1)
	v, ok := ini_get(&ini, s, "proton")
	testing.expect(t, ok)
	testing.expect_value(t, v, "GE-Proton Latest")
	testing.expect(t, ini_bool(&ini, 0, "steamRuntime"))
	testing.expect(t, !ini_bool(&ini, 0, "wined3d"))

	ini_set(&ini, s, "proton", "proton-cachyos-slr")
	ini_set_bool(&ini, s, "wined3d", true)
	v, _ = ini_get(&ini, s, "proton")
	testing.expect_value(t, v, "proton-cachyos-slr")
	testing.expect(t, ini_bool(&ini, s, "wined3d"))
	// a new key goes at the end of its own section, not the file's first
	_, in_first := ini_get(&ini, 0, "wined3d")
	testing.expect(t, in_first)
	v, _ = ini_get(&ini, 0, "wined3d")
	testing.expect_value(t, v, "")
	testing.expect(t, ini_find(&ini, "missing") < 0)
}

@(test)
plan_with_runtime_and_overlay :: proc(t: ^testing.T) {
	ini: Ini
	defer ini_destroy(&ini)
	ini_parse(&ini, GAMES_SAMPLE)
	g := game_read(&ini, 0)
	p := launch_plan(g, {steam = "/h/.steam/steam", proton_dir = "/pr/GE", runtime_run = "/lib/SLR/run"}, context.temp_allocator)
	testing.expect(t, slice.equal(p.argv[:], []string{"/lib/SLR/run", "--", "/pr/GE/proton", "run", "/g/DK2/DoorKickers2.exe"}))
	testing.expect_value(t, p.dir, "/g/DK2")
	want := []string {
		"WINEDLLOVERRIDES=" + DX_OVERRIDES + "onlinefix=n;steam_api=n;steam_api64=n;onlinefix64=n",
		"WINEDEBUG=-all,err+module",
		"STEAM_COMPAT_DATA_PATH=/p/DK2",
		"STEAM_COMPAT_CLIENT_INSTALL_PATH=/h/.steam/steam",
		"LD_PRELOAD=:/h/.steam/steam/ubuntu12_32/gameoverlayrenderer.so:/h/.steam/steam/ubuntu12_64/gameoverlayrenderer.so",
		"ENABLE_VK_LAYER_VALVE_steam_overlay_1=1",
		"SteamOverlayGameId=480",
		"SteamGameId=1239080",
	}
	testing.expect(t, slice.equal(p.env[:], want))
}

@(test)
plan_with_umu :: proc(t: ^testing.T) {
	ini: Ini
	defer ini_destroy(&ini)
	ini_parse(&ini, GAMES_SAMPLE)
	g := game_read(&ini, 0)
	g.overlay = false
	p := launch_plan(g, {steam = "/h/.steam/steam", proton_dir = "/pr/GE", umu_run = "/usr/bin/umu-run"}, context.temp_allocator)
	testing.expect(t, slice.equal(p.argv[:], []string{"/usr/bin/umu-run", "/g/DK2/DoorKickers2.exe"}))
	want := []string {
		"WINEDLLOVERRIDES=" + DX_OVERRIDES + "onlinefix=n;steam_api=n;steam_api64=n;onlinefix64=n",
		"WINEDEBUG=-all,err+module",
		"STEAM_COMPAT_DATA_PATH=/p/DK2",
		"STEAM_COMPAT_CLIENT_INSTALL_PATH=/h/.steam/steam",
		"SteamGameId=1239080",
		"WINEPREFIX=/p/DK2",
		"PROTONPATH=/pr/GE",
		"GAMEID=umu-1239080",
	}
	testing.expect(t, slice.equal(p.env[:], want))
	g.steam_id = ""
	q := launch_plan(g, {steam = "/h/.steam/steam", proton_dir = "/pr/GE", umu_run = "/usr/bin/umu-run"}, context.temp_allocator)
	testing.expect_value(t, q.env[len(q.env) - 1], "GAMEID=umu-default")
	// Skipped fixes are only for umu; Proton alone has none to skip.
	g.no_fixes = true
	r := launch_plan(g, {steam = "/h/.steam/steam", proton_dir = "/pr/GE", umu_run = "/usr/bin/umu-run"}, context.temp_allocator)
	testing.expect_value(t, r.env[len(r.env) - 1], "PROTONFIXES_DISABLE=1")
	s := launch_plan(g, {steam = "/h/.steam/steam", proton_dir = "/pr/GE"}, context.temp_allocator)
	testing.expect(t, !slice.contains(s.env[:], "PROTONFIXES_DISABLE=1"))
}

@(test)
runtime_from_switches :: proc(t: ^testing.T) {
	testing.expect_value(t, runtime_of(false, false), Runtime.System)
	testing.expect_value(t, runtime_of(false, true), Runtime.Steam)
	testing.expect_value(t, runtime_of(true, false), Runtime.Umu)
	testing.expect_value(t, runtime_of(true, true), Runtime.Umu)
}

@(test)
plan_args_env_wined3d :: proc(t: ^testing.T) {
	ini: Ini
	defer ini_destroy(&ini)
	ini_parse(&ini, GAMES_SAMPLE)
	g := game_read(&ini, 1)
	g.wined3d = true
	p := launch_plan(g, {steam = "/h/.steam/steam", proton_dir = "/pr/X"}, context.temp_allocator)
	testing.expect(t, slice.equal(p.argv[:], []string{"gamemoderun", "/pr/X/proton", "run", "/g/Other/other.exe", "-windowed", "-nosplash"}))
	want := []string {
		"WINEDLLOVERRIDES=",
		"WINEDEBUG=-all,err+module",
		"STEAM_COMPAT_DATA_PATH=/g/Other/OFME Prefix",
		"STEAM_COMPAT_CLIENT_INSTALL_PATH=/h/.steam/steam",
		"PROTON_USE_WINED3D=1",
		"DXVK_HUD=fps",
		"MANGOHUD=1",
	}
	testing.expect(t, slice.equal(p.env[:], want))
}

@(test)
env_merge_replaces :: proc(t: ^testing.T) {
	got := env_merge({"PATH=/bin", "LD_PRELOAD=/x.so", "LD=1"}, {"LD_PRELOAD=/y.so"}, context.temp_allocator)
	testing.expect(t, slice.equal(got, []string{"PATH=/bin", "LD=1", "LD_PRELOAD=/y.so"}))
}

@(test)
proton_versions :: proc(t: ^testing.T) {
	testing.expect_value(t, proton_major("1700000000 GE-Proton11-12\n"), 11)
	testing.expect_value(t, proton_major("GE-Proton9-27"), 9)
	testing.expect_value(t, proton_major("proton-cachyos 10.0"), 11)
	testing.expect_value(t, runtime_name(11), "SteamLinuxRuntime_4")
	testing.expect_value(t, runtime_name(9), "SteamLinuxRuntime_sniper")
	testing.expect_value(t, runtime_name(7), "SteamLinuxRuntime_soldier")
}

@(test)
libraries_from_vdf :: proc(t: ^testing.T) {
	vdf := `"libraryfolders"
{
	"0"
	{
		"path"		"/home/u/.local/share/Steam"
		"label"		""
	}
	"1"
	{
		"path"		"/mnt/games/SteamLibrary"
	}
}`
	libs := steam_libraries(vdf, context.temp_allocator)
	testing.expect(t, slice.equal(libs, []string{"/home/u/.local/share/Steam", "/mnt/games/SteamLibrary"}))
}

@(test)
played :: proc(t: ^testing.T) {
	testing.expect_value(t, played_text(59), "0m")
	testing.expect_value(t, played_text(3 * 3600 + 5 * 60), "3h 05m")
}

@(test)
append_words_quotes :: proc(t: ^testing.T) {
	argv := make([dynamic]string, context.temp_allocator)
	append_words(&argv, `  -a  "C:\My Games\x" 'it''s' b\ c "" \"q\" D:\\s\t -z `)
	want := []string{"-a", `C:\My Games\x`, "its", "b c", "", `"q"`, `D:\\s\t`, "-z"}
	testing.expect_value(t, len(argv), len(want))
	for w, i in want {
		if i < len(argv) {
			testing.expect_value(t, argv[i], w)
		}
	}
}

