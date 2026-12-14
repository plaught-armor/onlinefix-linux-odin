package ofl

import "core:os"
import "core:strings"
import "core:testing"

@(test)
crash_read_kinds :: proc(t: ^testing.T) {
	dll := "0024:err:module:import_dll Library MSVCP140.dll (which is needed by L\"C:\\\\game.exe\") not found\nwine: Unhandled page fault on read access to 0000000000000000\n"
	kind, detail := crash_read(dll)
	testing.expect_value(t, kind, Crash_Kind.Missing_Dll)
	testing.expect_value(t, detail, "MSVCP140.dll")
	kind, detail = crash_read("info: ok\nwine: Unhandled exception 0xc0000409 in thread 0124 at address 0x14000\nmore\n")
	testing.expect_value(t, kind, Crash_Kind.Exception)
	testing.expect_value(t, detail, "wine: Unhandled exception 0xc0000409 in thread 0124 at address 0x14000")
	kind, _ = crash_read("[S_API FAIL] SteamAPI_Init() failed")
	testing.expect_value(t, kind, Crash_Kind.Steam_Api)
	kind, _ = crash_read("err:   DXVK: No adapters found")
	testing.expect_value(t, kind, Crash_Kind.Vulkan)
	kind, detail = crash_read("info: all well\n")
	testing.expect_value(t, kind, Crash_Kind.None)
	testing.expect_value(t, detail, "")
	long := strings.repeat("x", 400, context.temp_allocator)
	_, detail = crash_read(strings.concatenate({"wine: Unhandled ", long}, context.temp_allocator))
	testing.expect_value(t, len(detail), DETAIL_MOST)
}

@(test)
dll_verbs_known :: proc(t: ^testing.T) {
	testing.expect_value(t, dll_verb("MSVCP140.dll"), "vcrun2022")
	testing.expect_value(t, dll_verb("vcruntime140_1.dll"), "vcrun2022")
	testing.expect_value(t, dll_verb("d3dx9_43.dll"), "d3dx9")
	testing.expect_value(t, dll_verb("XINPUT1_3.dll"), "xinput")
	testing.expect_value(t, dll_verb("steam_api64.dll"), "")
}

@(test)
scrub_whole_words :: proc(t: ^testing.T) {
	text := "/home/ann/Games/a.exe /home/annex/b Z:\\home\\ann\\c ann@box planner boxing box"
	got := scrub(text, "/home/ann", "ann", "box", context.temp_allocator)
	testing.expect_value(t, got, "~/Games/a.exe /home/annex/b Z:\\home\\<user>\\c <user>@<host> planner boxing <host>")
	testing.expect_value(t, scrub("a b", "", "a", "", context.temp_allocator), "a b")
}

@(test)
url_encoding :: proc(t: ^testing.T) {
	b := strings.builder_make(context.temp_allocator)
	testing.expect(t, url_encode(&b, "a b/é~", max(int)))
	testing.expect_value(t, strings.to_string(b), "a%20b%2F%C3%A9~")
	strings.builder_reset(&b)
	testing.expect(t, !url_encode(&b, "abcé", 5))
	testing.expect_value(t, strings.to_string(b), "abc")
	testing.expect_value(t, search_url("Game crashes at x startup!", context.temp_allocator), SEARCH_URL + "+Game+crashes+startup")
	url := issue_new_url("t", strings.repeat("y", 20000, context.temp_allocator), context.temp_allocator)
	testing.expect(t, len(url) <= len(ISSUES_URL) + URL_MOST + URL_MOST / 4 + 32)
	testing.expect(t, strings.has_suffix(url, "report.md%29"))
}

@(test)
issues_parsed :: proc(t: ^testing.T) {
	body := `{"total_count":3,"items":[
	{"number":7,"title":"Crash at start","state":"open","html_url":"https://github.com/plaught-armor/onlinefix-linux-odin/issues/7"},
	{"number":8,"title":"A pull request","state":"open","html_url":"https://github.com/plaught-armor/onlinefix-linux-odin/pull/8","pull_request":{}},
	{"number":9,"title":"Elsewhere","state":"closed","html_url":"https://example.com/issues/9"}]}`
	out := make([dynamic]Issue_Match, context.temp_allocator)
	testing.expect(t, issues_parse(transmute([]u8)body, &out, context.temp_allocator))
	testing.expect_value(t, len(out), 1)
	if len(out) == 1 {
		testing.expect_value(t, out[0].number, 7)
		testing.expect(t, out[0].open)
	}
	testing.expect(t, !issues_parse(transmute([]u8)string("not json"), &out, context.temp_allocator))
}

@(test)
game_log_head_and_quiet :: proc(t: ^testing.T) {
	noise := "ERROR: ld.so: object '~/.steam/steam/ubuntu12_32/gameoverlayrenderer.so' from LD_PRELOAD cannot be preloaded (wrong ELF class: ELFCLASS32): ignored."
	text := strings.concatenate({"ofl: run proton run game.exe\nofl: env WINEDEBUG=fixme-all\n", noise, "\nntsync: up and running.\n", noise, "\nerr:seh:fault\n"}, context.temp_allocator)
	testing.expect_value(t, log_quiet(text, context.temp_allocator), "ntsync: up and running.\nerr:seh:fault\n")
	dir :: "build/test_head"
	os.remove_all(dir)
	defer os.remove_all(dir)
	testing.expect(t, os.make_directory_all(dir) == nil)
	path :: dir + "/game.log"
	testing.expect(t, os.write_entire_file(path, transmute([]u8)text) == nil)
	testing.expect_value(t, log_head(path, context.temp_allocator), "ofl: run proton run game.exe\nofl: env WINEDEBUG=fixme-all")
	testing.expect(t, os.write_entire_file(path, transmute([]u8)string("no head\nofl: later\n")) == nil)
	testing.expect_value(t, log_head(path, context.temp_allocator), "")
	testing.expect_value(t, log_head(dir + "/none.log", context.temp_allocator), "")
}

@(test)
log_lines_and_rotation :: proc(t: ^testing.T) {
	testing.expect_value(t, last_lines("a\nb\nc\n", 2), "b\nc")
	testing.expect_value(t, last_lines("a\nb", 5), "a\nb")
	dir :: "build/test_log"
	os.remove_all(dir)
	defer os.remove_all(dir)
	testing.expect(t, os.make_directory_all(dir) == nil)
	path :: dir + "/ofl.log"
	big := make([]u8, LOG_MOST + 1, context.temp_allocator)
	testing.expect(t, os.write_entire_file(path, big) == nil)
	log_write(path, "first")
	testing.expect(t, os.is_file(path + ".1"))
	data, err := os.read_entire_file(path, context.temp_allocator)
	testing.expect(t, err == nil && strings.has_suffix(string(data), " first\n") && len(data) < 64)
	tail := file_tail(path + ".1", 10, context.temp_allocator)
	testing.expect_value(t, len(tail), 10)
}
