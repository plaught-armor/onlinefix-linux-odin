package ofl

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "core:mem/virtual"

// Adding a game that comes packed, as the original's newGameConfigurator
// does: a .rar archive is listed with unrar, the user picks the program
// inside it, and the archive is unpacked into the install folder before
// the game is written; an installer (an .exe beside .ftp files) is run
// with Proton into the install folder, and the Add form opens again on
// what it installed.

// The password OnlineFix puts on its archives; tried after none.
ARCHIVE_PASSWORD :: "online-fix.me"

// Unpacks the archive $1 into the folder $2, trying the passwords that
// follow in turn ("-" is none). unrar ends with 3 or 11 on a wrong
// password; any other failure ends the script.
UNPACK_SCRIPT :: `
archive=$1 dest=$2
shift 2
mkdir -p -- "$dest" && cd -- "$dest" || exit 1
for p; do
	[ -n "$p" ] || continue
	unrar x -o+ -y "-p$p" -- "$archive"
	s=$?
	[ $s -eq 3 ] || [ $s -eq 11 ] || exit $s
done
exit 11
`

// Runs the installers that follow $2 with the Proton $1, into the folder
// $2, as the original's ftpInstaller does: Inno Setup's silent install,
// its folder given as a Wine path. STEAM_COMPAT_DATA_PATH is the prefix.
INSTALL_SCRIPT :: `
proton=$1 dest=$2
shift 2
mkdir -p -- "$STEAM_COMPAT_DATA_PATH" "$dest" || exit 1
win="Z:$(printf '%s' "$dest" | tr / '\\')"
for exe; do
	[ -n "$exe" ] || continue
	cd -- "$(dirname -- "$exe")" || exit 1
	"$proton" run "$exe" "/DIR=$win" /TASKS= /SILENT || exit $?
done
`

// The archive or installer being added. Strings live in the Adding arena.
Unpack :: struct {
	inner:       [dynamic]string, // the archive's programs, paths inside it
	root:        string, // the archive's one top folder, or ""
	pick:        int, // the program chosen, in inner
	password:    string, // the one the archive was listed with
	locked:      bool, // the archive needs a password not yet given
	// Set from Add until the helper ends:
	busy:        bool,
	game:        New_Game,
	dest:        string, // the install folder
	made_dest:   bool, // dest was absent or empty: what is in it is ours
	made_prefix: bool, // the prefix was absent: a failed install removes it
}

// An archive the user may pick: a .rar, or the first part of a
// .partN.rar set (unrar reads the other parts itself). name is lower case.
archive_ok :: proc(name: string) -> bool {
	if !strings.has_suffix(name, ".rar") {
		return false
	}
	_, part := archive_part(name)
	return part <= 1
}

// The name without .rar, and the number of its .partN, or 0.
archive_part :: proc(name: string) -> (stem: string, part: int) {
	stem = name[:len(name) - len(".rar")] if strings.has_suffix(strings.to_lower(name, context.temp_allocator), ".rar") else name
	dot := strings.last_index(strings.to_lower(stem, context.temp_allocator), ".part")
	if dot < 0 {
		return
	}
	digits := stem[dot + len(".part"):]
	if digits == "" || len(digits) > 4 || strings.trim_left(digits, "0123456789") != "" {
		return
	}
	for c in digits {
		part = part * 10 + int(c - '0')
	}
	return stem[:dot], part
}

// The game's name the original gives an archive: its file name, without
// .rar or .partN.
archive_game_name :: proc(archive: string) -> string {
	stem, _ := archive_part(filepath.base(archive))
	return stem
}

// What `unrar lb` printed: the programs in the archive, by their paths
// inside it, and the one folder everything is in, if there is one.
listing_read :: proc(text: string, allocator := context.allocator) -> (programs: [dynamic]string, root: string) {
	programs = make([dynamic]string, allocator)
	top := ""
	one, under := true, false
	rest := text
	for n := 0; n < SCAN_ENTRIES_MOST; n += 1 {
		line := strings.split_lines_iterator(&rest) or_break
		entry := strings.trim_left(strings.trim_right(line, "\r"), "/")
		if entry == "" || path_climbs(entry) {
			continue
		}
		slash := strings.index_byte(entry, '/')
		first := entry if slash < 0 else entry[:slash]
		if top == "" {
			top = first
		}
		one &&= first == top
		under ||= slash >= 0
		lower := strings.to_lower(filepath.base(entry), context.temp_allocator)
		if program_ok(lower) && len(programs) < PICKS_MOST {
			append(&programs, strings.clone(entry, allocator))
		}
	}
	slice.sort_by(programs[:], program_before)
	if one && under {
		root = strings.clone(top, allocator)
	}
	return
}

// True when a path inside an archive has a ".." step out of it.
path_climbs :: proc(entry: string) -> bool {
	rest := entry
	for step in strings.split_iterator(&rest, "/") {
		if step == ".." {
			return true
		}
	}
	return false
}

// Lists the archive with `unrar lb`, trying the password typed, none and
// OnlineFix's in turn, as the original's RarExtractor does. password is
// the one that worked, "-" for none, or "" when none did; then said is
// unrar's complaint.
rar_list :: proc(archive, typed: string, allocator := context.allocator) -> (out, password, said: string, err: os.Error) {
	tries := [3]string{typed, "-", ARCHIVE_PASSWORD}
	for p in tries {
		if p == "" {
			continue
		}
		cmd := []string{"unrar", "lb", fmt.tprintf("-p%s", p), "-y", "--", archive}
		state, stdout, errs, e := os.process_exec({command = cmd}, context.temp_allocator)
		if e != nil {
			return "", "", "", e
		}
		if state.exit_code == 0 {
			return strings.clone(string(stdout), allocator), strings.clone(p, allocator), "", nil
		}
		said = strings.clone(strings.trim_space(string(errs)), allocator)
	}
	return
}

// Lists the archive picked.
archive_list :: proc(w: ^Window) {
	a := &w.adding
	u := &a.unpack
	alloc := virtual.arena_allocator(&a.arena)
	archive := a.scan.programs[a.pick]
	u.inner, u.root, u.pick, u.locked = nil, "", 0, false
	typed := strings.trim_space(field_text(&w.form.fields[.Password]))
	out, password, said, err := rar_list(archive, typed, context.temp_allocator)
	if err != nil {
		toast(w, "unrar cannot be started (%v); install unrar to add archives.", err)
		return
	}
	if password != "" {
		u.password = strings.clone(password, alloc)
		u.inner, u.root = listing_read(out, alloc)
		switch {
		case len(u.inner) > 0:
		case listing_has_fix(out):
			toast(w, "%s holds only a crack: apply it to its game from the game's Folders menu.", filepath.base(archive))
		case:
			toast(w, "No program that starts a game is in %s.", filepath.base(archive))
		}
		return
	}
	u.locked = strings.contains(strings.to_lower(said, context.temp_allocator), "password")
	if u.locked {
		toast_quiet(w, "%s needs a password: type it and press Open.", filepath.base(archive))
	} else {
		toast(w, "%s cannot be read: %s", filepath.base(archive), said)
	}
}

// What is at path: nothing, or an empty folder, counts as empty.
@(private = "file")
folder_empty :: proc(path: string) -> bool {
	if !os.exists(path) {
		return true
	}
	infos, err := os.read_directory_by_path(path, 1, context.temp_allocator)
	return err == nil && len(infos) == 0
}

// Starts unpacking or installing the game the Add form describes.
unpack_start :: proc(w: ^Window, name, prefix, proton: string) -> bool {
	a := &w.adding
	u := &a.unpack
	assert(a.source != .Folder && !u.busy)
	dest := strings.trim_space(field_text(&w.form.fields[.Install_To]))
	if !filepath.is_abs(dest) {
		toast(w, "The install folder must be a full path.")
		return false
	}
	// Only an installer may go into a folder with files in it.
	empty := folder_empty(dest)
	if a.source == .Archive && !empty {
		toast(w, "%s must be an empty folder.", dest)
		return false
	}
	if a.source == .Archive && len(u.inner) == 0 {
		toast(w, "No program that starts a game was found in the archive.")
		return false
	}
	alloc := virtual.arena_allocator(&a.arena)
	u.game = {strings.clone(name, alloc), strings.clone(prefix, alloc), strings.clone(proton, alloc), "", ""}
	u.dest = strings.clone(dest, alloc)
	u.made_dest, u.made_prefix = empty, !os.exists(prefix)
	origin := a.scan.programs[a.pick]
	if a.source == .Archive {
		argv := []string{"sh", "-c", UNPACK_SCRIPT, "ofl-unpack", origin, dest, u.password, ARCHIVE_PASSWORD, "-"}
		u.busy = helper_start(w, argv, kind = .Unpack)
		if u.busy {
			toast(w, "Unpacking %s into %s…", filepath.base(origin), dest)
		}
		return u.busy
	}
	pdir := proton_dir(w.paths, proton if proton != "" else proton_default(w), w.installed, context.temp_allocator)
	if pdir == "" {
		toast(w, "%s", tr(START_ERROR_TEXT[.No_Proton]))
		return false
	}
	then := strings.trim_space(field_text(&w.form.fields[.Then_Run]))
	if then != "" && !os.is_file(then) {
		toast(w, "%s is not a file.", then)
		return false
	}
	env := []string{fmt.tprintf("STEAM_COMPAT_DATA_PATH=%s", prefix), fmt.tprintf("STEAM_COMPAT_CLIENT_INSTALL_PATH=%s", w.paths.steam)}
	argv := []string{"sh", "-c", INSTALL_SCRIPT, "ofl-install", path_join({pdir, "proton"}, context.temp_allocator), dest, origin, then}
	u.busy = helper_start(w, argv, env, kind = .Install)
	if u.busy {
		toast(w, "Installing %s into %s…", name, dest)
	}
	return u.busy
}

// Called when the archive's helper ends: the game is written with its
// program inside the folder unpacked, or what was unpacked is removed.
unpack_done :: proc(w: ^Window, ok: bool) {
	a := &w.adding
	u := &a.unpack
	if !u.busy {
		return
	}
	u.busy = false
	defer adding_clear(a)
	archive := a.scan.programs[a.pick]
	if !ok {
		toast(w, "%s could not be unpacked.", filepath.base(archive))
		if u.made_dest {
			_ = tree_remove(u.dest)
		}
		return
	}
	g := u.game
	g.folder = path_join({u.dest, u.root}, context.temp_allocator) if u.root != "" else u.dest
	g.program = path_join({u.dest, u.inner[u.pick]}, context.temp_allocator)
	sc := scan_folder(g.folder, context.temp_allocator)
	add_save(w, g, sc.fixes[:], sc.newton)
	if a.clean {
		archive_remove(archive)
	}
}

// Removes the archive and, of a .partN.rar set, its other parts.
@(private = "file")
archive_remove :: proc(archive: string) {
	stem, part := archive_part(filepath.base(archive))
	if part == 0 {
		_ = os.remove(archive)
		return
	}
	infos, err := os.read_directory_by_path(filepath.dir(archive), DIRS_MOST, context.temp_allocator)
	if err != nil {
		return
	}
	for fi in infos {
		s, p := archive_part(fi.name)
		if fi.type == .Regular && p > 0 && s == stem && strings.has_suffix(strings.to_lower(fi.name, context.temp_allocator), ".rar") {
			_ = os.remove(fi.fullpath)
		}
	}
}

// Called when the installer's helper ends: the Add form opens on what it
// installed, keeping the name, prefix and Proton chosen; or a prefix the
// failed install made is removed.
install_done :: proc(w: ^Window, ok: bool) {
	a := &w.adding
	u := &a.unpack
	if !u.busy {
		return
	}
	u.busy = false
	if !ok {
		toast(w, "The installer of %s failed.", u.game.name)
		if u.made_prefix {
			_ = tree_remove(u.game.prefix)
		}
		adding_clear(a)
		return
	}
	g := New_Game{strings.clone(u.game.name, context.temp_allocator), strings.clone(u.game.prefix, context.temp_allocator), strings.clone(u.game.proton, context.temp_allocator), "", ""}
	dest := strings.clone(u.dest, context.temp_allocator)
	clean := strings.clone(filepath.dir(a.scan.programs[a.pick]), context.temp_allocator) if a.clean else ""
	add_begin(w, dest)
	if len(a.scan.programs) == 0 {
		return
	}
	add_name_set(w, g.name)
	field_set(&w.form.fields[.Prefix], g.prefix)
	field_set(&w.form.fields[.Proton], g.proton)
	a.clean_dir = strings.clone(clean, virtual.arena_allocator(&a.arena))
}

// Removes the installer's folder once its game is added, unless it is
// or holds a folder the launcher or the game uses.
installer_clean :: proc(w: ^Window, dir: string, game: []string) {
	if dir == "" {
		return
	}
	keep := make([dynamic]string, context.temp_allocator)
	append(&keep, w.paths.home, w.paths.steam, w.paths.protons)
	for under_home in ([?]string{"Downloads", "Desktop", "Games"}) {
		append(&keep, path_join({w.paths.home, under_home}, context.temp_allocator))
	}
	for what in ([?]string{"prefixes", "installs", "downloads"}) {
		append(&keep, launcher_base(w, what, context.temp_allocator))
	}
	append(&keep, ..game)
	if !path_removable(dir, keep[:]) {
		toast(w, "%s was kept: the game or the launcher uses it.", dir)
		return
	}
	_ = tree_remove(dir)
}
