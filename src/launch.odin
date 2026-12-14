package ofl

import "core:fmt"
import "core:path/filepath"
import "core:strings"

// How a game is started: the command line and environment the original
// launcher builds in FilesWorker::generateProcess, as a pure transform
// from a game's settings and the paths found for it.

// The DLLs DXVK and VKD3D replace; left out when the game uses WineD3D.
DX_OVERRIDES :: "d3d11=n;d3d10=n;d3d10core=n;dxgi=n;openvr_api_dxvk=n;d3d12=n;d3d12core=n;d3d9=n;d3d8=n;"
// A plain run's WINEDEBUG: Wine's errors, which show the DLLs a game
// cannot load (see problems.odin) and the faults it stops on, without
// its many fixme lines.
PLAIN_WINEDEBUG :: "fixme-all"

// The separators of the `environment` key: pairs by four backslashes,
// name and value by four equals signs (envViewer::parseEnvironmentArray).
ENV_PAIR_SEP :: `\\\\`
ENV_VALUE_SEP :: "===="
ENV_PAIRS_MOST :: 256

OVERLAY_APP_ID :: "480" // Spacewar, when the game names no fake Steam ID

// A game's launch settings as Games.ini keeps them.
Game :: struct {
	executable:   string,
	prefix:       string, // prefixPath; empty means "OFME Prefix" beside the executable
	overrides:    string, // WINEDLLOVERRIDES the fix needs
	fake_id:      string, // fakeSteamID, the overlay's app ID
	steam_id:     string, // steamID, the game's own app ID
	environment:  string, // user variables, see ENV_PAIR_SEP
	args_before:  string, // words put before the whole command
	args_after:   string, // words put after the executable
	proton:       string, // a folder under the Proton path, or PROTON_LATEST
	wined3d:      bool,
	wayland:      bool,
	overlay:      bool,
	runtime:      bool, // run inside the Steam Linux Runtime
	umu:          bool, // run through umu-launcher, over runtime
	no_fixes:     bool, // umu applies none of its fixes for the game
	debug:        string, // WINEDEBUG for a debug run; empty for none ("-all")
}

// What launch_plan needs found on disk first.
Found :: struct {
	steam:       string, // Steam's own folder
	proton_dir:  string, // holds the `proton` script
	runtime_run: string, // the Steam Linux Runtime's `run`; empty when not used
	umu_run:     string, // umu-launcher's `umu-run`; empty when not used
}

Plan :: struct {
	argv: [dynamic]string,
	env:  [dynamic]string, // KEY=VALUE, put over the launcher's own environment
	dir:  string,
}

game_read :: proc(ini: ^Ini, section: int) -> (g: Game) {
	g.executable, _ = ini_get(ini, section, "executable")
	g.prefix, _ = ini_get(ini, section, "prefixPath")
	g.overrides, _ = ini_get(ini, section, "overrides")
	g.fake_id, _ = ini_get(ini, section, "fakeSteamID")
	g.steam_id, _ = ini_get(ini, section, "steamID")
	g.environment, _ = ini_get(ini, section, "environment")
	g.args_before, _ = ini_get(ini, section, "argsBefore")
	g.args_after, _ = ini_get(ini, section, "argsAfter")
	g.proton, _ = ini_get(ini, section, "proton")
	g.wined3d = ini_bool(ini, section, "wined3d")
	g.wayland = ini_bool(ini, section, "nativeWayland")
	g.overlay = ini_bool(ini, section, "steamOverlay")
	g.runtime = ini_bool(ini, section, "steamRuntime")
	g.umu = ini_bool(ini, section, "umu")
	g.no_fixes = ini_bool(ini, section, "umuNoFixes")
	return
}

// The Proton prefix (STEAM_COMPAT_DATA_PATH) of a game.
game_prefix :: proc(g: Game, allocator := context.allocator) -> string {
	if g.prefix != "" {
		return strings.clone(g.prefix, allocator)
	}
	return path_join({filepath.dir(g.executable), "OFME Prefix"}, allocator)
}

// The user's variables of the `environment` key as KEY=VALUE, appended
// to env. A pair with no ENV_VALUE_SEP is dropped.
env_pairs :: proc(env: ^[dynamic]string, text: string, allocator := context.allocator) {
	rest := text
	for _ in 0 ..< ENV_PAIRS_MOST {
		if rest == "" {
			return
		}
		pair := rest
		if at := strings.index(rest, ENV_PAIR_SEP); at >= 0 {
			pair, rest = rest[:at], rest[at + len(ENV_PAIR_SEP):]
		} else {
			rest = ""
		}
		at := strings.index(pair, ENV_VALUE_SEP)
		if at <= 0 {
			continue
		}
		append(env, fmt.aprintf("%s=%s", pair[:at], pair[at + len(ENV_VALUE_SEP):], allocator = allocator))
	}
}

// Appends the space-separated words of text to argv; runs of spaces
// make no empty words. As in a shell, '...' and "..." keep spaces in a
// word and a backslash before a space or a quote takes it as it is, so a
// path with spaces can be passed (upstream issue #51). Other backslashes
// are kept, for Windows paths. Words are made with the
// temp allocator.
append_words :: proc(argv: ^[dynamic]string, text: string) {
	word := strings.builder_make(context.temp_allocator)
	in_word := false
	quote: byte = 0
	for i := 0; i < len(text); i += 1 {
		c := text[i]
		switch {
		case quote != 0 && c == quote:
			quote = 0
		case c == '\\' && quote != '\'' && i + 1 < len(text) && strings.index_byte(` "'`, text[i + 1]) >= 0:
			i += 1
			strings.write_byte(&word, text[i])
			in_word = true
		case quote != 0:
			strings.write_byte(&word, c)
		case c == '"' || c == '\'':
			quote, in_word = c, true
		case c == ' ' || c == '\t':
			if in_word {
				append(argv, strings.clone(strings.to_string(word), context.temp_allocator))
				strings.builder_reset(&word)
				in_word = false
			}
		case:
			strings.write_byte(&word, c)
			in_word = true
		}
	}
	if in_word {
		append(argv, strings.clone(strings.to_string(word), context.temp_allocator))
	}
}

// The command, environment and working folder that start g. Strings
// come from g and f or are made with allocator.
launch_plan :: proc(g: Game, f: Found, allocator := context.allocator) -> (p: Plan) {
	assert(g.executable != "" && f.proton_dir != "" && f.steam != "")
	p.argv = make([dynamic]string, allocator)
	p.env = make([dynamic]string, allocator)
	p.dir = strings.clone(filepath.dir(g.executable), allocator)

	append_words(&p.argv, g.args_before)
	switch {
	case f.umu_run != "":
		// umu picks the runtime the Proton names and starts it in there.
		append(&p.argv, f.umu_run, g.executable)
	case f.runtime_run != "":
		append(&p.argv, f.runtime_run, "--")
		fallthrough
	case:
		append(&p.argv, path_join({f.proton_dir, "proton"}, allocator), "run", g.executable)
	}
	append_words(&p.argv, g.args_after)

	dx := g.wined3d ? "" : DX_OVERRIDES
	append(&p.env, fmt.aprintf("WINEDLLOVERRIDES=%s%s", dx, g.overrides, allocator = allocator))
	append(&p.env, fmt.aprintf("WINEDEBUG=%s", g.debug != "" ? g.debug : PLAIN_WINEDEBUG, allocator = allocator))
	append(&p.env, fmt.aprintf("STEAM_COMPAT_DATA_PATH=%s", game_prefix(g, context.temp_allocator), allocator = allocator))
	append(&p.env, fmt.aprintf("STEAM_COMPAT_CLIENT_INSTALL_PATH=%s", f.steam, allocator = allocator))
	if g.wined3d {
		append(&p.env, "PROTON_USE_WINED3D=1")
	}
	if g.wayland {
		append(&p.env, "PROTON_ENABLE_WAYLAND=1")
	}
	if g.overlay {
		append(&p.env, fmt.aprintf("LD_PRELOAD=:%s/ubuntu12_32/gameoverlayrenderer.so:%s/ubuntu12_64/gameoverlayrenderer.so", f.steam, f.steam, allocator = allocator))
		append(&p.env, "ENABLE_VK_LAYER_VALVE_steam_overlay_1=1")
		id := g.fake_id != "" ? g.fake_id : OVERLAY_APP_ID
		append(&p.env, fmt.aprintf("SteamOverlayGameId=%s", id, allocator = allocator))
	}
	// Proton names the game's window class steam_app_<id> from this, so
	// desktops can match the window to its shortcut (issue #47).
	if g.steam_id != "" {
		append(&p.env, fmt.aprintf("SteamGameId=%s", g.steam_id, allocator = allocator))
	}
	if f.umu_run != "" {
		// umu sets SteamAppId and SteamGameId from GAMEID, and looks the
		// game's fixes up by it; umu-default when the game has no id.
		id := g.steam_id != "" ? g.steam_id : "default"
		append(&p.env, fmt.aprintf("WINEPREFIX=%s", game_prefix(g, context.temp_allocator), allocator = allocator))
		append(&p.env, fmt.aprintf("PROTONPATH=%s", f.proton_dir, allocator = allocator))
		append(&p.env, fmt.aprintf("GAMEID=umu-%s", id, allocator = allocator))
		if g.no_fixes {
			append(&p.env, "PROTONFIXES_DISABLE=1")
		}
	}
	env_pairs(&p.env, g.environment, allocator)
	return
}

// base with the variables of over put on top: a name in over replaces
// the same name in base. Both are KEY=VALUE.
env_merge :: proc(base, over: []string, allocator := context.allocator) -> []string {
	out := make([dynamic]string, 0, len(base) + len(over), allocator)
	outer: for b in base {
		name := b[:max(strings.index_byte(b, '='), 0)]
		for o in over {
			if strings.has_prefix(o, name) && len(o) > len(name) && o[len(name)] == '=' {
				continue outer
			}
		}
		append(&out, b)
	}
	append(&out, ..over)
	return out[:]
}

// The `environment` key as the settings form shows it: KEY=VALUE pairs
// split by "; ". A value with "; " in it cannot be shown so.
ENV_SHOWN_SEP :: "; "

env_shown :: proc(text: string, allocator := context.allocator) -> string {
	pairs := make([dynamic]string, context.temp_allocator)
	env_pairs(&pairs, text, context.temp_allocator)
	return strings.join(pairs[:], ENV_SHOWN_SEP, allocator)
}

// The shown form back as the `environment` key. A pair with no "=", or
// with nothing before it, is dropped; spaces around a pair are cut.
env_stored :: proc(shown: string, allocator := context.allocator) -> string {
	out := make([dynamic]string, context.temp_allocator)
	rest := shown
	for _ in 0 ..< ENV_PAIRS_MOST {
		if rest == "" {
			break
		}
		pair := rest
		if at := strings.index_byte(rest, ';'); at >= 0 {
			pair, rest = rest[:at], rest[at + 1:]
		} else {
			rest = ""
		}
		pair = strings.trim_space(pair)
		eq := strings.index_byte(pair, '=')
		if eq <= 0 {
			continue
		}
		append(&out, strings.concatenate({pair[:eq], ENV_VALUE_SEP, pair[eq + 1:]}, context.temp_allocator))
	}
	return strings.join(out[:], ENV_PAIR_SEP, allocator)
}
