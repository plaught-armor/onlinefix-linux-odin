package ofl

import "base:runtime"
import "core:c"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sync"
import sdl "vendor:sdl3"

// What the game menu's buttons do: links, Wine's tools in the game's
// prefix, desktop shortcuts, removing a game and the file dialog.

DIALOG_PATH_MOST :: 4096

// What is done when a helper ends.
Helper_Kind :: enum {
	Plain,
	Looks, // fetches pictures: the games' pictures are read again
	Releases, // fetches GitHub's GE-Proton releases, see download.odin
	Proton, // downloads a Proton build
	Unpack, // unpacks an archive being added, see install.odin
	Install, // runs an installer being added
	Steam_Art, // fetches a game's banner and icon, see steam_art.odin
	Issues, // searches the port's issues for a report, see problems.odin
	Gh_Check, // asks whether gh is signed in
	Report_Send, // gh sends a report
	Umu, // fetches umu-launcher, see umu.odin
	Repair, // applies a fix repair, see repair.odin
	Update_Check, // fetches the port's latest release, see update.odin
	Update, // downloads it over the AppImage
}

// A program started for the user, reaped each frame so none is left a
// zombie.
Helper :: struct {
	process: os.Process,
	kind:    Helper_Kind,
}

helper_start :: proc(w: ^Window, argv: []string, env: []string = nil, dir := "", kind := Helper_Kind.Plain) -> bool {
	assert(len(argv) > 0)
	if len(w.helpers) >= HELPERS_MOST {
		toast(w, "Too many programs started at once; wait for one to end.")
		return false
	}
	full: []string
	if env != nil {
		base, _ := os.environ(context.temp_allocator)
		full = env_merge(base, env, context.temp_allocator)
	}
	p, err := os.process_start({working_dir = dir, command = argv, env = full, stdout = os.stdout, stderr = os.stderr})
	if err != nil {
		toast(w, "%s could not be started: %v", argv[0], err)
		return false
	}
	append(&w.helpers, Helper{p, kind})
	return true
}

helpers_reap :: proc(w: ^Window) {
	#reverse for h, i in w.helpers {
		state, err := os.process_wait(h.process, 0)
		if err == .Timeout || (err == nil && !state.exited) {
			continue
		}
		ok := err == nil && state.exit_code == 0
		unordered_remove(&w.helpers, i) // before what follows starts more
		switch h.kind {
		case .Plain:
		case .Looks:
			looks_drop(w)
		case .Releases:
			releases_fetched(w, ok)
		case .Proton:
			proton_got(w, ok)
		case .Unpack:
			unpack_done(w, ok)
		case .Install:
			install_done(w, ok)
		case .Steam_Art:
			steam_art_done(w, ok)
		case .Issues:
			issues_fetched(w, ok)
		case .Gh_Check:
			gh_checked(w, ok)
		case .Report_Send:
			report_sent(w, ok)
		case .Umu:
			umu_installed(w, err == nil && state.exited ? i32(state.exit_code) : -1)
		case .Repair:
			repair_done(w, ok)
		case .Update_Check:
			update_checked(w, ok)
		case .Update:
			update_done(w, err == nil && state.exited ? i32(state.exit_code) : -1)
		}
	}
}

open_link :: proc(w: ^Window, url: string) {
	helper_start(w, {"xdg-open", url})
}

open_path :: proc(w: ^Window, path: string) {
	if !os.exists(path) {
		toast(w, "%s is not there.", path)
		return
	}
	helper_start(w, {"xdg-open", path})
}

// The game's page on Steam, SteamDB or ProtonDB by its steamID.
open_steam_page :: proc(w: ^Window, s: int, t: Tile) {
	id, _ := ini_get(w.games, s, "steamID")
	if id == "" {
		return
	}
	#partial switch t {
	case .Steam_Db:
		open_link(w, fmt.tprintf("https://steamdb.info/app/%s", id))
	case .Proton_Db:
		open_link(w, fmt.tprintf("https://protondb.com/app/%s", id))
	case .Steam:
		open_link(w, fmt.tprintf("https://store.steampowered.com/app/%s", id))
	}
}

// The game's folder: mainPath, or the executable's folder.
game_dir :: proc(w: ^Window, s: int) -> string {
	main_path, _ := ini_get(w.games, s, "mainPath")
	if main_path != "" {
		return main_path
	}
	exe, _ := ini_get(w.games, s, "executable")
	return exe == "" ? "" : filepath.dir(exe)
}

// The Proton build of the game, or "" with a toast when it is missing.
@(private = "file")
game_proton :: proc(w: ^Window, g: Game) -> string {
	pdir := proton_dir(w.paths, g.proton, w.installed, context.temp_allocator)
	if pdir == "" {
		toast(w, "%s", tr(START_ERROR_TEXT[.No_Proton]))
	}
	return pdir
}

// Wine's programs the Utilities dropdown starts, in UTILITIES' order;
// Winetricks is no Windows program.
@(rodata)
UTILITY_EXES := [len(UTILITIES)]string{"winecfg.exe", "taskmgr.exe", "control.exe", "explorer.exe", "cmd.exe", "regedit.exe", ""}

// Starts a Wine tool in the game's prefix as the original launcher does:
// Proton's wine on the 32-bit program in syswow64.
@(private = "file")
utility_run :: proc(w: ^Window, s: int, i: int) {
	assert(i >= 0 && i < len(UTILITIES))
	g := game_read(w.games, s)
	pdir := game_proton(w, g)
	if pdir == "" {
		return
	}
	wine := path_join({pdir, "files/bin/wine"}, context.temp_allocator)
	pfx := path_join({game_prefix(g, context.temp_allocator), "pfx"}, context.temp_allocator)
	env := []string{fmt.tprintf("WINEPREFIX=%s", pfx), fmt.tprintf("WINE=%s", wine)}
	switch UTILITIES[i] {
	case "Winetricks":
		helper_start(w, {"winetricks"}, env)
	case "Command line":
		helper_start(w, {wine, "start", "cmd.exe"}, env)
	case:
		exe := path_join({pfx, "drive_c/windows/syswow64", UTILITY_EXES[i]}, context.temp_allocator)
		helper_start(w, {wine, exe}, env)
	}
}

// Runs a Windows program in the game's prefix with the game's Proton.
run_in_prefix :: proc(w: ^Window, s: int, exe: string) {
	g := game_read(w.games, s)
	pdir := game_proton(w, g)
	if pdir == "" {
		return
	}
	env := []string {
		fmt.tprintf("STEAM_COMPAT_DATA_PATH=%s", game_prefix(g, context.temp_allocator)),
		fmt.tprintf("STEAM_COMPAT_CLIENT_INSTALL_PATH=%s", w.paths.steam),
	}
	helper_start(w, {path_join({pdir, "proton"}, context.temp_allocator), "run", exe}, env, filepath.dir(exe))
}

// What an item of a dropdown does.
menu_press :: proc(w: ^Window, s: int, kind: Menu_Kind, i: int) {
	switch kind {
	case .None:
	case .Utilities:
		utility_run(w, s, i)
	case .Folders:
		switch i {
		case 0:
			open_path(w, game_dir(w, s))
		case 1:
			open_path(w, game_prefix(game_read(w.games, s), context.temp_allocator))
		case:
			dialog_open(w, .Fix_Repair)
		}
	}
}

Shortcut :: enum {
	Desktop,
	App_Menu,
}

@(rodata)
SHORTCUT_LABELS := [Shortcut]string {
	.Desktop  = "Desktop shortcut",
	.App_Menu = "App menu shortcut",
}

// The desktop and this program's path, found once.
actions_begin :: proc(w: ^Window) {
	state, out, _, err := os.process_exec({command = {"xdg-user-dir", "DESKTOP"}}, context.temp_allocator)
	dir := strings.trim_space(string(out))
	if err != nil || !state.success || dir == "" {
		dir = path_join({w.paths.home, "Desktop"}, context.temp_allocator)
	}
	w.desktop = strings.clone(dir)
	// Inside an AppImage the program runs from a mount that is gone once
	// it ends: shortcuts must call the AppImage file itself.
	if appimage := os.get_env("APPIMAGE", context.allocator); appimage != "" {
		w.self = appimage
		return
	}
	self, serr := os.get_executable_path(context.allocator)
	w.self = serr == nil ? self : "ofl"
}

// Where the game's shortcut file is. A name with "/" in it gets "_".
shortcut_path :: proc(w: ^Window, s: int, place: Shortcut) -> string {
	name, _ := strings.replace_all(w.games.sections[s], "/", "_", context.temp_allocator)
	file := strings.concatenate({name, ".desktop"}, context.temp_allocator)
	switch place {
	case .Desktop:
		return path_join({w.desktop, file}, context.temp_allocator)
	case .App_Menu:
		return path_join({w.paths.home, ".local/share/applications", file}, context.temp_allocator)
	}
	unreachable()
}

shortcut_exists :: proc(w: ^Window, s: int, place: Shortcut) -> bool {
	return os.is_file(shortcut_path(w, s, place))
}

// An argument of a desktop entry's Exec key, quoted with the escapes
// the Desktop Entry Specification asks for inside a string value.
exec_quote :: proc(arg: string, allocator := context.allocator) -> string {
	b := strings.builder_make(allocator)
	strings.write_byte(&b, '"')
	for ch in arg {
		switch ch {
		case '"', '`', '$':
			strings.write_string(&b, `\\`)
			strings.write_rune(&b, ch)
		case '\\':
			strings.write_string(&b, `\\\\`)
		case '%':
			strings.write_string(&b, "%%")
		case:
			strings.write_rune(&b, ch)
		}
	}
	strings.write_byte(&b, '"')
	return strings.to_string(b)
}

// The shortcut the original launcher writes: it starts the game by name
// through the launcher.
// With a Steam id the game's window class is steam_app_<id> (the launch
// sets SteamGameId), so the desktop groups the window under the shortcut
// (upstream issue #47).
desktop_entry :: proc(name, exec, icon, dir, steam_id: string, allocator := context.allocator) -> string {
	class := steam_id == "" ? "" : fmt.tprintf("StartupWMClass=steam_app_%s\n", steam_id)
	return fmt.aprintf(
		"[Desktop Entry]\nName=%s\nGenericName=Play this game with OnlineFix Launcher\nExec=%s %s\nIcon=%s\nPath=%s\n%sType=Application\nCategories=Game;\n",
		name,
		exec_quote(exec, context.temp_allocator),
		exec_quote(name, context.temp_allocator),
		icon,
		dir,
		class,
		allocator = allocator,
	)
}

shortcut_set :: proc(w: ^Window, s: int, place: Shortcut, on: bool) {
	path := shortcut_path(w, s, place)
	if !on {
		if err := os.remove(path); err != nil && err != .Not_Exist {
			toast(w, "%s cannot be removed: %v", path, err)
		}
		return
	}
	if err := os.make_directory_all(filepath.dir(path)); err != nil && err != .Exist {
		toast(w, "%s cannot be made: %v", filepath.dir(path), err)
		return
	}
	icon, _ := ini_get(w.games, s, "icon")
	steam_id, _ := ini_get(w.games, s, "steamID")
	text := desktop_entry(w.games.sections[s], w.self, icon, filepath.dir(w.self), steam_id, context.temp_allocator)
	perm := os.Permissions_Read_All + {.Write_User, .Execute_User}
	if err := os.write_entire_file(path, text, perm); err != nil {
		toast(w, "%s cannot be written: %v", path, err)
		return
	}
	os.chmod(path, perm)
}

// True for a folder removing a game may delete: a full path that is
// not the root and neither is nor holds any folder of keep (the home
// folder, the launcher's own folders, other games' folders and prefixes).
path_removable :: proc(path: string, keep: []string) -> bool {
	if path == "" || !filepath.is_abs(path) {
		return false
	}
	clean, cerr := filepath.clean(path, context.temp_allocator)
	if cerr != nil || clean == "/" {
		return false
	}
	under := strings.concatenate({clean, "/"}, context.temp_allocator)
	for k in keep {
		kc, kerr := filepath.clean(k, context.temp_allocator)
		if k == "" || kerr != nil {
			continue
		}
		if kc == clean || strings.has_prefix(kc, under) {
			return false
		}
	}
	return true
}

// The folders removing game s must leave alone. Two games may share a
// prefix or a folder, and the prefixes folder holds every game's prefix
// (upstream issue #67: deleting one game wiped all prefixes).
@(private = "file")
remove_keeps :: proc(w: ^Window, s: int) -> []string {
	keep := make([dynamic]string, context.temp_allocator)
	append(&keep, w.paths.home, w.paths.steam, w.paths.protons, prefixes_base(w, context.temp_allocator))
	for i in 0 ..< len(w.games.sections) {
		if i == s {
			continue
		}
		append(&keep, strings.clone(game_dir(w, i), context.temp_allocator))
		append(&keep, game_prefix(game_read(w.games, i), context.temp_allocator))
	}
	return keep[:]
}

// A file the launcher made for the game (its icon or banner) is removed
// with it; one elsewhere is the user's and is kept.
@(private = "file")
remove_own_file :: proc(w: ^Window, path: string) {
	own := path_join({w.paths.home, ".config/OFME-Linux/"}, context.temp_allocator)
	if path != "" && strings.has_prefix(path, own) {
		os.remove(path)
	}
}

// Removes the game from the launcher as the original's remover does: its
// shortcuts, its pictures, and when asked its folder and its prefix.
game_remove :: proc(w: ^Window, s: int, files, prefix: bool) -> bool {
	g := game_read(w.games, s)
	dir := strings.clone(game_dir(w, s), context.temp_allocator)
	pfx := game_prefix(g, context.temp_allocator)
	keep := remove_keeps(w, s)
	// A prefix another game also runs in stays, and the game still goes.
	shared := prefix && prefix_shared(w.games, s, pfx)
	drop_prefix := prefix && !shared
	if (files && !path_removable(dir, keep)) || (drop_prefix && !path_removable(pfx, keep)) {
		toast(w, "That folder is not one to delete; nothing was removed.")
		return false
	}
	for place in Shortcut {
		shortcut_set(w, s, place, false)
	}
	if drop_prefix {
		_ = tree_remove(pfx)
	}
	if files {
		_ = tree_remove(dir)
	}
	icon, _ := ini_get(w.games, s, "icon")
	banner, _ := ini_get(w.games, s, "banner")
	remove_own_file(w, icon)
	remove_own_file(w, banner)
	looks_drop(w)
	ini_remove_section(w.games, s)
	switch {
	case w.crash.section == s:
		crash_free(&w.crash)
	case w.crash.section > s:
		w.crash.section -= 1
	}
	w.picked, w.open, w.slide = -1, false, 0
	if err := ini_save(w.games); err != nil {
		toast(w, "Games.ini cannot be saved: %v", err)
	} else if shared {
		toast(w, "Another game uses this prefix; it was kept.")
	}
	return true
}

// Whether another game of games than s runs in prefix pfx.
prefix_shared :: proc(games: ^Ini, s: int, pfx: string) -> bool {
	clean, cerr := filepath.clean(pfx, context.temp_allocator)
	if pfx == "" || cerr != nil {
		return false
	}
	for i in 0 ..< len(games.sections) {
		if i == s {
			continue
		}
		other, oerr := filepath.clean(game_prefix(game_read(games, i), context.temp_allocator), context.temp_allocator)
		if oerr == nil && other == clean {
			return true
		}
	}
	return false
}

// A game's log: ~/.cache/ofl/<game>.log for a debug run, and
// <game>.last.log for the last plain run.
game_log_path :: proc(w: ^Window, s: int, debug: bool) -> string {
	dir := path_join({w.paths.home, ".cache/ofl"}, context.temp_allocator)
	os.make_directory_all(dir)
	name, _ := strings.replace_all(w.games.sections[s], "/", "_", context.temp_allocator)
	return path_join({dir, strings.concatenate({name, debug ? ".log" : ".last.log"}, context.temp_allocator)}, context.temp_allocator)
}

// What the open file dialog picks for.
Dialog_Target :: enum {
	None,
	Icon,
	Banner,
	Run,
	Add_Folder, // the folder of a game to add
	Fix_Repair, // a fix repair archive for the game, see repair.odin
	Launcher_Path, // a folder of the launcher settings' Paths tab
}

// SDL's file dialog answers on a thread of its own: it writes path and
// then sets done, which the window looks at each frame.
Dialog :: struct {
	target:   Dialog_Target, // None when no dialog is open
	section:  int, // the game, or for Launcher_Path the LAUNCHER_PATHS row
	done:     bool,
	path:     [DIALOG_PATH_MOST]u8,
	path_len: int,
	start:    [DIALOG_PATH_MOST + 1]u8, // the folder it opens in, ending in a 0
}

@(rodata)
PICTURE_FILTER := [1]sdl.DialogFileFilter{{"Pictures", "png;jpg;jpeg;bmp;webp"}}

@(rodata)
PROGRAM_FILTER := [1]sdl.DialogFileFilter{{"Windows programs", "exe;msi;bat"}}

@(rodata)
ARCHIVE_FILTER := [1]sdl.DialogFileFilter{{"RAR archives", "rar"}}

@(private = "file")
dialog_answer :: proc "c" (userdata: rawptr, filelist: [^]cstring, filter: c.int) {
	context = runtime.default_context()
	d := (^Dialog)(userdata)
	d.path_len = 0
	if filelist != nil && filelist[0] != nil {
		s := string(filelist[0])
		if len(s) <= len(d.path) {
			d.path_len = copy(d.path[:], s)
		}
	}
	sync.atomic_store(&d.done, true)
}

dialog_open :: proc(w: ^Window, target: Dialog_Target) {
	assert(target != .None)
	if w.dialog.target != .None {
		return
	}
	w.dialog.target, w.dialog.section, w.dialog.done = target, w.picked, false
	if target == .Add_Folder {
		// The original's downloadsPath, where its downloads went, is
		// where a game to add is looked for first.
		v: string
		if s := ini_find(w.launcher, "User Settings"); s >= 0 {
			v, _ = ini_get(w.launcher, s, "downloadsPath")
		}
		sdl.ShowOpenFolderDialog(dialog_answer, &w.dialog, w.window, dialog_start(w, v), false)
		return
	}
	if target == .Fix_Repair {
		start := dialog_start(w, repair_start_folder(w, w.picked))
		sdl.ShowOpenFileDialog(dialog_answer, &w.dialog, w.window, &ARCHIVE_FILTER[0], 1, start, false)
		return
	}
	filter := &PROGRAM_FILTER[0] if target == .Run else &PICTURE_FILTER[0]
	sdl.ShowOpenFileDialog(dialog_answer, &w.dialog, w.window, filter, 1, nil, false)
}

// A folder for row i of the Paths tab. It opens in the folder typed
// there, else in the one the launcher uses now, else in the home folder.
dialog_open_path :: proc(w: ^Window, i: int) {
	assert(i >= 0 && i < len(LAUNCHER_PATHS))
	if w.dialog.target != .None {
		return
	}
	w.dialog.target, w.dialog.section, w.dialog.done = .Launcher_Path, i, false
	p := LAUNCHER_PATHS[i]
	tries := [3]string {
		strings.trim_space(field_text(&w.form.fields[p.field])),
		launcher_base(w, strings.trim_suffix(p.key, "Path"), context.temp_allocator),
		w.paths.home,
	}
	start: cstring
	for dir in tries {
		if start = dialog_start(w, dir); start != nil {
			break
		}
	}
	sdl.ShowOpenFolderDialog(dialog_answer, &w.dialog, w.window, start, false)
}

// The folder a dialog opens in, kept in the dialog for SDL's thread, or
// nil when dir is not a folder.
@(private = "file")
dialog_start :: proc(w: ^Window, dir: string) -> cstring {
	if dir == "" || len(dir) >= len(w.dialog.start) || !os.is_dir(dir) {
		return nil
	}
	n := copy(w.dialog.start[:], dir)
	w.dialog.start[n] = 0
	return cstring(&w.dialog.start[0])
}

// Takes the dialog's answer once it has come.
dialog_take :: proc(w: ^Window) {
	d := &w.dialog
	if d.target == .None || !sync.atomic_load(&d.done) {
		return
	}
	target := d.target
	d.target = .None
	if d.path_len == 0 {
		return
	}
	path := string(d.path[:d.path_len])
	switch target {
	case .None:
	case .Icon:
		field_set(&w.form.fields[.Icon], path)
		game_art_keep(w)
	case .Banner:
		field_set(&w.form.fields[.Banner], path)
		game_art_keep(w)
	case .Run:
		if d.section >= 0 && d.section < len(w.games.sections) {
			run_in_prefix(w, d.section, path)
		}
	case .Add_Folder:
		add_begin(w, path)
	case .Fix_Repair:
		if d.section >= 0 && d.section < len(w.games.sections) {
			repair_start(w, d.section, path)
		}
	case .Launcher_Path:
		if w.form.kind == .Launcher {
			field_set(&w.form.fields[LAUNCHER_PATHS[d.section].field], path)
		}
	}
}
