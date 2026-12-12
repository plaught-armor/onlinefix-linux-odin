package ofl

import "core:c"
import "core:os"
import mu "vendor:microui"
import sdl "vendor:sdl3"
import stbtt "vendor:stb/truetype"

// The window's letters from a system font. Without a font file the
// window keeps microui's own small letters; every proc here takes a nil
// font as those.

LETTER_ASCII :: 95 // the space to "~", the first letters of LETTER_RANGES
LETTER_COUNT :: 865 // the letters of LETTER_RANGES
LETTERS_SIDE :: 1024 // the baked picture's width and height
LETTERS_SIDE_MOST :: 2048 // tried when the letters do not fit LETTERS_SIDE
LETTERS_LEAST :: 8
LETTERS_MOST :: 96
EM_TO_LINE :: 1.36 // a line's height in em: Noto Sans's ascent and descent
BUILT_IN_HIGH :: 18 // the height of microui's own letters

// The letters baked, first to last of each range: Latin with its
// accents (Latin-1 and Extended-A), Greek, Cyrillic (the original's
// Russian), punctuation such as dashes and quotes, currency and the
// letterlike signs. A letter outside them, or one the font lacks, is
// drawn as "?".
@(rodata)
LETTER_RANGES := [?][2]rune {
	{0x20, 0x7e},
	{0xa0, 0x17f},
	{0x370, 0x3ff},
	{0x400, 0x4ff},
	{0x2010, 0x205e},
	{0x20a0, 0x20bf},
	{0x2100, 0x2122},
}

Letters :: struct {
	data:  []u8, // the font file, set only while baking
	size:  i32, // a line's height in pixels
	base:  i32, // the base line, from the line's top
	side:  i32, // the baked picture's width
	high:  i32, // its rows the letters use, from the top: the rest stays out of the texture
	chars: [LETTER_COUNT]stbtt.packedchar,
	tex:   ^sdl.Texture, // the baked letters as the window draws them
	tried: bool, // baked, or found it cannot be: face_bake does not try again
}

// The faces the window writes in, as the original launcher's styles name
// them: a weight and a size in pixels before the display's scale.
Face :: enum {
	Regular, // 13
	Small, // 12, the time in game and the panel's buttons
	Bold, // 13, the Play button and the time's header
	Bold_Small, // 12, the cards' names and the bottom buttons
	Big, // 25 bold, "Add a game"
	Title, // 18 bold, the launcher's name in its settings
}

@(rodata)
FACE_EM := [Face]f32 {
	.Regular    = 13,
	.Small      = 12,
	.Bold       = 13,
	.Bold_Small = 12,
	.Big        = 25,
	.Title      = 18,
}

@(rodata)
FACE_BOLD := [Face]bool {
	.Regular    = false,
	.Small      = false,
	.Bold       = true,
	.Bold_Small = true,
	.Big        = true,
	.Title      = true,
}

@(rodata)
BOLD_PLACES := [?]string {
	"/usr/share/fonts/noto/NotoSans-Bold.ttf",
	"/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf",
	"/usr/share/fonts/google-noto/NotoSans-Bold.ttf",
	"/usr/share/fonts/TTF/DejaVuSans-Bold.ttf",
	"/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
	"/usr/share/fonts/dejavu-sans-fonts/DejaVuSans-Bold.ttf",
	"/usr/share/fonts/liberation/LiberationSans-Bold.ttf",
	"/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf",
}

// Where a font file is looked for, in this order.
@(rodata)
FONT_PLACES := [?]string {
	"/usr/share/fonts/noto/NotoSans-Regular.ttf",
	"/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf",
	"/usr/share/fonts/google-noto/NotoSans-Regular.ttf",
	"/usr/share/fonts/TTF/DejaVuSans.ttf",
	"/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
	"/usr/share/fonts/dejavu-sans-fonts/DejaVuSans.ttf",
	"/usr/share/fonts/liberation/LiberationSans-Regular.ttf",
	"/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf",
}

// True for the start of a single TrueType or OpenType font.
font_known :: proc(data: []u8) -> bool {
	if len(data) < 12 {
		return false
	}
	head := string(data[:4])
	return head == "\x00\x01\x00\x00" || head == "true" || head == "OTTO"
}

// The first font of places there is, or nil.
font_read :: proc(places: []string, allocator := context.allocator) -> []u8 {
	for place in places {
		got, err := os.read_entire_file(place, allocator)
		if err != nil {
			continue
		}
		if font_known(got) {
			return got
		}
		delete(got, allocator)
	}
	return nil
}

// Where the letter stands in Letters.chars, -1 when it is not baked.
@(private = "file")
letter_find :: proc(ch: rune) -> int {
	at := 0
	for r in LETTER_RANGES {
		if ch >= r[0] && ch <= r[1] {
			return at + int(ch - r[0])
		}
		at += int(r[1] - r[0]) + 1
	}
	return -1
}

// Where the letter stands in l.chars; "?" for one that is not baked or
// that the font has no letter for.
@(private = "file")
letter_at :: proc(l: ^Letters, ch: rune) -> int {
	at := letter_find(ch)
	if at < 0 || l.chars[at].xadvance == 0 {
		return '?' - 0x20
	}
	return at
}

// Bakes the letters of LETTER_RANGES at the height given into pixels,
// side on a side, one byte of cover each. Every letter's step is made a
// whole number of pixels, so a text's width is the sum of its letters'
// steps. False when the letters do not fit; l is then as it was.
letters_bake :: proc(l: ^Letters, size: i32, pixels: []u8, side: i32) -> bool {
	assert(side > 0 && len(pixels) >= int(side * side))
	if !font_known(l.data) || size < LETTERS_LEAST || size > LETTERS_MOST {
		return false
	}
	next := l^
	ranges: [len(LETTER_RANGES)]stbtt.pack_range
	at := 0
	for r, i in LETTER_RANGES {
		n := int(r[1] - r[0]) + 1
		ranges[i] = {
			font_size                        = f32(size),
			first_unicode_codepoint_in_range = c.int(r[0]),
			num_chars                        = c.int(n),
			chardata_for_range               = &next.chars[at],
		}
		at += n
	}
	assert(at == LETTER_COUNT)
	pc: stbtt.pack_context
	if !stbtt.PackBegin(&pc, raw_data(pixels), side, side, 0, 1, nil) {
		return false
	}
	ok := stbtt.PackFontRanges(&pc, raw_data(l.data), 0, &ranges[0], len(ranges))
	stbtt.PackEnd(&pc)
	info: stbtt.fontinfo
	if !ok || !stbtt.InitFont(&info, raw_data(l.data), 0) {
		return false
	}
	// A letter the font lacks is baked as its empty box; a zero step
	// marks it, so letter_at draws "?" for it.
	at = 0
	for r in LETTER_RANGES {
		for ch in r[0] ..= r[1] {
			if stbtt.FindGlyphIndex(&info, ch) == 0 {
				next.chars[at].xadvance = 0
			}
			at += 1
		}
	}
	up, down: f32
	next.high = 1
	for &b, i in next.chars {
		next.high = max(next.high, i32(b.y1))
		if i < LETTER_ASCII {
			up = max(up, -b.yoff)
			down = max(down, f32(b.y1 - b.y0) + b.yoff)
		}
		if b.xadvance > 0 {
			b.xadvance = max(f32(i32(b.xadvance + 0.5)), 1)
		}
	}
	assert(next.high <= side)
	next.size, next.side = size, side
	next.base = i32(up) + max(size - i32(up + down), 0) / 2
	l^ = next
	return true
}

// A letter's place in the baked picture and where it is drawn against
// the pen: right of it by x, below the line's top by y.
letter_box :: proc(l: ^Letters, ch: rune) -> (src: mu.Rect, x, y, step: i32) {
	b := l.chars[letter_at(l, ch)]
	src = {i32(b.x0), i32(b.y0), i32(b.x1 - b.x0), i32(b.y1 - b.y0)}
	return src, i32(b.xoff), l.base + i32(b.yoff), i32(b.xadvance)
}

// microui's text_width: font is a ^Letters, or nil for microui's letters.
letters_width :: proc(font: mu.Font, text: string) -> i32 {
	l := (^Letters)(font)
	if l == nil {
		return mu.default_atlas_text_width(nil, text)
	}
	wide: i32
	for ch in text {
		wide += i32(l.chars[letter_at(l, ch)].xadvance)
	}
	return wide
}

// microui's text_height.
letters_height :: proc(font: mu.Font) -> i32 {
	l := (^Letters)(font)
	return l == nil ? BUILT_IN_HIGH : l.size
}
