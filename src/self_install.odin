package ofl

import "core:fmt"
import "core:os"
import "core:path/filepath"

// `ofl install` puts this program (the AppImage file when run from one)
// in ~/.local/bin/ofl, with its icon and an app menu entry; `ofl
// uninstall` takes them away. Games.ini, the prefixes and the Proton
// builds are left alone either way. install.sh builds ofl and runs it.

Install_Files :: struct {
	bin, icon, entry: string,
}

install_files :: proc(home: string, allocator := context.allocator) -> Install_Files {
	return {
		bin = path_join({home, ".local/bin/ofl"}, allocator),
		icon = path_join({home, ".local/share/icons/hicolor/128x128/apps/ofl.png"}, allocator),
		entry = path_join({home, ".local/share/applications/ofl.desktop"}, allocator),
	}
}

// The launcher's own app menu entry, starting bin.
launcher_entry :: proc(bin: string, allocator := context.allocator) -> string {
	return fmt.aprintf(
		"[Desktop Entry]\nName=OnlineFix Launcher\nGenericName=Game launcher\nComment=Play OnlineFix games with Proton\nExec=%s\nIcon=ofl\nTerminal=false\nType=Application\nCategories=Game;\n",
		exec_quote(bin, context.temp_allocator),
		allocator = allocator,
	)
}

// The program to install: the AppImage file when run from one (the
// mounted copy is gone once it ends), else this executable.
install_source :: proc(allocator := context.allocator) -> string {
	if appimage := os.get_env("APPIMAGE", allocator); appimage != "" {
		return appimage
	}
	self, err := os.get_executable_path(allocator)
	return self if err == nil else ""
}

// Copies source to the user's bin, by way of a new file renamed over the
// old so a running ofl keeps its own, then writes the icon and the menu
// entry. An error names the file it stopped at.
self_install :: proc(home, source: string) -> (failed: string, err: os.Error) {
	f := install_files(home, context.temp_allocator)
	for path in ([3]string{f.bin, f.icon, f.entry}) {
		if derr := os.make_directory_all(filepath.dir(path)); derr != nil && derr != .Exist {
			return path, derr
		}
	}
	same := false
	if a, aerr := filepath.clean(source, context.temp_allocator); aerr == nil {
		b, berr := filepath.clean(f.bin, context.temp_allocator)
		same = berr == nil && a == b
	}
	if !same {
		fresh := fmt.tprintf("%s.new", f.bin)
		if cerr := os.copy_file(fresh, source); cerr != nil {
			os.remove(fresh)
			return f.bin, cerr
		}
		os.chmod(fresh, os.Permissions_Read_All + os.Permissions_Execute_All + {.Write_User})
		if rerr := os.rename(fresh, f.bin); rerr != nil {
			os.remove(fresh)
			return f.bin, rerr
		}
	}
	if werr := os.write_entire_file(f.icon, PICTURE_FILES[.Game]); werr != nil {
		return f.icon, werr
	}
	if werr := os.write_entire_file(f.entry, transmute([]u8)launcher_entry(f.bin, context.temp_allocator)); werr != nil {
		return f.entry, werr
	}
	return "", nil
}

// Removes what self_install wrote; a file already gone is no error.
self_uninstall :: proc(home: string) -> (failed: string, err: os.Error) {
	f := install_files(home, context.temp_allocator)
	for path in ([3]string{f.bin, f.icon, f.entry}) {
		if rerr := os.remove(path); rerr != nil && rerr != .Not_Exist {
			return path, rerr
		}
	}
	return "", nil
}

cli_install :: proc(home: string, install: bool) -> int {
	f := install_files(home, context.temp_allocator)
	if !install {
		if path, err := self_uninstall(home); err != nil {
			fmt.eprintfln("ofl: %s cannot be removed: %v", path, err)
			return 1
		}
		fmt.println("ofl removed (games, prefixes and Proton builds are kept)")
		return 0
	}
	source := install_source(context.temp_allocator)
	if source == "" {
		fmt.eprintln("ofl: this program's own path cannot be found")
		return 1
	}
	if path, err := self_install(home, source); err != nil {
		fmt.eprintfln("ofl: %s cannot be written: %v", path, err)
		return 1
	}
	fmt.printfln("ofl installed: %s, and OnlineFix Launcher in the app menu", f.bin)
	return 0
}
