package ofl

import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:time"

// Where things are on disk: the settings files, the Proton folder, the
// Steam Linux Runtime. The paths are those of the original launcher, so
// both launchers share games, prefixes and Protons.

PROTON_LATEST :: "GE-Proton Latest" // a game's proton when it takes the newest
DIRS_MOST :: 4096 // entries read from one folder
STEAM_LIBRARIES_MOST :: 64

// Where Steam keeps its files: the native client's, else the Flatpak's
// (issue #65).
@(rodata)
STEAM_ROOTS := [?]string{".steam/steam", ".var/app/com.valvesoftware.Steam/.local/share/Steam"}

// Folders other programs keep Proton builds in, which the launcher uses
// as well as its own (issues #36, #49, #58): Steam's, the system's (as
// CachyOS installs proton-cachyos), and every Steam library's.
SYSTEM_PROTONS :: "/usr/share/steam/compatibilitytools.d"

// Folders under the home folder other launchers keep Proton builds in:
// every Steam root's (native and Flatpak, whichever Steam the launcher
// uses), Heroic's (native and Flatpak) and Lutris's.
@(rodata)
HOME_PROTONS := [?]string {
	".steam/steam/compatibilitytools.d",
	".local/share/Steam/compatibilitytools.d",
	".var/app/com.valvesoftware.Steam/.local/share/Steam/compatibilitytools.d",
	".config/heroic/tools/proton",
	".var/app/com.heroicgameslauncher.hgl/config/heroic/tools/proton",
	".local/share/lutris/runners/proton",
}

Paths :: struct {
	home:     string,
	steam:    string, // Steam's own folder, see STEAM_ROOTS
	default_proton: string, // Launcher.ini's defaultProton
	games:    string, // Games.ini
	launcher: string, // Launcher.ini
	protons:  string, // the folder of Proton builds
	latest:   string, // the newest GE-Proton release, when GitHub's list is known; not owned
}

// The settings files' paths. The Proton folder is set by paths_protons
// once Launcher.ini is read.
paths_make :: proc(home: string, allocator := context.allocator) -> (p: Paths) {
	p.home = strings.clone(home, allocator)
	p.steam = path_join({home, STEAM_ROOTS[0]}, allocator)
	for root in STEAM_ROOTS {
		dir := path_join({home, root}, context.temp_allocator)
		if os.is_dir(dir) {
			delete(p.steam, allocator)
			p.steam = strings.clone(dir, allocator)
			break
		}
	}
	p.games = path_join({home, ".config/OFME-Linux/Games.ini"}, allocator)
	p.launcher = path_join({home, ".config/OFME-Linux/Launcher.ini"}, allocator)
	return
}

// The Proton folder: Launcher.ini's protonsPath, or the launcher's own
// folder under ~/.local/share.
paths_protons :: proc(p: ^Paths, launcher: ^Ini, allocator := context.allocator) {
	s := ini_find(launcher, "User Settings")
	dir, proton: string
	if s >= 0 {
		dir, _ = ini_get(launcher, s, "protonsPath")
		proton, _ = ini_get(launcher, s, "defaultProton")
	}
	p.default_proton = strings.clone(proton, allocator)
	if dir != "" {
		p.protons = strings.clone(dir, allocator)
		return
	}
	p.protons = path_join({p.home, ".local/share/OnlineFix Linux Launcher/protons"}, allocator)
}

// The folders of the Proton builds found: subfolders, or links to them,
// that hold a `proton` file, in the launcher's Proton folder, Steam's,
// SYSTEM_PROTONS, HOME_PROTONS and every Steam library's. A game names its build by the folder's name; where two
// have one name the launcher's own comes first. Sorted by name.
protons_installed :: proc(p: Paths, allocator := context.allocator) -> []string {
	dirs := make([dynamic]string, context.temp_allocator)
	append(&dirs, p.protons, path_join({p.steam, "compatibilitytools.d"}, context.temp_allocator), SYSTEM_PROTONS)
	for d in HOME_PROTONS {
		append(&dirs, path_join({p.home, d}, context.temp_allocator))
	}
	vdf, _ := os.read_entire_file(path_join({p.steam, "steamapps/libraryfolders.vdf"}, context.temp_allocator), context.temp_allocator)
	for lib in steam_libraries(string(vdf), context.temp_allocator) {
		append(&dirs, path_join({lib, "steamapps/common"}, context.temp_allocator))
	}
	found := make([dynamic]string, allocator)
	for dir in dirs {
		infos, err := os.read_directory_by_path(dir, DIRS_MOST, context.temp_allocator)
		if err != nil {
			continue
		}
		for fi in infos {
			if os.is_file(path_join({fi.fullpath, "proton"}, context.temp_allocator)) && proton_find(found[:], fi.name) == "" {
				append(&found, strings.clone(fi.fullpath, allocator))
			}
		}
	}
	slice.sort_by(found[:], proc(a, b: string) -> bool {return filepath.base(a) < filepath.base(b)})
	return found[:]
}

// The folder of the build named, or "".
proton_find :: proc(installed: []string, name: string) -> string {
	for dir in installed {
		if filepath.base(dir) == name {
			return dir
		}
	}
	return ""
}

// The build whose `proton` file changed last, as the original launcher
// picks one for PROTON_LATEST when it cannot ask GitHub: among the
// builds in dir, or with dir empty among the GE-Proton builds found
// anywhere. Empty when there is none.
proton_newest :: proc(dir: string, installed: []string) -> string {
	best: string
	best_time: time.Time
	for n in installed {
		if dir != "" ? filepath.dir(n) != dir : !strings.has_prefix(filepath.base(n), "GE-Proton") {
			continue
		}
		t, err := os.modification_time_by_path(path_join({n, "proton"}, context.temp_allocator))
		if err == nil && time.diff(best_time, t) > 0 {
			best, best_time = n, t
		}
	}
	return best
}

// The folder of the build a game names: none means the launcher's
// default, and PROTON_LATEST the newest GE-Proton release when it is
// installed, else the newest of the launcher's own builds, else the
// newest GE-Proton found elsewhere. Empty when that build is not
// installed.
proton_dir :: proc(p: Paths, name: string, installed: []string, allocator := context.allocator) -> string {
	chosen := name if name != "" else p.default_proton
	if chosen == PROTON_LATEST || chosen == "" {
		if p.latest != "" && proton_find(installed, p.latest) != "" {
			chosen = p.latest
		} else {
			newest := proton_newest(p.protons, installed)
			if newest == "" {
				newest = proton_newest("", installed)
			}
			chosen = filepath.base(newest)
		}
	}
	found := proton_find(installed, chosen)
	return strings.clone(found, allocator) if found != "" else ""
}

// The major version of a GE-Proton build from its `version` file
// ("<stamp> GE-Proton11-12"); 11 when the file names none, as the
// original launcher assumes for a build it cannot read.
proton_major :: proc(version_text: string) -> int {
	at := strings.index(version_text, "GE-Proton")
	if at < 0 {
		return 11
	}
	digits := version_text[at + len("GE-Proton"):]
	end := 0
	for end < len(digits) && digits[end] >= '0' && digits[end] <= '9' {
		end += 1
	}
	n, ok := strconv.parse_int(digits[:end])
	return ok ? n : 11
}

// The Steam Linux Runtime folder a Proton major version runs in.
runtime_name :: proc(major: int) -> string {
	switch {
	case major >= 11:
		return "SteamLinuxRuntime_4"
	case major >= 8:
		return "SteamLinuxRuntime_sniper"
	}
	return "SteamLinuxRuntime_soldier"
}

// The library folders Steam lists in libraryfolders.vdf: the value of
// each "path" key.
steam_libraries :: proc(vdf: string, allocator := context.allocator) -> []string {
	out := make([dynamic]string, allocator)
	rest := vdf
	for _ in 0 ..< STEAM_LIBRARIES_MOST {
		at := strings.index(rest, `"path"`)
		if at < 0 {
			break
		}
		rest = rest[at + len(`"path"`):]
		open := strings.index_byte(rest, '"')
		if open < 0 {
			break
		}
		close := strings.index_byte(rest[open + 1:], '"')
		if close < 0 {
			break
		}
		append(&out, rest[open + 1:][:close])
		rest = rest[open + 1 + close + 1:]
	}
	return out[:]
}

// The `run` script of the Steam Linux Runtime that the Proton in
// proton_dir needs, searched in every Steam library. Empty when that
// runtime is not installed.
runtime_find :: proc(steam, proton_dir: string, allocator := context.allocator) -> string {
	version, _ := os.read_entire_file(path_join({proton_dir, "version"}, context.temp_allocator), context.temp_allocator)
	name := runtime_name(proton_major(string(version)))
	vdf, err := os.read_entire_file(path_join({steam, "steamapps/libraryfolders.vdf"}, context.temp_allocator), context.temp_allocator)
	if err != nil {
		return ""
	}
	for lib in steam_libraries(string(vdf), context.temp_allocator) {
		run := path_join({lib, "steamapps/common", name, "run"}, context.temp_allocator)
		if os.is_file(run) {
			return strings.clone(run, allocator)
		}
	}
	return ""
}

// filepath.join; running out of memory is not a case this program handles.
path_join :: proc(parts: []string, allocator := context.allocator) -> string {
	joined, err := filepath.join(parts, allocator)
	assert(err == nil, "out of memory")
	return joined
}

// Removes a file or a folder tree. A symlink is unlinked, never followed:
// os.remove_all opens a top-level link and empties its target, which here
// would wipe a build the launcher only links to.
tree_remove :: proc(path: string) -> os.Error {
	fi, err := os.lstat(path, context.temp_allocator)
	if err != nil {
		return err
	}
	if fi.type == .Symlink {
		return os.remove(path)
	}
	return os.remove_all(path)
}
