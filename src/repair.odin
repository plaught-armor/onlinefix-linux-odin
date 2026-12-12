package ofl

import "core:os"
import "core:path/filepath"
import "core:strings"

// Applying a Fix Repair: OnlineFix ships a game's crack again, alone, in
// a .rar that holds no game. It is unpacked over the game's folder, the
// files it replaces being copied into a dated folder under BACKUP_DIR
// first, and the game's overrides and Steam IDs are read again from the
// new crack.

// Folders of ours in a game's folder, which scan_folder does not enter.
REPAIR_DIR :: ".ofl-repair" // where the archive is unpacked first
BACKUP_DIR :: ".ofl-backup" // what a fix repair replaced, by date

// Unpacks the archive $1 over the folder $2 with the passwords after $3,
// as UNPACK_SCRIPT does, into REPAIR_DIR first. The files of $2 that the
// archive replaces are copied into a dated folder under $3, and then the
// archive's files are copied over $2. Links are replaced, not followed.
REPAIR_SCRIPT :: `
archive=$1 dest=$2 keep=$3/$(date +%Y%m%d-%H%M%S)
shift 3
tmp=$dest/` + REPAIR_DIR + `
fail() { cd / && rm -rf -- "$tmp"; exit "$1"; }
rm -rf -- "$tmp"
( set -- "$archive" "$tmp" "$@"
` + UNPACK_SCRIPT + `
) || fail $?
cd -- "$tmp" || fail 1
find . -type f -print | while IFS= read -r f; do
	[ -e "$dest/$f" ] || [ -L "$dest/$f" ] || continue
	mkdir -p -- "$keep/${f%/*}" && cp -P -p -- "$dest/$f" "$keep/$f" || exit 1
done || fail 1
cp -R -P -p --remove-destination -- ./. "$dest/" || fail 1
fail 0
`

// The fix repair being applied. Strings are made with context.allocator
// and freed by repair_free.
Repair :: struct {
	busy:    bool,
	game:    string, // the game's name, its section in Games.ini
	dest:    string, // the folder the archive goes over
	archive: string,
}

repair_free :: proc(r: ^Repair) {
	delete(r.game)
	delete(r.dest)
	delete(r.archive)
	r^ = {}
}

// True when `unrar lb` listed a file of a crack.
listing_has_fix :: proc(listing: string) -> bool {
	rest := listing
	for n := 0; n < SCAN_ENTRIES_MOST; n += 1 {
		line := strings.split_lines_iterator(&rest) or_break
		name := strings.to_lower(filepath.base(strings.trim_right(line, "\r")), context.temp_allocator)
		if name_matches_any(name, FIX_NAMES[:]) {
			return true
		}
	}
	return false
}

// Of the folders given, the one where most of the archive's entries are
// already: a fix repair replaces the crack the game came with. hits is
// how many are there; 0 means the archive is for none of them. A tie
// goes to the earlier folder.
repair_target :: proc(listing: string, folders: []string) -> (best: string, hits: int) {
	for dir in folders {
		if dir == "" {
			continue
		}
		n := 0
		rest := listing
		for i := 0; i < SCAN_ENTRIES_MOST; i += 1 {
			line := strings.split_lines_iterator(&rest) or_break
			entry := strings.trim_left(strings.trim_right(line, "\r"), "/")
			if entry != "" && !path_climbs(entry) && os.exists(path_join({dir, entry}, context.temp_allocator)) {
				n += 1
			}
		}
		if n > hits {
			best, hits = dir, n
		}
	}
	return
}

// The folder a fix repair archive is looked for in first: the game's
// "Fix Repair" folder, where OnlineFix puts it, else the game's folder.
repair_start_folder :: proc(w: ^Window, s: int) -> string {
	if s < 0 || s >= len(w.games.sections) {
		return ""
	}
	exe, _ := ini_get(w.games, s, "executable")
	if exe == "" {
		return ""
	}
	dir := filepath.dir(exe)
	inner := path_join({dir, "Fix Repair"}, context.temp_allocator)
	return inner if os.is_dir(inner) else dir
}

// Starts applying the archive to the game in section s.
repair_start :: proc(w: ^Window, s: int, archive: string) {
	assert(s >= 0 && s < len(w.games.sections))
	if w.repair.busy {
		toast(w, "A fix repair is being applied; wait for it to end.")
		return
	}
	if _, on := w.running.?; on {
		toast(w, "A game is running; close it first.")
		return
	}
	out, password, said, err := rar_list(archive, "", context.temp_allocator)
	if err != nil {
		toast(w, "unrar cannot be started (%v); install unrar to add archives.", err)
		return
	}
	if password == "" {
		toast(w, "%s cannot be read: %s", filepath.base(archive), said)
		return
	}
	if !listing_has_fix(out) {
		toast(w, "%s holds no OnlineFix files.", filepath.base(archive))
		return
	}
	exe, _ := ini_get(w.games, s, "executable")
	main_path, _ := ini_get(w.games, s, "mainPath")
	dir := filepath.dir(exe) if exe != "" else ""
	up := filepath.dir(dir) if dir != "" else ""
	dest, hits := repair_target(out, {dir, main_path, up})
	if hits == 0 {
		toast(w, "None of the files in %s are in the game's folder; it may be for another game.", filepath.base(archive))
		return
	}
	name := w.games.sections[s]
	keep := path_join({dest, BACKUP_DIR}, context.temp_allocator)
	argv := []string{"sh", "-c", REPAIR_SCRIPT, "ofl-repair", archive, dest, keep, password, ARCHIVE_PASSWORD, "-"}
	if !helper_start(w, argv, kind = .Repair) {
		return
	}
	w.repair = {true, strings.clone(name), strings.clone(dest), strings.clone(archive)}
	toast(w, "Applying %s to %s…", filepath.base(archive), name)
}

// Called when the fix repair's helper ends: the crack is read again as
// adding the game reads it, and what it says is written to Games.ini.
repair_done :: proc(w: ^Window, ok: bool) {
	r := &w.repair
	if !r.busy {
		return
	}
	defer repair_free(r)
	base := filepath.base(r.archive)
	if !ok {
		toast(w, "%s could not be applied.", base)
		return
	}
	sc := scan_folder(r.dest, context.temp_allocator)
	fix := fix_read(sc.fixes[:], context.temp_allocator)
	photon_patch(sc.fixes[:], sc.newton)
	keep := path_join({r.dest, BACKUP_DIR}, context.temp_allocator)
	s := ini_find(w.games, r.game)
	if s < 0 {
		toast(w, "%s is applied; the files it replaced are kept in %s.", base, keep)
		return
	}
	if fix.overrides != "" {
		ini_set(w.games, s, "overrides", fix.overrides)
	}
	add_ids(w, s, fix)
	if err := ini_save(w.games); err != nil {
		toast(w, "Games.ini cannot be saved: %v", err)
		return
	}
	overrides, _ := ini_get(w.games, s, "overrides")
	if !fix_warn(w, r.game, sc.fixes[:], overrides) {
		toast(w, "%s is applied; the files it replaced are kept in %s.", base, keep)
	}
}

// What is wrong with a game's crack, as its files show.
Fix_Problem :: enum {
	None,
	No_Crack, // no file of OnlineFix's at all
	Missing, // a DLL the overrides load from the game's folder is gone
	Restored, // a DLL OnlineFix replaced is the original again
}

// Looks over the crack's files, as scan_folder found them, for what
// would keep it from working. overrides is the game's WINEDLLOVERRIDES;
// file is the DLL a problem is about.
fix_check :: proc(fixes: []string, overrides: string) -> (problem: Fix_Problem, file: string) {
	crack := false
	for f in fixes {
		name := strings.to_lower(filepath.base(f), context.temp_allocator)
		crack ||= strings.has_prefix(name, "onlinefix") || strings.has_suffix(name, ".of")
	}
	if !crack {
		return .No_Crack, ""
	}
	// A DLL loaded native (n) that is a crack's own must be in the folder.
	rest := overrides
	for n := 0; n < FIXES_MOST; n += 1 {
		entry := strings.split_iterator(&rest, ";") or_break
		eq := strings.index_byte(entry, '=')
		if eq <= 0 || !strings.has_prefix(entry[eq + 1:], "n") {
			continue
		}
		want := strings.to_lower(strings.trim_space(entry[:eq]), context.temp_allocator)
		if !name_matches_any(strings.concatenate({want, ".dll"}, context.temp_allocator), FIX_NAMES[:]) {
			continue
		}
		found := false
		for f in fixes {
			name := strings.to_lower(filepath.base(f), context.temp_allocator)
			found ||= strings.has_prefix(name, want) && strings.has_suffix(name, ".dll")
		}
		if !found {
			return .Missing, strings.concatenate({want, ".dll"}, context.temp_allocator)
		}
	}
	// OnlineFix keeps the DLL it replaces as <name>.of beside it; the
	// same bytes in both mean the original came back.
	for f in fixes {
		if !strings.has_suffix(strings.to_lower(f, context.temp_allocator), ".of") {
			continue
		}
		dll := strings.concatenate({f[:len(f) - len(".of")], ".dll"}, context.temp_allocator)
		a, ea := os.read_entire_file(f, context.temp_allocator)
		b, eb := os.read_entire_file(dll, context.temp_allocator)
		if ea == nil && eb == nil && len(a) > 0 && string(a) == string(b) {
			return .Restored, filepath.base(dll)
		}
	}
	return .None, ""
}

// Warns when the game's crack looks broken; true when it did.
fix_warn :: proc(w: ^Window, name: string, fixes: []string, overrides: string) -> bool {
	problem, file := fix_check(fixes, overrides)
	switch problem {
	case .None:
		return false
	case .No_Crack:
		toast(w, "%s has no OnlineFix crack in its folder: apply a Fix Repair archive from its Folders menu.", name)
	case .Missing:
		toast(w, "%s's crack lacks %s: apply a Fix Repair archive from its Folders menu.", name, file)
	case .Restored:
		toast(w, "%s's crack was undone, likely by an update (%s is the original again): apply a Fix Repair archive from its Folders menu.", name, file)
	}
	return true
}

// Checks the crack of the game in section s, in its executable's folder.
fix_warn_game :: proc(w: ^Window, s: int) -> bool {
	g := game_read(w.games, s)
	if g.executable == "" {
		return false
	}
	sc := scan_folder(filepath.dir(g.executable), context.temp_allocator)
	return fix_warn(w, w.games.sections[s], sc.fixes[:], g.overrides)
}
