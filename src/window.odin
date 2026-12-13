package ofl

import "core:c"
import "core:fmt"
import "core:os"
import "core:time"
import mu "vendor:microui"
import sdl "vendor:sdl3"

// The window: an SDL3 window drawn with Odin's microui, laid out as the
// original launcher's: the games as cards, a game's menu sliding in from
// the right, and its settings in forms over them. Every change is saved
// at once.

WINDOW_WIDE :: 816 // the original launcher's size, before the display's scale
WINDOW_HIGH :: 496
TOAST_MOST :: 512
TOAST_TIME :: 4 * time.Second
FRAME_MOST :: max(i64) // the window runs until it is closed
// With nothing moving the window sleeps until an event, but wakes this
// often (in ms) to watch games, helpers, downloads and toasts.
IDLE_WAKE :: 250
// The time step of the first frame after a sleep, so an animation that
// starts then does not leap ahead by the time slept.
IDLE_STEP :: 1.0 / 60
// The shortest frame while something moves, for drivers that ignore vsync.
FRAME_SHORTEST :: time.Second / 240
HELPERS_MOST :: 64 // programs started for the user at once (xdg-open, winecfg)

// What a press in the ui asks for; done after the frame is drawn.
Act_Kind :: enum {
	None,
	Play,
	Stop,
	Debug,
}

// Steam started by Play, and the game to start once it has signed in.
Steam_Wait :: struct {
	section: int,
	before:  time.Time, // loginusers.vdf's time when Steam was started
	since:   time.Time,
}

Window :: struct {
	window:      ^sdl.Window,
	renderer:    ^sdl.Renderer,
	atlas:       ^sdl.Texture, // microui's icons and letters
	round:       ^sdl.Texture, // see round_texture
	pics:        [Picture]Pic,
	shapes:      [dynamic]Shape, // this frame's, see draw.odin
	looks:       [dynamic]Look, // by section
	faces:       [Face]Letters,
	scale:       f32, // the display's scale
	size:        [2]i32, // the window in pixels
	dt:          f32, // seconds since the last frame
	last:        time.Tick, // when the last frame began
	moving:      bool, // an animation is under way: the next frame comes at once
	ui:          ^mu.Context,
	games:       ^Ini,
	launcher:    ^Ini,
	paths:       Paths,
	installed:   []string,
	picked:      int, // the game whose menu shows; -1 for none
	open:        bool, // the game menu is open, or opening
	slide:       f32, // 0 closed to 1 open
	scroll:      f32, // the cards' scroll, in pixels
	menu:        Menu_Kind, // a dropdown of the game menu
	menu_under:  mu.Rect, // the button it drops from
	form:        Form,
	act:         Act_Kind,
	running:     Maybe(Running),
	stopping:    Maybe(Stopping), // Close's wineserver -k, see run.odin
	steam:       Maybe(Steam_Wait),
	helpers:     [dynamic]Helper,
	dialog:      Dialog,
	adding:      Adding, // see add.odin
	repair:      Repair, // see repair.odin
	desktop:     string, // the user's desktop folder
	self:        string, // this program, for desktop shortcuts
	escape:      bool, // Escape was pressed this frame
	typing:      bool, // SDL text input is on
	toast:       [TOAST_MOST]u8,
	toast_len:   int,
	toast_until: time.Time,
	toast_report: bool, // the toast opens a report of w.crash when pressed
	crash:       Crash, // see problems.odin
	report:      Report,
	shot:        Shot, // see shot.odin
	get:         Proton_Get, // see download.odin
	umu:         Umu, // see umu.odin
	update:      Update, // see update.odin
}

// Shows a short message at the bottom of the window for TOAST_TIME, and
// on the terminal and in the launcher's log.
toast :: proc(w: ^Window, format: string, args: ..any) {
	s := toast_quiet(w, format, ..args)
	fmt.eprintln("ofl:", s)
	log_line(s)
}

// A toast not written to the terminal, for one shown again and again.
toast_quiet :: proc(w: ^Window, format: string, args: ..any) -> string {
	s := fmt.bprintf(w.toast[:], tr(format), ..args)
	w.toast_len = len(s)
	w.toast_until = time.time_add(time.now(), TOAST_TIME)
	w.toast_report = false
	return s
}

toast_text :: proc(w: ^Window) -> string {
	return string(w.toast[:w.toast_len])
}

@(private = "file")
sdl_fail :: proc(what: string) -> ! {
	fmt.eprintfln("ofl: %s: %s", what, sdl.GetError())
	os.exit(1)
}

// The SDL window, its textures and microui.
@(private = "file")
window_begin :: proc(w: ^Window) {
	if !sdl.Init({.VIDEO}) {
		sdl_fail("SDL does not start")
	}
	// SDL's software renderer, drawing straight into the window's
	// framebuffer: the launcher's few rectangles and letters need no GPU,
	// and leaving OpenGL out keeps the GPU driver (tens of MB) out of
	// memory. On Wayland that needs the framebuffer the AppImage's SDL is
	// patched with (packaging/sdl-wayland-framebuffer.patch); an SDL
	// without it, or a failing framebuffer, gets SDL's default renderer.
	sdl.SetHint(sdl.HINT_FRAMEBUFFER_ACCELERATION, "0")
	w.window = sdl.CreateWindow("OnlineFix Linux Launcher", WINDOW_WIDE, WINDOW_HIGH, {.RESIZABLE, .HIDDEN})
	if w.window == nil {
		sdl_fail("no window")
	}
	// SDL_RENDER_DRIVER, when set, picks the renderer instead (opengl,
	// say): the way around a compositor the framebuffer does not suit.
	driver: cstring = sdl.SOFTWARE_RENDERER
	if os.get_env("SDL_RENDER_DRIVER", context.temp_allocator) != "" {
		driver = nil
	}
	w.renderer = sdl.CreateRenderer(w.window, driver)
	if w.renderer == nil && driver != nil {
		w.renderer = sdl.CreateRenderer(w.window, nil)
	}
	if w.renderer == nil {
		sdl_fail("no renderer")
	}
	w.scale = max(sdl.GetWindowDisplayScale(w.window), 1)
	if w.scale > 1 {
		sdl.SetWindowSize(w.window, c.int(f32(WINDOW_WIDE) * w.scale), c.int(f32(WINDOW_HIGH) * w.scale))
	}
	sdl.SetWindowMinimumSize(w.window, c.int(f32(WINDOW_WIDE) * w.scale * 0.75), c.int(f32(WINDOW_HIGH) * w.scale * 0.75))
	settings := ini_find(w.launcher, "User Settings")
	if settings >= 0 && ini_bool(w.launcher, settings, "fullscreen") {
		sdl.SetWindowFullscreen(w.window, true)
	}
	sdl.ShowWindow(w.window)
	sdl.SetRenderVSync(w.renderer, 1)
	w.atlas = texture_alpha(w.renderer, mu.default_atlas_alpha[:], mu.DEFAULT_ATLAS_WIDTH, mu.DEFAULT_ATLAS_HEIGHT)
	w.round = round_texture(w.renderer)
	if w.atlas == nil || w.round == nil {
		sdl_fail("no texture")
	}
	pictures_load(w)
	w.ui = new(mu.Context)
	mu.init(w.ui)
	w.ui.text_width, w.ui.text_height = letters_width, letters_height
	style_dark(w)
	w.picked = -1
}

// Bakes a face at the display's scale, the first time it is written
// in: most starts never show the big faces. A face whose font cannot be
// read keeps microui's own letters, and is not tried again. The font
// file is only needed while baking, so it is read into the frame's
// memory.
face_bake :: proc(w: ^Window, f: Face) {
	l := &w.faces[f]
	if l.tried {
		return
	}
	l.tried = true
	if FACE_BOLD[f] {
		l.data = font_read(BOLD_PLACES[:], context.temp_allocator)
	}
	if l.data == nil {
		l.data = font_read(FONT_PLACES[:], context.temp_allocator)
	}
	if l.data == nil {
		return
	}
	defer l.data = nil
	size := clamp(i32(FACE_EM[f] * EM_TO_LINE * w.scale + 0.5), LETTERS_LEAST, LETTERS_MOST)
	for side in ([?]i32{LETTERS_SIDE, LETTERS_SIDE_MOST}) {
		pixels := make([]u8, side * side, context.temp_allocator)
		if letters_bake(l, size, pixels, side) {
			l.tex = texture_alpha(w.renderer, pixels[:side * l.high], side, l.high)
			return
		}
	}
}

@(private = "file")
window_end :: proc(w: ^Window) {
	download_end(w)
	update_end(w)
	crash_free(&w.crash)
	report_free(&w.report)
	adding_clear(&w.adding)
	repair_free(&w.repair)
	looks_drop(w)
	delete(w.looks)
	delete(w.shapes)
	for &p in w.pics {
		pic_free(&p)
	}
	for l in w.faces {
		if l.tex != nil {
			sdl.DestroyTexture(l.tex)
		}
	}
	sdl.DestroyTexture(w.round)
	sdl.DestroyTexture(w.atlas)
	sdl.DestroyRenderer(w.renderer)
	sdl.DestroyWindow(w.window)
	sdl.Quit()
	free(w.ui)
}

KEYS := [?]struct {
	sdl: sdl.Keycode,
	mu:  mu.Key,
} {
	{sdl.K_RETURN, .RETURN},
	{sdl.K_KP_ENTER, .RETURN},
	{sdl.K_BACKSPACE, .BACKSPACE},
	{sdl.K_DELETE, .DELETE},
	{sdl.K_LEFT, .LEFT},
	{sdl.K_RIGHT, .RIGHT},
	{sdl.K_HOME, .HOME},
	{sdl.K_END, .END},
	{sdl.K_LSHIFT, .SHIFT},
	{sdl.K_RSHIFT, .SHIFT},
	{sdl.K_LCTRL, .CTRL},
	{sdl.K_RCTRL, .CTRL},
	{sdl.K_LALT, .ALT},
	{sdl.K_RALT, .ALT},
}

@(private = "file")
window_event :: proc(w: ^Window, e: ^sdl.Event) -> (quit: bool) {
	#partial switch e.type {
	case .QUIT:
		return true
	case .KEY_DOWN, .KEY_UP:
		if e.key.key == sdl.K_ESCAPE && e.key.down {
			w.escape = true
		}
		for k in KEYS {
			if k.sdl != e.key.key {
				continue
			}
			if e.key.down {
				mu.input_key_down(w.ui, k.mu)
			} else {
				mu.input_key_up(w.ui, k.mu)
			}
		}
	case .TEXT_INPUT:
		mu.input_text(w.ui, string(e.text.text))
	case .DROP_FILE:
		if e.drop.data != nil {
			add_dropped(w, string(e.drop.data))
		}
	case .MOUSE_MOTION:
		mu.input_mouse_move(w.ui, i32(e.motion.x), i32(e.motion.y))
	case .MOUSE_WHEEL:
		mu.input_scroll(w.ui, i32(e.wheel.x * 60), i32(-e.wheel.y * 60))
	case .MOUSE_BUTTON_DOWN, .MOUSE_BUTTON_UP:
		if e.button.button != 1 {
			break
		}
		if e.button.down {
			mu.input_mouse_down(w.ui, i32(e.button.x), i32(e.button.y), .LEFT)
		} else {
			mu.input_mouse_up(w.ui, i32(e.button.x), i32(e.button.y), .LEFT)
		}
	}
	return false
}

@(private = "file")
draw_text :: proc(w: ^Window, cmd: ^mu.Command_Text) {
	if l := (^Letters)(cmd.font); l != nil {
		sdl.SetTextureColorMod(l.tex, cmd.color.r, cmd.color.g, cmd.color.b)
		sdl.SetTextureAlphaMod(l.tex, cmd.color.a)
		pen := cmd.pos.x
		for ch in cmd.str {
			src, x, y, step := letter_box(l, ch)
			from := sdl.FRect{f32(src.x), f32(src.y), f32(src.w), f32(src.h)}
			to := sdl.FRect{f32(pen + x), f32(cmd.pos.y + y), f32(src.w), f32(src.h)}
			sdl.RenderTexture(w.renderer, l.tex, &from, &to)
			pen += step
		}
		return
	}
	sdl.SetTextureColorMod(w.atlas, cmd.color.r, cmd.color.g, cmd.color.b)
	sdl.SetTextureAlphaMod(w.atlas, cmd.color.a)
	x := f32(cmd.pos.x)
	for ch in cmd.str {
		src := mu.default_atlas[mu.DEFAULT_ATLAS_FONT + min(int(ch), 127)]
		from := sdl.FRect{f32(src.x), f32(src.y), f32(src.w), f32(src.h)}
		to := sdl.FRect{x, f32(cmd.pos.y), f32(src.w), f32(src.h)}
		sdl.RenderTexture(w.renderer, w.atlas, &from, &to)
		x += f32(src.w)
	}
}

// microui's icons from its atlas, and the shapes of draw.odin.
@(private = "file")
draw_icon :: proc(w: ^Window, cmd: ^mu.Command_Icon) {
	if int(cmd.id) >= SHAPE_FIRST {
		shape_draw(w, cmd)
		return
	}
	r := cmd.rect
	src := mu.default_atlas[int(cmd.id)]
	sdl.SetTextureColorMod(w.atlas, cmd.color.r, cmd.color.g, cmd.color.b)
	sdl.SetTextureAlphaMod(w.atlas, cmd.color.a)
	from := sdl.FRect{f32(src.x), f32(src.y), f32(src.w), f32(src.h)}
	to := sdl.FRect{f32(r.x + (r.w - src.w) / 2), f32(r.y + (r.h - src.h) / 2), f32(src.w), f32(src.h)}
	sdl.RenderTexture(w.renderer, w.atlas, &from, &to)
}

@(private = "file")
draw :: proc(w: ^Window) {
	r := w.renderer
	sdl.SetRenderClipRect(r, nil)
	sdl.SetRenderDrawColor(r, BACKGROUND.r, BACKGROUND.g, BACKGROUND.b, 255)
	sdl.RenderClear(r)
	sdl.SetRenderDrawBlendMode(r, {.BLEND})
	cmd: ^mu.Command
	for variant in mu.next_command_iterator(w.ui, &cmd) {
		switch c in variant {
		case ^mu.Command_Text:
			draw_text(w, c)
		case ^mu.Command_Icon:
			draw_icon(w, c)
		case ^mu.Command_Rect:
			sdl.SetRenderDrawColor(r, c.color.r, c.color.g, c.color.b, c.color.a)
			sdl.RenderFillRect(r, &sdl.FRect{f32(c.rect.x), f32(c.rect.y), f32(c.rect.w), f32(c.rect.h)})
		case ^mu.Command_Clip:
			sdl.SetRenderClipRect(r, &sdl.Rect{c.rect.x, c.rect.y, c.rect.w, c.rect.h})
		case ^mu.Command_Jump:
			unreachable()
		}
	}
	w.shot.done = shot_take(w)
	sdl.RenderPresent(r)
}

// Text input is on while a form is open, so the input method only shows
// when there is somewhere to type.
@(private = "file")
window_typing :: proc(w: ^Window) {
	want := w.form.kind != .None
	if want == w.typing {
		return
	}
	w.typing = want
	if want {
		_ = sdl.StartTextInput(w.window)
	} else {
		_ = sdl.StopTextInput(w.window)
	}
}

// One frame: input, the ui, drawing, then what the ui asked for.
@(private = "file")
window_frame :: proc(w: ^Window) -> (quit: bool) {
	e: sdl.Event
	slept := !w.moving && w.shot.path == ""
	if slept && sdl.WaitEventTimeout(&e, IDLE_WAKE) {
		quit = window_event(w, &e)
	}
	for sdl.PollEvent(&e) {
		quit = quit || window_event(w, &e)
	}
	if quit {
		return true
	}
	now := time.tick_now()
	w.dt = clamp(f32(time.duration_seconds(time.tick_diff(w.last, now))), 0, slept ? IDLE_STEP : 0.1)
	w.last = now
	w.moving = false
	width, height: c.int
	sdl.GetRenderOutputSize(w.renderer, &width, &height)
	w.size = {i32(width), i32(height)}
	clear(&w.shapes)
	dialog_take(w)
	mu.begin(w.ui)
	ui(w)
	mu.end(w.ui)
	draw(w)
	window_act(w)
	window_watch(w)
	add_watch(w)
	helpers_reap(w)
	proton_get_watch(w)
	update_watch(w)
	window_typing(w)
	w.escape = false
	if w.moving {
		spent := time.tick_since(w.last)
		if spent < FRAME_SHORTEST {
			sdl.DelayPrecise(u64(FRAME_SHORTEST - spent))
		}
	}
	return w.shot.done || w.update.restart
}

// Opens the window; returns when it is closed. A game still running
// then keeps running; the time it ran so far is counted.
window :: proc(games, launcher: ^Ini, paths: Paths, installed: []string) -> int {
	w := Window {
		games     = games,
		launcher  = launcher,
		paths     = paths,
		installed = installed,
		crash     = {section = -1},
		report    = {section = -1, pick = -1},
	}
	window_begin(&w)
	defer window_end(&w)
	actions_begin(&w)
	releases_begin(&w)
	shot_begin(&w)
	update_begin(&w)
	if len(installed) == 0 {
		toast(&w, "No Proton build is in %s.", paths.protons)
	}
	w.last = time.tick_now()
	for _ in 0 ..< FRAME_MOST {
		if window_frame(&w) {
			break
		}
		free_all(context.temp_allocator)
	}
	if r, on := &w.running.?; on {
		if !r.ended {
			window_count(&w, r)
		}
		running_free(r)
	}
	return 0
}
