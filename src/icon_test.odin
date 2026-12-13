package ofl

import "core:c"
import "core:encoding/endian"
import "core:testing"
import stbi "vendor:stb/image"

// A 2x2 24-bit icon bitmap whose bottom-left pixel is blue and marked
// see-through by its mask.
@(private = "file")
dib_2x2 :: proc() -> [40 + 16 + 8]u8 {
	d: [40 + 16 + 8]u8
	endian.unchecked_put_u32le(d[0:], 40)
	endian.unchecked_put_u32le(d[4:], 2)
	endian.unchecked_put_u32le(d[8:], 4) // the picture's 2 rows and the mask's
	endian.unchecked_put_u16le(d[12:], 1)
	endian.unchecked_put_u16le(d[14:], 24)
	d[40] = 0xFF // bottom row first, blue green red: the first pixel blue
	d[56] = 0x80 // the mask's bottom row: its first pixel see-through
	return d
}

@(test)
icon_bitmap_decodes_with_its_mask :: proc(t: ^testing.T) {
	d := dib_2x2()
	image, mask, ok := icon_image(d[:])
	testing.expect(t, ok)
	testing.expect_value(t, len(image), 14 + len(d))
	testing.expect_value(t, len(mask), 8)
	x, y, ch: c.int
	pixels := stbi.load_from_memory(raw_data(image), c.int(len(image)), &x, &y, &ch, 4)
	testing.expect(t, pixels != nil)
	if pixels == nil {
		return
	}
	defer stbi.image_free(pixels)
	testing.expect_value(t, x, 2)
	testing.expect_value(t, y, 2)
	icon_mask(pixels[:16], 2, 2, mask)
	bottom_left := pixels[8:12]
	testing.expect_value(t, bottom_left[2], 0xFF)
	testing.expect_value(t, bottom_left[3], 0)
	testing.expect_value(t, pixels[3], 0xFF)
	testing.expect_value(t, pixels[15], 0xFF)
}

@(test)
icon_png_kept_and_junk_refused :: proc(t: ^testing.T) {
	png := "\x89PNG\r\n\x1a\nrest"
	image, mask, ok := icon_image(transmute([]u8)png)
	testing.expect(t, ok && len(image) == len(png) && mask == nil)
	short := [8]u8{1, 2, 3, 4, 5, 6, 7, 8}
	_, _, ok = icon_image(short[:])
	testing.expect(t, !ok)
}

// A resource section at RVA 0x5000 with one icon group (ID 1) naming
// icon 7, the bitmap above.
@(test)
icon_found_in_resources :: proc(t: ^testing.T) {
	BASE :: 0x5000
	d := dib_2x2()
	r: [144 + len(d) + 20]u8
	dir :: proc(r: []u8, at: int, ids: []u32, to: []u32) {
		endian.unchecked_put_u16le(r[at + 14:], u16(len(ids)))
		for id, i in ids {
			endian.unchecked_put_u32le(r[at + 16 + 8 * i:], id)
			endian.unchecked_put_u32le(r[at + 20 + 8 * i:], to[i])
		}
	}
	SUB :: 0x8000_0000
	dir(r[:], 0, {RT_ICON, RT_GROUP_ICON}, {SUB | 32, SUB | 56})
	dir(r[:], 32, {7}, {SUB | 80})
	dir(r[:], 56, {1}, {SUB | 104})
	dir(r[:], 80, {0x409}, {128})
	dir(r[:], 104, {0x409}, {136})
	endian.unchecked_put_u32le(r[128:], BASE + 144)
	endian.unchecked_put_u32le(r[132:], u32(len(d)))
	endian.unchecked_put_u32le(r[136:], BASE + 144 + u32(len(d)))
	endian.unchecked_put_u32le(r[140:], 20)
	copy(r[144:], d[:])
	g := r[144 + len(d):]
	endian.unchecked_put_u16le(g[2:], 1)
	endian.unchecked_put_u16le(g[4:], 1)
	g[6] = 2
	endian.unchecked_put_u16le(g[12:], 24)
	endian.unchecked_put_u16le(g[18:], 7)
	image, mask, ok := icon_in_resources(r[:], BASE)
	testing.expect(t, ok)
	testing.expect_value(t, len(image), 14 + len(d))
	testing.expect(t, mask != nil)
	testing.expect(t, res_data(r[:], BASE, RT_ICON, 8) == nil)
}
