package ofl

import stbi "vendor:stb/image"
import "core:testing"

// Every picture built into the launcher decodes, whatever format it is kept in.
@(test)
pictures_decode :: proc(t: ^testing.T) {
	for data, p in PICTURE_FILES {
		img, ok := image_decode(data)
		testing.expectf(t, ok, "picture %v does not decode", p)
		if ok {
			stbi.image_free(img.pixels)
		}
	}
}

// The drawn banner fills every pixel, opaque, between its edge and middle colours.
@(test)
banner_drawn :: proc(t: ^testing.T) {
	img := banner_default(context.temp_allocator)
	testing.expect_value(t, img.wide, BANNER_WIDE)
	testing.expect_value(t, img.high, BANNER_HIGH)
	px := img.pixels[:BANNER_WIDE * BANNER_HIGH * 4]
	for i := 0; i < len(px); i += 4 {
		if px[i + 3] != 255 || f32(px[i + 2]) < BANNER_EDGE.b - 1 || f32(px[i + 2]) > BANNER_MIDDLE.b + 1 {
			testing.expectf(t, false, "pixel %d is %v", i / 4, px[i:i + 4])
			return
		}
	}
	when ODIN_DEBUG {
		stbi.write_png("build/banner.png", BANNER_WIDE, BANNER_HIGH, 4, img.pixels, BANNER_WIDE * 4)
	}
}
