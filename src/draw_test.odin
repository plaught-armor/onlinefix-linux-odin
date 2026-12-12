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
