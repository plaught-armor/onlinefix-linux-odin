package ofl

import "core:path/filepath"
import "core:strconv"
import "core:time"
import mu "vendor:microui"

// What the window shows each frame, laid out as the original launcher's
// MainForm, with its sizes in logical pixels and its colours.

CARD_WIDE :: 224
CARD_HIGH :: 136
CARD_GAP :: 35 // the card flow's padding and gap
CARD_RADIUS :: 15
CARD_STRIP :: 48 // the name strip at a card's foot
CARD_ICON :: 34
BAR_HIGH :: 64 // below the cards: Support, Settings, Add game
PANEL_WIDE :: 312
HEADER_HIGH :: 144
SLIDE_TIME :: 0.2 // seconds the game menu takes to slide in
GROW_TIME :: 0.15
MENU_ITEM_HIGH :: 28

BACKGROUND :: mu.Color{0x23, 0x23, 0x27, 255}
WHITE :: mu.Color{255, 255, 255, 255}
STRIP :: mu.Color{0x33, 0x33, 0x37, 0xcd}
PILL :: mu.Color{0x33, 0x33, 0x37, 0x99}
PILL_HOVER :: mu.Color{0x45, 0x45, 0x4a, 0xcc}
ACCENT :: mu.Color{0xc8, 0x88, 0x00, 255}
ACCENT_HOVER :: mu.Color{0xd0, 0x99, 0x26, 255}
BOX :: mu.Color{0x33, 0x33, 0x37, 255}
PANEL :: mu.Color{0x33, 0x33, 0x37, 0xdb}
TILE :: mu.Color{0x4d, 0x4d, 0x4d, 0x99}
TILE_HOVER :: mu.Color{0x66, 0x66, 0x66, 0xcc}
TIME_TEXT :: mu.Color{0xe6, 0xe6, 0xe6, 255}
MENU_BG :: mu.Color{0x13, 0x15, 0x19, 255}
MENU_BORDER :: mu.Color{0x33, 0x33, 0x33, 255}
MENU_HOVER :: mu.Color{0x1b, 0x1e, 0x24, 255}
MENU_TEXT :: mu.Color{0xcc, 0xcc, 0xcc, 255}
SWITCH_OFF :: mu.Color{0x51, 0x51, 0x55, 255}
SWITCH_HOVER :: mu.Color{0x60, 0x60, 0x63, 255}
THUMB :: mu.Color{0xd1, 0xd1, 0xd1, 255}

// The buttons of the game menu, in the original's order.
Tile :: enum {
	Debug,
	Settings,
	Remove,
	Utilities,
	Run,
	Folders,
	Steam_Db,
	Proton_Db,
	Steam,
}

@(rodata)
TILES := [Tile]struct {
	label:   string,
	picture: Picture,
} {
	.Debug     = {"Debug", .Debug},
	.Settings  = {"Settings", .Settings},
	.Remove    = {"Remove", .Remove},
	.Utilities = {"Utilities", .Wine},
	.Run       = {"Run", .Run},
	.Folders   = {"Folders", .Folder},
	.Steam_Db  = {"SteamDB", .Db},
	.Proton_Db = {"ProtonDB", .Protondb},
	.Steam     = {"Steam", .Steam},
}

// The dropdowns of the game menu.
Menu_Kind :: enum {
	None,
	Utilities,
	Folders,
}

// A control of the window's own: hovered, and pressed this frame. A
// control not live takes no input, as under a form or a dropdown.
press :: proc(w: ^Window, key: string, r: mu.Rect, live: bool) -> (hover, pressed: bool) {
	ctx := w.ui
	id := mu.get_id(ctx, key)
	if !live {
		return false, false
	}
	mu.update_control(ctx, id, r)
	hover = ctx.hover_id == id
	pressed = ctx.mouse_pressed_bits == {.LEFT} && ctx.focus_id == id
	return
}

// A colour with its alpha scaled by f, 0 to 1.
faded :: proc(c: mu.Color, f: f32) -> mu.Color {
	return {c.r, c.g, c.b, u8(f32(c.a) * clamp(f, 0, 1))}
}

ui :: proc(w: ^Window) {
	ctx := w.ui
	full := mu.Rect{0, 0, w.size.x, w.size.y}
	if !mu.begin_window(ctx, "main", full, {.NO_TITLE, .NO_RESIZE, .NO_CLOSE, .NO_FRAME, .NO_SCROLL}) {
		return
	}
	defer mu.end_window(ctx)
	mu.get_current_container(ctx).rect = full
	live := w.form.kind == .None && w.menu == .None && w.dialog.target == .None
	// The press that opens a form must not reach the form too: a press
	// outside a form closes it.
	form_was := w.form.kind
	if ui_toast_press(w, live) {
		live = false
	}
	ui_escape(w, live)
	step := w.dt / SLIDE_TIME
	w.slide = clamp(w.slide + (w.open ? step : -step), 0, 1)
	w.moving = w.moving || (w.slide > 0 && w.slide < 1)
	if !w.open && w.slide == 0 {
		w.picked = -1
	}
	ui_background(w)
	// The click that opens a game's menu must not reach the menu too: its
	// click-outside check would close it again in the same frame.
	was_open := w.open
	// Likewise the press that opens a dropdown must not close it.
	menu_was := w.menu
	ui_cards(w, live && !w.open)
	ui_bottom(w, live && w.slide == 0)
	if w.picked >= 0 {
		ui_panel(w, live && was_open && w.open)
	}
	ui_menu(w, menu_was == w.menu)
	if w.form.kind != .None {
		fill(w, full, FORM_DIM)
		forms(w, form_was == w.form.kind && w.dialog.target == .None)
	}
	ui_toast(w)
}

// Escape closes the topmost thing open: a dropdown, then the game menu.
// Forms take their own Escape.
@(private = "file")
ui_escape :: proc(w: ^Window, live: bool) {
	if !w.escape {
		return
	}
	switch {
	case w.menu != .None:
		w.menu = .None
	case live && w.open && !game_waiting(w, w.picked):
		w.open = false
	}
}

// The window's colour, and the picked game's banner behind everything
// while its menu shows, filling the window with its sides kept.
@(private = "file")
ui_background :: proc(w: ^Window) {
	fill(w, {0, 0, w.size.x, w.size.y}, BACKGROUND)
	if w.picked < 0 {
		return
	}
	b := look_get(w, w.picked).banner
	if b.tex == nil || b.size.x <= 0 || b.size.y <= 0 {
		return
	}
	scale := max(f32(w.size.x) / f32(b.size.x), f32(w.size.y) / f32(b.size.y))
	wide, high := i32(f32(b.size.x) * scale), i32(f32(b.size.y) * scale)
	r := mu.Rect{(w.size.x - wide) / 2, (w.size.y - high) / 2, wide, high}
	picture(w, b.tex, r, {255, 255, 255, u8(255 * w.slide)})
}

// The cards, in rows from the top left, scrolled by the wheel.
@(private = "file")
ui_cards :: proc(w: ^Window, live: bool) {
	ctx := w.ui
	area := mu.Rect{0, 0, w.size.x, w.size.y - px(w, BAR_HIGH)}
	n := len(w.games.sections)
	if n == 0 {
		ui_no_games(w, area, live)
		return
	}
	gap, cw, ch := px(w, CARD_GAP), px(w, CARD_WIDE), px(w, CARD_HIGH)
	cols := max(1, (area.w - gap) / (cw + gap))
	rows := (i32(n) + cols - 1) / cols
	room := f32(max(0, gap + rows * (ch + gap) - area.h))
	if live && mu.rect_overlaps_vec2(area, ctx.mouse_pos) {
		w.scroll += f32(ctx.scroll_delta.y)
	}
	w.scroll = clamp(w.scroll, 0, room)
	mu.push_clip_rect(ctx, area)
	defer mu.pop_clip_rect(ctx)
	alpha := 1 - 0.5 * w.slide
	for s in 0 ..< n {
		col, row := i32(s) % cols, i32(s) / cols
		r := mu.Rect{gap + col * (cw + gap), gap + row * (ch + gap) - i32(w.scroll), cw, ch}
		if r.y + r.h < 0 || r.y > area.h {
			continue
		}
		mu.push_id(ctx, uintptr(s))
		ui_card(w, s, r, live, alpha)
		mu.pop_id(ctx)
	}
}

@(private = "file")
ui_card :: proc(w: ^Window, s: int, r: mu.Rect, live: bool, alpha: f32) {
	look := look_get(w, s)
	hover, pressed := press(w, "card", r, live)
	step := w.dt / GROW_TIME
	look.grow = clamp(look.grow + (hover ? step : -step), 0, 1)
	w.moving = w.moving || (look.grow > 0 && look.grow < 1)
	g := 1 + (CARD_GROW - 1) * look.grow
	gw, gh := i32(f32(r.w) * g), i32(f32(r.h) * g)
	d := mu.Rect{r.x - (gw - r.w) / 2, r.y - (gh - r.h) / 2, gw, gh}
	radius := i32(f32(px(w, CARD_RADIUS)) * g)
	if look.grow > 0 {
		shadow(w, d, radius, look.grow * alpha)
	}
	badge, badge_pic, marked := card_badge(w, s)
	if marked {
		ring := px(w, 3)
		fill(w, {d.x - ring, d.y - ring, d.w + 2 * ring, d.h + 2 * ring}, faded(ACCENT, alpha), radius + ring)
	}
	picture(w, look.card.tex, d, faded(WHITE, alpha))
	strip_high := i32(f32(px(w, CARD_STRIP)) * g)
	strip := mu.Rect{d.x, d.y + d.h - strip_high, d.w, strip_high}
	fill(w, strip, faded(STRIP, alpha), radius, .Bottom)
	x := strip.x + px(w, 10)
	if look.icon.tex != nil {
		side := px(w, CARD_ICON)
		picture(w, look.icon.tex, {x, strip.y + (strip.h - side) / 2, side, side}, faded(WHITE, alpha))
		x += side + px(w, 8)
	}
	text := mu.Rect{x, strip.y, strip.x + strip.w - px(w, 10) - x, strip.h}
	line, rest := wrap_letters(w, .Bold_Small, w.games.sections[s], text.w)
	high := text_high(w, .Bold_Small)
	color := faded(WHITE, alpha)
	if rest == "" {
		write(w, .Bold_Small, line, text, color)
	} else {
		second, _ := wrap_letters(w, .Bold_Small, rest, text.w)
		top := text.y + (text.h - 2 * high) / 2
		write(w, .Bold_Small, line, {text.x, top, text.w, high}, color)
		write(w, .Bold_Small, second, {text.x, top + high, text.w, high}, color)
	}
	if marked {
		shown := tr(badge)
		icon, pad := px(w, 20), px(w, 10)
		wide := pad + icon + px(w, 4) + text_wide(w, .Bold_Small, shown) + pad
		top := mu.Rect{d.x + d.w - wide - px(w, 8), d.y + px(w, 8), wide, px(w, 28)}
		pill(w, "badge", badge, badge_pic, top, .All, {ACCENT, ACCENT}, false, alpha)
	}
	if pressed {
		w.picked, w.open, w.menu = s, true, .None
	}
}

// What a card wears so the game playing stays easy to find with its menu
// closed: Playing while it runs, Wait while Steam starts for it or its
// Wine processes end. marked is false for every other game.
@(private = "file")
card_badge :: proc(w: ^Window, s: int) -> (label: string, pic: Picture, marked: bool) {
	if game_waiting(w, s) {
		return "Wait", .Wait, true
	}
	if r, on := w.running.?; on && r.section == s {
		return "Playing", .Play, true
	}
	return "", .Play, false
}

// The box shown when there are no games, as the original's.
@(private = "file")
ui_no_games :: proc(w: ^Window, area: mu.Rect, live: bool) {
	wide, high := px(w, 256), px(w, 208)
	r := mu.Rect{(area.w - wide) / 2, (area.h - high) / 2, wide, high}
	hover, pressed := press(w, "no games", r, live)
	fill(w, r, hover ? PILL_HOVER : BOX, px(w, CARD_RADIUS))
	picture_at(w, .Game, {r.x, r.y + px(w, 24), r.w, px(w, 100)}, 100)
	write(w, .Big, tr("Add a game"), {r.x, r.y + px(w, 136), r.w, px(w, 48)}, WHITE, .Center)
	if pressed {
		dialog_open(w, .Add_Folder)
	}
}

// A pill button: a picture beside a label, the picture first or last.
@(private = "file")
pill :: proc(w: ^Window, key, label: string, pic: Picture, r: mu.Rect, sides: Sides, colors: [2]mu.Color, live: bool, alpha: f32, pic_last := false, progress: Maybe(f32) = nil) -> bool {
	hover, pressed := press(w, key, r, live)
	fill(w, r, faded(colors[hover ? 1 : 0], alpha), r.h / 2, sides)
	if done, on := progress.?; on {
		progress_fill(w, r, done, faded(ACCENT, alpha), r.h / 2, sides)
	}
	icon, gap := px(w, 20), px(w, 4)
	shown := tr(label)
	wide := icon + gap + text_wide(w, .Bold_Small, shown)
	x := r.x + (r.w - wide) / 2
	pic_x, text_x := x, x + icon + gap
	if pic_last {
		pic_x, text_x = x + wide - icon, x
	}
	picture_at(w, pic, {pic_x, r.y, icon, r.h}, 20, u8(255 * alpha))
	write(w, .Bold_Small, shown, {text_x, r.y, wide, r.h}, faded(WHITE, alpha))
	return pressed
}

// Settings at the bottom left, Add game at the bottom right, and an
// update between them when there is one.
@(private = "file")
ui_bottom :: proc(w: ^Window, live: bool) {
	alpha := 1 - w.slide
	if alpha <= 0 {
		return
	}
	y := w.size.y - px(w, 16 + 48)
	settings := mu.Rect{px(w, 16), y, px(w, 136), px(w, 48)}
	add := mu.Rect{w.size.x - px(w, 16 + 144), y, px(w, 144), px(w, 48)}
	if pill(w, "settings", "Settings", .Settings_Big, settings, .All, {PILL, PILL_HOVER}, live, alpha, true) {
		form_open_launcher(w)
	}
	if pill(w, "add", "Add game", .Add, add, .All, {ACCENT, ACCENT_HOVER}, live, alpha) {
		dialog_open(w, .Add_Folder)
	}
	if label := update_label(w); label != "" {
		wide := px(w, 200)
		r := mu.Rect{(w.size.x - wide) / 2, y, wide, px(w, 48)}
		if pill(w, "update", label, .Download, r, .All, {PILL, PILL_HOVER}, live && w.update.state != .Getting, alpha, progress = update_progress(w)) {
			update_pressed(w)
		}
	}
}

// True while Close is ending the game's Wine processes, or while Steam is
// starting for it: the original shows Wait then. The game's first
// process ending is not enough: the game can go on in Wine after it.
game_waiting :: proc(w: ^Window, s: int) -> bool {
	if r, on := w.running.?; on && r.section == s && w.stopping != nil {
		return true
	}
	st, waiting := w.steam.?
	return waiting && st.section == s
}

// The game menu, slid in from the right by w.slide.
@(private = "file")
ui_panel :: proc(w: ^Window, live: bool) {
	s := w.picked
	eased := 1 - (1 - w.slide) * (1 - w.slide)
	x0 := w.size.x - i32(f32(px(w, PANEL_WIDE)) * eased)
	panel := mu.Rect{x0, 0, px(w, PANEL_WIDE), w.size.y}
	if live && w.ui.mouse_pressed_bits == {.LEFT} && w.ui.mouse_pos.x < x0 && !game_waiting(w, s) {
		w.open = false
	}
	fill(w, panel, PANEL)
	look := look_get(w, s)
	picture(w, look.banner.tex, {x0, 0, panel.w, px(w, HEADER_HIGH)})
	ui_play(w, s, at(w, x0, 0, 24, 160, 120, 40), live)
	write(w, .Bold, tr("Time in game"), at(w, x0, 0, 168, 160, 120, 19), WHITE, .Right)
	spent_text, _ := ini_get(w.games, s, "timeSpent")
	spent, _ := strconv.parse_i64(spent_text)
	write(w, .Small, time_in_game_text(spent), at(w, x0, 0, 192, 178, 96, 18), TIME_TEXT, .Right)
	steam_id, _ := ini_get(w.games, s, "steamID")
	has_steam := steam_id != ""
	for t in Tile {
		col, row := f32(int(t) % 3), f32(int(t) / 3)
		r := at(w, x0, 0, 24 + col * 92, 208 + row * 60, 80, 48)
		usable := has_steam || t < .Steam_Db
		if ui_tile(w, t, r, live && usable, usable) {
			tile_press(w, s, t, r)
		}
	}
	ui_shortcuts(w, s, at(w, x0, w.size.y, 24, -21 - 75, 264, 75), live)
}

@(private = "file")
ui_play :: proc(w: ^Window, s: int, r: mu.Rect, live: bool) {
	r_run, running := w.running.?
	label, pic := "Play", Picture.Play
	act := Act_Kind.Play
	switch {
	case game_waiting(w, s):
		label, pic, act = "Wait", .Wait, .None
	case running && r_run.section == s:
		label, pic, act = "Close", .Stop, .Stop
	case running, w.steam != nil:
		act = .None
	}
	hover, pressed := press(w, "play", r, live && act != .None)
	alpha: f32 = act == .None && label == "Play" ? 0.5 : 1
	fill(w, r, faded(hover ? ACCENT_HOVER : ACCENT, alpha), r.h / 2)
	icon, gap := px(w, 20), px(w, 2)
	shown := tr(label)
	wide := icon + gap + text_wide(w, .Bold, shown)
	x := r.x + (r.w - wide) / 2
	picture_at(w, pic, {x, r.y, icon, r.h}, 20, u8(255 * alpha))
	write(w, .Bold, shown, {x + icon + gap, r.y, wide, r.h}, faded(WHITE, alpha))
	if pressed {
		w.act = act
	}
}

@(private = "file")
ui_tile :: proc(w: ^Window, t: Tile, r: mu.Rect, live, usable: bool) -> bool {
	hover, pressed := press(w, TILES[t].label, r, live)
	alpha: f32 = usable ? 1 : 0.4
	fill(w, r, faded(hover ? TILE_HOVER : TILE, alpha), px(w, 7))
	picture_at(w, TILES[t].picture, {r.x, r.y + px(w, 7), r.w, px(w, 15)}, 15, u8(255 * alpha))
	write(w, .Small, tr(TILES[t].label), {r.x, r.y + px(w, 24), r.w, px(w, 18)}, faded(WHITE, alpha), .Center)
	return pressed
}

// The desktop and app menu shortcut switches.
@(private = "file")
ui_shortcuts :: proc(w: ^Window, s: int, r: mu.Rect, live: bool) {
	fill(w, r, TILE, px(w, 7))
	for place in Shortcut {
		row := at(w, r.x, r.y, 32 - 24, place == .Desktop ? 14 : 40, 200 + 24, 22)
		on := shortcut_exists(w, s, place)
		hover, pressed := press(w, SHORTCUT_LABELS[place], row, live)
		track := mu.Rect{row.x, row.y + (row.h - px(w, 14)) / 2, px(w, 30), px(w, 14)}
		switch_draw(w, track, px(w, 18), on, hover)
		write(w, .Small, tr(SHORTCUT_LABELS[place]), {track.x + track.w + px(w, 10), row.y, px(w, 180), row.h}, WHITE)
		if pressed {
			shortcut_set(w, s, place, !on)
		}
	}
}

@(rodata)
UTILITIES := [?]string{"Prefix configuration", "Task manager", "Control panel", "Explorer", "Command line", "Registry editor", "Winetricks"}

@(rodata)
FOLDERS := [?]string{"Open game folder", "Open game prefix", "Apply a Fix Repair archive"}

menu_items :: proc(kind: Menu_Kind) -> []string {
	switch kind {
	case .None:
	case .Utilities:
		return UTILITIES[:]
	case .Folders:
		return FOLDERS[:]
	}
	return nil
}

// The open dropdown, below the button it drops from. A press outside
// it closes it.
@(private = "file")
ui_menu :: proc(w: ^Window, live: bool) {
	items := menu_items(w.menu)
	if len(items) == 0 || w.picked < 0 {
		return
	}
	wide := px(w, 32)
	for it in items {
		wide = max(wide, text_wide(w, .Regular, it) + px(w, 32))
	}
	high := px(w, f32(MENU_ITEM_HIGH * len(items) + 8))
	under := w.menu_under
	r := mu.Rect{min(under.x, w.size.x - wide - px(w, 4)), under.y + under.h + px(w, 4), wide, high}
	if r.y + r.h > w.size.y {
		r.y = under.y - high - px(w, 4)
	}
	ctx := w.ui
	if live && ctx.mouse_pressed_bits == {.LEFT} && !mu.rect_overlaps_vec2(r, ctx.mouse_pos) {
		w.menu = .None
		return
	}
	fill(w, mu.expand_rect(r, 1), MENU_BORDER, px(w, 7) + 1)
	fill(w, r, MENU_BG, px(w, 7))
	for it, i in items {
		row := mu.Rect{r.x + px(w, 4), r.y + px(w, 4 + f32(i * MENU_ITEM_HIGH)), r.w - px(w, 8), px(w, MENU_ITEM_HIGH)}
		hover, pressed := press(w, it, row, live)
		if hover {
			fill(w, row, MENU_HOVER, px(w, 5))
		}
		write(w, .Regular, tr(it), {row.x + px(w, 12), row.y, row.w, row.h}, MENU_TEXT)
		if pressed {
			kind := w.menu
			w.menu = .None
			menu_press(w, w.picked, kind, i)
		}
	}
}

TOAST_LINES_MOST :: 3

// The toast's lines, cut at spaces to fit the window, and its box.
@(private = "file")
toast_layout :: proc(w: ^Window) -> (lines: [TOAST_LINES_MOST]string, n: int, r: mu.Rect) {
	text := toast_text(w)
	most := w.size.x - px(w, 64)
	wide := i32(0)
	for text != "" && n < TOAST_LINES_MOST {
		if n < TOAST_LINES_MOST - 1 {
			lines[n], text = wrap_words(w, .Regular, text, most)
		} else {
			lines[n], text = text, ""
		}
		wide = max(wide, text_wide(w, .Regular, lines[n]))
		n += 1
	}
	line := text_high(w, .Regular) + px(w, 4)
	box_wide := min(wide + px(w, 32), w.size.x - px(w, 32))
	high := i32(n) * line + px(w, 18)
	r = {(w.size.x - box_wide) / 2, w.size.y - px(w, BAR_HIGH) - high - px(w, 8), box_wide, high}
	return
}

@(private = "file")
toast_shown :: proc(w: ^Window) -> bool {
	return w.toast_len > 0 && time.diff(time.now(), w.toast_until) > 0
}

// A press on a toast that tells of a crash opens its report. True when
// the press was taken.
@(private = "file")
ui_toast_press :: proc(w: ^Window, live: bool) -> bool {
	if !live || !w.toast_report || !toast_shown(w) || w.ui.mouse_pressed_bits != {.LEFT} {
		return false
	}
	_, _, r := toast_layout(w)
	if !mu.rect_overlaps_vec2(r, w.ui.mouse_pos) || !crash_of(w, w.crash.section) || w.crash.section >= len(w.games.sections) {
		return false
	}
	w.toast_until = time.now()
	form_open_report(w, w.crash.section)
	return true
}

@(private = "file")
ui_toast :: proc(w: ^Window) {
	if !toast_shown(w) {
		return
	}
	lines, n, r := toast_layout(w)
	fill(w, mu.expand_rect(r, 1), w.toast_report ? ACCENT : MENU_BORDER, px(w, 7) + 1)
	fill(w, r, MENU_BG, px(w, 7))
	mu.push_clip_rect(w.ui, r)
	line := text_high(w, .Regular) + px(w, 4)
	for l, i in lines[:n] {
		write(w, .Regular, l, {r.x + px(w, 16), r.y + px(w, 9) + i32(i) * line, r.w - px(w, 32), line}, MENU_TEXT, .Center)
	}
	mu.pop_clip_rect(w.ui)
}

// What a tile of the game menu does.
@(private = "file")
tile_press :: proc(w: ^Window, s: int, t: Tile, r: mu.Rect) {
	switch t {
	case .Debug:
		form_open_debug(w, s)
	case .Settings:
		form_open_game(w, s)
	case .Remove:
		if _, on := w.running.?; on {
			toast(w, "A game is running; close it first.")
			return
		}
		form_open_remove(w, s)
	case .Utilities:
		w.menu, w.menu_under = .Utilities, r
	case .Run:
		dialog_open(w, .Run)
	case .Folders:
		w.menu, w.menu_under = .Folders, r
	case .Steam_Db, .Proton_Db, .Steam:
		open_steam_page(w, s, t)
	}
}

// Does what a press asked for, after the frame.
window_act :: proc(w: ^Window) {
	act := w.act
	w.act = .None
	switch act {
	case .None:
	case .Play:
		window_play(w, w.picked, "")
	case .Debug:
		window_play(w, w.picked, field_text(&w.form.fields[.Debug]))
	case .Stop:
		if r, on := &w.running.?; on && w.stopping == nil {
			if st, ok := game_stop_start(r); ok {
				w.stopping = st
			} else {
				toast(w, "wineserver -k failed; the game may still run.")
			}
		}
	}
}

// Starts the game, or Steam first when it is needed and not running. A
// debug run gives WINEDEBUG and writes the game's output to a log.
window_play :: proc(w: ^Window, s: int, debug: string) {
	if s < 0 || s >= len(w.games.sections) {
		return
	}
	proton, _ := ini_get(w.games, s, "proton")
	if tag := proton_wanted(w.paths, proton, w.installed, w.get.releases); tag != "" {
		proton_get_start(w, tag, s, debug)
		return
	}
	settings := ini_find(w.launcher, "User Settings")
	no_steam := settings >= 0 && ini_bool(w.launcher, settings, "noSteamRequest")
	if !no_steam && !steam_running() {
		before := steam_signed_in_at(w.paths.steam)
		if !steam_start(w.paths.steam) {
			toast(w, "Steam could not be started; is it installed?")
			return
		}
		w.steam = Steam_Wait{s, before, time.now()}
		toast(w, "Waiting for Steam to sign in...")
		return
	}
	log := game_log_path(w, s, debug != "")
	r, e := game_start(w.games, s, w.paths, w.installed, debug, log)
	if e != .None {
		toast(w, "%s", tr(START_ERROR_TEXT[e]))
		return
	}
	w.running = r
	if fix_warn_game(w, s) {
		return
	}
	exe, _ := ini_get(w.games, s, "executable")
	if wide := exe_wider(exe, context.temp_allocator); wide != "" {
		toast(w, tr("%s is 32-bit; %s may be the game's 64-bit build"), filepath.base(exe), wide)
	}
}

// Each frame: Steam signing in, Close ending the game, the running game
// ending, then its Wine processes ending.
window_watch :: proc(w: ^Window) {
	if st, on := w.stopping.?; on {
		if ended, ok := stop_ended(st); ended {
			w.stopping = nil
			if !ok {
				toast(w, "wineserver -k failed; the game may still run.")
			}
		}
	}
	if st, on := w.steam.?; on {
		switch {
		case steam_signed_in_at(w.paths.steam) != st.before:
			w.steam = nil
			window_play(w, st.section, "")
		case time.since(st.since) > STEAM_WAIT_MOST:
			w.steam = nil
			toast(w, "Steam did not sign in in time.")
		}
	}
	r, on := &w.running.?
	if !on {
		return
	}
	// The process started can end while the game goes on in Wine: a
	// launcher stub, or a game that starts itself again (Door Kickers 2
	// does). So the game has ended once its Wine processes have.
	if !r.ended && game_ended(r) {
		r.ended = true
		game_settle_start(r)
	}
	if r.ended && game_settled(r) {
		window_count(w, r)
		window_exit_told(w, r)
		if r.debug {
			toast(w, "The debug log is %s.", r.log)
			open_path(w, r.log)
		}
		running_free(r)
		w.running = nil
	}
}

// Tells when a game that ended by itself likely failed, and why when its
// log shows it. A debug run is not told: its log opens instead.
@(private = "file")
window_exit_told :: proc(w: ^Window, r: ^Running) {
	ran := time.since(r.started)
	if r.debug || r.log == "" || !exit_unusual(ran, r.exit_code, r.stopped) {
		return
	}
	crash_told(w, r, ran)
}

window_count :: proc(w: ^Window, r: ^Running) {
	if err := game_count_time(w.games, r); err != nil {
		toast(w, "The time played could not be saved: %v", err)
	}
}
