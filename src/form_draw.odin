package ofl

import "core:path/filepath"
import mu "vendor:microui"

// The widgets of the forms, drawn as the original launcher's JavaFX
// styles draw them. Places are logical pixels from the open form's top
// left corner (Form.origin), as the original's layouts give them. A
// widget takes input only while the form is live (Form.live): not under
// a dropdown, nor in the frame the form opened.

FORM_RADIUS :: 10
BOX_RADIUS :: 15 // a box of rows, a list
ROW_HIGH :: 58 // a box's row: a label over an entry, or a switch
ROW_TEXT :: 20 // a row's text starts this far in from its left side
TAB_BAR_HIGH :: 56
TAB_WIDE :: 72
LIST_ROW :: 40 // a row of the Proton list
DROP_ROWS_MOST :: 8 // the rows a dropdown shows; more scroll

FORM_BG :: mu.Color{0x22, 0x22, 0x26, 255}
FORM_LINE :: mu.Color{0x66, 0x66, 0x66, 255}
FORM_TEXT :: mu.Color{0xe6, 0xe6, 0xe6, 255}
ROW_LABEL :: mu.Color{0xb4, 0xb4, 0xb8, 255}
DIM_TEXT :: mu.Color{0x99, 0x99, 0x9d, 255}
FLAT :: mu.Color{0x33, 0x33, 0x33, 255}
FLAT_HOVER :: mu.Color{0x4d, 0x4d, 0x4d, 255}
CHECK_BOX :: mu.Color{0x27, 0x2b, 0x33, 255}
CHECK_HOVER :: mu.Color{0x30, 0x35, 0x3f, 255}
CHECK_ON :: mu.Color{0x0f, 0x9d, 0x58, 255}
TAB_HOVER :: mu.Color{0x48, 0x48, 0x4b, 255}
TAB_ON :: mu.Color{0x5e, 0x5e, 0x62, 255}
LIST_HOVER :: mu.Color{0x3d, 0x3d, 0x40, 255}
FIELD :: mu.Color{0x1a, 0x1a, 0x1e, 255} // a text box's well, darker than a box
FIELD_EDGE :: mu.Color{0x4a, 0x4a, 0x4f, 255}
FIELD_RADIUS :: 6

FLAT_COLORS :: [2]mu.Color{FLAT, FLAT_HOVER}
ACCENT_COLORS :: [2]mu.Color{ACCENT, ACCENT_HOVER}
ROUND_COLORS :: [2]mu.Color{BOX, LIST_HOVER}

// The dropdowns a form opens below a combo or a row.
Drop_Kind :: enum {
	None,
	Game_Proton,
	Default_Proton,
	Add_Proton,
	Program, // the Add form's program
	Inner, // the program inside the archive being added
	Runtime, // what a game runs Proton in
}

// A rectangle of the open form, in its logical pixels.
fat :: proc(w: ^Window, x, y, wide, high: f32) -> mu.Rect {
	return at(w, w.form.origin.x, w.form.origin.y, x, y, wide, high)
}

form_press :: proc(w: ^Window, key: string, r: mu.Rect) -> (hover, pressed: bool) {
	return press(w, key, r, w.form.live)
}

// A thin line across or down.
hline :: proc(w: ^Window, x, y, wide: f32) {
	r := fat(w, x, y, wide, 0)
	fill(w, {r.x, r.y, r.w, max(1, px(w, 1))}, FORM_LINE)
}

vline :: proc(w: ^Window, x, y, high: f32) {
	r := fat(w, x, y, 0, high)
	fill(w, {r.x, r.y, max(1, px(w, 1)), r.h}, FORM_LINE)
}

heading :: proc(w: ^Window, label: string, x, y, wide, high: f32) {
	write(w, .Bold, tr(label), fat(w, x, y, wide, high), WHITE, .Center)
}

// Row i of a box of n rows at x, y: the rows are a pixel apart and only
// the box's outer corners are rounded.
box_row :: proc(w: ^Window, x, y, wide: f32, i, n: int) -> mu.Rect {
	assert(i >= 0 && i < n)
	r := fat(w, x, y + f32(i) * (ROW_HIGH + 1), wide, ROW_HIGH)
	sides := Sides.All
	radius := px(w, BOX_RADIUS)
	switch {
	case n == 1:
	case i == 0:
		sides = .Top
	case i == n - 1:
		sides = .Bottom
	case:
		radius = 0
	}
	fill(w, r, BOX, radius, sides)
	return r
}

// A switch: a track and a round knob, at the track's left when off.
// off is the track's color while off; hover lightens it to SWITCH_HOVER.
switch_draw :: proc(w: ^Window, track: mu.Rect, knob: i32, on, hover: bool, off := SWITCH_OFF) {
	fill(w, track, on ? ACCENT : (hover ? SWITCH_HOVER : off), track.h / 2)
	inset := (track.h - knob) / 2
	kx := on ? track.x + track.w - knob - inset : track.x + inset
	fill(w, {kx, track.y + inset, knob, knob}, on || hover ? WHITE : THUMB, knob / 2)
}

// Writes text from x, y in lines no wider than wide, at most
// PARAGRAPH_LINES_MOST of them; the y under the last.
write_paragraph :: proc(w: ^Window, face: Face, text: string, x, y, wide: f32, color: mu.Color) -> f32 {
	PARAGRAPH_LINES_MOST :: 8
	line_high: f32 = face == .Small || face == .Bold_Small ? 16 : 19
	rest := text
	at_y := y
	for _ in 0 ..< PARAGRAPH_LINES_MOST {
		if rest == "" {
			break
		}
		line: string
		line, rest = wrap_words(w, face, rest, px(w, wide))
		write(w, face, line, fat(w, x, at_y, wide, line_high), color)
		at_y += line_high
	}
	return at_y
}

// A box row with a label and a switch at its right; a press anywhere on
// the row flips it. A label too long for the row is written smaller.
switch_row :: proc(w: ^Window, key: string, row: mu.Rect, label: string, state: ^bool, hint := "") {
	hover, pressed := form_press(w, key, row)
	// The switch sits as far in from the row's right side as from its
	// top and foot.
	side := (row.h - px(w, 20)) / 2
	track := mu.Rect{row.x + row.w - side - px(w, 36), row.y + side, px(w, 36), px(w, 20)}
	room := mu.Rect{row.x + px(w, ROW_TEXT), row.y, track.x - px(w, 16) - row.x - px(w, ROW_TEXT), row.h}
	label_hint(w, row, room, label, hint)
	// Off, the track takes the form's color, as a dropdown in a row does.
	switch_draw(w, track, px(w, 18), state^, hover, FORM_BG)
	if pressed {
		state^ = !state^
	}
}

// A text box in a dark well with an edge, so it reads as a place to
// type; the edge turns the accent color under the mouse and while typed
// in. well is the whole well; radius rounds it. placeholder shows,
// dimmed, while it is empty and not typed in. trail keeps that many
// pixels at the well's right free of text, for a button in it. True
// when Enter was pressed in it.
entry :: proc(w: ^Window, f: ^Field, well: mu.Rect, placeholder := "", center := false, radius: i32 = -1, trail: i32 = 0) -> (submit: bool) {
	ctx := w.ui
	id := mu.get_id(ctx, uintptr(f))
	round := radius >= 0 ? radius : px(w, FIELD_RADIUS)
	lit := ctx.focus_id == id || (w.form.live && mu.rect_overlaps_vec2(well, ctx.mouse_pos))
	fill(w, well, lit ? ACCENT : FIELD_EDGE, round)
	fill(w, {well.x + 1, well.y + 1, well.w - 2, well.h - 2}, FIELD, max(round - 1, 0))
	// microui writes the text padding in from r's left but clips it at
	// r's right edge; a clip padding in from both sides keeps the two
	// margins the same when the text is longer than the box.
	inset := max(px(w, 6), round / 2)
	r := mu.Rect{well.x + inset, well.y, well.w - 2 * inset - trail, well.h}
	margin := inset + ctx.style.padding
	mu.push_clip_rect(ctx, {well.x + margin, well.y, well.w - 2 * margin - trail, well.h})
	defer mu.pop_clip_rect(ctx)
	opt := mu.Options{.NO_FRAME}
	if center {
		opt += {.ALIGN_CENTER}
	}
	if w.form.live {
		// microui keeps a text box focused through presses elsewhere; a
		// press outside it should end the typing.
		if ctx.focus_id == id && ctx.mouse_pressed_bits != {} && !mu.rect_overlaps_vec2(well, ctx.mouse_pos) {
			mu.set_focus(ctx, 0)
		}
		submit = .SUBMIT in mu.textbox_raw(ctx, f.buf[:], &f.len, id, r, opt)
	} else {
		mu.draw_control_text(ctx, field_text(f), r, .TEXT, opt)
	}
	if f.len == 0 && placeholder != "" && ctx.focus_id != id {
		pad := ctx.style.padding
		mu.push_clip_rect(ctx, r)
		write(w, .Regular, placeholder, {r.x + pad, r.y, r.w - 2 * pad, r.h}, DIM_TEXT, center ? .Center : .Left)
		mu.pop_clip_rect(ctx)
	}
	return
}

ENTRY_MARGIN :: 8
ENTRY_HIGH :: 26
#assert(ROW_HIGH - ENTRY_HIGH - ENTRY_MARGIN >= 24) // room for the label

// A box row with a label over a text box. The box sits ENTRY_MARGIN in
// from the row's sides and foot, and the label starts where its text does.
entry_row :: proc(w: ^Window, row: mu.Rect, label: string, f: ^Field, placeholder := "", trail: i32 = 0) -> bool {
	write(w, .Regular, tr(label), {row.x + px(w, ROW_TEXT), row.y + px(w, 6), row.w - px(w, 2 * ROW_TEXT), px(w, 18)}, ROW_LABEL)
	return entry(w, f, entry_well(w, row), placeholder, trail = trail)
}

@(private = "file")
entry_well :: proc(w: ^Window, row: mu.Rect) -> mu.Rect {
	return {row.x + px(w, ENTRY_MARGIN), row.y + row.h - px(w, ENTRY_MARGIN + ENTRY_HIGH), row.w - px(w, 2 * ENTRY_MARGIN), px(w, ENTRY_HIGH)}
}

// An entry_row for a folder, with a folder button at the right end of
// its text box that opens a folder dialog. True when it was pressed.
folder_row :: proc(w: ^Window, key: string, row: mu.Rect, label: string, f: ^Field, placeholder := "") -> (browse: bool) {
	side := px(w, ENTRY_HIGH - 4)
	entry_row(w, row, label, f, placeholder, side + px(w, 2))
	well := entry_well(w, row)
	b := mu.Rect{well.x + well.w - px(w, 2) - side, well.y + px(w, 2), side, side}
	return icon_button(w, key, b, .Folder, 14, {FIELD, LIST_HOVER}, px(w, FIELD_RADIUS - 2))
}

// A text box in a rounded pill.
pill_entry :: proc(w: ^Window, f: ^Field, r: mu.Rect, center := false) -> bool {
	return entry(w, f, r, "", center, r.h / 2)
}

// A box row with a label over a choice, with an arrow when it can be
// pressed to choose again.
pick_row :: proc(w: ^Window, key: string, row: mu.Rect, label, value: string, enabled := true) -> bool {
	hover, pressed := press(w, key, row, w.form.live && enabled)
	write(w, .Regular, tr(label), {row.x + px(w, ROW_TEXT), row.y + px(w, 6), row.w - px(w, 2 * ROW_TEXT), px(w, 18)}, ROW_LABEL)
	shown := mu.Rect{row.x + px(w, ROW_TEXT), row.y + px(w, 24), row.w - px(w, ROW_TEXT + 40), px(w, 28)}
	mu.push_clip_rect(w.ui, shown)
	write(w, .Regular, value, shown, enabled ? FORM_TEXT : DIM_TEXT)
	mu.pop_clip_rect(w.ui)
	if enabled {
		arrow := mu.Rect{row.x + row.w - px(w, 38), shown.y, px(w, 20), shown.h}
		mu.draw_icon(w.ui, .EXPANDED, arrow, hover ? WHITE : FORM_TEXT)
	}
	return pressed
}

// A rounded box showing a choice and an arrow; pressed, it opens a
// dropdown. back is its color: BOX on the form, FORM_BG inside a box row.
combo :: proc(w: ^Window, key: string, r: mu.Rect, value: string, back := BOX) -> bool {
	hover, pressed := form_press(w, key, r)
	fill(w, r, hover ? LIST_HOVER : back, r.h / 2)
	shown := mu.Rect{r.x + px(w, 14), r.y, r.w - px(w, 14 + 34), r.h}
	mu.push_clip_rect(w.ui, shown)
	write(w, .Regular, value, shown, FORM_TEXT)
	mu.pop_clip_rect(w.ui)
	mu.draw_icon(w.ui, .EXPANDED, {r.x + r.w - px(w, 30), r.y, px(w, 16), r.h}, FORM_TEXT)
	return pressed
}

// A button with a label; one not enabled is faded and takes no press.
form_button :: proc(w: ^Window, key: string, r: mu.Rect, label: string, face: Face, colors: [2]mu.Color, enabled := true) -> bool {
	hover, pressed := press(w, key, r, w.form.live && enabled)
	c := hover ? colors[1] : colors[0]
	fill(w, r, enabled ? c : faded(c, 0.4), min(px(w, 8), r.h / 2))
	write(w, face, label, r, enabled ? WHITE : faded(WHITE, 0.5), .Center)
	return pressed
}

// A button with a picture of side logical pixels; round when radius is
// half its height.
icon_button :: proc(w: ^Window, key: string, r: mu.Rect, pic: Picture, side: f32, colors: [2]mu.Color, radius: i32, enabled := true) -> bool {
	hover, pressed := press(w, key, r, w.form.live && enabled)
	c := hover ? colors[1] : colors[0]
	fill(w, r, enabled ? c : faded(c, 0.4), radius)
	picture_at(w, pic, r, side, enabled ? 255 : 128)
	return pressed
}

// A checkbox and its label; a press anywhere on them flips it.
check_row :: proc(w: ^Window, key: string, r: mu.Rect, label: string, state: ^bool) {
	hover, pressed := form_press(w, key, r)
	side := px(w, 18)
	box := mu.Rect{r.x, r.y + (r.h - side) / 2, side, side}
	fill(w, box, state^ ? CHECK_ON : (hover ? CHECK_HOVER : CHECK_BOX), px(w, 4))
	if state^ {
		mu.draw_icon(w.ui, .CHECK, box, WHITE)
	}
	write(w, .Regular, tr(label), {box.x + side + px(w, 8), r.y, r.w - side - px(w, 8), r.h}, FORM_TEXT)
	if pressed {
		state^ = !state^
	}
}

// The tab bar at the form's foot: tabs side by side in its middle, each
// a picture over a label. Returns the tab chosen.
tab_bar :: proc(w: ^Window, labels: [$E]string, pics: [E]Picture, open: E) -> E {
	size := w.form.size
	y := size.y - TAB_BAR_HIGH
	fill(w, fat(w, 0, y, size.x, TAB_BAR_HIGH), BOX, px(w, FORM_RADIUS), .Bottom)
	x0 := (size.x - f32(len(labels)) * TAB_WIDE) / 2
	chosen := open
	for label, tab in labels {
		r := fat(w, x0 + f32(int(tab)) * TAB_WIDE, y, TAB_WIDE, TAB_BAR_HIGH)
		mu.push_id(w.ui, uintptr(tab))
		hover, pressed := form_press(w, "tab", r)
		mu.pop_id(w.ui)
		if tab == open {
			fill(w, r, TAB_ON)
		} else if hover {
			fill(w, r, TAB_HOVER)
		}
		picture_at(w, pics[tab], {r.x, r.y + px(w, 10), r.w, px(w, 17)}, 17)
		write(w, .Bold_Small, tr(label), {r.x, r.y + px(w, 30), r.w, px(w, 16)}, WHITE, .Center)
		if pressed {
			chosen = tab
		}
	}
	return chosen
}

// A box row's label in room, over up to two lines of hint when there is
// one. A label too long for room is written smaller.
label_hint :: proc(w: ^Window, row, room: mu.Rect, label, hint: string) {
	text := tr(label)
	face := text_wide(w, .Regular, text) > room.w ? Face.Small : Face.Regular
	mu.push_clip_rect(w.ui, room)
	defer mu.pop_clip_rect(w.ui)
	if hint == "" {
		write(w, face, text, room, FORM_TEXT)
		return
	}
	// The label and its hint lines, as one block in the row's middle.
	first, rest := wrap_words(w, .Small, tr(hint), room.w)
	block := px(w, 18 + 15 * (rest == "" ? 1 : 2))
	top := row.y + (row.h - block) / 2
	write(w, face, text, {room.x, top, room.w, px(w, 18)}, FORM_TEXT)
	write(w, .Small, first, {room.x, top + px(w, 18), room.w, px(w, 15)}, DIM_TEXT)
	write(w, .Small, rest, {room.x, top + px(w, 33), room.w, px(w, 15)}, DIM_TEXT)
}

// A box of switch rows: the flags of one tab, at x, y, those only for
// some runtimes left out unless runtime is one of them.
flags_box :: proc(w: ^Window, flags: []$T, states: []bool, tab: $E, x, y, wide: f32, runtime := Runtime.System) {
	assert(len(flags) == len(states))
	n := 0
	for flag in flags {
		n += int(flag.tab == tab && (flag.only == {} || runtime in flag.only))
	}
	i := 0
	for flag, k in flags {
		if flag.tab != tab || (flag.only != {} && runtime not_in flag.only) {
			continue
		}
		switch_row(w, flag.key, box_row(w, x, y, wide, i, n), flag.label, &states[k], flag.hint)
		i += 1
	}
}

// A scroll bar's thumb at r's right, for a list scrolled by scroll of
// room pixels more than r shows.
scroll_thumb :: proc(w: ^Window, r: mu.Rect, scroll, room: f32) {
	if room <= 0 {
		return
	}
	total := f32(r.h) + room
	high := max(px(w, 24), i32(f32(r.h) * f32(r.h) / total))
	y := r.y + i32(f32(r.h - high) * scroll / room)
	fill(w, {r.x + r.w - px(w, 7), y, px(w, 4), high}, faded(THUMB, 0.6), px(w, 2))
}

drop_open :: proc(w: ^Window, kind: Drop_Kind, under: mu.Rect) {
	w.form.drop, w.form.drop_under, w.form.drop_scroll = kind, under, 0
}

// The choices of a dropdown. The Proton ones are none, the newest
// GE-Proton, then the builds installed.
@(private = "file")
drop_count :: proc(w: ^Window, kind: Drop_Kind) -> int {
	switch kind {
	case .None:
		return 0
	case .Game_Proton, .Default_Proton, .Add_Proton:
		return 2 + len(w.installed)
	case .Program:
		return len(w.adding.scan.programs)
	case .Inner:
		return len(w.adding.unpack.inner)
	case .Runtime:
		return len(Runtime)
	}
	unreachable()
}

@(private = "file")
drop_label :: proc(w: ^Window, kind: Drop_Kind, i: int) -> string {
	switch kind {
	case .None:
	case .Game_Proton, .Default_Proton, .Add_Proton:
		switch i {
		case 0:
			return tr(kind == .Default_Proton ? "None" : "Launcher default")
		case 1:
			return PROTON_LATEST
		}
		return filepath.base(w.installed[i - 2])
	case .Program:
		return add_shown(&w.adding, i)
	case .Inner:
		return w.adding.unpack.inner[i]
	case .Runtime:
		return runtime_label(w, Runtime(i))
	}
	return ""
}

@(private = "file")
drop_pick :: proc(w: ^Window, kind: Drop_Kind, i: int) {
	switch kind {
	case .None:
	case .Game_Proton, .Default_Proton, .Add_Proton:
		field := kind == .Default_Proton ? Field_Kind.Default_Proton : Field_Kind.Proton
		field_set(&w.form.fields[field], i == 0 ? "" : drop_label(w, kind, i))
	case .Program:
		add_pick(w, i)
	case .Inner:
		w.adding.unpack.pick = i
	case .Runtime:
		runtime_pick(w, Runtime(i))
	}
}

// What a Proton field shows: its build, or what empty means.
proton_shown :: proc(f: ^Field, none_label: string) -> string {
	return f.len == 0 ? tr(none_label) : field_text(f)
}

// The open dropdown, drawn as the game menu's, below what opened it.
// A press outside it closes it; the wheel scrolls a long one.
form_drop :: proc(w: ^Window, live: bool) {
	f := &w.form
	kind := f.drop
	n := drop_count(w, kind)
	if n == 0 {
		f.drop = .None
		return
	}
	ctx := w.ui
	item, pad := px(w, MENU_ITEM_HIGH), px(w, 4)
	wide := f.drop_under.w
	for i in 0 ..< n {
		wide = max(wide, text_wide(w, .Regular, drop_label(w, kind, i)) + px(w, 32))
	}
	wide = min(wide, w.size.x - 2 * pad)
	high := i32(min(n, DROP_ROWS_MOST)) * item + 2 * pad
	under := f.drop_under
	r := mu.Rect{max(0, min(under.x, w.size.x - wide - pad)), under.y + under.h + pad, wide, high}
	if r.y + r.h > w.size.y {
		r.y = max(0, under.y - high - pad)
	}
	if live && ctx.mouse_pressed_bits == {.LEFT} && !mu.rect_overlaps_vec2(r, ctx.mouse_pos) {
		f.drop = .None
		return
	}
	room := f32(max(0, i32(n) * item + 2 * pad - high))
	if live && mu.rect_overlaps_vec2(r, ctx.mouse_pos) {
		f.drop_scroll += f32(ctx.scroll_delta.y)
	}
	f.drop_scroll = clamp(f.drop_scroll, 0, room)
	fill(w, mu.expand_rect(r, 1), MENU_BORDER, px(w, 7) + 1)
	fill(w, r, MENU_BG, px(w, 7))
	inner := mu.expand_rect(r, -pad)
	mu.push_clip_rect(ctx, inner)
	defer mu.pop_clip_rect(ctx)
	for i in 0 ..< n {
		row := mu.Rect{inner.x, inner.y + i32(i) * item - i32(f.drop_scroll), inner.w, item}
		if row.y + row.h < inner.y || row.y > inner.y + inner.h {
			continue
		}
		mu.push_id(ctx, uintptr(i))
		hover, pressed := press(w, "drop", row, live)
		mu.pop_id(ctx)
		if hover {
			fill(w, row, MENU_HOVER, px(w, 5))
		}
		write(w, .Regular, drop_label(w, kind, i), {row.x + px(w, 12), row.y, row.w - px(w, 12), row.h}, MENU_TEXT)
		if pressed {
			f.drop = .None
			drop_pick(w, kind, i)
			return
		}
	}
	scroll_thumb(w, inner, f.drop_scroll, room)
}
