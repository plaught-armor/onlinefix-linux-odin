package ofl

import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:time"
import "core:unicode/utf8"
import mu "vendor:microui"
import sdl "vendor:sdl3"

// What goes wrong, kept and told: the launcher's own log, why a game
// closed as its log tells, and reports of either for the port's GitHub
// issues. A report is written to a file the user reads and can edit
// first, with the home folder, the user's name and the machine's name
// taken out; nothing is sent until Send is pressed. Reports already
// filed that look the same are offered, to add this one under as a
// comment. gh sends it when it is signed in; else the browser opens
// GitHub with the report filled in, or with it on the clipboard for a
// comment. The launcher holds no GitHub token.

VERSION :: #config(OFL_VERSION, "0.1.0")
REPORT_REPO :: "plaught-armor/onlinefix-linux-odin" // the port's, never the original's
LOG_MOST :: 256 * 1024 // past this the launcher's log is moved to ofl.log.1
LOG_TAIL :: 64 * 1024 // the end of a log read for a report or a crash
GAME_LINES :: 40 // a game's log lines in a report
LOG_HEAD_MOST :: 8 * 1024 // the start of a game's log read for its head
// The loader's line for a process the Steam overlay's library of the
// other width is preloaded in; harmless, and there for most processes.
OVERLAY_NOISE :: "cannot be preloaded (wrong ELF class"
LAUNCHER_LINES :: 20 // the launcher's log lines in a report
MATCHES_MOST :: 4 // reports already filed that are offered
SEARCH_WORDS_MOST :: 6 // words of the title searched for
DETAIL_MOST :: 160 // bytes kept of the line a crash was read from
URL_MOST :: 7000 // GitHub turns longer new-issue links away
REPORT_TOAST_TIME :: 10 * time.Second // a toast pressed for a report shows longer
ISSUES_URL :: "https://github.com/" + REPORT_REPO + "/issues/"
SEARCH_URL :: "https://api.github.com/search/issues?per_page=4&q=repo:" + REPORT_REPO + "+is:issue"
GH_CHECK :: "command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1"

@(private = "file")
log_path: string // ~/.cache/ofl/ofl.log once log_begin has run

log_begin :: proc(home: string) {
	dir := path_join({home, ".cache/ofl"}, context.temp_allocator)
	os.make_directory_all(dir)
	log_path = path_join({dir, "ofl.log"})
}

log_end :: proc() {
	delete(log_path)
	log_path = ""
}

launcher_log_path :: proc() -> string {
	return log_path
}

// Adds a line to the launcher's log.
log_line :: proc(text: string) {
	if log_path != "" {
		log_write(log_path, text)
	}
}

// Adds a line to the log at path, after the time (UTC). The log is
// moved to path.1 first once it is past LOG_MOST.
log_write :: proc(path, text: string) {
	if fi, err := os.stat(path, context.temp_allocator); err == nil && fi.size > LOG_MOST {
		os.rename(path, strings.concatenate({path, ".1"}, context.temp_allocator))
	}
	f, err := os.open(path, {.Write, .Create, .Append}, os.Permissions_Default_File)
	if err != nil {
		return
	}
	defer os.close(f)
	day, hms: [32]u8
	now := time.now()
	os.write_string(f, fmt.tprintf("%s %s %s\n", time.to_string_yyyy_mm_dd(now, day[:]), time.to_string_hms(now, hms[:]), text))
}

// The launcher's failed asserts and panics go to its log before the
// usual message and trap, so a report can tell them.
assert_logged :: proc(prefix, message: string, loc: runtime.Source_Code_Location) -> ! {
	log_line(fmt.tprintf("%s: %s at %s:%d", prefix, message, filepath.base(loc.file_path), loc.line))
	runtime.default_assertion_failure_proc(prefix, message, loc)
}

// The last most bytes of the file at path; nil when it cannot be read.
file_tail :: proc(path: string, most: i64, allocator := context.allocator) -> []u8 {
	f, err := os.open(path)
	if err != nil {
		return nil
	}
	defer os.close(f)
	size, serr := os.file_size(f)
	if serr != nil || size <= 0 {
		return nil
	}
	n := min(size, most)
	buf := make([]u8, n, allocator)
	got, rerr := os.read_at(f, buf, size - n)
	if rerr != nil && got == 0 {
		delete(buf, allocator)
		return nil
	}
	return buf[:got]
}

// The lines game_start heads a game's log with, from its first
// LOG_HEAD_MOST bytes; "" when there are none.
log_head :: proc(path: string, allocator := context.allocator) -> string {
	f, err := os.open(path)
	if err != nil {
		return ""
	}
	defer os.close(f)
	buf: [LOG_HEAD_MOST]u8
	got, _ := os.read(f, buf[:])
	text := string(buf[:got])
	b := strings.builder_make(allocator)
	for line in strings.split_lines_iterator(&text) {
		if !strings.has_prefix(line, LOG_HEAD_MARK) {
			break
		}
		fmt.sbprintln(&b, line)
	}
	return strings.trim_right(strings.to_string(b), "\n")
}

// text without the lines a report has no use for: the log's head, told
// apart, and the loader's word on each process of the other width that
// the Steam overlay's two libraries are preloaded in.
log_quiet :: proc(text: string, allocator := context.allocator) -> string {
	b := strings.builder_make(allocator)
	t := text
	for line in strings.split_lines_iterator(&t) {
		if strings.has_prefix(line, LOG_HEAD_MARK) || strings.contains(line, OVERLAY_NOISE) {
			continue
		}
		fmt.sbprintln(&b, line)
	}
	return strings.to_string(b)
}

// The game's log a report shows: the debug run's when it is the newer.
report_game_log :: proc(w: ^Window, s: int) -> string {
	plain := game_log_path(w, s, false)
	debug := game_log_path(w, s, true)
	pt, perr := os.modification_time_by_path(plain)
	dt, derr := os.modification_time_by_path(debug)
	if derr == nil && (perr != nil || time.diff(pt, dt) > 0) {
		return debug
	}
	return plain
}

// The last n lines of text.
last_lines :: proc(text: string, n: int) -> string {
	t := strings.trim_right(text, "\n")
	at := len(t)
	for _ in 0 ..< n {
		i := strings.last_index_byte(t[:at], '\n')
		if i < 0 {
			return t
		}
		at = i
	}
	return t[at + 1:]
}

// Why a game closed, as its log tells; the first kind found, in this
// order, wins.
Crash_Kind :: enum {
	None,
	Missing_Dll,
	Anti_Cheat,
	Steam_Api,
	Vulkan,
	Exception,
}

@(private = "file")
Crash_Mark :: struct {
	mark: string,
	kind: Crash_Kind,
}

@(private = "file", rodata)
CRASH_MARKS := [?]Crash_Mark {
	{"err:module:import_dll Library ", .Missing_Dll},
	{"EasyAntiCheat", .Anti_Cheat},
	{"BattlEye", .Anti_Cheat},
	{"BEService", .Anti_Cheat},
	{"[S_API FAIL]", .Steam_Api},
	{"VK_ERROR_INCOMPATIBLE_DRIVER", .Vulkan},
	{"VK_ERROR_INITIALIZATION_FAILED", .Vulkan},
	{"Failed to create Vulkan", .Vulkan},
	{"No adapters found", .Vulkan},
	{"wine: Unhandled", .Exception},
	{"c0000409", .Exception},
}

// The kind of crash text shows, and its detail: the DLL missing, else
// the line it was read from. detail is a part of text.
crash_read :: proc(text: string) -> (kind: Crash_Kind, detail: string) {
	for m in CRASH_MARKS {
		at := strings.index(text, m.mark)
		if at < 0 {
			continue
		}
		if m.kind == .Missing_Dll {
			rest := text[at + len(m.mark):]
			end := strings.index_any(rest, " (\n")
			return m.kind, end < 0 ? rest : rest[:end]
		}
		start := strings.last_index_byte(text[:at], '\n') + 1
		end := strings.index_byte(text[at:], '\n')
		line := strings.trim_space(end < 0 ? text[start:] : text[start:at + end])
		return m.kind, line[:min(len(line), DETAIL_MOST)]
	}
	return .None, ""
}

@(private = "file")
Dll_Verb :: struct {
	prefix, verb: string,
}

// The winetricks verb that installs a DLL, by the start of its name.
@(private = "file", rodata)
DLL_VERBS := [?]Dll_Verb {
	{"msvcp140", "vcrun2022"},
	{"vcruntime140", "vcrun2022"},
	{"msvcp120", "vcrun2013"},
	{"msvcr120", "vcrun2013"},
	{"msvcp110", "vcrun2012"},
	{"msvcr110", "vcrun2012"},
	{"msvcp100", "vcrun2010"},
	{"msvcr100", "vcrun2010"},
	{"d3dx9_", "d3dx9"},
	{"d3dx10_", "d3dx10"},
	{"d3dx11_", "d3dx11_43"},
	{"d3dcompiler_43", "d3dcompiler_43"},
	{"d3dcompiler_47", "d3dcompiler_47"},
	{"xinput1_3", "xinput"},
	{"xaudio2_7", "xact"},
	{"physxloader", "physx"},
}

// The winetricks verb for dll, or "" when none is known.
dll_verb :: proc(dll: string) -> string {
	low := strings.to_lower(dll, context.temp_allocator)
	for d in DLL_VERBS {
		if strings.has_prefix(low, d.prefix) {
			return d.verb
		}
	}
	return ""
}

// What the user can do about a crash, in their language.
crash_hint :: proc(kind: Crash_Kind, detail: string) -> string {
	switch kind {
	case .None:
	case .Missing_Dll:
		if verb := dll_verb(detail); verb != "" {
			return fmt.tprintf(tr("%s is missing; Winetricks from the game's menu can install %s."), detail, verb)
		}
		return fmt.tprintf(tr("%s is missing from the game's prefix."), detail)
	case .Anti_Cheat:
		return tr("The game's anti-cheat may not run under Proton.")
	case .Steam_Api:
		return tr("The game could not reach Steam; is Steam running and signed in?")
	case .Vulkan:
		return tr("Vulkan could not start; check the graphics driver, or try WINED3D in the game's settings.")
	case .Exception:
		return tr("The game crashed in Wine.")
	}
	return ""
}

// The last game that closed unusually, for its report.
Crash :: struct {
	section: int, // -1 when none
	kind:    Crash_Kind,
	detail:  string,
	seconds: int, // it ran
	code:    int, // its exit code
}

crash_free :: proc(c: ^Crash) {
	delete(c.detail)
	c^ = {section = -1}
}

// True when c is about the game of section s.
crash_of :: proc(w: ^Window, s: int) -> bool {
	return s >= 0 && w.crash.section == s
}

// Text with the home folder made ~ and the user's and the machine's
// names made <user> and <host>, each where it is a whole word.
scrub :: proc(text, home, user, host: string, allocator := context.allocator) -> string {
	a := word_replace(text, home, "~", context.temp_allocator)
	b := word_replace(a, user, "<user>", context.temp_allocator)
	return word_replace(b, host, "<host>", allocator)
}

@(private = "file")
word_letter :: proc(c: u8) -> bool {
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c >= 0x80
}

// text with word put as with wherever no letter or digit is next to it.
// A word shorter than two bytes is left, as it would match too much.
word_replace :: proc(text, word, with: string, allocator := context.allocator) -> string {
	if len(word) < 2 {
		return strings.clone(text, allocator)
	}
	b := strings.builder_make(0, len(text), allocator)
	at := 0
	for at < len(text) {
		i := strings.index(text[at:], word)
		if i < 0 {
			break
		}
		start, end := at + i, at + i + len(word)
		before_ok := start == 0 || !word_letter(text[start - 1]) || !word_letter(word[0])
		after_ok := end == len(text) || !word_letter(text[end]) || !word_letter(word[len(word) - 1])
		strings.write_string(&b, text[at:start])
		strings.write_string(&b, before_ok && after_ok ? with : word)
		at = end
	}
	strings.write_string(&b, text[at:])
	return strings.to_string(b)
}

// s percent-encoded into b, whole letters only, until b would pass
// most bytes. False when s was cut.
url_encode :: proc(b: ^strings.Builder, s: string, most: int) -> bool {
	for i := 0; i < len(s); {
		_, n := utf8.decode_rune_in_string(s[i:])
		c := s[i]
		plain := n == 1 && ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '-' || c == '_' || c == '.' || c == '~')
		cost := plain ? 1 : 3 * n
		if strings.builder_len(b^) + cost > most {
			return false
		}
		if plain {
			strings.write_byte(b, c)
		} else {
			for k in 0 ..< n {
				fmt.sbprintf(b, "%%%02X", s[i + k])
			}
		}
		i += n
	}
	return true
}

// The issue search's URL for the words of title: at most
// SEARCH_WORDS_MOST of three letters or more.
search_url :: proc(title: string, allocator := context.allocator) -> string {
	b := strings.builder_make(allocator)
	strings.write_string(&b, SEARCH_URL)
	words := 0
	for i := 0; i < len(title) && words < SEARCH_WORDS_MOST; {
		if !word_letter(title[i]) {
			i += 1
			continue
		}
		j := i
		for j < len(title) && word_letter(title[j]) {
			j += 1
		}
		if j - i >= 3 {
			strings.write_byte(&b, '+')
			url_encode(&b, title[i:j], max(int))
			words += 1
		}
		i = j
	}
	return strings.to_string(b)
}

Issue_Match :: struct {
	number: int,
	title:  string,
	open:   bool,
	url:    string, // its page on GitHub
}

@(private = "file")
Gh_Issue :: struct {
	number:          int,
	title, state:    string,
	html_url:        string,
	pull_request:    json.Value, // set for a pull request, which is left out
}

@(private = "file")
Gh_Search :: struct {
	items: []Gh_Issue,
}

// The issues of GitHub's search answer, at most MATCHES_MOST; only the
// port's own issue pages are kept, as they are opened. False when the
// answer is not a search's.
issues_parse :: proc(body: []u8, out: ^[dynamic]Issue_Match, allocator := context.allocator) -> bool {
	raw: Gh_Search
	if json.unmarshal(body, &raw, allocator = context.temp_allocator) != nil {
		return false
	}
	for it in raw.items {
		if len(out) >= MATCHES_MOST {
			break
		}
		if it.pull_request != nil || it.number <= 0 || it.html_url != fmt.tprintf("%s%d", ISSUES_URL, it.number) {
			continue
		}
		append(out, Issue_Match{it.number, strings.clone(it.title, allocator), it.state == "open", strings.clone(it.html_url, allocator)})
	}
	return true
}

Gh_State :: enum {
	Unknown,
	Checking,
	Signed_In,
	Not_Signed_In, // or not installed
}

// The report being written in the Report form.
Report :: struct {
	section:   int, // the game it is about, or -1
	path:      string, // ~/.cache/ofl/report.md
	text:      string, // what is in it, as last read
	read_at:   time.Time, // its modification time then
	matches:   [dynamic]Issue_Match,
	pick:      int, // the match the report goes under, or -1 for a new issue
	searching: bool,
	failed:    bool, // the search did not answer
	gh:        Gh_State,
	sending:   bool,
}

@(private = "file")
matches_free :: proc(r: ^Report) {
	for m in r.matches {
		delete(m.title)
		delete(m.url)
	}
	clear(&r.matches)
	r.pick = -1
}

report_free :: proc(r: ^Report) {
	matches_free(r)
	delete(r.matches)
	delete(r.path)
	delete(r.text)
	r^ = {section = -1, pick = -1}
}

// The names a report leaves out: the home folder, the user's and the
// machine's names.
@(private = "file")
report_scrub :: proc(w: ^Window, text: string, allocator := context.allocator) -> string {
	user, _ := os.lookup_env("USER", context.temp_allocator)
	if user == "" {
		user = filepath.base(w.paths.home)
	}
	host, _ := os.read_entire_file("/proc/sys/kernel/hostname", context.temp_allocator)
	return scrub(text, w.paths.home, user, strings.trim_space(string(host)), allocator)
}

// The value of key in /etc/os-release, without its quotes.
@(private = "file")
os_release :: proc(key: string) -> string {
	data, err := os.read_entire_file("/etc/os-release", context.temp_allocator)
	if err != nil {
		return "?"
	}
	text := string(data)
	for line in strings.split_lines_iterator(&text) {
		if strings.has_prefix(line, key) && len(line) > len(key) && line[len(key)] == '=' {
			return strings.trim(line[len(key) + 1:], "\"'")
		}
	}
	return "?"
}

// The report's first text: what happened, left for the user, then the
// system, the game and its crash when the report is about one, and the
// ends of the game's and the launcher's logs.
@(private = "file")
report_body :: proc(w: ^Window, s: int) -> string {
	b := strings.builder_make(context.temp_allocator)
	fmt.sbprintln(&b, "### What happened\n")
	fmt.sbprintln(&b, tr("(Say what you did, what you expected and what happened.)"))
	fmt.sbprintln(&b, "\n### System\n")
	kernel, _ := os.read_entire_file("/proc/sys/kernel/osrelease", context.temp_allocator)
	session, _ := os.lookup_env("XDG_SESSION_TYPE", context.temp_allocator)
	fmt.sbprintfln(&b, "- ofl: %s", VERSION)
	fmt.sbprintfln(&b, "- Distribution: %s", os_release("PRETTY_NAME"))
	fmt.sbprintfln(&b, "- Kernel: %s", strings.trim_space(string(kernel)))
	fmt.sbprintfln(&b, "- Session: %s", session != "" ? session : "?")
	fmt.sbprintfln(&b, "- Steam: %s", w.paths.steam)
	if s >= 0 {
		g := game_read(w.games, s)
		fmt.sbprintfln(&b, "- Game: %s", w.games.sections[s])
		proton := g.proton != "" ? g.proton : w.paths.default_proton
		fmt.sbprintfln(&b, "- Proton: %s", proton != "" ? proton : "?")
		fmt.sbprintfln(&b, "- Executable: %s", filepath.base(g.executable))
	}
	if crash_of(w, s) {
		c := w.crash
		fmt.sbprintfln(&b, "- Ran: %d s, exit code %d", c.seconds, c.code)
		if c.kind != .None {
			fmt.sbprintfln(&b, "- Found in its log: %v: `%s`", c.kind, c.detail)
		}
	}
	if s >= 0 {
		path := report_game_log(w, s)
		if head := log_head(path, context.temp_allocator); head != "" {
			fmt.sbprintfln(&b, "\n### How it was started\n\n```\n%s\n```", head)
		}
		tail := file_tail(path, LOG_TAIL, context.temp_allocator)
		if len(tail) > 0 {
			quiet := log_quiet(string(tail), context.temp_allocator)
			fmt.sbprintfln(&b, "\n### Game log, its last %d lines\n\n```\n%s\n```", GAME_LINES, last_lines(quiet, GAME_LINES))
		}
	}
	tail := file_tail(log_path, LOG_TAIL, context.temp_allocator)
	if len(tail) > 0 {
		fmt.sbprintfln(&b, "\n### Launcher log, its last %d lines\n\n```\n%s\n```", LAUNCHER_LINES, last_lines(string(tail), LAUNCHER_LINES))
	}
	return strings.to_string(b)
}

// Opens a report about the game of section s, or about the launcher
// when s is -1: writes its first text, searches for reports like it and
// asks whether gh is signed in.
report_begin :: proc(w: ^Window, s: int) {
	r := &w.report
	gh := r.gh
	report_free(r)
	r.section = s
	r.gh = gh == .Signed_In ? .Signed_In : .Unknown
	dir := path_join({w.paths.home, ".cache/ofl"}, context.temp_allocator)
	os.make_directory_all(dir)
	r.path = path_join({dir, "report.md"})
	if err := os.write_entire_file(r.path, transmute([]u8)report_scrub(w, report_body(w, s), context.temp_allocator)); err != nil {
		toast(w, "%s cannot be written: %v", r.path, err)
	}
	title := ""
	if crash_of(w, s) {
		c := w.crash
		name := w.games.sections[s]
		switch {
		case c.kind == .Missing_Dll:
			title = fmt.tprintf("%s: %s is missing", name, c.detail)
		case c.kind != .None:
			title = fmt.tprintf("%s: %v", name, c.kind)
		case:
			title = fmt.tprintf("%s closed with exit code %d", name, c.code)
		}
	}
	field_set(&w.form.fields[.Report_Title], title)
	report_search(w)
	if r.gh == .Unknown {
		r.gh = helper_start(w, {"sh", "-c", GH_CHECK}, kind = .Gh_Check) ? .Checking : .Not_Signed_In
	}
}

// Reads the report's file again when it changed: the user may edit it.
report_watch :: proc(w: ^Window) {
	r := &w.report
	t, err := os.modification_time_by_path(r.path)
	if err != nil || t == r.read_at {
		return
	}
	data, rerr := os.read_entire_file(r.path, context.allocator)
	if rerr != nil {
		return
	}
	delete(r.text)
	r.text, r.read_at = string(data), t
}

// Searches the port's issues for the title's words.
report_search :: proc(w: ^Window) {
	r := &w.report
	if r.searching {
		return
	}
	cache := path_join({w.paths.home, ".cache/ofl/issues.json"}, context.temp_allocator)
	url := search_url(field_text(&w.form.fields[.Report_Title]), context.temp_allocator)
	r.searching = helper_start(w, {"sh", "-c", RELEASES_SCRIPT, "ofl-issues", cache, url}, kind = .Issues)
	r.failed = !r.searching
}

// The search helper ended.
issues_fetched :: proc(w: ^Window, ok: bool) {
	r := &w.report
	r.searching = false
	matches_free(r)
	cache := path_join({w.paths.home, ".cache/ofl/issues.json"}, context.temp_allocator)
	body, err := os.read_entire_file(cache, context.temp_allocator)
	r.failed = !ok || err != nil || !issues_parse(body, &r.matches)
}

gh_checked :: proc(w: ^Window, ok: bool) {
	w.report.gh = ok ? .Signed_In : .Not_Signed_In
}

// Sends the report as it is in its file, scrubbed again as the user may
// have added to it: by gh when it is signed in, else by the browser.
// True when the form can close.
report_send :: proc(w: ^Window) -> bool {
	r := &w.report
	title := report_scrub(w, strings.trim_space(field_text(&w.form.fields[.Report_Title])), context.temp_allocator)
	if r.pick < 0 && title == "" {
		toast(w, "Give the report a title.")
		return false
	}
	data, err := os.read_entire_file(r.path, context.temp_allocator)
	if err != nil {
		toast(w, "%s cannot be read: %v", r.path, err)
		return false
	}
	body := report_scrub(w, string(data), context.temp_allocator)
	if werr := os.write_entire_file(r.path, transmute([]u8)body); werr != nil {
		toast(w, "%s cannot be written: %v", r.path, werr)
		return false
	}
	if r.gh == .Signed_In {
		argv: []string
		if r.pick < 0 {
			argv = {"gh", "issue", "create", "-R", REPORT_REPO, "--title", title, "--body-file", r.path}
		} else {
			number := fmt.tprintf("%d", r.matches[r.pick].number)
			argv = {"gh", "issue", "comment", number, "-R", REPORT_REPO, "--body-file", r.path}
		}
		r.sending = helper_start(w, argv, kind = .Report_Send)
		if r.sending {
			toast(w, "Sending the report...")
		}
		return false
	}
	if r.pick < 0 {
		open_link(w, issue_new_url(title, body, context.temp_allocator))
		toast(w, "GitHub opens with the report; check it there and submit it.")
		return true
	}
	m := r.matches[r.pick]
	if !sdl.SetClipboardText(strings.clone_to_cstring(body, context.temp_allocator)) {
		toast(w, "The report cannot be copied: %s", sdl.GetError())
		return false
	}
	open_link(w, m.url)
	toast(w, "The report is copied; paste it as a comment on #%d.", m.number)
	return true
}

// The send helper ended.
report_sent :: proc(w: ^Window, ok: bool) {
	w.report.sending = false
	if !ok {
		toast(w, "gh could not send the report; its message is on the terminal.")
		return
	}
	toast(w, "The report is sent. Thank you.")
	if w.form.kind == .Report {
		w.form.kind = .None
	}
}

// GitHub's new-issue page with title and body filled in; a body too
// long for a link is cut, saying where the whole one is.
issue_new_url :: proc(title, body: string, allocator := context.allocator) -> string {
	b := strings.builder_make(allocator)
	strings.write_string(&b, ISSUES_URL + "new?title=")
	url_encode(&b, title, URL_MOST / 4)
	strings.write_string(&b, "&body=")
	note := "\n\n(cut: the whole report is in ~/.cache/ofl/report.md)"
	if !url_encode(&b, body, URL_MOST - 3 * len(note)) {
		url_encode(&b, note, max(int))
	}
	return strings.to_string(b)
}

// Tells a game closed unusually: why when its log shows it. The toast
// can be pressed to report it.
crash_told :: proc(w: ^Window, r: ^Running, ran: time.Duration) {
	crash_free(&w.crash)
	tail := file_tail(r.log, LOG_TAIL, context.temp_allocator)
	kind, detail := crash_read(string(tail))
	w.crash = {r.section, kind, strings.clone(detail), int(time.duration_seconds(ran)), r.exit_code}
	name := w.games.sections[r.section]
	said: string
	if ran < QUICK_EXIT {
		said = fmt.tprintf(tr("%s closed %d s after it started."), name, w.crash.seconds)
	} else {
		said = fmt.tprintf(tr("%s closed with exit code %d."), name, r.exit_code)
	}
	toast(w, "%s %s %s", said, crash_hint(kind, detail), tr("Press here for its log or to report it."))
	w.toast_report = true
	w.toast_until = time.time_add(time.now(), REPORT_TOAST_TIME)
}

// The Report form: the title, the report as it will be sent, the
// reports like it, and how it goes.
form_report :: proc(w: ^Window) {
	f := &w.form
	r := &w.report
	report_watch(w)
	write(w, .Bold, tr(FORM_TITLES[.Report]), fat(w, 16, 16, 300, 24), WHITE)
	how := r.gh == .Signed_In ? tr("Sent with gh as your GitHub account") : tr("Sent by way of the browser")
	write(w, .Small, how, fat(w, 320, 16, 304, 24), DIM_TEXT, .Right)
	write(w, .Bold, tr("Title"), fat(w, 16, 48, 60, 30), WHITE)
	pill_entry(w, &f.fields[.Report_Title], fat(w, 80, 48, 544, 30))
	note := tr("Edit opens the report; the home folder and your user and machine names are left out.")
	if crash_of(w, r.section) && w.crash.kind != .None {
		note = crash_hint(w.crash.kind, w.crash.detail)
	}
	write(w, .Small, note, fat(w, 16, 84, 608, 20), DIM_TEXT)
	report_preview(w, fat(w, 16, 108, 608, 128))

	write(w, .Bold, tr("Already reported?"), fat(w, 16, 244, 300, 24), WHITE)
	if form_button(w, "search", fat(w, 528, 244, 96, 24), tr("Search"), .Small, FLAT_COLORS, !r.searching) {
		report_search(w)
	}
	new := r.pick < 0
	check_row(w, "new", fat(w, 16, 272, 608, 22), "New issue", &new)
	if new {
		r.pick = -1
	}
	for m, i in r.matches {
		on := r.pick == i
		key := fmt.tprintf("match%d", i)
		label := fmt.tprintf("#%d %s (%s)", m.number, m.title, m.open ? tr("open") : tr("closed"))
		check_row(w, key, fat(w, 16, 294 + 22 * f32(i), 608, 22), label, &on)
		if on {
			r.pick = i
		} else if r.pick == i {
			r.pick = -1
		}
	}
	if r.searching || r.failed || len(r.matches) == 0 {
		state := r.searching ? tr("Searching GitHub...") : (r.failed ? tr("GitHub cannot be reached.") : tr("None like it found."))
		write(w, .Small, state, fat(w, 44, 294, 580, 22), DIM_TEXT)
	}

	if form_button(w, "edit", fat(w, 16, 392, 104, 32), tr("Edit"), .Regular, FLAT_COLORS) {
		open_path(w, r.path)
	}
	log := r.section >= 0 ? game_log_path(w, r.section, false) : launcher_log_path()
	if form_button(w, "log", fat(w, 128, 392, 104, 32), tr("Open log"), .Regular, FLAT_COLORS, os.is_file(log)) {
		open_path(w, log)
	}
	if form_button(w, "cancel", fat(w, 384, 392, 112, 32), tr("Cancel"), .Regular, FLAT_COLORS) {
		f.kind = .None
	}
	if form_button(w, "send", fat(w, 512, 392, 112, 32), tr("Send"), .Bold, ACCENT_COLORS, !r.sending && r.gh != .Checking) && report_send(w) {
		f.kind = .None
	}
}

// The report's text in a box, scrolled by the wheel.
@(private = "file")
report_preview :: proc(w: ^Window, box: mu.Rect) {
	ctx := w.ui
	f := &w.form
	fill(w, box, BOX, px(w, BOX_RADIUS))
	n := strings.count(w.report.text, "\n") + 1
	line, pad := px(w, 16), px(w, 8)
	room := f32(max(0, i32(n) * line + 2 * pad - box.h))
	if f.live && mu.rect_overlaps_vec2(box, ctx.mouse_pos) {
		f.list_scroll += f32(ctx.scroll_delta.y)
	}
	f.list_scroll = clamp(f.list_scroll, 0, room)
	mu.push_clip_rect(ctx, box)
	defer mu.pop_clip_rect(ctx)
	y := box.y + pad - i32(f.list_scroll)
	text := w.report.text
	for l in strings.split_lines_iterator(&text) {
		if y + line > box.y && y < box.y + box.h {
			write(w, .Small, l, {box.x + pad, y, box.w - 2 * pad, line}, FORM_TEXT)
		}
		y += line
	}
	scroll_thumb(w, box, f.list_scroll, room)
}
