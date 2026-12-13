package ofl

import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import "core:time"

// Updating the launcher in place. Run as an AppImage ($APPIMAGE set),
// the window asks GitHub for the port's newest release, at most once
// an hour like the GE-Proton list, and when its tag is newer than this
// build a pill at the bottom offers it. Pressed, it downloads the
// release's AppImage next to the running one, checks its size and the
// sha256 GitHub gives for it, and renames it over the running file: the
// running program keeps its mount of the old file. A last press starts
// the new file and closes this window. A plain build (no $APPIMAGE) is
// updated the way it was built, so it is never offered one.

UPDATE_REPO :: "plaught-armor/onlinefix-linux-odin"
UPDATE_URL :: "https://api.github.com/repos/" + UPDATE_REPO + "/releases/latest"
UPDATE_ASSET :: "OnlineFix_Launcher-x86_64.AppImage"
UPDATE_FROM :: "https://github.com/" + UPDATE_REPO + "/releases/download/"
UPDATE_SIZE_MOST :: 64 << 20 // the AppImage is about 2 MB
SHA256_HEX :: 64

// Downloads $2 to $1.update, checks it holds $3 bytes whose sha256 is
// $4, and renames it over $1. Stopped (SIGTERM) or failed, it removes
// what it wrote and leaves $1 as it was. Exits as Update_Exit.
UPDATE_SCRIPT :: `part="$1.update"
pid=
trap '[ -n "$pid" ] && kill "$pid" 2>/dev/null; wait; rm -f -- "$part"; exit 1' TERM INT
rm -f -- "$part"
touch -- "$part" 2>/dev/null || exit 2
curl -fsSL --max-time 600 -o "$part" "$2" & pid=$!
wait "$pid" || { rm -f -- "$part"; exit 3; }
pid=
h=$(sha256sum < "$part")
[ "$(stat -c %s -- "$part")" = "$3" ] && [ "${h%% *}" = "$4" ] || { rm -f -- "$part"; exit 4; }
chmod 755 -- "$part" && mv -f -- "$part" "$1" || { rm -f -- "$part"; exit 2; }`

// How the update ended, as UPDATE_SCRIPT exits.
Update_Exit :: enum i32 {
	Done        = 0,
	Stopped     = 1,
	Read_Only   = 2, // the AppImage's folder could not be written
	No_Download = 3,
	Bad_File    = 4, // the download's size or sha256 is not the release's
}

Update_State :: enum {
	None, // no newer release known
	Offered, // a newer release is known: the pill offers it
	Getting, // it is downloading
	Got, // it replaced the AppImage: the pill restarts
}

// A release's AppImage, as GitHub's latest-release answer gives it.
Update_Offer :: struct {
	tag:    string, // v0.5.0
	url:    string,
	sha256: string, // lowercase hex
	size:   i64,
}

Update :: struct {
	state:    Update_State,
	target:   string, // the AppImage file to replace; empty when not one
	offer:    Update_Offer,
	checking: bool, // the latest release is being fetched
	asked:    bool, // the check was asked for: its outcome is told in a toast
	got:      i64, // bytes downloaded so far, for the pill
	shown:    time.Time, // when got was last read
	restart:  bool, // the new AppImage started: the window closes
}

@(private = "file")
Latest_Asset :: struct {
	name, browser_download_url, digest: string,
	size:                               i64,
}

@(private = "file")
Latest :: struct {
	tag_name:          string,
	draft, prerelease: bool,
	assets:            []Latest_Asset,
}

update_cache_path :: proc(home: string, allocator := context.allocator) -> string {
	return path_join({home, ".cache/ofl/ofl-latest.json"}, allocator)
}

// The release in GitHub's latest-release answer, when it has this
// port's AppImage downloaded from this port's releases, with a sha256.
update_parse :: proc(body: []u8, allocator := context.allocator) -> (offer: Update_Offer, ok: bool) {
	raw: Latest
	if json.unmarshal(body, &raw, allocator = context.temp_allocator) != nil {
		return {}, false
	}
	if raw.draft || raw.prerelease || !tag_valid(raw.tag_name) {
		return {}, false
	}
	from := strings.concatenate({UPDATE_FROM, raw.tag_name, "/", UPDATE_ASSET}, context.temp_allocator)
	for a in raw.assets {
		sha := strings.trim_prefix(a.digest, "sha256:")
		if a.name != UPDATE_ASSET || a.browser_download_url != from || len(sha) == len(a.digest) {
			continue
		}
		if a.size <= 0 || a.size > UPDATE_SIZE_MOST || !hex_valid(sha, SHA256_HEX) {
			return {}, false
		}
		return {strings.clone(raw.tag_name, allocator), strings.clone(from, allocator), strings.clone(sha, allocator), a.size}, true
	}
	return {}, false
}

update_offer_free :: proc(o: Update_Offer, allocator := context.allocator) {
	delete(o.tag, allocator)
	delete(o.url, allocator)
	delete(o.sha256, allocator)
}

// n lowercase hex digits.
@(private = "file")
hex_valid :: proc(s: string, n: int) -> bool {
	if len(s) != n {
		return false
	}
	for c in transmute([]u8)s {
		if !(c >= '0' && c <= '9') && !(c >= 'a' && c <= 'f') {
			return false
		}
	}
	return true
}

// A version's major, minor and patch, from a tag (v0.5.0) or from
// git describe (v0.4.1-3-gb422a30-dirty, which counts as v0.4.1).
version_parse :: proc(s: string) -> (v: [3]int, ok: bool) {
	rest := strings.trim_prefix(s, "v")
	for i in 0 ..< 3 {
		end := 0
		for end < len(rest) && rest[end] >= '0' && rest[end] <= '9' {
			end += 1
		}
		if end == 0 || end > 6 {
			return {}, false
		}
		v[i], _ = strconv.parse_int(rest[:end], 10)
		rest = rest[end:]
		if i < 2 {
			if !strings.has_prefix(rest, ".") {
				return {}, false
			}
			rest = rest[1:]
		}
	}
	return v, rest == "" || rest[0] == '-'
}

// True when tag names a newer version than have; false when either is
// not a version.
version_newer :: proc(tag, have: string) -> bool {
	t, tok := version_parse(tag)
	h, hok := version_parse(have)
	if !tok || !hok {
		return false
	}
	for i in 0 ..< 3 {
		if t[i] != h[i] {
			return t[i] > h[i]
		}
	}
	return false
}

update_end :: proc(w: ^Window) {
	update_offer_free(w.update.offer)
	delete(w.update.target)
}

// At the window's start: the cached latest release, fetched again when
// stale. A screenshot run reads the cache only: its window must not
// depend on GitHub.
update_begin :: proc(w: ^Window) {
	appimage, _ := os.lookup_env("APPIMAGE", context.temp_allocator)
	if appimage == "" {
		return
	}
	w.update.target = strings.clone(appimage)
	cache := update_cache_path(w.paths.home, context.temp_allocator)
	fresh := update_read(w, cache)
	if fresh || w.shot.path != "" {
		return
	}
	update_fetch(w)
}

// Asks GitHub for the latest release now, cache or not: the About tab's
// Check for updates button.
update_check_now :: proc(w: ^Window) {
	if w.update.target == "" || w.update.checking || w.update.state != .None {
		return
	}
	w.update.asked = true
	update_fetch(w)
	if !w.update.checking {
		w.update.asked = false
	}
}

@(private = "file")
update_fetch :: proc(w: ^Window) {
	cache := update_cache_path(w.paths.home, context.temp_allocator)
	os.make_directory_all(filepath.dir(cache))
	w.update.checking = helper_start(w, {"sh", "-c", RELEASES_SCRIPT, "ofl-latest", cache, UPDATE_URL}, kind = .Update_Check)
}

// Reads the cached answer and offers its release when it is newer;
// true when the cache is younger than RELEASES_FRESH.
@(private = "file")
update_read :: proc(w: ^Window, cache: string) -> (fresh: bool) {
	body, err := os.read_entire_file(cache, context.temp_allocator)
	if err != nil {
		return false
	}
	t, terr := os.modification_time_by_path(cache)
	fresh = terr == nil && time.since(t) < RELEASES_FRESH
	offer, ok := update_parse(body)
	if !ok {
		return fresh
	}
	if w.update.state != .None || !version_newer(offer.tag, VERSION) {
		update_offer_free(offer)
		return fresh
	}
	w.update.offer = offer
	w.update.state = .Offered
	return fresh
}

// The check helper ended.
update_checked :: proc(w: ^Window, ok: bool) {
	w.update.checking = false
	asked := w.update.asked
	w.update.asked = false
	if ok {
		update_read(w, update_cache_path(w.paths.home, context.temp_allocator))
	}
	if !asked {
		return
	}
	if !ok {
		toast(w, "GitHub could not be reached; try again later.")
	} else if w.update.state == .None {
		toast(w, "%s is the newest version.", VERSION)
	}
}

// Starts downloading the offered release over the AppImage.
@(private = "file")
update_start :: proc(w: ^Window) {
	assert(w.update.state == .Offered && w.update.target != "")
	o := w.update.offer
	if !helper_start(w, {"sh", "-c", UPDATE_SCRIPT, "ofl-update", w.update.target, o.url, fmt.tprint(o.size), o.sha256}, kind = .Update) {
		return
	}
	w.update.state = .Getting
	w.update.got = 0
	toast(w, "Downloading %s...", o.tag)
}

// The update helper ended with code.
update_done :: proc(w: ^Window, code: i32) {
	w.update.state = .Offered
	switch Update_Exit(code) {
	case .Done:
		w.update.state = .Got
		toast(w, "%s is installed; restart to use it.", w.update.offer.tag)
	case .Read_Only:
		// Put in place by root (/opt, /usr/local/bin): the release page
		// opens so it can be fetched by hand.
		toast(w, "%s is read-only; release page opened. Keep the launcher in a folder you can write.", filepath.dir(w.update.target))
		open_link(w, PORT_PAGE + "/releases/latest")
	case .Bad_File:
		toast(w, "The download did not match the release; the update was not installed.")
	case .No_Download, .Stopped:
		toast(w, "%s could not be downloaded.", w.update.offer.tag)
	case:
		toast(w, "%s could not be downloaded.", w.update.offer.tag)
	}
}

// Starts the new AppImage and asks the window to close. Refused while
// a game runs, which this window watches.
@(private = "file")
update_restart :: proc(w: ^Window) {
	if w.running != nil || w.stopping != nil || w.steam != nil {
		toast(w, "Close the game first.")
		return
	}
	p, err := os.process_start({command = {w.update.target}, stdout = os.stdout, stderr = os.stderr})
	if err != nil {
		toast(w, "%s could not be started: %v", w.update.target, err)
		return
	}
	_ = p // it outlives this window, which closes now
	w.update.restart = true
}

// Each frame while downloading: the bytes so far, from the .update file.
update_watch :: proc(w: ^Window) {
	if w.update.state != .Getting || time.since(w.update.shown) < PROGRESS_EVERY {
		return
	}
	w.update.shown = time.now()
	part := strings.concatenate({w.update.target, ".update"}, context.temp_allocator)
	if fi, err := os.stat(part, context.temp_allocator); err == nil {
		w.update.got = fi.size
	}
}

// The update pill's text; empty when there is no update.
update_label :: proc(w: ^Window) -> string {
	u := &w.update
	switch u.state {
	case .None:
	case .Offered:
		return fmt.tprintf(tr("Update to %s"), u.offer.tag)
	case .Getting:
		return fmt.tprintf(tr("Updating: %d%%"), u.offer.size > 0 ? min(u.got * 100 / u.offer.size, 100) : 0)
	case .Got:
		return tr("Restart")
	}
	return ""
}

// How far the download is, for the pill; nil when none is under way.
update_progress :: proc(w: ^Window) -> Maybe(f32) {
	u := &w.update
	if u.state != .Getting {
		return nil
	}
	if u.offer.size <= 0 || u.got >= u.offer.size {
		return -1 // checked and put in place
	}
	return f32(u.got) / f32(u.offer.size)
}

// The update pill was pressed.
update_pressed :: proc(w: ^Window) {
	#partial switch w.update.state {
	case .Offered:
		update_start(w)
	case .Got:
		update_restart(w)
	}
}
