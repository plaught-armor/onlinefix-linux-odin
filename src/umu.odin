package ofl

import "core:fmt"
import "core:os"
import "core:strings"
import mu "vendor:microui"

// umu-launcher, for games that run Proton through it: umu-run on PATH,
// or else the launcher's own copy. The game form's Run tab opens the
// Install umu-launcher form, which installs it the way this system
// installs programs: with pacman on Arch and its kin, and with dnf or
// apt from the packages on umu-launcher's newest GitHub release on
// Fedora, Debian and Ubuntu, asking for the password through pkexec.
// Elsewhere, or when the user would rather not give a password, it
// fetches the release's zipapp into the launcher's own folder: one
// self-contained umu-run, for this user only, that needs python3.

UMU_RELEASE_URL :: "https://api.github.com/repos/Open-Wine-Components/umu-launcher/releases/latest"
UMU_HOME :: ".local/share/OnlineFix Linux Launcher" // the zipapp unpacks to umu/umu-run in it
UMU_LOG :: "umu-install.log" // in UMU_HOME: what the install wrote
UMU_TAG_MOST :: 32
UMU_NAME_MOST :: 64
UMU_WARN :: mu.Color{0xe8, 0x80, 0x70, 255}
UMU_GOOD :: mu.Color{0x5c, 0xc8, 0x8c, 255}

// Installs umu-launcher into the folder $1, from the release $2, the way
// $3 names (pacman, dnf, apt or own); $4 is the tag of dnf's or apt's
// packages: fc43, debian-13, ubuntu-noble. It exits with an Umu_Exit.
// What it and the package manager write goes to $1/UMU_LOG. own unpacks
// into umu.new first, so a failed fetch keeps the copy that was there.
UMU_SCRIPT :: `mkdir -p -- "$1" && cd -- "$1" || exit 1
exec 2>umu-install.log
trap 'rm -rf umu.pkg umu.new umu.tar.part' EXIT
as_root() {
	pkexec "$@" >&2
	s=$?
	{ [ $s -eq 126 ] || [ $s -eq 127 ]; } && exit 4
	[ $s -eq 0 ] || exit 5
}
assets() {
	curl -sSfL --max-time 20 -H 'Accept: application/vnd.github+json' "$1" | grep -o '"browser_download_url": *"https://[^"]*"' | sed 's/.*"\(https[^"]*\)"$/\1/'
}
fetch() {
	for u in "$@"; do
		curl -sSfL --max-time 300 -o "umu.pkg/${u##*/}" "$u" || exit 3
	done
}
case $3 in
pacman)
	as_root pacman -S --needed --noconfirm umu-launcher
	exit 0 ;;
dnf)
	list=$(assets "$2") || exit 3
	u=$(printf '%s\n' "$list" | grep -E "\.$4\.$(uname -m)\.rpm$" | head -n 1)
	[ -n "$u" ] || exit 6
	mkdir umu.pkg && fetch "$u"
	as_root dnf install -y "$PWD"/umu.pkg/*.rpm
	exit 0 ;;
apt)
	list=$(assets "$2") || exit 3
	a=$(dpkg --print-architecture)
	u1=$(printf '%s\n' "$list" | grep -E "/umu-launcher_[^/]*_all_$4\.deb$" | head -n 1)
	u2=$(printf '%s\n' "$list" | grep -E "/python3-umu-launcher_[^/]*_${a}_$4\.deb$" | head -n 1)
	{ [ -n "$u1" ] && [ -n "$u2" ]; } || exit 6
	mkdir umu.pkg && fetch "$u1" "$u2"
	as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y "$PWD"/umu.pkg/*.deb
	exit 0 ;;
esac
command -v python3 >/dev/null || exit 2
list=$(assets "$2") || exit 3
u=$(printf '%s\n' "$list" | grep -E -- '-zipapp\.tar$' | head -n 1)
[ -n "$u" ] || exit 6
mkdir umu.new || exit 1
curl -sSfL --max-time 300 -o umu.tar.part "$u" || exit 3
tar -xf umu.tar.part -C umu.new && [ -x umu.new/umu/umu-run ] || exit 3
rm -rf umu && mv umu.new/umu umu`

// How the install ended, as UMU_SCRIPT exits.
Umu_Exit :: enum i32 {
	Done        = 0,
	Failed      = 1, // the launcher's folder could not be written
	No_Python   = 2,
	No_Download = 3,
	No_Password = 4, // pkexec's password dialog was closed or refused
	Pm_Failed   = 5, // the package manager failed
	No_Package  = 6, // the release has no package for this system
}

// How umu-launcher is installed on this system.
Umu_Way :: enum {
	Own, // the zipapp in the launcher's folder, for this user only
	Pacman,
	Dnf,
	Apt,
}

@(rodata)
UMU_WAY_ARGS := [Umu_Way]string {
	.Own    = "own",
	.Pacman = "pacman",
	.Dnf    = "dnf",
	.Apt    = "apt",
}

// Whether umu-run is there, as the forms show it.
Umu_State :: enum {
	Missing,
	Installing,
	Found,
}

Umu :: struct {
	state:    Umu_State,
	way:      Umu_Way, // this system's, from os-release
	tag:      [UMU_TAG_MOST]u8, // the packages' tag, see UMU_SCRIPT
	tag_len:  int,
	name:     [UMU_NAME_MOST]u8, // the system's name, as os-release gives it
	name_len: int,
	result:   i32, // the last install's Umu_Exit, or -1 before one ended
	from:     Form_Kind, // the form that opened the Install form: Game or Launcher
	section:  int, // the game of that form, or -1
	turn_on:  bool, // its runtime dropdown picks umu-launcher once umu is installed
}

// A value of os-release, without its quotes; "" when it is not there.
os_release_value :: proc(release, key: string) -> string {
	OS_RELEASE_LINES_MOST :: 128
	rest := release
	for _ in 0 ..< OS_RELEASE_LINES_MOST {
		if rest == "" {
			break
		}
		line := rest
		if i := strings.index_byte(rest, '\n'); i >= 0 {
			line, rest = rest[:i], rest[i + 1:]
		} else {
			rest = ""
		}
		line = strings.trim_space(line)
		if len(line) > len(key) && strings.has_prefix(line, key) && line[len(key)] == '=' {
			return strings.trim(line[len(key) + 1:], "\"'")
		}
	}
	return ""
}

// Whether the system os-release names is name, or one like it.
@(private = "file")
os_release_kin :: proc(release, name: string) -> bool {
	if os_release_value(release, "ID") == name {
		return true
	}
	like := os_release_value(release, "ID_LIKE")
	for word in strings.fields_iterator(&like) {
		if word == name {
			return true
		}
	}
	return false
}

// The way to install umu-launcher on the system os-release tells, and
// the tag of its packages as the release's files spell it (see
// UMU_SCRIPT), in the temp allocator. Systems whose /usr is not theirs
// to change (SteamOS, NixOS, ostree) and those umu-launcher has no
// package for take the own copy, as do all when pkexec is missing.
umu_way :: proc(release: string, pkexec, ostree: bool) -> (way: Umu_Way, tag: string) {
	id := os_release_value(release, "ID")
	if !pkexec || ostree || id == "steamos" || id == "nixos" {
		return .Own, ""
	}
	if os_release_kin(release, "arch") {
		return .Pacman, ""
	}
	if id == "fedora" {
		if v := os_release_value(release, "VERSION_ID"); v != "" {
			return .Dnf, fmt.tprintf("fc%s", v)
		}
	}
	if code := os_release_value(release, "UBUNTU_CODENAME"); code != "" {
		return .Apt, fmt.tprintf("ubuntu-%s", code)
	}
	if id == "debian" {
		if v := os_release_value(release, "VERSION_ID"); v != "" {
			return .Apt, fmt.tprintf("debian-%s", v)
		}
	}
	return .Own, ""
}

// The launcher's own copy of umu-run, there or not.
umu_own :: proc(home: string, allocator := context.allocator) -> string {
	return path_join({home, UMU_HOME, "umu", "umu-run"}, allocator)
}

// umu-run on PATH, else the launcher's own copy, else "".
umu_find :: proc(home: string, allocator := context.allocator) -> string {
	if p := program_find("umu-run", allocator); p != "" {
		return p
	}
	own := umu_own(home, context.temp_allocator)
	return os.is_file(own) ? strings.clone(own, allocator) : ""
}

// Looks for umu-run again, unless it is being installed.
umu_check :: proc(w: ^Window) {
	if w.umu.state != .Installing {
		w.umu.state = umu_find(w.paths.home, context.temp_allocator) != "" ? .Found : .Missing
	}
}

// Opens the Install umu-launcher form in place of the form from (the
// game form of section, or the launcher form), after reading what
// system this is. With turn_on, the form's runtime dropdown picks
// umu-launcher when it comes back and umu is installed.
umu_form_open :: proc(w: ^Window, from: Form_Kind, section: int, turn_on: bool) {
	assert(from == .Game || from == .Launcher)
	u := &w.umu
	release, err := os.read_entire_file("/etc/os-release", context.temp_allocator)
	if err != nil {
		release, _ = os.read_entire_file("/usr/lib/os-release", context.temp_allocator)
	}
	text := string(release)
	way, tag := umu_way(text, program_find("pkexec", context.temp_allocator) != "", os.exists("/run/ostree-booted"))
	u.way = way
	u.tag_len = len(fmt.bprint(u.tag[:], tag))
	name := os_release_value(text, "PRETTY_NAME")
	if name == "" {
		name = "Linux"
	}
	u.name_len = len(fmt.bprint(u.name[:], name))
	u.from, u.section, u.turn_on = from, section, turn_on
	if u.state != .Installing {
		u.result = -1
	}
	umu_check(w)
	form_open_umu(w, section)
}

// Starts installing umu-launcher the way given.
umu_install :: proc(w: ^Window, way: Umu_Way) {
	u := &w.umu
	assert(u.state != .Installing)
	dir := path_join({w.paths.home, UMU_HOME}, context.temp_allocator)
	tag := string(u.tag[:u.tag_len])
	if helper_start(w, {"sh", "-c", UMU_SCRIPT, "sh", dir, UMU_RELEASE_URL, UMU_WAY_ARGS[way], tag}, kind = .Umu) {
		u.state, u.result = .Installing, -1
	}
}

// The install ended with code, its exit status, or -1 when it could not
// be waited on.
umu_installed :: proc(w: ^Window, code: i32) {
	u := &w.umu
	u.state, u.result = .Missing, code
	umu_check(w)
	if u.state == .Found {
		toast(w, "umu-launcher is installed.")
	} else {
		toast(w, "umu-launcher could not be installed.")
	}
}

// What the form says of the install; "" before one started.
umu_result_text :: proc(u: ^Umu) -> string {
	switch u.state {
	case .Found:
		if u.turn_on {
			return "umu-launcher is installed. Done picks it as the runtime."
		}
		return "umu-launcher is installed. Pick it as a game's runtime to use it."
	case .Installing:
		return "Installing umu-launcher. Your system may ask for your password."
	case .Missing:
	}
	if u.result < 0 {
		return ""
	}
	switch Umu_Exit(u.result) {
	case .Done:
		return "It was installed, but umu-run cannot be found. Start the launcher again."
	case .No_Python:
		return "umu-run needs python3. Install python3 with your system's software center or package manager, then press Install again."
	case .No_Download:
		return "umu-launcher could not be downloaded. Check that you are online, then press Install again."
	case .No_Password:
		return "The password was not given, so nothing was installed. Press Install to try again, or Install for me only, which needs no password."
	case .Pm_Failed:
		return "Your package manager could not install it. Update your system and press Install again, or press Install for me only. Details says what went wrong."
	case .No_Package:
		return "umu-launcher has no package for this version of your system. Press Install for me only."
	case .Failed:
		return "The launcher's folder could not be written. Details says why."
	}
	return "The install stopped. Details says why."
}

// The Install umu-launcher form: what Install does on this system, its
// buttons, and how the install went.
form_umu :: proc(w: ^Window) {
	u := &w.umu
	wide, high := w.form.size.x, w.form.size.y
	write(w, .Title, tr("Install umu-launcher"), fat(w, 0, 16, wide, 26), WHITE, .Center)
	say: string
	switch u.way {
	case .Pacman:
		say = fmt.tprintf(tr("%s has umu-launcher as a package. Install puts it in with pacman, as «sudo pacman -S umu-launcher» would, and your system keeps it up to date. It asks for your password."), string(u.name[:u.name_len]))
	case .Dnf, .Apt:
		say = fmt.tprintf(tr("Install fetches umu-launcher's package for %s from its GitHub page and puts it in with %s, as a program of your system. It asks for your password."), string(u.name[:u.name_len]), u.way == .Dnf ? "dnf" : "apt")
	case .Own:
		say = tr("Install puts umu-run in the launcher's own folder, for you only. It needs no password, only python3, which most systems have.")
	}
	y := write_paragraph(w, .Regular, say, 24, 56, wide - 48, FORM_TEXT)
	if u.way != .Own {
		y = write_paragraph(w, .Small, tr("Install for me only needs no password: umu-run goes in the launcher's own folder, and the launcher does not update it."), 24, y + 8, wide - 48, DIM_TEXT)
	}
	if result := umu_result_text(u); result != "" {
		color := u.state == .Found ? UMU_GOOD : (u.state == .Installing ? ACCENT : UMU_WARN)
		write_paragraph(w, .Regular, tr(result), 24, y + 16, wide - 48, color)
	}
	if u.state == .Found {
		if form_button(w, "done", fat(w, wide / 2 - 72, high - 52, 144, 32), tr("Done"), .Bold, ACCENT_COLORS) {
			umu_form_close(w)
		}
		return
	}
	if form_button(w, "close", fat(w, 24, high - 52, 88, 32), tr("Close"), .Regular, FLAT_COLORS) {
		umu_form_close(w)
		return
	}
	// Details opens what the install wrote, when that can say more than
	// the form does.
	told := u.result == i32(Umu_Exit.No_Password) || u.result == i32(Umu_Exit.No_Package)
	if u.result > 0 && !told && form_button(w, "details", fat(w, 120, high - 52, 88, 32), tr("Details"), .Regular, FLAT_COLORS) {
		open_path(w, path_join({w.paths.home, UMU_HOME, UMU_LOG}, context.temp_allocator))
	}
	busy := u.state == .Installing
	install_x := wide - 24 - 136
	if u.way != .Own && form_button(w, "own", fat(w, install_x - 8 - 160, high - 52, 160, 32), tr("Install for me only"), .Regular, FLAT_COLORS, !busy) {
		umu_install(w, .Own)
	}
	install := fat(w, install_x, high - 52, 136, 32)
	if busy {
		fill(w, install, faded(ACCENT, 0.4), px(w, 8))
		progress_fill(w, install, -1, ACCENT, px(w, 8)) // its end is not known
		write(w, .Bold, tr("Installing..."), install, WHITE, .Center)
	} else if form_button(w, "install", install, tr("Install"), .Bold, ACCENT_COLORS) {
		umu_install(w, u.way)
	}
}

// Back to the form the Install form was opened from, at its runtime
// dropdown, which picks umu-launcher when umu was installed.
umu_form_close :: proc(w: ^Window) {
	u := &w.umu
	on := u.turn_on && u.state == .Found
	f := &w.form
	switch {
	case u.from == .Launcher:
		form_open_launcher(w)
		f.launcher_tab = .Defaults
		if on {
			f.runtime = .Umu
		}
	case u.section >= 0 && u.section < len(w.games.sections):
		form_open_game(w, u.section)
		f.tab = .Run
		if on {
			f.runtime = .Umu
		}
	case:
		f.kind = .None
	}
}
