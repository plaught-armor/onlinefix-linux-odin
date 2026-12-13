package ofl

import "core:strings"
import "core:testing"

@(test)
versions_compared :: proc(t: ^testing.T) {
	testing.expect(t, version_newer("v0.5.0", "v0.4.1"))
	testing.expect(t, version_newer("v0.4.2", "v0.4.1-3-gb422a30-dirty"))
	testing.expect(t, version_newer("v1.0.0", "0.9.9"))
	testing.expect(t, version_newer("v0.10.0", "v0.9.0"))
	testing.expect(t, !version_newer("v0.4.1", "v0.4.1-3-gb422a30"))
	testing.expect(t, !version_newer("v0.4.0", "v0.4.1"))
	testing.expect(t, !version_newer("v0.5.0", "b422a30"), "an untagged build is not offered one")
	testing.expect(t, !version_newer("v0.5", "v0.4.1"))
	testing.expect(t, !version_newer("v0.5.0x", "v0.4.1"))
}

LATEST_SHA :: "3aa5216b10e60152d1e7a9196d295c8d2f7149ad5d160181b68f7318ced81ca2"

@(private = "file")
latest_body :: proc(tag, name, url, digest: string, size := "2255352", pre := "false") -> []u8 {
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, `{"tag_name":"`)
	strings.write_string(&b, tag)
	strings.write_string(&b, `","draft":false,"prerelease":`)
	strings.write_string(&b, pre)
	strings.write_string(&b, `,"assets":[{"name":"source.zip","browser_download_url":"https://example.com/x","size":5},{"name":"`)
	strings.write_string(&b, name)
	strings.write_string(&b, `","browser_download_url":"`)
	strings.write_string(&b, url)
	strings.write_string(&b, `","digest":"`)
	strings.write_string(&b, digest)
	strings.write_string(&b, `","size":`)
	strings.write_string(&b, size)
	strings.write_string(&b, `}]}`)
	return transmute([]u8)strings.to_string(b)
}

@(test)
latest_release_parsed :: proc(t: ^testing.T) {
	url := UPDATE_FROM + "v0.5.0/" + UPDATE_ASSET
	o, ok := update_parse(latest_body("v0.5.0", UPDATE_ASSET, url, "sha256:" + LATEST_SHA), context.temp_allocator)
	testing.expect(t, ok)
	testing.expect_value(t, o.tag, "v0.5.0")
	testing.expect_value(t, o.url, url)
	testing.expect_value(t, o.sha256, LATEST_SHA)
	testing.expect_value(t, o.size, 2255352)

	refused := [?][]u8 {
		latest_body("v0.5.0", UPDATE_ASSET, "https://evil.example/" + UPDATE_ASSET, "sha256:" + LATEST_SHA),
		latest_body("v0.5.0", UPDATE_ASSET, UPDATE_FROM + "v0.4.0/" + UPDATE_ASSET, "sha256:" + LATEST_SHA),
		latest_body("v0.5.0", UPDATE_ASSET, url, LATEST_SHA),
		latest_body("v0.5.0", UPDATE_ASSET, url, "sha256:" + LATEST_SHA[:60]),
		latest_body("v0.5.0", UPDATE_ASSET, url, "sha256:3AA5216B10E60152D1E7A9196D295C8D2F7149AD5D160181B68F7318CED81CA2"),
		latest_body("v0.5.0", UPDATE_ASSET, url, "sha256:" + LATEST_SHA, size = "0"),
		latest_body("v0.5.0", UPDATE_ASSET, url, "sha256:" + LATEST_SHA, size = "999999999"),
		latest_body("v0.5.0", UPDATE_ASSET, url, "sha256:" + LATEST_SHA, pre = "true"),
		latest_body("../x", UPDATE_ASSET, UPDATE_FROM + "../x/" + UPDATE_ASSET, "sha256:" + LATEST_SHA),
		latest_body("v0.5.0", "other.AppImage", url, "sha256:" + LATEST_SHA),
		transmute([]u8)string("not json"),
	}
	for body, i in refused {
		_, bad := update_parse(body, context.temp_allocator)
		testing.expectf(t, !bad, "case %d was taken", i)
	}
}
