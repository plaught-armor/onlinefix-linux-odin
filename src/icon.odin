package ofl

import "core:c"
import "core:encoding/endian"
import "core:fmt"
import "core:os"
import "core:strings"
import stbi "vendor:stb/image"

// Game icons without ffmpeg or icoextract. The art script runs
// `ofl --icon <in> <out.png>`: in is a picture stb_image reads (Steam's
// JPEG icon) or a Windows program, whose largest icon is taken from its
// resources.

ICON_FILE_MOST :: 64 << 20 // a picture, or a program's resources, read at most
ICON_HEAD :: 4096 // a program's headers and section table are in this much
ICON_ENTRIES_MOST :: 4096 // entries looked at in one resource directory
ICON_SIDE_MOST :: 1024 // a wider or taller icon is refused
PE_SECTIONS_MOST :: 96 // the PE format's own limit
RT_ICON :: 3
RT_GROUP_ICON :: 14

// The picture or icon at input, written to output as a PNG; 0 when it was.
cli_icon :: proc(input, output: string) -> int {
	image, mask, ok := icon_bytes(input)
	if !ok {
		fmt.eprintfln("ofl: %s holds no icon that can be read", input)
		return 1
	}
	x, y, ch: c.int
	pixels := stbi.load_from_memory(raw_data(image), c.int(len(image)), &x, &y, &ch, 4)
	if pixels == nil {
		fmt.eprintfln("ofl: the icon in %s cannot be decoded", input)
		return 1
	}
	defer stbi.image_free(pixels)
	if mask != nil {
		icon_mask(pixels[:x * y * 4], int(x), int(y), mask)
	}
	name := strings.clone_to_cstring(output, context.temp_allocator)
	if stbi.write_png(name, x, y, 4, pixels, x * 4) == 0 {
		fmt.eprintfln("ofl: %s cannot be written", output)
		return 1
	}
	return 0
}

// What stb_image is to decode: the file itself, or the icon in a
// program. mask is the icon's AND mask, which makes its see-through
// pixels, when its picture has no alpha; nil otherwise.
@(private = "file")
icon_bytes :: proc(path: string) -> (image, mask: []u8, ok: bool) {
	f, err := os.open(path)
	if err != nil {
		return
	}
	defer os.close(f)
	size, serr := os.file_size(f)
	if serr != nil || size <= 0 {
		return
	}
	head: [ICON_HEAD]u8
	n, _ := os.read_at(f, head[:], 0)
	if n >= 2 && head[0] == 'M' && head[1] == 'Z' {
		return pe_icon(f, head[:max(n, 0)])
	}
	if size > ICON_FILE_MOST {
		return
	}
	image = make([]u8, int(size), context.temp_allocator)
	got, rerr := os.read_at(f, image, 0)
	return image, nil, rerr == nil && got == len(image)
}

// The largest icon of the first icon group in a program's resources.
@(private = "file")
pe_icon :: proc(f: ^os.File, head: []u8) -> (image, mask: []u8, ok: bool) {
	if len(head) < 0x40 {
		return
	}
	at := int(endian.unchecked_get_u32le(head[0x3C:]))
	if at < 0 || at + 24 > len(head) || string(head[at:at + 4]) != "PE\x00\x00" {
		return
	}
	sections := int(endian.unchecked_get_u16le(head[at + 6:]))
	opt_size := int(endian.unchecked_get_u16le(head[at + 20:]))
	opt := at + 24
	if opt + 2 > len(head) {
		return
	}
	// The resource table is the third data directory, after the optional
	// header's fixed part: 96 bytes in PE32, 112 in PE32+.
	dirs := opt + (endian.unchecked_get_u16le(head[opt:]) == 0x20b ? 112 : 96)
	if dirs + 24 > opt + opt_size || dirs + 24 > len(head) {
		return
	}
	rva := endian.unchecked_get_u32le(head[dirs + 16:])
	table := opt + opt_size
	if rva == 0 || sections > PE_SECTIONS_MOST || table + 40 * sections > len(head) {
		return
	}
	for i in 0 ..< sections {
		s := table + 40 * i
		start := endian.unchecked_get_u32le(head[s + 12:])
		raw := endian.unchecked_get_u32le(head[s + 16:])
		place := endian.unchecked_get_u32le(head[s + 20:])
		if rva < start || rva - start >= raw {
			continue
		}
		rsrc := make([]u8, min(int(raw - (rva - start)), ICON_FILE_MOST), context.temp_allocator)
		n, err := os.read_at(f, rsrc, i64(place) + i64(rva - start))
		if err != nil || n != len(rsrc) {
			return
		}
		return icon_in_resources(rsrc, rva)
	}
	return
}

// The largest icon of the first icon group in a resource section that
// starts at rva.
icon_in_resources :: proc(rsrc: []u8, rva: u32) -> (image, mask: []u8, ok: bool) {
	group := res_data(rsrc, rva, RT_GROUP_ICON, -1)
	if len(group) < 6 {
		return
	}
	// GRPICONDIR: a count, then 14-byte entries: width (0 is 256), ...,
	// bit count at 6, the RT_ICON ID at 12.
	count := int(endian.unchecked_get_u16le(group[4:]))
	best, best_side, best_bits := -1, 0, 0
	for i in 0 ..< min(count, (len(group) - 6) / 14) {
		e := group[6 + 14 * i:]
		side := e[0] == 0 ? 256 : int(e[0])
		bits := int(endian.unchecked_get_u16le(e[6:]))
		if side > best_side || (side == best_side && bits > best_bits) {
			best, best_side, best_bits = int(endian.unchecked_get_u16le(e[12:])), side, bits
		}
	}
	if best < 0 {
		return
	}
	return icon_image(res_data(rsrc, rva, RT_ICON, best))
}

// One icon's data as a file stb_image reads: a PNG as it is; a Windows
// bitmap (DIB) with the file header it lacks and its true height, the
// stored one counting its mask too.
icon_image :: proc(icon: []u8) -> (image, mask: []u8, ok: bool) {
	if len(icon) >= 8 && string(icon[:8]) == "\x89PNG\r\n\x1a\n" {
		return icon, nil, true
	}
	if len(icon) < 40 {
		return
	}
	head := int(endian.unchecked_get_u32le(icon[0:]))
	wide := int(i32(endian.unchecked_get_u32le(icon[4:])))
	high := int(i32(endian.unchecked_get_u32le(icon[8:]))) / 2
	bits := int(endian.unchecked_get_u16le(icon[14:]))
	used := int(endian.unchecked_get_u32le(icon[32:]))
	if head < 40 || head > len(icon) || wide <= 0 || wide > ICON_SIDE_MOST || high <= 0 || high > ICON_SIDE_MOST {
		return
	}
	colors := 0
	if bits <= 8 {
		colors = used > 0 && used <= 256 ? used : 1 << uint(bits)
	}
	pixels := head + 4 * colors
	xor := (wide * bits + 31) / 32 * 4 * high
	and := (wide + 31) / 32 * 4 * high
	if bits == 0 || pixels + xor > len(icon) {
		return
	}
	image = make([]u8, 14 + len(icon), context.temp_allocator)
	image[0], image[1] = 'B', 'M'
	endian.unchecked_put_u32le(image[2:], u32(len(image)))
	endian.unchecked_put_u32le(image[10:], u32(14 + pixels))
	copy(image[14:], icon)
	endian.unchecked_put_u32le(image[14 + 8:], u32(high))
	if bits < 32 && pixels + xor + and <= len(icon) {
		mask = icon[pixels + xor:][:and]
	}
	return image, mask, true
}

// Clears the alpha of the pixels an icon's AND mask marks see-through.
// The mask is 1 bit a pixel, its rows padded to 4 bytes, bottom row first.
icon_mask :: proc(rgba: []u8, wide, high: int, mask: []u8) {
	stride := (wide + 31) / 32 * 4
	assert(len(rgba) == wide * high * 4 && len(mask) >= stride * high)
	for y in 0 ..< high {
		row := mask[(high - 1 - y) * stride:]
		for x in 0 ..< wide {
			if (row[x / 8] >> uint(7 - x % 8)) & 1 == 1 {
				rgba[(y * wide + x) * 4 + 3] = 0
			}
		}
	}
}

// The bytes of the resource of type kind and ID id (the first when id is
// negative), in its first language; nil when there is none.
res_data :: proc(rsrc: []u8, rva: u32, kind, id: int) -> []u8 {
	d, sub, ok := res_find(rsrc, 0, kind)
	if !ok || !sub {
		return nil
	}
	d, sub, ok = res_find(rsrc, d, id)
	if !ok || !sub {
		return nil
	}
	d, sub, ok = res_find(rsrc, d, -1)
	if !ok || sub || d + 8 > len(rsrc) {
		return nil
	}
	at := i64(endian.unchecked_get_u32le(rsrc[d:])) - i64(rva)
	size := i64(endian.unchecked_get_u32le(rsrc[d + 4:]))
	if at < 0 || size <= 0 || at + size > i64(len(rsrc)) {
		return nil
	}
	return rsrc[at:at + size]
}

// The entry with ID id (the first when id is negative) of the resource
// directory at dir: where it points, and whether that is a directory.
@(private = "file")
res_find :: proc(rsrc: []u8, dir, id: int) -> (to: int, sub, ok: bool) {
	if dir < 0 || dir + 16 > len(rsrc) {
		return
	}
	n := int(endian.unchecked_get_u16le(rsrc[dir + 12:])) + int(endian.unchecked_get_u16le(rsrc[dir + 14:]))
	for i in 0 ..< min(n, ICON_ENTRIES_MOST) {
		e := dir + 16 + 8 * i
		if e + 8 > len(rsrc) {
			return
		}
		name := endian.unchecked_get_u32le(rsrc[e:])
		off := endian.unchecked_get_u32le(rsrc[e + 4:])
		if id >= 0 && (name & 0x8000_0000 != 0 || int(name) != id) {
			continue
		}
		return int(off & 0x7fff_ffff), off & 0x8000_0000 != 0, true
	}
	return
}
