package ofl

import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:time"

// Downloading GE-Proton builds from GitHub, as the original launcher
// does: the list of releases, cached for an hour, and one build at a
// time fetched with curl and unpacked with tar into the launcher's
// Proton folder. A game whose build is missing, or that takes the newest
// GE-Proton when that is not installed anywhere, gets it before it
// starts.

GE_RELEASES_URL :: "https://api.github.com/repos/gloriouseggroll/proton-ge-custom/releases"
RELEASES_MOST :: 100 // GitHub's first page holds 30
RELEASES_FRESH :: time.Hour // GitHub allows 60 unsigned requests an hour
TAG_MOST :: 64
PROGRESS_EVERY :: 500 * time.Millisecond

// Writes the releases to $1, by way of $1.part so a failed fetch keeps
// the old list. $2 is the URL.
RELEASES_SCRIPT :: `curl -sfL --max-time 20 -H 'Accept: application/vnd.github+json' -o "$1.part" "$2" && mv -f "$1.part" "$1"
s=$?
rm -f "$1.part"
exit $s`

// Downloads the build $2 from $3 into the folder $1 and unpacks it; $4
// is curl's progress option and $5 the archive's bytes (0 when unknown).
// A download that failed on the network keeps its .part file, and the
// next one goes on from there. Stopped (SIGTERM) or failed to unpack, it
// removes what it wrote. It does not touch a folder $2 that is already
// there.
PROTON_SCRIPT :: `mkdir -p -- "$1" && cd -- "$1" || exit 1
[ -e "$2" ] && { echo "ofl: $1/$2 is already there" >&2; exit 1; }
part="$2.tar.gz.part"
pid=
trap '[ -n "$pid" ] && kill "$pid" 2>/dev/null; wait; rm -rf -- "$part" "$2"; exit 1' TERM INT
have=$(stat -c %s -- "$part" 2>/dev/null || echo 0)
[ "$5" -gt 0 ] && [ "$have" -gt "$5" ] && { rm -f -- "$part"; have=0; }
if [ "$5" -le 0 ] || [ "$have" -lt "$5" ]; then
	curl -fL -C - "$4" -o "$part" "$3" & pid=$!
	wait "$pid" || exit 1
fi
tar -xzf "$part" & pid=$!
wait "$pid" || { rm -rf -- "$part" "$2"; exit 1; }
rm -f -- "$part"
[ -f "$2/proton" ]`

Release :: struct {
	name: string, // the build's folder name, its archive's name without .tar.gz: GE-Proton11-17-x86_64
	url:  string,
	size: i64, // the archive's bytes
}

@(private = "file")
Gh_Asset :: struct {
	name, content_type, browser_download_url: string,
	size:                                     i64,
}

@(private = "file")
Gh_Release :: struct {
	tag_name: string,
	assets:   []Gh_Asset,
}

// The releases in GitHub's answer, newest first, with the gzip tarball
// for this machine (aarch64 or not) as the original launcher picks it.
// The tarball holds one folder named as itself without .tar.gz; that is
// the build's name. Releases without one, or whose name cannot be a
// folder name, are left out. False when the answer is not GitHub's list.
releases_parse :: proc(body: []u8, arm: bool, allocator := context.allocator) -> (out: []Release, ok: bool) {
	raw: []Gh_Release
	if json.unmarshal(body, &raw, allocator = context.temp_allocator) != nil {
		return nil, false
	}
	list := make([dynamic]Release, 0, min(len(raw), RELEASES_MOST), allocator)
	for r in raw[:min(len(raw), RELEASES_MOST)] {
		for a in r.assets {
			gz := a.content_type == "application/gzip" || a.content_type == "application/x-gtar"
			cut := strings.has_suffix(a.name, ".tar.gz")
			name := strings.trim_suffix(a.name, ".tar.gz")
			if !gz || !cut || !tag_valid(name) || strings.contains(a.name, "aarch64") != arm || !strings.has_prefix(a.browser_download_url, "https://") {
				continue
			}
			append(&list, Release{strings.clone(name, allocator), strings.clone(a.browser_download_url, allocator), a.size})
			break
		}
	}
	return list[:], true
}

releases_free :: proc(list: []Release, allocator := context.allocator) {
	for r in list {
		delete(r.name, allocator)
		delete(r.url, allocator)
	}
	delete(list, allocator)
}

// A tag the scripts may use as a folder name: letters, digits, '.', '_'
// and '-', not starting with '.'.
tag_valid :: proc(tag: string) -> bool {
	if len(tag) == 0 || len(tag) > TAG_MOST || tag[0] == '.' {
		return false
	}
	for c in transmute([]u8)tag {
		ok := (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '.' || c == '_' || c == '-'
		if !ok {
			return false
		}
	}
	return true
}

release_find :: proc(list: []Release, tag: string) -> int {
	for r, i in list {
		if r.name == tag {
			return i
		}
	}
	return -1
}

// The release to download before a game naming `name` starts: its build
// when that is a known release not installed anywhere, or for
// PROTON_LATEST (or no default) the newest release, only when no build
// to run it with is installed. A newer release than the one installed
// is not fetched on Play: the Protons tab downloads it. Empty when
// nothing is to be downloaded.
proton_wanted :: proc(p: Paths, name: string, installed: []string, releases: []Release) -> string {
	chosen := name if name != "" else p.default_proton
	if chosen == PROTON_LATEST || chosen == "" {
		if proton_dir(p, chosen, installed, context.temp_allocator) != "" {
			return ""
		}
		chosen = p.latest
	}
	if chosen == "" || proton_find(installed, chosen) != "" || release_find(releases, chosen) < 0 {
		return ""
	}
	return chosen
}

releases_cache_path :: proc(home: string, allocator := context.allocator) -> string {
	return path_join({home, ".cache/ofl/ge-releases.json"}, allocator)
}

// The cached releases, and whether the cache is younger than
// RELEASES_FRESH. None when there is no cache or it cannot be read.
releases_read :: proc(path: string, allocator := context.allocator) -> (list: []Release, fresh: bool) {
	body, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil {
		return nil, false
	}
	parsed, ok := releases_parse(body, ODIN_ARCH == .arm64, allocator)
	if !ok {
		return nil, false
	}
	t, terr := os.modification_time_by_path(path)
	return parsed, terr == nil && time.since(t) < RELEASES_FRESH
}

// Reads the releases a fetch just wrote and writes them back as the
// small list releases_parse reads: GitHub's answer holds every release's
// notes, about 450 KB that each start would parse again. The rewrite
// keeps the same shape, so an old cache still reads; a failed rewrite
// leaves GitHub's answer in place.
releases_fetched_read :: proc(path: string, allocator := context.allocator) -> []Release {
	list, _ := releases_read(path, allocator)
	if list == nil {
		return nil
	}
	short := make([]Gh_Release, len(list), context.temp_allocator)
	assets := make([]Gh_Asset, len(list), context.temp_allocator)
	for r, i in list {
		assets[i] = {strings.concatenate({r.name, ".tar.gz"}, context.temp_allocator), "application/gzip", r.url, r.size}
		short[i] = {r.name, assets[i:i + 1]}
	}
	text, merr := json.marshal(short, allocator = context.temp_allocator)
	if merr != nil {
		return list
	}
	part := strings.concatenate({path, ".part"}, context.temp_allocator)
	if os.write_entire_file(part, text) == nil {
		if os.rename(part, path) != nil {
			os.remove(part)
		}
	}
	return list
}

// Runs a script and waits, its output on the terminal; for the command
// line, which has no frames to reap helpers in.
@(private = "file")
script_wait :: proc(argv: []string) -> bool {
	p, err := os.process_start({command = argv, stdout = os.stdout, stderr = os.stderr})
	if err != nil {
		fmt.eprintfln("ofl: %s could not be started: %v", argv[0], err)
		return false
	}
	state, werr := os.process_wait(p)
	return werr == nil && state.exited && state.exit_code == 0
}

// For `ofl run`: reads (or fetches, when stale) the releases, sets
// paths.latest, and downloads the game's build when proton_wanted names
// one, with curl's progress bar. False when that download failed.
cli_proton :: proc(paths: ^Paths, installed: ^[]string, proton: string) -> bool {
	cache := releases_cache_path(paths.home, context.temp_allocator)
	list, fresh := releases_read(cache)
	if !fresh {
		os.make_directory_all(filepath.dir(cache))
		if script_wait({"sh", "-c", RELEASES_SCRIPT, "ofl-releases", cache, GE_RELEASES_URL}) {
			releases_free(list)
			list = releases_fetched_read(cache)
		} else {
			fmt.eprintln("ofl: GitHub cannot be reached; using the builds installed")
		}
	}
	if len(list) > 0 {
		paths.latest = list[0].name
	}
	tag := proton_wanted(paths^, proton, installed^, list)
	if tag == "" {
		return true
	}
	r := list[release_find(list, tag)]
	fmt.eprintfln("ofl: downloading %s into %s", tag, paths.protons)
	if !script_wait({"sh", "-c", PROTON_SCRIPT, "ofl-proton", paths.protons, tag, r.url, "--progress-bar", fmt.tprint(r.size)}) {
		fmt.eprintfln("ofl: %s could not be downloaded", tag)
		return false
	}
	installed^ = protons_installed(paths^)
	return true
}

// The window's downloads: the releases list and the build on its way.
Proton_Get :: struct {
	releases:   []Release, // newest first
	fetching:   bool, // the list is being fetched
	failed:     bool, // the last fetch failed
	tag:        string, // the build downloading; empty for none
	size:       i64, // its archive's bytes
	got:        i64, // its bytes downloaded so far, read every PROGRESS_EVERY
	then:       Maybe(int), // the game to start once it is in
	then_debug: string, // that start's WINEDEBUG, for a debug run
	shown:      time.Time, // when its progress was last shown
}

// At the window's start: the cached releases, fetched again when stale.
releases_begin :: proc(w: ^Window) {
	list, fresh := releases_read(releases_cache_path(w.paths.home, context.temp_allocator))
	releases_set(w, list)
	if !fresh {
		releases_fetch(w)
	}
}

@(private = "file")
releases_set :: proc(w: ^Window, list: []Release) {
	releases_free(w.get.releases)
	w.get.releases = list
	w.paths.latest = len(list) > 0 ? list[0].name : ""
}

releases_fetch :: proc(w: ^Window) {
	if w.get.fetching {
		return
	}
	cache := releases_cache_path(w.paths.home, context.temp_allocator)
	os.make_directory_all(filepath.dir(cache))
	w.get.fetching = helper_start(w, {"sh", "-c", RELEASES_SCRIPT, "ofl-releases", cache, GE_RELEASES_URL}, kind = .Releases)
	w.get.failed = !w.get.fetching
}

// The fetch helper ended.
releases_fetched :: proc(w: ^Window, ok: bool) {
	w.get.fetching = false
	list: []Release
	if ok {
		list = releases_fetched_read(releases_cache_path(w.paths.home, context.temp_allocator))
	}
	w.get.failed = !ok || list == nil
	if !w.get.failed {
		releases_set(w, list)
	}
}

// Starts downloading a release into the launcher's Proton folder; then,
// when set, starts that game.
proton_get_start :: proc(w: ^Window, tag: string, then: Maybe(int) = nil, debug := "") {
	if w.get.tag != "" {
		toast(w, "%s is still downloading.", w.get.tag)
		return
	}
	i := release_find(w.get.releases, tag)
	if i < 0 {
		return
	}
	r := w.get.releases[i]
	if !helper_start(w, {"sh", "-c", PROTON_SCRIPT, "ofl-proton", w.paths.protons, r.name, r.url, "-sS", fmt.tprint(r.size)}, kind = .Proton) {
		return
	}
	w.get.tag, w.get.size, w.get.got = strings.clone(r.name), r.size, 0
	w.get.then, w.get.then_debug = then, strings.clone(debug)
	toast(w, "Downloading %s...", r.name)
}

// The download helper ended: the Proton list is read again and the game
// waiting for it starts.
proton_got :: proc(w: ^Window, ok: bool) {
	tag, then, debug := w.get.tag, w.get.then, w.get.then_debug
	defer delete(tag)
	defer delete(debug)
	w.get.tag, w.get.then, w.get.then_debug = "", nil, ""
	if !ok {
		toast(w, "%s could not be downloaded.", tag)
		return
	}
	protons_reload(w)
	toast(w, "%s is installed.", tag)
	if s, on := then.?; on {
		window_play(w, s, debug)
	}
}

// Stops the download; its script removes what it wrote.
proton_get_cancel :: proc(w: ^Window) {
	for h in w.helpers {
		if h.kind == .Proton {
			_ = os.process_terminate(h.process) // gone already: nothing to stop
		}
	}
}

// How far the download is, for its row: below 0 while it unpacks (or
// when its size is not known); nil when the row is not the one getting.
proton_get_progress :: proc(w: ^Window, getting: bool) -> Maybe(f32) {
	if !getting {
		return nil
	}
	if w.get.size <= 0 || w.get.got >= w.get.size {
		return -1
	}
	return f32(w.get.got) / f32(w.get.size)
}

// Each frame: the download's progress, from the size of its .part file.
proton_get_watch :: proc(w: ^Window) {
	if w.get.tag == "" || time.since(w.get.shown) < PROGRESS_EVERY {
		return
	}
	w.get.shown = time.now()
	part := path_join({w.paths.protons, fmt.tprintf("%s.tar.gz.part", w.get.tag)}, context.temp_allocator)
	got: i64
	if fi, err := os.stat(part, context.temp_allocator); err == nil {
		got = fi.size
	}
	w.get.got = got
	if w.get.size > 0 && got < w.get.size {
		toast_quiet(w, "Downloading %s: %d%%", w.get.tag, got * 100 / w.get.size)
	} else {
		toast_quiet(w, "Unpacking %s...", w.get.tag)
	}
}

// Reads the Proton builds again, after a download or a removal or a new
// Proton folder.
protons_reload :: proc(w: ^Window) {
	w.form.remove_ask = -1 // its index is into the old list
	old := w.installed
	w.installed = protons_installed(w.paths)
	for name in old {
		delete(name)
	}
	delete(old)
}

// Whether the build dir is the user's to remove from the launcher: a
// folder, or a link to one, right under the launcher's Proton folder or
// Steam's compatibilitytools.d. Both hold only builds someone put there,
// so a GE-Proton another program downloaded can go as well; Steam's own
// Protons, under its libraries, and the system's stay.
proton_removable :: proc(p: Paths, dir: string) -> bool {
	clean, _ := filepath.clean(dir, context.temp_allocator)
	roots := [2]string{p.protons, path_join({p.steam, "compatibilitytools.d"}, context.temp_allocator)}
	for root in roots {
		r, _ := filepath.clean(root, context.temp_allocator)
		if root != "" && r != "/" && r != "." && clean != r && filepath.dir(clean) == r {
			return true
		}
	}
	return false
}

// Removes a build proton_removable allows.
proton_remove :: proc(w: ^Window, dir: string) {
	if !proton_removable(w.paths, dir) {
		toast(w, "%s is not the launcher's to remove.", dir)
		return
	}
	clean, _ := filepath.clean(dir, context.temp_allocator)
	if err := tree_remove(clean); err != nil {
		toast(w, "%s cannot be removed: %v", clean, err)
	}
	protons_reload(w)
}

// How many games of games run with the build dir, by their own choice
// or as the newest or default build.
proton_users :: proc(games: ^Ini, p: Paths, installed: []string, dir: string) -> int {
	n := 0
	for i in 0 ..< len(games.sections) {
		g := game_read(games, i)
		n += int(proton_dir(p, g.proton, installed, context.temp_allocator) == dir)
	}
	return n
}

download_end :: proc(w: ^Window) {
	proton_get_cancel(w)
	releases_free(w.get.releases)
	delete(w.get.tag)
	delete(w.get.then_debug)
}
