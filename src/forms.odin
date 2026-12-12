package ofl

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import mu "vendor:microui"
import sdl "vendor:sdl3"

// The original launcher's smaller windows: a game's settings, the
// launcher's settings, removing a game, a debug run and adding a game.
// Each is drawn in the middle of the main window, which waits dimmed
// under it, with the original's layout and look (see form_draw.odin).
// A press outside a form or Escape closes it: the game and launcher
// settings are kept then, as the original keeps them when its window
// closes; the others are cancelled.

FIELD_MOST :: 2048 // bytes one text box holds
FORM_DIM :: mu.Color{0, 0, 0, 0x90} // over the main window while a form shows
DEBUG_DEFAULT :: "+err,+warn,+seh"
ABOUT :: "Unofficial port to Odin with microui and SDL3."
ORIGINAL_BY :: "Original by queinu project"
PORT_PAGE :: "https://github.com/plaught-armor/onlinefix-linux-odin" // its README links the original
PROTONS_NOTE :: "(you can also install your own Proton builds in the directory selected in the «Paths» tab)"

Form_Kind :: enum {
	None,
	Game,
	Launcher,
	Remove,
	Debug,
	Add,
	Report, // see problems.odin
}

Game_Tab :: enum {
	View,
	Run,
	Graphics,
}

@(rodata)
TAB_LABELS := [Game_Tab]string {
	.View     = "View",
	.Run      = "Run",
	.Graphics = "Graphics",
}

@(rodata)
TAB_PICTURES := [Game_Tab]Picture {
	.View     = .Tab_View,
	.Run      = .Tab_Run,
	.Graphics = .Tab_Graphics,
}

Field_Kind :: enum {
	Name,
	Icon,
	Banner,
	Prefix,
	Overrides,
	Env,
	Before,
	After,
	Proton,
	Protons_Path,
	Prefixes_Path,
	Installs_Path,
	Downloads_Path,
	Default_Proton,
	Debug,
	Password, // of the archive being added
	Install_To, // the folder an archive or installer goes in
	Then_Run, // a second installer, run after the first
	Report_Title, // see problems.odin
}

Field :: struct {
	buf: [FIELD_MOST]u8,
	len: int,
}

// Puts s in the box; a longer s is cut at a whole letter.
field_set :: proc(f: ^Field, s: string) {
	n := min(len(s), FIELD_MOST)
	for n > 0 && n < len(s) && (s[n] & 0xc0) == 0x80 {
		n -= 1
	}
	f.len = copy(f.buf[:], s[:n])
}

field_text :: proc(f: ^Field) -> string {
	return string(f.buf[:f.len])
}

// A game setting typed in a box: its field, its key in Games.ini, its
// label and the tab it is on. Name is the section itself. The Run tab's
// rows after the prefix are the Launch parameters box, in this order.
Game_Text :: struct {
	field: Field_Kind,
	key:   string,
	label: string,
	tab:   Game_Tab,
}

@(rodata)
GAME_TEXTS := [?]Game_Text {
	{.Name, "", "Name", .View},
	{.Icon, "icon", "Icon", .View},
	{.Banner, "banner", "Banner", .View},
	{.Prefix, "prefixPath", "Prefix path:", .Run},
	{.Overrides, "overrides", "DLL overrides", .Run},
	{.Env, "environment", "Environment variables", .Run},
	{.Before, "argsBefore", "Arguments before executable", .Run},
	{.After, "argsAfter", "Arguments after executable", .Run},
}

Launcher_Tab :: enum {
	Paths,
	Protons,
	Graphics,
	Launcher,
	About,
}

@(rodata)
LAUNCHER_TAB_LABELS := [Launcher_Tab]string {
	.Paths    = "Paths",
	.Protons  = "Protons",
	.Graphics = "Graphics",
	.Launcher = "Launcher",
	.About    = "About",
}

@(rodata)
LAUNCHER_TAB_PICTURES := [Launcher_Tab]Picture {
	.Paths    = .Tab_Paths,
	.Protons  = .Tab_Protons,
	.Graphics = .Tab_Graphics,
	.Launcher = .Tab_Launcher,
	.About    = .Tab_About,
}

// A folder of Launcher.ini; empty means the launcher's default.
Launcher_Path :: struct {
	field: Field_Kind,
	key:   string,
	label: string,
}

@(rodata)
LAUNCHER_PATHS := [?]Launcher_Path {
	{.Downloads_Path, "downloadsPath", "Path for game downloads"},
	{.Installs_Path, "installsPath", "Path for game installs"},
	{.Protons_Path, "protonsPath", "Path for Proton installs"},
	{.Prefixes_Path, "prefixesPath", "Path for prefixes"},
}

// A switch of Launcher.ini, and its tab. The gamesUses ones are what a
// new game starts with.
Launcher_Flag :: struct {
	key:   string,
	label: string,
	tab:   Launcher_Tab,
}

FULLSCREEN_KEY :: "fullscreen"

@(rodata)
LAUNCHER_FLAGS := [?]Launcher_Flag {
	{"gamesUsesWined3d", "Use WINED3D", .Graphics},
	{"gamesUsesWayland", "Use native Wayland", .Graphics},
	{FULLSCREEN_KEY, "Fullscreen main window", .Launcher},
	{"noSteamRequest", "Do not require running Steam", .Launcher},
	{STEAM_ART_OFF_KEY, "Don't fetch game art from Steam", .Launcher},
	{SHARED_PREFIX_KEY, "One prefix for all new games", .Launcher},
}

// A game setting switched on or off.
Game_Flag :: struct {
	key:   string,
	label: string,
	tab:   Game_Tab,
}

@(rodata)
GAME_FLAGS := [?]Game_Flag {
	{"steamOverlay", "Use Steam Overlay", .Run},
	{"steamRuntime", "Use Steam Runtime", .Run},
	{"wined3d", "Use WINED3D", .Graphics},
	{"nativeWayland", "Use native Wayland", .Graphics},
}

Form :: struct {
	kind:           Form_Kind,
	section:        int, // the game of a Game, Remove, Debug or Report form
	tab:            Game_Tab,
	launcher_tab:   Launcher_Tab,
	fields:         [Field_Kind]Field,
	flags:          [len(GAME_FLAGS)]bool,
	launcher_flags: [len(LAUNCHER_FLAGS)]bool,
	remove_files:   bool,
	remove_prefix:  bool,
	// Set each frame by forms, for the widgets.
	origin:         [2]i32, // the form's top left corner, in pixels
	size:           [2]f32, // its size, in logical pixels
	live:           bool, // its widgets take input
	drop:           Drop_Kind, // the dropdown open over it
	drop_under:     mu.Rect, // what the dropdown drops from
	drop_scroll:    f32,
	list_scroll:    f32, // the Proton list's
	remove_ask:     int, // the build in w.installed whose Remove asks again, or -1
}

@(private = "file")
form_start :: proc(w: ^Window, kind: Form_Kind, s: int) {
	f := &w.form
	f.kind, f.section, f.tab = kind, s, .View
	f.drop, f.drop_scroll, f.list_scroll, f.remove_ask = .None, 0, 0, -1
	w.menu = .None
}

form_open_game :: proc(w: ^Window, s: int) {
	form_start(w, .Game, s)
	f := &w.form
	field_set(&f.fields[.Name], w.games.sections[s])
	for t in GAME_TEXTS[1:] {
		v, _ := ini_get(w.games, s, t.key)
		if t.field == .Env {
			v = env_shown(v, context.temp_allocator)
		}
		field_set(&f.fields[t.field], v)
	}
	proton, _ := ini_get(w.games, s, "proton")
	field_set(&f.fields[.Proton], proton)
	for flag, i in GAME_FLAGS {
		f.flags[i] = ini_bool(w.games, s, flag.key)
	}
}

form_open_launcher :: proc(w: ^Window) {
	form_start(w, .Launcher, -1)
	f := &w.form
	f.launcher_tab = .Paths
	s := ini_find(w.launcher, "User Settings")
	for p in LAUNCHER_PATHS {
		v: string
		if s >= 0 {
			v, _ = ini_get(w.launcher, s, p.key)
		}
		field_set(&f.fields[p.field], v)
	}
	proton: string
	if s >= 0 {
		proton, _ = ini_get(w.launcher, s, "defaultProton")
	}
	field_set(&f.fields[.Default_Proton], proton)
	for flag, i in LAUNCHER_FLAGS {
		f.launcher_flags[i] = s >= 0 && ini_bool(w.launcher, s, flag.key)
	}
}

form_open_remove :: proc(w: ^Window, s: int) {
	form_start(w, .Remove, s)
	w.form.remove_files, w.form.remove_prefix = false, false
}

form_open_debug :: proc(w: ^Window, s: int) {
	form_start(w, .Debug, s)
	if w.form.fields[.Debug].len == 0 {
		field_set(&w.form.fields[.Debug], DEBUG_DEFAULT)
	}
}

// A report about the game of section s, or about the launcher when s
// is -1.
form_open_report :: proc(w: ^Window, s: int) {
	form_start(w, .Report, s)
	report_begin(w, s)
}

form_open_add :: proc(w: ^Window) {
	form_start(w, .Add, -1)
	for k in ([?]Field_Kind{.Proton, .Password, .Then_Run}) {
		w.form.fields[k].len = 0
	}
}

// microui's colours set to the launcher's dark look, at the display's scale.
style_dark :: proc(w: ^Window) {
	st := w.ui.style
	st.font = font_of(w, .Regular)
	st.size = {px(w, 68), text_high(w, .Regular)}
	st.padding, st.spacing, st.indent = px(w, 6), px(w, 6), px(w, 18)
	st.title_height = px(w, 30)
	st.scrollbar_size, st.thumb_size = px(w, 10), px(w, 8)
	st.colors = {
		.TEXT         = {0xe6, 0xe6, 0xe6, 255},
		.SELECTION_BG = {0x7a, 0x55, 0x10, 255},
		.BORDER       = MENU_BORDER,
		.WINDOW_BG    = BOX,
		.TITLE_BG     = MENU_BG,
		.TITLE_TEXT   = WHITE,
		.PANEL_BG     = MENU_BG,
		.BUTTON       = {0x4d, 0x4d, 0x52, 255},
		.BUTTON_HOVER = {0x5c, 0x5c, 0x62, 255},
		.BUTTON_FOCUS = ACCENT,
		.BASE         = MENU_BG,
		.BASE_HOVER   = MENU_HOVER,
		.BASE_FOCUS   = {0x22, 0x26, 0x2e, 255},
		.SCROLL_BASE  = MENU_BG,
		.SCROLL_THUMB = SWITCH_OFF,
	}
}


@(rodata)
FORM_TITLES := [Form_Kind]string {
	.None     = "",
	.Game     = "Game settings",
	.Launcher = "Launcher settings",
	.Remove   = "Remove game",
	.Debug    = "Debug run",
	.Add      = "Adding a new game",
	.Report   = "Report a problem",
}

// The open form's size in logical pixels, as the original's windows.
@(private = "file")
form_size :: proc(w: ^Window) -> [2]f32 {
	switch w.form.kind {
	case .None:
	case .Game:
		return {704, 424}
	case .Launcher:
		return {656, 416}
	case .Remove:
		return {368, 144}
	case .Debug:
		return {400, 168}
	case .Add:
		return w.adding.source == .Folder ? {416, 392} : {656, 392}
	case .Report:
		return {640, 440}
	}
	return {}
}

// Draws the open form, and its dropdown over it. live is false in the
// frame the form opened and while a file dialog is open.
forms :: proc(w: ^Window, live: bool) {
	f := &w.form
	if f.kind == .None {
		return
	}
	if f.section >= len(w.games.sections) || (f.kind != .Launcher && f.kind != .Add && f.kind != .Report && f.section < 0) {
		f.kind = .None
		return
	}
	ctx := w.ui
	if live && w.escape {
		if f.drop == .None {
			form_close(w)
			return
		}
		f.drop = .None
	}
	f.size = form_size(w)
	wide, high := min(px(w, f.size.x), w.size.x), min(px(w, f.size.y), w.size.y)
	r := mu.Rect{(w.size.x - wide) / 2, (w.size.y - high) / 2, wide, high}
	f.origin = {r.x, r.y}
	drop_was := f.drop
	f.live = live && f.drop == .None
	if f.live && ctx.mouse_pressed_bits == {.LEFT} && !mu.rect_overlaps_vec2(r, ctx.mouse_pos) {
		form_close(w)
		return
	}
	shadow(w, r, px(w, FORM_RADIUS), 1)
	fill(w, mu.expand_rect(r, 1), MENU_BORDER, px(w, FORM_RADIUS) + 1)
	fill(w, r, FORM_BG, px(w, FORM_RADIUS))
	mu.push_clip_rect(ctx, r)
	switch f.kind {
	case .None:
	case .Game:
		form_game(w)
	case .Launcher:
		form_launcher(w)
	case .Remove:
		form_remove(w)
	case .Debug:
		form_debug(w)
	case .Add:
		form_add(w)
	case .Report:
		form_report(w)
	}
	mu.pop_clip_rect(ctx)
	// Not live in the frame it opened: the press that opened it would
	// close it.
	form_drop(w, live && drop_was == f.drop)
}

// Closes the open form: the settings forms are kept first, and stay
// open when that fails.
@(private = "file")
form_close :: proc(w: ^Window) {
	f := &w.form
	switch f.kind {
	case .None, .Remove, .Debug, .Add, .Report:
	case .Game:
		if !form_game_save(w) {
			return
		}
	case .Launcher:
		form_launcher_save(w)
	}
	f.kind, f.drop = .None, .None
}

@(private = "file")
form_game :: proc(w: ^Window) {
	f := &w.form
	switch f.tab {
	case .View:
		form_game_view(w)
	case .Run:
		form_game_run(w)
	case .Graphics:
		flags_box(w, GAME_FLAGS[:], f.flags[:], Game_Tab.Graphics, 216, 130, 272)
	}
	f.tab = tab_bar(w, TAB_LABELS, TAB_PICTURES, f.tab)
}

// The View tab: the icon and the banner, each with a pencil to pick
// another, and the name with a tick that renames the game.
@(private = "file")
form_game_view :: proc(w: ^Window) {
	f := &w.form
	look := look_get(w, f.section)
	icon := look.icon.tex if look.icon.tex != nil else w.pics[.No_Image].tex
	picture(w, icon, fat(w, 159, 83, 128, 128))
	if icon_button(w, "icon", fat(w, 263, 180, 32, 32), .Edit, 14, ROUND_COLORS, px(w, 16)) {
		dialog_open(w, .Icon)
	}
	vline(w, 352, 83, 152)
	picture(w, look.banner.tex, fat(w, 401, 110, 160, 74))
	if icon_button(w, "banner", fat(w, 537, 180, 32, 32), .Edit, 14, ROUND_COLORS, px(w, 16)) {
		dialog_open(w, .Banner)
	}
	renamed := pill_entry(w, &f.fields[.Name], fat(w, 242, 253, 184, 32), center = true)
	changed := strings.trim_space(field_text(&f.fields[.Name])) != w.games.sections[f.section]
	tick := icon_button(w, "rename", fat(w, 431, 253, 32, 32), .Ok, 14, ACCENT_COLORS, px(w, 16), changed)
	if (tick || renamed) && changed {
		form_game_save(w)
	}
	if form_button(w, "steam", fat(w, 262, 309, 180, 30), tr("Fetch from Steam"), .Regular, FLAT_COLORS) {
		form_steam_art(w)
	}
}

// The View tab's button that fetches the game's banner and icon from
// Steam; they are the game's at once.
@(private = "file")
form_steam_art :: proc(w: ^Window) {
	f := &w.form
	g := game_read(w.games, f.section)
	if !steam_id_valid(g.steam_id) {
		toast(w, "This game has no Steam app ID.")
		return
	}
	banner, icon := steam_art_paths(w, g.steam_id)
	if steam_art_start(w, g.executable, g.steam_id, banner, icon) {
		field_set(&f.fields[.Banner], banner)
		field_set(&f.fields[.Icon], icon)
		game_art_keep(w)
	}
}

// Writes the game form's icon and banner to Games.ini at once, so the
// form shows the new pictures before it is closed.
game_art_keep :: proc(w: ^Window) {
	f := &w.form
	if f.kind != .Game || f.section < 0 || f.section >= len(w.games.sections) {
		return
	}
	ini_set(w.games, f.section, "icon", strings.trim_space(field_text(&f.fields[.Icon])))
	ini_set(w.games, f.section, "banner", strings.trim_space(field_text(&f.fields[.Banner])))
	if err := ini_save(w.games); err != nil {
		toast(w, "Games.ini cannot be saved: %v", err)
	}
	looks_drop(w)
}

// The Run tab: the Proton build and the prefix above, the launch
// parameters at the left and the Steam switches at the right.
@(private = "file")
form_game_run :: proc(w: ^Window) {
	f := &w.form
	write(w, .Bold, tr("Proton version:"), fat(w, 40, 24, 124, 30), WHITE)
	proton := fat(w, 168, 24, 160, 30)
	if combo(w, "proton", proton, proton_shown(&f.fields[.Proton], "Launcher default")) {
		drop_open(w, .Game_Proton, proton)
	}
	vline(w, 348, 14, 44)
	write(w, .Bold, tr("Prefix path:"), fat(w, 356, 24, 136, 30), WHITE, .Right)
	pill_entry(w, &f.fields[.Prefix], fat(w, 500, 24, 160, 30))
	hline(w, 0, 68, 704)
	vline(w, 348, 76, 272)
	heading(w, "Launch parameters", 44, 86, 270, 20)
	n := 0
	for t in GAME_TEXTS {
		n += int(t.tab == .Run && t.field != .Prefix)
	}
	i := 0
	for t in GAME_TEXTS {
		if t.tab != .Run || t.field == .Prefix {
			continue
		}
		entry_row(w, box_row(w, 44, 112, 270, i, n), t.label, &f.fields[t.field])
		i += 1
	}
	heading(w, "Additional features", 386, 116, 272, 20)
	flags_box(w, GAME_FLAGS[:], f.flags[:], Game_Tab.Run, 386, 142, 272)
}

// Writes the game form to Games.ini. False, with the form kept open,
// when the new name cannot be taken.
@(private = "file")
form_game_save :: proc(w: ^Window) -> bool {
	f := &w.form
	s := f.section
	name := strings.trim_space(field_text(&f.fields[.Name]))
	old_paths: [Shortcut]string
	for place in Shortcut {
		if shortcut_exists(w, s, place) {
			old_paths[place] = shortcut_path(w, s, place)
		}
	}
	if !ini_rename_section(w.games, s, name) {
		toast(w, "\"%s\" cannot be the name: it is empty, has a bracket, or another game has it.", name)
		return false
	}
	for path, place in old_paths {
		if path != "" && path != shortcut_path(w, s, place) {
			os.remove(path)
			shortcut_set(w, s, place, true)
		}
	}
	for t in GAME_TEXTS[1:] {
		v := strings.trim_space(field_text(&f.fields[t.field]))
		if t.field == .Env {
			v = env_stored(v, context.temp_allocator)
		}
		ini_set(w.games, s, t.key, v)
	}
	ini_set(w.games, s, "proton", field_text(&f.fields[.Proton]))
	for flag, i in GAME_FLAGS {
		ini_set_bool(w.games, s, flag.key, f.flags[i])
	}
	if err := ini_save(w.games); err != nil {
		toast(w, "Games.ini cannot be saved: %v", err)
	}
	looks_drop(w)
	return true
}

@(private = "file")
form_launcher :: proc(w: ^Window) {
	f := &w.form
	switch f.launcher_tab {
	case .Paths:
		heading(w, "Default base paths", 0, 46, 656, 32)
		for p, i in LAUNCHER_PATHS {
			entry_row(w, box_row(w, 160, 79, 336, i, len(LAUNCHER_PATHS)), p.label, &f.fields[p.field], tr("Launcher default"))
		}
	case .Protons:
		form_protons(w)
	case .Graphics:
		heading(w, "Default graphics settings for new games", 0, 116, 656, 20)
		flags_box(w, LAUNCHER_FLAGS[:], f.launcher_flags[:], Launcher_Tab.Graphics, 192, 146, 272)
	case .Launcher:
		flags_box(w, LAUNCHER_FLAGS[:], f.launcher_flags[:], Launcher_Tab.Launcher, 172, 92, 312)
	case .About:
		form_about(w)
	}
	f.launcher_tab = tab_bar(w, LAUNCHER_TAB_LABELS, LAUNCHER_TAB_PICTURES, f.launcher_tab)
}

// The Protons tab: the default build for new games, then every build:
// the launcher's own, with a button to remove it; those of other
// programs it uses too; and the GE-Proton releases not installed
// anywhere, with a button to download one.
@(private = "file")
form_protons :: proc(w: ^Window) {
	f := &w.form
	write(w, .Bold, tr("Default Proton for new games:"), fat(w, 28, 28, 266, 26), WHITE)
	r := fat(w, 298, 29, 216, 26)
	if combo(w, "default", r, proton_shown(&f.fields[.Default_Proton], "None")) {
		drop_open(w, .Default_Proton, r)
	}
	hline(w, 28, 62, 606)
	form_protons_list(w, fat(w, 28, 71, 606, 260))
	write(w, .Small, tr(PROTONS_NOTE), fat(w, 0, 336, 656, 20), DIM_TEXT, .Center)
}

@(private = "file")
form_protons_list :: proc(w: ^Window, list: mu.Rect) {
	ctx := w.ui
	f := &w.form
	fill(w, list, BOX, px(w, BOX_RADIUS))
	missing := 0
	for r in w.get.releases {
		missing += int(proton_find(w.installed, r.name) == "")
	}
	status := w.get.fetching || w.get.failed
	n := len(w.installed) + missing + int(status)
	row_high, pad := px(w, LIST_ROW), px(w, 6)
	room := f32(max(0, i32(n) * row_high + 2 * pad - list.h))
	if f.live && mu.rect_overlaps_vec2(list, ctx.mouse_pos) {
		f.list_scroll += f32(ctx.scroll_delta.y)
	}
	f.list_scroll = clamp(f.list_scroll, 0, room)
	mu.push_clip_rect(ctx, list)
	defer mu.pop_clip_rect(ctx)
	row := mu.Rect{list.x + pad, list.y + pad - i32(f.list_scroll), list.w - 2 * pad, row_high}
	for dir, i in w.installed {
		own := filepath.dir(dir) == w.paths.protons
		asking := own && f.remove_ask == i
		note := own ? "" : tr("found")
		if asking {
			users := proton_users(w.games, w.paths, w.installed, dir)
			note = users > 0 ? fmt.tprintf(tr("Used by %d games; press again to remove"), users) : tr("Press again to remove")
		}
		mu.push_id(ctx, dir)
		pressed := proton_row(w, row, filepath.base(dir), .Remove, asking ? ACCENT_COLORS : FLAT_COLORS, own, note)
		mu.pop_id(ctx)
		if pressed && asking {
			proton_remove(w, dir)
			return // the list changed under the loop
		} else if pressed {
			f.remove_ask = i
		}
		row.y += row_high
	}
	for r in w.get.releases {
		if proton_find(w.installed, r.name) != "" {
			continue
		}
		getting := r.name == w.get.tag
		mu.push_id(ctx, r.name)
		pressed := proton_row(w, row, r.name, getting ? .Stop : .Download, getting ? FLAT_COLORS : ACCENT_COLORS, true)
		mu.pop_id(ctx)
		if pressed && getting {
			proton_get_cancel(w)
		} else if pressed {
			proton_get_start(w, r.name)
		}
		row.y += row_high
	}
	if w.get.fetching {
		write(w, .Regular, tr("Asking GitHub for GE-Proton releases..."), row, DIM_TEXT, .Center)
	} else if w.get.failed {
		write(w, .Regular, tr("GitHub cannot be reached."), {row.x + px(w, 16), row.y, row.w, row.h}, DIM_TEXT)
		retry := mu.Rect{row.x + row.w - px(w, 96), row.y + px(w, 6), px(w, 84), row.h - px(w, 12)}
		if form_button(w, "retry", retry, tr("Retry"), .Regular, FLAT_COLORS) {
			releases_fetch(w)
		}
	}
	scroll_thumb(w, list, f.list_scroll, room)
}

// A row of the Proton list: a small button at its left when it has
// one, the build's name, and a note at its right.
@(private = "file")
proton_row :: proc(w: ^Window, row: mu.Rect, name: string, pic: Picture, colors: [2]mu.Color, button: bool, note := "") -> (pressed: bool) {
	if w.form.live && mu.mouse_over(w.ui, row) {
		fill(w, row, LIST_HOVER, px(w, 8))
	}
	if button {
		b := mu.Rect{row.x + px(w, 6), row.y + (row.h - px(w, 24)) / 2, px(w, 32), px(w, 24)}
		pressed = icon_button(w, "button", b, pic, 14, colors, px(w, 12))
	}
	write(w, .Regular, name, {row.x + px(w, 48), row.y, row.w - px(w, 48), row.h}, FORM_TEXT)
	if note != "" {
		write(w, .Small, note, {row.x, row.y, row.w - px(w, 14), row.h}, DIM_TEXT, .Right)
	}
	return
}

@(private = "file")
form_about :: proc(w: ^Window) {
	picture(w, w.pics[.Logo].tex, fat(w, 288, 80, 80, 80))
	write(w, .Title, "OnlineFix Linux Launcher", fat(w, 0, 172, 656, 26), WHITE, .Center)
	write(w, .Regular, tr(ORIGINAL_BY), fat(w, 0, 200, 656, 18), MENU_TEXT, .Center)
	write(w, .Small, tr(ABOUT), fat(w, 0, 224, 656, 18), DIM_TEXT, .Center)
	if icon_button(w, "github", fat(w, 312, 252, 32, 32), .Github, 20, {FORM_BG, LIST_HOVER}, px(w, 16)) {
		open_link(w, PORT_PAGE)
	}
	if form_button(w, "report", fat(w, 248, 300, 160, 32), tr("Report a problem"), .Regular, FLAT_COLORS) {
		form_launcher_save(w)
		form_open_report(w, -1)
	}
}

// Writes Launcher.ini and reads the Proton folder again.
@(private = "file")
form_launcher_save :: proc(w: ^Window) {
	f := &w.form
	s := ini_section(w.launcher, "User Settings")
	for p in LAUNCHER_PATHS {
		ini_set(w.launcher, s, p.key, strings.trim_space(field_text(&f.fields[p.field])))
	}
	ini_set(w.launcher, s, "defaultProton", field_text(&f.fields[.Default_Proton]))
	fullscreen := false
	for flag, i in LAUNCHER_FLAGS {
		ini_set_bool(w.launcher, s, flag.key, f.launcher_flags[i])
		fullscreen ||= flag.key == FULLSCREEN_KEY && f.launcher_flags[i]
	}
	if err := ini_save(w.launcher); err != nil {
		toast(w, "Launcher.ini cannot be saved: %v", err)
	}
	sdl.SetWindowFullscreen(w.window, fullscreen)
	old_dir, old_default := w.paths.protons, w.paths.default_proton
	paths_protons(&w.paths, w.launcher)
	protons_reload(w)
	delete(old_dir)
	delete(old_default)
}

@(private = "file")
form_remove :: proc(w: ^Window) {
	f := &w.form
	write(w, .Bold, fmt.tprintf(tr("Remove %s from launcher?"), w.games.sections[f.section]), fat(w, 16, 16, 336, 24), WHITE)
	check_row(w, "prefix", fat(w, 16, 40, 232, 24), "Remove game prefix", &f.remove_prefix)
	check_row(w, "files", fat(w, 16, 64, 232, 24), "Remove game from disk", &f.remove_files)
	if form_button(w, "no", fat(w, 48, 96, 144, 32), tr("No"), .Regular, FLAT_COLORS) {
		f.kind = .None
	}
	if form_button(w, "yes", fat(w, 208, 96, 144, 32), tr("Yes"), .Bold, FLAT_COLORS) && game_remove(w, f.section, f.remove_files, f.remove_prefix) {
		f.kind = .None
	}
}

@(private = "file")
form_debug :: proc(w: ^Window) {
	f := &w.form
	write(w, .Bold, tr(FORM_TITLES[.Debug]), fat(w, 16, 16, 368, 24), WHITE)
	write(w, .Bold, "WINEDEBUG:", fat(w, 16, 52, 92, 30), WHITE)
	submit := pill_entry(w, &f.fields[.Debug], fat(w, 112, 52, 272, 30))
	write(w, .Small, tr("The game's output goes to a log, opened when it ends."), fat(w, 16, 88, 368, 20), DIM_TEXT)
	if form_button(w, "cancel", fat(w, 48, 120, 144, 32), tr("Cancel"), .Regular, FLAT_COLORS) {
		f.kind = .None
	}
	if form_button(w, "run", fat(w, 208, 120, 144, 32), tr("Run"), .Bold, ACCENT_COLORS) || submit {
		w.act = .Debug
		f.kind = .None
	}
}

// The Add game form: the name, the program that starts the game, chosen
// from a dropdown when there are more, the prefix and Proton; for an
// archive or an installer a second column says what is in it and where
// it goes.
@(private = "file")
form_add :: proc(w: ^Window) {
	f := &w.form
	a := &w.adding
	wide := f.size.x
	write(w, .Title, tr(FORM_TITLES[.Add]), fat(w, 0, 16, wide, 26), WHITE, .Center)
	write(w, .Small, a.folder, fat(w, 16, 44, wide - 32, 18), DIM_TEXT, .Center)
	x: f32 = a.source == .Folder ? 58 : 24
	entry_row(w, box_row(w, x, 72, 300, 0, 4), "Name", &f.fields[.Name])
	add_name_follow(w)
	program := box_row(w, x, 72, 300, 1, 4)
	if pick_row(w, "program", program, "Program", add_shown(a, a.pick)) {
		drop_open(w, .Program, program)
	}
	entry_row(w, box_row(w, x, 72, 300, 2, 4), "Prefix", &f.fields[.Prefix])
	proton := box_row(w, x, 72, 300, 3, 4)
	if pick_row(w, "proton", proton, "Proton", proton_shown(&f.fields[.Proton], "Launcher default")) {
		drop_open(w, .Add_Proton, proton)
	}
	form_add_source(w)
	if form_button(w, "add", fat(w, (wide - 144) / 2, 330, 144, 40), tr("Add"), .Bold, ACCENT_COLORS) && add_write(w) {
		f.kind = .None
	}
}

@(private = "file")
form_add_source :: proc(w: ^Window) {
	f := &w.form
	a := &w.adding
	u := &a.unpack
	X :: 332
	switch a.source {
	case .Folder:
	case .Archive:
		inner := box_row(w, X, 72, 300, 0, 4)
		if len(u.inner) == 0 {
			pick_row(w, "inner", inner, "In archive", tr(u.locked ? "Locked: type its password" : "No program found"), false)
		} else if pick_row(w, "inner", inner, "In archive", u.inner[u.pick]) {
			drop_open(w, .Inner, inner)
		}
		pass := box_row(w, X, 72, 300, 1, 4)
		typed := entry_row(w, {pass.x, pass.y, pass.w - px(w, 74), pass.h}, "Password", &f.fields[.Password])
		open := form_button(w, "open", {pass.x + pass.w - px(w, 82), pass.y + px(w, 15), px(w, 68), px(w, 28)}, tr("Open"), .Regular, FLAT_COLORS)
		if typed || open {
			archive_list(w)
		}
		entry_row(w, box_row(w, X, 72, 300, 2, 4), "Install to", &f.fields[.Install_To])
		switch_row(w, "clean", box_row(w, X, 72, 300, 3, 4), "Remove the archive once added", &a.clean)
	case .Installer:
		entry_row(w, box_row(w, X, 72, 300, 0, 3), "Then run", &f.fields[.Then_Run])
		entry_row(w, box_row(w, X, 72, 300, 1, 3), "Install to", &f.fields[.Install_To])
		switch_row(w, "clean", box_row(w, X, 72, 300, 2, 3), "Remove the installer's folder once added", &a.clean)
	}
}
