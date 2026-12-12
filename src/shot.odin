package ofl

import "core:os"
import "core:strconv"
import "core:strings"
import "core:time"
import stbi "vendor:stb/image"
import sdl "vendor:sdl3"

// A development aid, to compare the window with the original launcher
// without a desktop to screenshot: with OFL_SHOT=<file.png> set, the
// window draws SHOT_FRAMES frames, writes its picture to the file and
// closes. OFL_SHOT_SHOW picks what shows: "panel" opens the first
// game's menu; "game", "launcher", "remove" and "debug" open that form ("protons"
// the launcher form's Proton tab) over it, and OFL_SHOT_TAB=<n> the
// form's tab, counted from 0; "playing" marks the first game as running,
// with its menu closed.

SHOT_FRAMES :: 40 // enough for the game menu to finish sliding in

Shot :: struct {
	path:  string, // empty when no picture is asked for
	frame: int,
	done:  bool, // the picture is written; the window closes
}

// Reads OFL_SHOT and opens what OFL_SHOT_SHOW asks for.
shot_begin :: proc(w: ^Window) {
	path, found := os.lookup_env("OFL_SHOT", context.allocator)
	if !found || path == "" {
		return
	}
	w.shot.path = path
	if folder, _ := os.lookup_env("OFL_SHOT_ADD", context.temp_allocator); folder != "" {
		add_begin(w, folder)
		return
	}
	show, _ := os.lookup_env("OFL_SHOT_SHOW", context.temp_allocator)
	if show == "" || len(w.games.sections) == 0 {
		return
	}
	if show == "playing" {
		// The first game marked as running, its menu closed: a short
		// sleep stands in for the game's process.
		p, err := os.process_start({command = {"sleep", "5"}})
		if err == nil {
			w.running = Running{section = 0, process = p, started = time.now()}
		}
		return
	}
	w.picked, w.open = 0, true
	switch show {
	case "game":
		form_open_game(w, 0)
	case "launcher":
		form_open_launcher(w)
	case "about":
		form_open_launcher(w)
		w.form.launcher_tab = .About
	case "flags":
		form_open_launcher(w)
		w.form.launcher_tab = .Launcher
	case "protons":
		form_open_launcher(w)
		w.form.launcher_tab = .Protons
	case "remove":
		form_open_remove(w, 0)
	case "debug":
		form_open_debug(w, 0)
	}
	tab_text, _ := os.lookup_env("OFL_SHOT_TAB", context.temp_allocator)
	if tab, ok := strconv.parse_int(tab_text); ok {
		w.form.tab = Game_Tab(clamp(tab, 0, len(Game_Tab) - 1))
		w.form.launcher_tab = Launcher_Tab(clamp(tab, 0, len(Launcher_Tab) - 1))
	}
}

// Called before the frame is shown. True once the picture is written,
// or cannot be, so the window closes.
shot_take :: proc(w: ^Window) -> (done: bool) {
	if w.shot.path == "" || w.adding.pending {
		return false
	}
	w.shot.frame += 1
	if w.shot.frame < SHOT_FRAMES {
		return false
	}
	read := sdl.RenderReadPixels(w.renderer, nil)
	if read == nil {
		toast(w, "The window's picture cannot be read: %s", sdl.GetError())
		return true
	}
	defer sdl.DestroySurface(read)
	rgba := sdl.ConvertSurface(read, .RGBA32)
	if rgba == nil {
		toast(w, "The window's picture cannot be converted: %s", sdl.GetError())
		return true
	}
	defer sdl.DestroySurface(rgba)
	name := strings.clone_to_cstring(w.shot.path, context.temp_allocator)
	if stbi.write_png(name, rgba.w, rgba.h, 4, rgba.pixels, rgba.pitch) == 0 {
		toast(w, "%s cannot be written.", w.shot.path)
	}
	return true
}
