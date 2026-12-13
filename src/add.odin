package ofl

import "core:encoding/endian"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:thread"
import "core:time"
import "core:mem/virtual"

// Adding a game, as the original's "Add game" does: the user picks the
// game's folder; the folder is searched for the programs that may start
// the game and for the OnlineFix files; the user confirms the program,
// name and prefix; then the game is written to Games.ini and its banner
// and icon are fetched in the background.

SCAN_ENTRIES_MOST :: 50_000 // folder entries looked at in one search
SCAN_DEPTH_MOST :: 12 // folders deep the search goes
PICKS_MOST :: 64 // programs offered
FIXES_MOST :: 256 // OnlineFix files read
PE_HEAD_MOST :: 4096 // bytes of a program read to find its PE header
EXE_UP_MOST :: 2 // folders above a 32-bit program searched for its 64-bit build

// A file-name pattern, matched without regard to case: the name starts
// with head, ends with tail, and between them holds mid.
Name_Pattern :: struct {
	head, mid, tail: string,
}

// Programs that never start a game: installers, redistributables,
// crash reporters, editors and other launchers. From the original's
// checkAreCanListed.
@(rodata)
SKIP_NAMES := [?]Name_Pattern {
	{"vcredist", "", ".exe"},
	{"vc_redist", "", ".exe"},
	{"dxsetup.exe", "", ""},
	{"directx", "setup", ".exe"},
	{"dxwebsetup.exe", "", ""},
	{"dotnet", "setup", ".exe"},
	{"ndp", "kb", ".exe"},
	{"install", "", ".exe"},
	{"uninstall", "", ".exe"},
	{"unins", "", ".exe"},
	{"updater", "", ".exe"},
	{"patch", "", ".exe"},
	{"steam.exe", "", ""},
	{"origin", "", ".exe"},
	{"uplay", "", ".exe"},
	{"epicgames", "", ".exe"},
	{"gog", "", ".exe"},
	{"unitycrashhandler", "", ""},
	{"unitybugreporter", "", ""},
	{"winpixeventruntime", "", ""},
	{"monodistribution", "", ""},
	{"ue4", "prereq", ""},
	{"crashreportclient", "", ""},
	{"bugreporter", "", ""},
	{"sandbox", "", ""},
	{"editor", "", ""},
	{"config", "", ""},
	{"settings", "", ""},
	{"options", "", ""},
	{"benchmark", "", ""},
	{"profil", "", ""},
	{"crashpad_handler.exe", "", ""},
}

// The files of a crack the original reads: its DLLs, the lists of DLLs
// to override, its ini and the Photon launcher's data. From parseDlls.
@(rodata)
FIX_NAMES := [?]Name_Pattern {
	{"emp.dll", "", ""},
	{"custom.dll", "", ""},
	{"win", "", ".dll"},
	{"online", "", ".dll"},
	{"online", "", ".ini"},
	{"online", "", ".json"},
	{"steam", "", ".dll"},
	{"steam", "", ".ini"},
	{"steam", "", ".json"},
	{"eos", "", ".dll"},
	{"epicfix", "", ".dll"},
	{"winmm.txt", "", ""},
	{"dlllist.txt", "", ""},
	{"launch_data.of", "", ""},
}

// Folders the search does not enter: a Wine prefix's drive and its
// links to the whole file system, which made the original's search
// endless (issue #37), and the folders a fix repair keeps its files in.
@(rodata)
SKIP_DIRS := [?]string{"drive_c", "dosdevices", "pfx", REPAIR_DIR, BACKUP_DIR}

// name is lower case.
name_matches :: proc(name: string, p: Name_Pattern) -> bool {
	if len(name) < len(p.head) + len(p.tail) {
		return false
	}
	if !strings.has_prefix(name, p.head) || !strings.has_suffix(name, p.tail) {
		return false
	}
	return p.mid == "" || strings.contains(name[len(p.head):len(name) - len(p.tail)], p.mid)
}

name_matches_any :: proc(name: string, patterns: []Name_Pattern) -> bool {
	for p in patterns {
		if name_matches(name, p) {
			return true
		}
	}
	return false
}

// A program the user may pick to start the game: an .exe, .vbs or .bat
// not on the skip list. name is lower case.
program_ok :: proc(name: string) -> bool {
	ext := strings.has_suffix(name, ".exe") || strings.has_suffix(name, ".vbs") || strings.has_suffix(name, ".bat")
	return ext && !name_matches_any(name, SKIP_NAMES[:])
}

// A Windows program's machine, from its PE header.
Pe_Arch :: enum u8 {
	Unknown, // not a PE program (a script, an archive) or unreadable
	X86,
	X64,
}

// The machine of the program at path.
pe_arch :: proc(path: string) -> Pe_Arch {
	f, err := os.open(path)
	if err != nil {
		return .Unknown
	}
	defer os.close(f)
	head: [PE_HEAD_MOST]u8
	n, _ := os.read(f, head[:])
	return pe_arch_of(head[:max(n, 0)])
}

// Where a program's PE header starts in its first bytes: the MZ header
// points at the PE signature. ok only when the signature and the need
// bytes from it are all in head.
pe_header :: proc(head: []u8, need: int) -> (at: int, ok: bool) {
	if len(head) < 0x40 || head[0] != 'M' || head[1] != 'Z' {
		return
	}
	at = int(endian.unchecked_get_u32le(head[0x3C:]))
	if at + max(need, 4) > len(head) || string(head[at:at + 4]) != "PE\x00\x00" {
		return
	}
	return at, true
}

// The machine named by a program's first bytes: the machine field
// follows the PE signature.
pe_arch_of :: proc(head: []u8) -> Pe_Arch {
	at, ok := pe_header(head, 6)
	if !ok {
		return .Unknown
	}
	switch endian.unchecked_get_u16le(head[at + 4:]) {
	case 0x014c:
		return .X86
	case 0x8664:
		return .X64
	}
	return .Unknown
}

// The 64-bit build of a 32-bit program: one of the same name in a folder
// above it, up to EXE_UP_MOST levels. Door Kickers 2 ships a 32-bit
// fallback in runtime_win32 whose OnlineFix.dll fails to start
// ("Initialization error 1"), beside the 64-bit game. "" when there is
// none or the program is not 32-bit.
exe_wider :: proc(exe: string, allocator := context.allocator) -> string {
	if pe_arch(exe) != .X86 {
		return ""
	}
	name := filepath.base(exe)
	dir := filepath.dir(exe)
	for _ in 0 ..< EXE_UP_MOST {
		up := filepath.dir(dir)
		if up == dir {
			break
		}
		dir = up
		candidate := path_join({dir, name}, context.temp_allocator)
		if pe_arch(candidate) == .X64 {
			return strings.clone(candidate, allocator)
		}
	}
	return ""
}

// What a search of a game folder found: full paths, made with the
// allocator given to scan_folder.
Scan :: struct {
	programs: [dynamic]string,
	arches:   [dynamic]Pe_Arch, // each program's machine, by index
	fixes:    [dynamic]string,
	newton:   string, // the first Newtonsoft.Json.dll, for photon_patch
	cut:      bool, // the search stopped at a limit
}

// Searches the folder and those under it, not following links.
scan_folder :: proc(root: string, allocator := context.allocator) -> (sc: Scan) {
	Dir :: struct {
		path:  string,
		depth: int,
	}
	sc.programs = make([dynamic]string, allocator)
	sc.fixes = make([dynamic]string, allocator)
	stack := make([dynamic]Dir, context.temp_allocator)
	append(&stack, Dir{root, 0})
	seen := 0
	for len(stack) > 0 && seen < SCAN_ENTRIES_MOST {
		d := pop(&stack)
		infos, err := os.read_directory_by_path(d.path, DIRS_MOST, context.temp_allocator)
		if err != nil {
			continue
		}
		for fi in infos {
			seen += 1
			lower := strings.to_lower(fi.name, context.temp_allocator)
			#partial switch fi.type {
			case .Directory:
				if d.depth + 1 < SCAN_DEPTH_MOST && !slice.contains(SKIP_DIRS[:], lower) {
					append(&stack, Dir{fi.fullpath, d.depth + 1})
				} else {
					sc.cut ||= d.depth + 1 >= SCAN_DEPTH_MOST
				}
			case .Regular:
				scan_file(&sc, fi.fullpath, lower, allocator)
			}
		}
	}
	sc.cut ||= len(stack) > 0
	slice.sort_by(sc.programs[:], program_before)
	sc.arches = make([dynamic]Pe_Arch, len(sc.programs), allocator)
	for p, i in sc.programs {
		sc.arches[i] = pe_arch(p)
	}
	return
}

@(private = "file")
scan_file :: proc(sc: ^Scan, path, lower: string, allocator := context.allocator) {
	// The original passes over the archives OnlineFix ships in a "Fix
	// Repair" folder: they hold the crack again, not the game.
	archive := archive_ok(lower) && filepath.base(filepath.dir(path)) != "Fix Repair"
	if program_ok(lower) || archive {
		if len(sc.programs) < PICKS_MOST {
			append(&sc.programs, strings.clone(path, allocator))
		} else {
			sc.cut = true
		}
	}
	if lower == "newtonsoft.json.dll" && sc.newton == "" {
		sc.newton = strings.clone(path, allocator)
	}
	if name_matches_any(lower, FIX_NAMES[:]) {
		if len(sc.fixes) < FIXES_MOST {
			append(&sc.fixes, strings.clone(path, allocator))
		} else {
			sc.cut = true
		}
	}
}

// Shallow programs first, then by path.
program_before :: proc(a, b: string) -> bool {
	da, db := strings.count(a, "/"), strings.count(b, "/")
	return da < db if da != db else a < b
}

// The program to offer first, as the original picks one: the EOS
// launcher, a Photon Launcher.exe beside its onlinefix.json, else the
// first found; a 32-bit pick gives way to its 64-bit build when that is
// listed too (see exe_wider).
program_auto :: proc(programs: []string) -> int {
	assert(len(programs) > 0)
	pick := 0
	for p, i in programs {
		name := strings.to_lower(filepath.base(p), context.temp_allocator)
		if name == "eosauthlauncher.exe" {
			pick = i
			break
		}
		if name == "launcher.exe" && os.is_file(path_join({filepath.dir(p), "onlinefix.json"}, context.temp_allocator)) {
			pick = i
			break
		}
	}
	if wide := exe_wider(programs[pick], context.temp_allocator); wide != "" {
		if i, found := slice.linear_search(programs, wide); found {
			return i
		}
	}
	return pick
}

// The name the original gives a game: the program's name, or its
// folder's name when the program is a launcher.
program_game_name :: proc(program: string) -> string {
	stem := filepath.stem(program)
	if strings.contains(strings.to_lower(stem, context.temp_allocator), "launcher") {
		return filepath.base(filepath.dir(program))
	}
	return stem
}

// What the crack's files say about the game.
Fix :: struct {
	overrides: string, // WINEDLLOVERRIDES, "a=n;b=n,b"
	real_id:   string, // the game's Steam app ID
	fake_id:   string, // the app ID the crack poses as
	fix_path:  string, // the folder of steamfix*.dll
}

// Reads the crack's files as the original's parseDlls does, patching
// onlinefix.ini and steamfix.ini as it does. Strings are made with the
// allocator.
fix_read :: proc(files: []string, allocator := context.allocator) -> (fix: Fix) {
	b := strings.builder_make(context.temp_allocator)
	for path in files {
		name := strings.to_lower(filepath.base(path), context.temp_allocator)
		switch {
		case name == "winmm.txt" || name == "dlllist.txt":
			fix_list(&b, path)
			continue
		case name == "onlinefix.ini" || name == "steamfix.ini":
			fix_ini(&fix, path, name == "steamfix.ini", allocator)
			continue
		case strings.has_prefix(name, "launch_data.of") || name == "onlinefix.json":
			continue // the Photon launcher's patch is not ported
		case strings.has_prefix(name, "steamfix") && strings.has_suffix(name, ".dll"):
			fix.fix_path = strings.clone(filepath.dir(path), allocator)
		}
		fix_add(&b, filepath.stem(name), strings.has_prefix(name, "win") && strings.has_suffix(name, ".dll"))
	}
	fix.overrides = strings.clone(strings.trim_suffix(strings.to_string(b), ";"), allocator)
	return
}

// Adds "dll=n;" ("dll=n,b;" when native then builtin) unless the DLL is
// in the list already.
@(private = "file")
fix_add :: proc(b: ^strings.Builder, dll: string, builtin_too: bool) {
	have := strings.to_string(b^)
	for part in strings.split_iterator(&have, ";") {
		if eq := strings.index_byte(part, '='); eq >= 0 && part[:eq] == dll {
			return
		}
	}
	fmt.sbprintf(b, "%s=%s;", dll, builtin_too ? "n,b" : "n")
}

// winmm.txt and dlllist.txt: one DLL path a line.
@(private = "file")
fix_list :: proc(b: ^strings.Builder, path: string) {
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil {
		return
	}
	text := string(data)
	for line in strings.split_lines_iterator(&text) {
		l := strings.to_lower(strings.trim_space(line), context.temp_allocator)
		if !strings.has_suffix(l, ".dll") {
			continue
		}
		l, _ = strings.replace_all(l, "\\", "/", context.temp_allocator)
		fix_add(b, filepath.stem(l), false)
	}
}

// The crack's ini: the app IDs. A FreeTP steamfix.ini is given the
// [OnlineFix Linux] section the launcher's build of it reads, and the
// crack's extra protection, which breaks under Wine, is turned off.
@(private = "file")
fix_ini :: proc(fix: ^Fix, path: string, steamfix: bool, allocator := context.allocator) {
	ini, err := ini_load(path)
	defer ini_destroy(&ini)
	if err != nil {
		return
	}
	main := ini_find(&ini, "Main")
	linux := ini_find(&ini, "OnlineFix Linux")
	real, fake: string
	if linux >= 0 {
		real, _ = ini_get(&ini, linux, "RealAppId")
	}
	if main >= 0 {
		if real == "" {
			real, _ = ini_get(&ini, main, "RealAppId")
		}
		fake, _ = ini_get(&ini, main, "FakeAppId")
	}
	fix.real_id = strings.clone(real, allocator)
	fix.fake_id = strings.clone(fake, allocator)
	changed := false
	if steamfix && linux < 0 {
		ini_set(&ini, ini_section(&ini, "Main"), "RealAppId", fake)
		ini_set(&ini, ini_section(&ini, "OnlineFix Linux"), "RealAppId", real)
		changed = true
	}
	if misc := ini_find(&ini, "Misc"); misc >= 0 {
		if v, ok := ini_get(&ini, misc, "ExtraProtection"); ok && v != "" {
			ini_set(&ini, misc, "ExtraProtection", "false")
			changed = true
		}
	}
	if changed {
		_ = ini_save(&ini)
	}
}

// A folder of the launcher's, as the original's getBasePathFor gives it:
// Launcher.ini's <what>Path, or the launcher's own folder under
// ~/.local/share.
launcher_base :: proc(w: ^Window, what: string, allocator := context.allocator) -> string {
	if s := ini_find(w.launcher, "User Settings"); s >= 0 {
		if v, ok := ini_get(w.launcher, s, fmt.tprintf("%sPath", what)); ok && v != "" {
			return strings.clone(v, allocator)
		}
	}
	return path_join({w.paths.home, ".local/share/OnlineFix Linux Launcher", what}, allocator)
}

// The folder new prefixes go in.
prefixes_base :: proc(w: ^Window, allocator := context.allocator) -> string {
	return launcher_base(w, "prefixes", allocator)
}

// Launcher.ini key: new games get one prefix, prefixes/Shared, in place
// of one named after each game (upstream issue #69).
SHARED_PREFIX_KEY :: "sharedPrefix"
SHARED_PREFIX_NAME :: "Shared"

shared_prefix_on :: proc(w: ^Window) -> bool {
	s := ini_find(w.launcher, "User Settings")
	return s >= 0 && ini_bool(w.launcher, s, SHARED_PREFIX_KEY)
}

// The Proton build new games get: the launcher's default, else the
// newest GE-Proton.
proton_default :: proc(w: ^Window) -> string {
	return w.paths.default_proton if w.paths.default_proton != "" else PROTON_LATEST
}

// Where the game picked comes from: a folder it is in already, an
// archive to unpack, or an installer to run (see install.odin).
Add_Source :: enum {
	Folder,
	Archive,
	Installer,
}

// The folder being added and what its search found.
Adding :: struct {
	arena:     virtual.Arena, // every string and array below lives here
	folder:    string,
	scan:      Scan,
	pick:      int, // the program chosen, in scan.programs
	source:    Add_Source, // of the program chosen
	last_name: string, // the name the prefix and install folder follow
	clean:     bool, // remove the archive or installer once the game is added
	clean_dir: string, // the installer's folder, removed once the game is added
	unpack:    Unpack, // see install.odin
	search:    ^thread.Thread, // the search of folder, until add_watch takes it
	searched:  bool, // set by the search's thread once scan is filled
	pending:   bool, // searched or being searched; add_watch has not taken it
	// The program or archive dropped, picked when found; not in the
	// arena, which the search's thread has.
	prefer:     [DIALOG_PATH_MOST]u8,
	prefer_len: int,
}

// While the search's thread runs it alone uses the arena, folder and
// scan; this waits for it first.
adding_clear :: proc(a: ^Adding) {
	add_search_join(a)
	virtual.arena_destroy(&a.arena)
	a^ = {}
}

// Starts searching folder on a thread of its own, so a slow or large
// folder does not stop the window from drawing. Without a thread the
// search runs here, and is done on return.
add_search_start :: proc(a: ^Adding, folder: string) {
	adding_clear(a)
	a.folder = strings.clone(folder, virtual.arena_allocator(&a.arena))
	a.pending = true
	a.search = thread.create_and_start_with_poly_data(a, add_search)
	if a.search == nil {
		add_search(a)
	}
}

@(private = "file")
add_search :: proc(a: ^Adding) {
	a.scan = scan_folder(a.folder, virtual.arena_allocator(&a.arena))
	sync.atomic_store(&a.searched, true)
}

// True once the search has ended, its thread then freed.
add_search_done :: proc(a: ^Adding) -> bool {
	if !sync.atomic_load(&a.searched) {
		return false
	}
	add_search_join(a)
	return true
}

@(private = "file")
add_search_join :: proc(a: ^Adding) {
	if a.search != nil {
		thread.join(a.search)
		thread.destroy(a.search)
		a.search = nil
	}
}


@(private = "file")
SEARCHING :: "Searching the folder..."

// Starts searching the folder the user picked; add_watch opens the Add
// form once the search ends.
add_begin :: proc(w: ^Window, folder: string) {
	a := &w.adding
	if a.unpack.busy {
		toast(w, "Wait until the game being unpacked or installed is added.")
		return
	}
	if a.pending {
		toast(w, "A folder is being searched; wait until it is done.")
		return
	}
	add_search_start(a, folder)
	add_watch(w)
}

// A folder, program or archive dropped on the window: its folder is
// searched as one picked with Add game is, and a file dropped is the
// pick when the search finds it.
add_dropped :: proc(w: ^Window, path: string) {
	if w.form.kind != .None {
		toast(w, "Close the open form first.")
		return
	}
	if os.is_dir(path) {
		add_begin(w, path)
		return
	}
	add_begin(w, filepath.dir(path))
	if a := &w.adding; a.pending && len(path) <= len(a.prefer) {
		a.prefer_len = copy(a.prefer[:], path)
	}
}

// Each frame: once the folder's search ends, the Add form opens with
// what it found.
add_watch :: proc(w: ^Window) {
	a := &w.adding
	if !a.pending {
		return
	}
	if !add_search_done(a) {
		toast_quiet(w, SEARCHING)
		return
	}
	a.pending = false
	if toast_text(w) == tr(SEARCHING) {
		w.toast_until = time.now()
	}
	if len(a.scan.programs) == 0 {
		toast(w, "No program that starts a game was found in that folder.")
		return
	}
	if a.scan.cut {
		toast(w, "The folder is large; only part of it was searched.")
	}
	pick := program_auto(a.scan.programs[:])
	prefer := string(a.prefer[:a.prefer_len])
	if i, found := slice.linear_search(a.scan.programs[:], prefer); found && prefer != "" {
		pick = i
	}
	form_open_add(w)
	add_pick(w, pick)
	// A game added before from this folder is named, so it is not added
	// twice by mistake; adding it again stays allowed.
	for name, s in w.games.sections {
		exe, _ := ini_get(w.games, s, "executable")
		if exe != "" && strings.has_prefix(exe, a.folder) && (len(exe) == len(a.folder) || exe[len(a.folder)] == '/') {
			toast(w, "%s is already in the list from this folder.", name)
			break
		}
	}
}

// Chooses the program, and with it the name, prefix and install folder
// offered. An archive's contents are listed.
add_pick :: proc(w: ^Window, i: int) {
	a := &w.adding
	assert(i >= 0 && i < len(a.scan.programs))
	a.pick = i
	program := a.scan.programs[i]
	a.source = add_source(program)
	name: string
	switch a.source {
	case .Folder:
		name = program_game_name(program)
	case .Archive:
		name = archive_game_name(program)
		archive_list(w)
	case .Installer:
		name = filepath.base(filepath.dir(program))
	}
	add_name_set(w, name)
}

// Puts name in the form with the prefix and install folder named after it.
add_name_set :: proc(w: ^Window, name: string) {
	f := &w.form
	field_set(&f.fields[.Name], name)
	pfx := SHARED_PREFIX_NAME if shared_prefix_on(w) else name
	field_set(&f.fields[.Prefix], path_join({prefixes_base(w, context.temp_allocator), pfx}, context.temp_allocator))
	field_set(&f.fields[.Install_To], path_join({launcher_base(w, "installs", context.temp_allocator), name}, context.temp_allocator))
	w.adding.last_name = strings.clone(name, virtual.arena_allocator(&w.adding.arena))
}

// Called each frame of the Add form: once the name is changed, the
// prefix and install folder still named after the old name follow it,
// as in the original's doGameNameKeyUp.
add_name_follow :: proc(w: ^Window) {
	a := &w.adding
	f := &w.form
	name := field_text(&f.fields[.Name])
	if name == a.last_name {
		return
	}
	bases := [2]string{prefixes_base(w, context.temp_allocator), launcher_base(w, "installs", context.temp_allocator)}
	kinds := [2]Field_Kind{.Prefix, .Install_To}
	for k, i in kinds {
		if field_text(&f.fields[k]) == path_join({bases[i], a.last_name}, context.temp_allocator) {
			field_set(&f.fields[k], path_join({bases[i], name}, context.temp_allocator))
		}
	}
	a.last_name = strings.clone(name, virtual.arena_allocator(&a.arena))
}

// Where the program comes from: a .rar is unpacked; an .exe beside
// .ftp files is an installer (the original's checkAreInstallPossible).
add_source :: proc(program: string) -> Add_Source {
	lower := strings.to_lower(filepath.base(program), context.temp_allocator)
	if strings.has_suffix(lower, ".rar") {
		return .Archive
	}
	if !strings.has_suffix(lower, ".exe") {
		return .Folder
	}
	infos, err := os.read_directory_by_path(filepath.dir(program), DIRS_MOST, context.temp_allocator)
	if err != nil {
		return .Folder
	}
	for fi in infos {
		if fi.type == .Regular && strings.has_suffix(strings.to_lower(fi.name, context.temp_allocator), ".ftp") {
			return .Installer
		}
	}
	return .Folder
}

// Program i as shown: its path inside the game's folder, with its
// machine when it is a PE program.
add_shown :: proc(a: ^Adding, i: int) -> string {
	assert(i >= 0 && i < len(a.scan.programs))
	shown := strings.trim_prefix(strings.trim_prefix(a.scan.programs[i], a.folder), "/")
	switch a.scan.arches[i] {
	case .X86:
		return fmt.tprintf("%s (%s)", shown, tr("32-bit"))
	case .X64:
		return fmt.tprintf("%s (%s)", shown, tr("64-bit"))
	case .Unknown:
	}
	return shown
}

// The Add form's Add button. A game in a folder is written to Games.ini
// at once; an archive is unpacked or an installer run first. False, and
// nothing done, when the form's values cannot be used.
add_write :: proc(w: ^Window) -> bool {
	a := &w.adding
	f := &w.form
	name := strings.trim_space(field_text(&f.fields[.Name]))
	prefix := strings.trim_space(field_text(&f.fields[.Prefix]))
	if !ini_name_ok(name) || ini_find(w.games, name) >= 0 {
		toast(w, "\"%s\" cannot be the name: it is empty, has a bracket, or another game has it.", name)
		return false
	}
	if !filepath.is_abs(prefix) {
		toast(w, "The prefix must be a full path.")
		return false
	}
	proton := field_text(&f.fields[.Proton])
	if a.source != .Folder {
		return unpack_start(w, name, prefix, proton)
	}
	program := a.scan.programs[a.pick]
	// The original could store the folder twice over as the program
	// (issue #66); only a file that is there is written.
	if !os.is_file(program) {
		toast(w, "%s is not a file.", program)
		return false
	}
	add_save(w, {name, prefix, proton, program, a.folder}, a.scan.fixes[:], a.scan.newton)
	installer_clean(w, a.clean_dir, {a.folder, prefix})
	adding_clear(a)
	return true
}

// A game to write to Games.ini.
New_Game :: struct {
	name, prefix, proton, program, folder: string,
}

// Writes the game as the original's doAddGameAction does, then fetches
// its pictures. fixes are the crack's files in the game's folder.
add_save :: proc(w: ^Window, g: New_Game, fixes: []string, newton: string) {
	fix := fix_read(fixes, context.temp_allocator)
	photon_patch(fixes, newton)
	proton := g.proton if g.proton != "" else proton_default(w)
	pdir := proton_dir(w.paths, proton, w.installed, context.temp_allocator)
	s := ini_section(w.games, g.name)
	ini_set(w.games, s, "overrides", fix.overrides)
	ini_set(w.games, s, "executable", g.program)
	ini_set(w.games, s, "mainPath", g.folder)
	ini_set(w.games, s, "prefixPath", g.prefix)
	ini_set(w.games, s, "proton", proton)
	ls := ini_find(w.launcher, "User Settings")
	umu := ls >= 0 && ini_bool(w.launcher, ls, UMU_KEY)
	no_runtime := umu || (ls >= 0 && ini_bool(w.launcher, ls, NO_RUNTIME_KEY))
	ini_set_bool(w.games, s, "steamRuntime", !no_runtime && pdir != "" && runtime_find(w.paths.steam, pdir, context.temp_allocator) != "")
	// The overlay starts off when Steam is not found or not running.
	overlay := !(ls >= 0 && ini_bool(w.launcher, ls, NO_OVERLAY_KEY)) && overlay_ready(w.paths.steam)
	ini_set_bool(w.games, s, "steamOverlay", overlay)
	ini_set_bool(w.games, s, "umu", umu)
	ini_set_bool(w.games, s, "umuNoFixes", ls >= 0 && ini_bool(w.launcher, ls, "gamesUmuNoFixes"))
	ini_set_bool(w.games, s, "wined3d", ls >= 0 && ini_bool(w.launcher, ls, "gamesUsesWined3d"))
	ini_set_bool(w.games, s, "nativeWayland", ls >= 0 && ini_bool(w.launcher, ls, "gamesUsesWayland"))
	add_ids(w, s, fix)
	add_fetch(w, s, g.program, fix.real_id)
	if err := ini_save(w.games); err != nil {
		toast(w, "Games.ini cannot be saved: %v", err)
	} else if !fix_warn(w, g.name, fixes, fix.overrides) {
		toast(w, "%s was added.", g.name)
	}
	looks_drop(w)
}

add_ids :: proc(w: ^Window, s: int, fix: Fix) {
	if fix.fake_id != "" {
		ini_set(w.games, s, "fakeSteamID", fix.fake_id)
	}
	if fix.real_id != "" {
		ini_set(w.games, s, "steamID", fix.real_id)
	}
	if fix.fix_path != "" {
		ini_set(w.games, s, "fixPath", fix.fix_path)
	}
}

// The new game's banner and icon, fetched in the background: from Steam
// by its app ID unless the launcher is told not to, else the icon is
// taken from the program. See steam_art.odin.
@(private = "file")
add_fetch :: proc(w: ^Window, s: int, program, real_id: string) {
	id := steam_id_valid(real_id) && steam_art_on(w) ? real_id : ""
	key := id != "" ? id : fmt.tprintf("%d", time.to_unix_nanoseconds(time.now()))
	banner, icon := steam_art_paths(w, key)
	if id != "" {
		ini_set(w.games, s, "banner", banner)
	}
	ini_set(w.games, s, "icon", icon)
	steam_art_start(w, program, id, banner, icon)
}

// The Newtonsoft.Json the original ships for the Photon launcher patch.
@(private = "file")
NEWTONSOFT_DLL :: #load("../assets/newtonsoft/Newtonsoft.Json.dll")

// The original's Photon launcher patch: OnlineFix's Launcher.exe beside
// launch_data.of* or onlinefix.json needs Newtonsoft.Json.dll, which
// some releases leave out. The game's own copy is linked in when it has
// one, else the bundled one is written. Returns how many folders were
// patched.
photon_patch :: proc(fixes: []string, newton: string) -> int {
	patched := 0
	for fix in fixes {
		name := strings.to_lower(filepath.base(fix), context.temp_allocator)
		if !strings.has_prefix(name, "launch_data.of") && name != "onlinefix.json" {
			continue
		}
		dir := filepath.dir(fix)
		dll := path_join({dir, "Newtonsoft.Json.dll"}, context.temp_allocator)
		if !os.is_file(path_join({dir, "Launcher.exe"}, context.temp_allocator)) || os.exists(dll) {
			continue
		}
		err: os.Error
		if newton != "" {
			err = os.symlink(newton, dll)
		} else {
			err = os.write_entire_file(dll, NEWTONSOFT_DLL)
		}
		if err == nil {
			patched += 1
		}
	}
	return patched
}
