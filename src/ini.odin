package ofl

import "core:mem/virtual"
import "core:os"
import "core:strings"

// The launcher's settings files, read and written in the format of the
// original launcher's IniStorage (JPHP): `[section]` lines, `key=value`
// lines, a blank line after each section. Values are kept as written,
// with no quoting or escapes. Sections and keys keep their file order,
// so a file this launcher saves reads the same in the original one.

INI_LINES_MOST :: 100_000 // a settings file longer than this is no settings file

Ini_Entry :: struct {
	section: int, // index into Ini.sections
	key:     string,
	value:   string,
}

Ini :: struct {
	path:     string,
	sections: [dynamic]string,
	entries:  [dynamic]Ini_Entry,
	crlf:     bool, // the file ends its lines with "\r\n", as IniStorage writes it
	arena:    virtual.Arena, // every string above lives here
}

// Parses text into ini. Lines before the first section, comment lines
// (`;` or `#`) and lines with no `=` are dropped, as IniStorage drops
// them. False when the text has more than INI_LINES_MOST lines.
ini_parse :: proc(ini: ^Ini, text: string) -> bool {
	alloc := virtual.arena_allocator(&ini.arena)
	section := -1
	ini.crlf = strings.contains(text, "\r\n")
	rest := text
	for _ in 0 ..< INI_LINES_MOST {
		line, more := strings.split_lines_iterator(&rest)
		if !more {
			return true
		}
		line = strings.trim_space(line)
		if len(line) == 0 || line[0] == ';' || line[0] == '#' {
			continue
		}
		if line[0] == '[' && line[len(line) - 1] == ']' {
			section = ini_section(ini, line[1:len(line) - 1])
			continue
		}
		eq := strings.index_byte(line, '=')
		if eq < 0 || section < 0 {
			continue
		}
		append(&ini.entries, Ini_Entry{section, strings.clone(strings.trim_space(line[:eq]), alloc), strings.clone(line[eq + 1:], alloc)})
	}
	return false
}

// The index of the section named, added at the end when there is none.
ini_section :: proc(ini: ^Ini, name: string) -> int {
	for s, i in ini.sections {
		if s == name {
			return i
		}
	}
	append(&ini.sections, strings.clone(name, virtual.arena_allocator(&ini.arena)))
	return len(ini.sections) - 1
}

// The index of the section named, or -1.
ini_find :: proc(ini: ^Ini, name: string) -> int {
	for s, i in ini.sections {
		if s == name {
			return i
		}
	}
	return -1
}

ini_get :: proc(ini: ^Ini, section: int, key: string) -> (value: string, found: bool) {
	for e in ini.entries {
		if e.section == section && e.key == key {
			return e.value, true
		}
	}
	return "", false
}

// IniStorage writes true as "1" and false as an empty value.
ini_bool :: proc(ini: ^Ini, section: int, key: string) -> bool {
	v, _ := ini_get(ini, section, key)
	return v != "" && v != "0" && v != "false"
}

// Sets key in section to value, adding it after the section's last key
// when it is not there. The file is not written: see ini_save.
ini_set :: proc(ini: ^Ini, section: int, key, value: string) {
	assert(section >= 0 && section < len(ini.sections))
	alloc := virtual.arena_allocator(&ini.arena)
	for &e in ini.entries {
		if e.section == section && e.key == key {
			e.value = strings.clone(value, alloc)
			return
		}
	}
	append(&ini.entries, Ini_Entry{section, strings.clone(key, alloc), strings.clone(value, alloc)})
}

ini_set_bool :: proc(ini: ^Ini, section: int, key: string, on: bool) {
	ini_set(ini, section, key, on ? "1" : "")
}

// The text of ini, sections and keys in their order.
ini_text :: proc(ini: ^Ini, allocator := context.allocator) -> string {
	b := strings.builder_make(allocator)
	newline := ini.crlf ? "\r\n" : "\n"
	for name, s in ini.sections {
		strings.write_byte(&b, '[')
		strings.write_string(&b, name)
		strings.write_byte(&b, ']')
		strings.write_string(&b, newline)
		for e in ini.entries {
			if e.section != s {
				continue
			}
			strings.write_string(&b, e.key)
			strings.write_byte(&b, '=')
			strings.write_string(&b, e.value)
			strings.write_string(&b, newline)
		}
		strings.write_string(&b, newline)
	}
	return strings.to_string(b)
}

// Reads the file at path. A missing file is an empty ini, as the
// original launcher takes it.
ini_load :: proc(path: string) -> (ini: Ini, err: os.Error) {
	ini.path = strings.clone(path, virtual.arena_allocator(&ini.arena))
	data, rerr := os.read_entire_file(path, context.temp_allocator)
	if rerr == .Not_Exist {
		return ini, nil
	}
	if rerr != nil {
		return ini, rerr
	}
	if !ini_parse(&ini, string(data)) {
		return ini, .Invalid_File
	}
	return ini, nil
}

// Writes ini to its path through a file beside it, so a crash leaves
// the old file whole.
ini_save :: proc(ini: ^Ini) -> os.Error {
	text := ini_text(ini, context.temp_allocator)
	tmp := strings.concatenate({ini.path, ".tmp"}, context.temp_allocator)
	os.write_entire_file(tmp, transmute([]u8)text) or_return
	return os.rename(tmp, ini.path)
}

ini_destroy :: proc(ini: ^Ini) {
	delete(ini.sections)
	delete(ini.entries)
	virtual.arena_destroy(&ini.arena)
}

// Drops a section and its keys; the sections after it move up by one.
// The file is not written: see ini_save.
ini_remove_section :: proc(ini: ^Ini, section: int) {
	assert(section >= 0 && section < len(ini.sections))
	kept := 0
	for e in ini.entries {
		if e.section == section {
			continue
		}
		moved := e
		if moved.section > section {
			moved.section -= 1
		}
		ini.entries[kept] = moved
		kept += 1
	}
	resize(&ini.entries, kept)
	ordered_remove(&ini.sections, section)
}

// True for a name a section can take: not empty, with no bracket and no
// line break, which would end the `[section]` line early.
ini_name_ok :: proc(name: string) -> bool {
	return name != "" && strings.index_any(name, "[]\r\n") < 0 && strings.trim_space(name) == name
}

// Gives a section another name. False, and nothing changed, when the
// name cannot be one or another section has it.
ini_rename_section :: proc(ini: ^Ini, section: int, name: string) -> bool {
	assert(section >= 0 && section < len(ini.sections))
	if ini.sections[section] == name {
		return true
	}
	if !ini_name_ok(name) || ini_find(ini, name) >= 0 {
		return false
	}
	ini.sections[section] = strings.clone(name, virtual.arena_allocator(&ini.arena))
	return true
}
