package ofl

import "core:c"
import "core:math"
import "core:strings"
import "core:unicode/utf8"
import mu "vendor:microui"
import sdl "vendor:sdl3"
import stbi "vendor:stb/image"

// Drawing past what microui draws: rounded fills, pictures and the
// cards' banners. microui keeps one command list in order, clipped; a
// shape goes into it as an icon command whose id, past SHAPE_FIRST, is
// the shape's place in Window.shapes, which the frame fills anew.

ROUND_R :: 32 // the corner of the rounded-square texture, in pixels
ROUND_SIDE :: 2 * ROUND_R + 2 // its side: two corners and a 2-pixel middle
SHAPE_FIRST :: 1 << 16 // microui's own icons are far below
SHAPES_MOST :: 8192 // shapes in one frame; more are not drawn
CARD_GROW :: 1.05 // a card's size under the mouse, as in the original
SHADOW_STEPS :: 6

// Which corners of a fill are rounded.
Sides :: enum u8 {
	All,
	Left,
	Right,
	Top,
	Bottom,
}

Shape :: struct {
	tex:    ^sdl.Texture, // a picture; nil for a rounded fill
	radius: i32,
	sides:  Sides,
}

// The original launcher's pictures, from its .data/img folder.
Picture :: enum {
	Add,
	Play,
	Stop,
	Wait,
	Settings_Big,
	Debug,
	Settings,
	Remove,
	Wine,
	Run,
	Folder,
	Db,
	Protondb,
	Steam,
	Game,
	No_Image,
	No_Banner,
	Tab_View, // the forms' tab bars
	Tab_Run,
	Tab_Graphics,
	Tab_Paths,
	Tab_Protons,
	Tab_Launcher,
	Tab_About,
	Edit,
	Ok,
	Download,
	Logo,
	Github,
}

@(rodata)
PICTURE_FILES := [Picture][]u8 {
	.Add          = #load("../assets/img/add.png"),
	.Play         = #load("../assets/img/play.png"),
	.Stop         = #load("../assets/img/stop.png"),
	.Wait         = #load("../assets/img/wait.png"),
	.Settings_Big = #load("../assets/img/settings-hires.png"),
	.Debug        = #load("../assets/img/debug.png"),
	.Settings     = #load("../assets/img/settings.png"),
	.Remove       = #load("../assets/img/remove.png"),
	.Wine         = #load("../assets/img/wine.png"),
	.Run          = #load("../assets/img/run.png"),
	.Folder       = #load("../assets/img/folder.png"),
	.Db           = #load("../assets/img/db.png"),
	.Protondb     = #load("../assets/img/protondb.png"),
	.Steam        = #load("../assets/img/steam.png"),
	.Game         = #load("../assets/img/game.png"),
	.No_Image     = #load("../assets/img/noImage.png"),
	.No_Banner    = #load("../assets/img/noBanner.jpg"),
	.Tab_View     = #load("../assets/img/palette.png"),
	.Tab_Run      = #load("../assets/img/startup.png"),
	.Tab_Graphics = #load("../assets/img/graphics.png"),
	.Tab_Paths    = #load("../assets/img/fileview.png"),
	.Tab_Protons  = #load("../assets/img/proton17.png"),
	.Tab_Launcher = #load("../assets/img/oflogonegate17.png"),
	.Tab_About    = #load("../assets/img/about.png"),
	.Edit         = #load("../assets/img/edit.png"),
	.Ok           = #load("../assets/img/ok.png"),
	.Download     = #load("../assets/img/download.png"),
	.Logo         = #load("../assets/img/oflogo.png"),
	.Github       = #load("../assets/img/github.png"),
}

Pic :: struct {
	tex:  ^sdl.Texture, // nil when the picture could not be read
	size: [2]i32,
}

// A game's pictures, made once and kept until looks_drop.
Look :: struct {
	made:   bool,
	card:   Pic, // the banner at the grown card's size, corners rounded
	banner: Pic,
	icon:   Pic,
	grow:   f32, // 0 to 1: how far the card has grown under the mouse
}

// Pixels decoded by stb_image; free with stbi.image_free.
Image :: struct {
	pixels: [^]u8,
	wide:   i32,
	high:   i32,
}

// Makes alpha see-through outside a rounded rectangle of the given
// corner radius, smoothing the edge over one pixel. rgba is 4 bytes a
// pixel, row by row.
round_corners :: proc(rgba: []u8, wide, high: int, radius: f32) {
	assert(len(rgba) == wide * high * 4 && wide > 0 && high > 0)
	r := clamp(radius, 0, f32(min(wide, high)) / 2)
	for y in 0 ..< high {
		for x in 0 ..< wide {
			px, py := f32(x) + 0.5, f32(y) + 0.5
			cx := clamp(px, r, f32(wide) - r)
			cy := clamp(py, r, f32(high) - r)
			d := math.sqrt((px - cx) * (px - cx) + (py - cy) * (py - cy))
			cover := clamp(r - d + 0.5, 0, 1)
			if cover < 1 {
				a := &rgba[(y * wide + x) * 4 + 3]
				a^ = u8(f32(a^) * cover + 0.5)
			}
		}
	}
}

// A texture of the pixels, smoothed when scaled.
texture_rgba :: proc(r: ^sdl.Renderer, pixels: [^]u8, wide, high: i32) -> ^sdl.Texture {
	assert(pixels != nil && wide > 0 && high > 0)
	t := sdl.CreateTexture(r, .RGBA32, .STATIC, wide, high)
	if t == nil {
		return nil
	}
	if !sdl.UpdateTexture(t, nil, pixels, wide * 4) {
		sdl.DestroyTexture(t)
		return nil
	}
	sdl.SetTextureBlendMode(t, {.BLEND})
	sdl.SetTextureScaleMode(t, .LINEAR)
	return t
}

// A white texture with the cover given as its alpha.
texture_alpha :: proc(r: ^sdl.Renderer, alpha: []u8, wide, high: i32) -> ^sdl.Texture {
	assert(len(alpha) == int(wide * high))
	rgba := make([]u32, len(alpha), context.temp_allocator)
	for a, i in alpha {
		rgba[i] = u32(a) << 24 | 0xffffff
	}
	return texture_rgba(r, ([^]u8)(raw_data(rgba)), wide, high)
}

// The rounded square RenderTexture9Grid stretches into rounded fills.
round_texture :: proc(r: ^sdl.Renderer) -> ^sdl.Texture {
	rgba := make([]u8, ROUND_SIDE * ROUND_SIDE * 4, context.temp_allocator)
	for &b in rgba {
		b = 255
	}
	round_corners(rgba, ROUND_SIDE, ROUND_SIDE, ROUND_R)
	return texture_rgba(r, raw_data(rgba), ROUND_SIDE, ROUND_SIDE)
}

image_decode :: proc(data: []u8) -> (img: Image, ok: bool) {
	x, y, ch: c.int
	img.pixels = stbi.load_from_memory(raw_data(data), c.int(len(data)), &x, &y, &ch, 4)
	img.wide, img.high = x, y
	return img, img.pixels != nil && x > 0 && y > 0
}

image_read :: proc(path: string) -> (img: Image, ok: bool) {
	if path == "" {
		return img, false
	}
	x, y, ch: c.int
	img.pixels = stbi.load(strings.clone_to_cstring(path, context.temp_allocator), &x, &y, &ch, 4)
	img.wide, img.high = x, y
	return img, img.pixels != nil && x > 0 && y > 0
}

pic_of :: proc(r: ^sdl.Renderer, img: Image) -> Pic {
	return {texture_rgba(r, img.pixels, img.wide, img.high), {img.wide, img.high}}
}

pic_free :: proc(p: ^Pic) {
	if p.tex != nil {
		sdl.DestroyTexture(p.tex)
	}
	p^ = {}
}

pictures_load :: proc(w: ^Window) {
	for data, p in PICTURE_FILES {
		img, ok := image_decode(data)
		if !ok {
			continue
		}
		w.pics[p] = pic_of(w.renderer, img)
		stbi.image_free(img.pixels)
	}
}

// The banner stretched to the grown card's size in pixels, with the
// card's rounded corners cut in.
@(private = "file")
card_of :: proc(w: ^Window, banner: Image) -> Pic {
	wide := i32(f32(CARD_WIDE) * CARD_GROW * w.scale + 0.5)
	high := i32(f32(CARD_HIGH) * CARD_GROW * w.scale + 0.5)
	out := make([]u8, int(wide * high * 4), context.temp_allocator)
	if stbi.resize_uint8(banner.pixels, banner.wide, banner.high, 0, raw_data(out), wide, high, 0, 4) == 0 {
		return {}
	}
	round_corners(out, int(wide), int(high), f32(CARD_RADIUS) * CARD_GROW * w.scale)
	return {texture_rgba(w.renderer, raw_data(out), wide, high), {wide, high}}
}

// The look of the game of section s, made the first time it is asked for.
look_get :: proc(w: ^Window, s: int) -> ^Look {
	assert(s >= 0 && s < len(w.games.sections))
	if len(w.looks) < len(w.games.sections) {
		resize(&w.looks, len(w.games.sections))
	}
	l := &w.looks[s]
	if l.made {
		return l
	}
	l.made = true
	path, _ := ini_get(w.games, s, "banner")
	banner, ok := image_read(path)
	if !ok {
		banner, ok = image_decode(PICTURE_FILES[.No_Banner])
	}
	if ok {
		l.banner = pic_of(w.renderer, banner)
		l.card = card_of(w, banner)
		stbi.image_free(banner.pixels)
	}
	icon_path, _ := ini_get(w.games, s, "icon")
	if icon, iok := image_read(icon_path); iok {
		l.icon = pic_of(w.renderer, icon)
		stbi.image_free(icon.pixels)
	}
	return l
}

// Forgets every game's look; done when pictures, names or the list change.
looks_drop :: proc(w: ^Window) {
	for &l in w.looks {
		pic_free(&l.card)
		pic_free(&l.banner)
		pic_free(&l.icon)
	}
	clear(&w.looks)
}

// Logical pixels, as the original launcher's layout gives them, to the
// window's pixels.
px :: proc(w: ^Window, v: f32) -> i32 {
	return i32(math.round(v * w.scale))
}

// A rect in logical pixels from (x0, y0), in the window's pixels.
at :: proc(w: ^Window, x0, y0: i32, x, y, wide, high: f32) -> mu.Rect {
	return {x0 + px(w, x), y0 + px(w, y), px(w, wide), px(w, high)}
}

@(private = "file")
shape_put :: proc(w: ^Window, sh: Shape, r: mu.Rect, color: mu.Color) {
	if len(w.shapes) >= SHAPES_MOST || r.w <= 0 || r.h <= 0 {
		return
	}
	append(&w.shapes, sh)
	mu.draw_icon(w.ui, mu.Icon(SHAPE_FIRST + len(w.shapes) - 1), r, color)
}

// A fill with its corners rounded by radius, in the window's pixels.
fill :: proc(w: ^Window, r: mu.Rect, color: mu.Color, radius: i32 = 0, sides := Sides.All) {
	if radius <= 0 {
		mu.draw_rect(w.ui, r, color)
		return
	}
	shape_put(w, {nil, radius, sides}, r, color)
}

// A picture stretched into r; color tints it and sets its see-through.
picture :: proc(w: ^Window, tex: ^sdl.Texture, r: mu.Rect, color := mu.Color{255, 255, 255, 255}) {
	if tex == nil {
		return
	}
	shape_put(w, {tex, 0, .All}, r, color)
}

// One of the launcher's pictures, centred in r at its size in logical pixels.
picture_at :: proc(w: ^Window, p: Picture, r: mu.Rect, side: f32, alpha: u8 = 255) {
	s := px(w, side)
	picture(w, w.pics[p].tex, {r.x + (r.w - s) / 2, r.y + (r.h - s) / 2, s, s}, {255, 255, 255, alpha})
}

// A soft shadow around r: faint rounded fills, each a pixel wider.
shadow :: proc(w: ^Window, r: mu.Rect, radius: i32, strength: f32) {
	a := u8(clamp(strength, 0, 1) * 14)
	for i in 1 ..= SHADOW_STEPS {
		grow := px(w, f32(i))
		fill(w, {r.x - grow, r.y - grow + grow / 2, r.w + 2 * grow, r.h + 2 * grow}, {0, 0, 0, a}, radius + grow)
	}
}

// Draws a shape command of the list.
shape_draw :: proc(w: ^Window, cmd: ^mu.Command_Icon) {
	i := int(cmd.id) - SHAPE_FIRST
	assert(i >= 0 && i < len(w.shapes))
	sh := w.shapes[i]
	col := cmd.color
	to := sdl.FRect{f32(cmd.rect.x), f32(cmd.rect.y), f32(cmd.rect.w), f32(cmd.rect.h)}
	if sh.tex != nil {
		sdl.SetTextureColorMod(sh.tex, col.r, col.g, col.b)
		sdl.SetTextureAlphaMod(sh.tex, col.a)
		sdl.RenderTexture(w.renderer, sh.tex, nil, &to)
		return
	}
	rad := f32(min(sh.radius, cmd.rect.w / 2, cmd.rect.h / 2))
	if rad < 1 {
		sdl.SetRenderDrawColor(w.renderer, col.r, col.g, col.b, col.a)
		sdl.RenderFillRect(w.renderer, &to)
		return
	}
	R, S :: f32(ROUND_R), f32(ROUND_SIDE)
	src := sdl.FRect{0, 0, S, S}
	l, r, t, b := R, R, R, R
	switch sh.sides {
	case .All:
	case .Left:
		src, r = {0, 0, R + 2, S}, 0
	case .Right:
		src, l = {R, 0, R + 2, S}, 0
	case .Top:
		src, b = {0, 0, S, R + 2}, 0
	case .Bottom:
		src, t = {0, R, S, R + 2}, 0
	}
	sdl.SetTextureColorMod(w.round, col.r, col.g, col.b)
	sdl.SetTextureAlphaMod(w.round, col.a)
	sdl.RenderTexture9Grid(w.renderer, w.round, &src, l, r, t, b, rad / R, &to)
}

Align :: enum {
	Left,
	Center,
	Right,
}

font_of :: proc(w: ^Window, f: Face) -> mu.Font {
	l := &w.faces[f]
	return l.tex != nil ? mu.Font(l) : nil
}

text_wide :: proc(w: ^Window, f: Face, s: string) -> i32 {
	return letters_width(font_of(w, f), s)
}

// The end of s that fits in wide, after "…" when the start was cut: a
// long path keeps its last folders, which tell it apart.
text_tail :: proc(w: ^Window, f: Face, s: string, wide: i32) -> string {
	if text_wide(w, f, s) <= wide {
		return s
	}
	rest := s
	for len(rest) > 0 {
		_, n := utf8.decode_rune_in_string(rest)
		rest = rest[n:]
		shown := strings.concatenate({"…", rest}, context.temp_allocator)
		if text_wide(w, f, shown) <= wide {
			return shown
		}
	}
	return ""
}

text_high :: proc(w: ^Window, f: Face) -> i32 {
	return letters_height(font_of(w, f))
}

// Writes s in r, centred up and down and placed across by align.
write :: proc(w: ^Window, f: Face, s: string, r: mu.Rect, color: mu.Color, align := Align.Left) {
	font := font_of(w, f)
	wide, high := letters_width(font, s), letters_height(font)
	x := r.x
	switch align {
	case .Left:
	case .Center:
		x = r.x + (r.w - wide) / 2
	case .Right:
		x = r.x + r.w - wide
	}
	mu.draw_text(w.ui, font, s, {x, r.y + (r.h - high) / 2}, color)
}

// The longest start of text that fits in wide, cut at a space, and the
// rest after that space. A first word wider than wide is the whole line.
wrap_words :: proc(w: ^Window, f: Face, text: string, wide: i32) -> (line, rest: string) {
	cut := len(text)
	for cut > 0 && text_wide(w, f, text[:cut]) > wide {
		space := strings.last_index_byte(text[:cut], ' ')
		if space <= 0 {
			break
		}
		cut = space
	}
	return text[:cut], strings.trim_left(text[cut:], " ")
}

// The longest start of text that fits in wide, cut at any letter, as the
// original launcher wraps a card's name; and the rest.
wrap_letters :: proc(w: ^Window, f: Face, text: string, wide: i32) -> (line, rest: string) {
	font := font_of(w, f)
	end := 0
	for ch, i in text {
		next := i + utf8.rune_size(ch)
		if i > 0 && letters_width(font, text[:next]) > wide {
			break
		}
		end = next
	}
	return text[:end], text[end:]
}
