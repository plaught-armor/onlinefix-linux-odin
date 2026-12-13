package ofl

import "core:os"
import "core:path/filepath"
import "core:testing"

RELEASES_FIXTURE :: `[
 {"tag_name": "GE-Proton10-26", "assets": [
  {"name": "GE-Proton10-26.sha512sum", "content_type": "application/octet-stream", "browser_download_url": "https://x/sum", "size": 9},
  {"name": "GE-Proton10-26-aarch64.tar.gz", "content_type": "application/gzip", "browser_download_url": "https://x/arm.tar.gz", "size": 7},
  {"name": "GE-Proton10-26-x86_64.tar.gz", "content_type": "application/gzip", "browser_download_url": "https://x/26.tar.gz", "size": 500}]},
 {"tag_name": "../evil", "assets": [
  {"name": "..tar.gz", "content_type": "application/gzip", "browser_download_url": "https://x/e.tar.gz", "size": 1}]},
 {"tag_name": "GE-Proton10-25", "assets": [
  {"name": "GE-Proton10-25.tar.zst", "content_type": "application/zstd", "browser_download_url": "https://x/25.tar.zst", "size": 300},
  {"name": "GE-Proton10-25.tar.gz", "content_type": "application/x-gtar", "browser_download_url": "https://x/25.tar.gz", "size": 400}]},
 {"tag_name": "GE-Proton10-24", "assets": [
  {"name": "GE-Proton10-24.tar.gz", "content_type": "application/gzip", "browser_download_url": "http://x/24.tar.gz", "size": 1}]}
]`

@(test)
releases_from_github :: proc(t: ^testing.T) {
	list, ok := releases_parse(transmute([]u8)string(RELEASES_FIXTURE), false)
	defer releases_free(list)
	testing.expect(t, ok)
	testing.expect_value(t, len(list), 2) // the "." folder and the http one are left out
	testing.expect_value(t, list[0], Release{"GE-Proton10-26-x86_64", "https://x/26.tar.gz", 500})
	testing.expect_value(t, list[1], Release{"GE-Proton10-25", "https://x/25.tar.gz", 400})
	arm, _ := releases_parse(transmute([]u8)string(RELEASES_FIXTURE), true)
	defer releases_free(arm)
	testing.expect_value(t, len(arm), 1)
	testing.expect_value(t, arm[0], Release{"GE-Proton10-26-aarch64", "https://x/arm.tar.gz", 7})
	bad, bad_ok := releases_parse(transmute([]u8)string(`{"message": "API rate limit exceeded"}`), false)
	testing.expect(t, !bad_ok && bad == nil)
}

// A fetched answer is rewritten as the short list, which reads back as
// the same releases.
@(test)
releases_cache_shortened :: proc(t: ^testing.T) {
	dir := "build/test_releases"
	defer os.remove_all(dir)
	testing.expect_value(t, os.make_directory_all(dir), nil)
	path := path_join({dir, "ge-releases.json"}, context.temp_allocator)
	testing.expect_value(t, os.write_entire_file(path, transmute([]u8)string(RELEASES_FIXTURE)), nil)
	first := releases_fetched_read(path)
	defer releases_free(first)
	again, fresh := releases_read(path)
	defer releases_free(again)
	testing.expect(t, fresh)
	testing.expect_value(t, len(again), len(first))
	for r, i in again {
		testing.expect_value(t, r, first[i])
	}
	body, err := os.read_entire_file(path, context.temp_allocator)
	testing.expect_value(t, err, nil)
	testing.expect(t, len(body) < len(RELEASES_FIXTURE))
	testing.expect(t, !os.exists(path_join({dir, "ge-releases.json.part"}, context.temp_allocator)))
}

@(test)
tags_as_folder_names :: proc(t: ^testing.T) {
	testing.expect(t, tag_valid("GE-Proton10-26"))
	testing.expect(t, tag_valid("GE-Proton9-0_rc.1"))
	for bad in ([?]string{"", ".", "..", ".hidden", "a/b", "a b", "a'b", "$(x)"}) {
		testing.expectf(t, !tag_valid(bad), "%q passed", bad)
	}
}

@(test)
proton_wanted_downloads :: proc(t: ^testing.T) {
	releases := []Release{{"GE-Proton10-26", "https://x/26", 1}, {"GE-Proton10-25", "https://x/25", 1}}
	installed := []string{"/p/GE-Proton10-25", "/s/proton-cachyos"}
	p := Paths{latest = "GE-Proton10-26"}
	testing.expect_value(t, proton_wanted(p, PROTON_LATEST, installed, releases), "GE-Proton10-26")
	testing.expect_value(t, proton_wanted(p, "", installed, releases), "GE-Proton10-26") // no default
	testing.expect_value(t, proton_wanted(p, "GE-Proton10-25", installed, releases), "")
	testing.expect_value(t, proton_wanted(p, "proton-cachyos", installed, releases), "")
	testing.expect_value(t, proton_wanted(p, "Proton 9.0", installed, releases), "") // not a release
	found := []string{"/home/u/.local/share/lutris/runners/proton/GE-Proton10-26"}
	testing.expect_value(t, proton_wanted(p, PROTON_LATEST, found, releases), "") // installed elsewhere
	p.default_proton = "proton-cachyos"
	testing.expect_value(t, proton_wanted(p, "", installed, releases), "")
	offline := Paths{}
	testing.expect_value(t, proton_wanted(offline, PROTON_LATEST, installed, nil), "")
	// An older GE-Proton installed anywhere runs PROTON_LATEST: no
	// download on Play.
	root := "build/test_wanted/GE-Proton10-20"
	defer os.remove_all("build/test_wanted")
	testing.expect_value(t, os.make_directory_all(root), nil)
	testing.expect_value(t, os.write_entire_file(path_join({root, "proton"}, context.temp_allocator), []u8{}), nil)
	old := []string{"/p/proton-cachyos", root}
	testing.expect_value(t, proton_wanted(Paths{latest = "GE-Proton10-26", protons = "/p"}, PROTON_LATEST, old, releases), "")
	testing.expect_value(t, proton_dir(Paths{protons = "/p"}, PROTON_LATEST, old, context.temp_allocator), root)
	// With the newest release installed PROTON_LATEST runs it.
	p.protons = "/p"
	testing.expect_value(t, proton_dir(p, PROTON_LATEST, found, context.temp_allocator), found[0])
}

// A linked build is unlinked; the folder it points to keeps its files.
@(test)
tree_remove_link :: proc(t: ^testing.T) {
	root := "build/test_tree"
	os.remove_all(root)
	defer os.remove_all(root)
	target := path_join({root, "real"}, context.temp_allocator)
	link := path_join({root, "link"}, context.temp_allocator)
	kept := path_join({target, "proton"}, context.temp_allocator)
	testing.expect_value(t, os.make_directory_all(target), nil)
	testing.expect_value(t, os.write_entire_file(kept, []u8{1}), nil)
	abs, _ := filepath.abs(target, context.temp_allocator)
	testing.expect_value(t, os.symlink(abs, link), nil)
	testing.expect_value(t, tree_remove(link), nil)
	testing.expect(t, !os.exists(link))
	testing.expect(t, os.is_file(kept))
	// A real folder is still removed whole.
	testing.expect_value(t, tree_remove(target), nil)
	testing.expect(t, !os.exists(target))
}

@(test)
steam_id_check :: proc(t: ^testing.T) {
	testing.expect(t, steam_id_valid("1239080"))
	testing.expect(t, !steam_id_valid(""))
	testing.expect(t, !steam_id_valid("12a"))
	testing.expect(t, !steam_id_valid("1;rm -rf"))
	testing.expect(t, !steam_id_valid("1234567890123"))
}

@(test)
protons_removable_only_in_their_folders :: proc(t: ^testing.T) {
	p := Paths {
		protons = "/l/protons",
		steam   = "/h/.steam/steam",
	}
	yes := [?]string{"/l/protons/GE-Proton11-18", "/l/protons/link/", "/h/.steam/steam/compatibilitytools.d/GE-Proton11-11"}
	no := [?]string {
		"/l/protons",
		"/l/protons/GE-Proton11-18/files",
		"/l/protons/../GE-Proton11-18",
		"/h/.steam/steam/compatibilitytools.d",
		"/h/.steam/steam/steamapps/common/Proton 9.0",
		"/usr/share/steam/compatibilitytools.d/proton-cachyos",
		"/h/.local/share/lutris/runners/proton/GE-Proton11-18",
	}
	for dir in yes {
		testing.expectf(t, proton_removable(p, dir), "%s refused", dir)
	}
	for dir in no {
		testing.expectf(t, !proton_removable(p, dir), "%s allowed", dir)
	}
	testing.expect(t, !proton_removable({protons = "/", steam = "/h/.steam/steam"}, "/usr"))
	free_all(context.temp_allocator)
}
