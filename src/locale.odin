package ofl

import "core:os"
import "core:strings"

// The languages the launcher speaks, as the original's locale folder.
Language :: enum {
	English,
	Russian,
	Turkish,
}

// The language picked at start, and its texts keyed by the English.
@(private = "file")
locale_language: Language

@(private = "file")
locale_texts: map[string]string

// The language the first set locale variable names, as the C library
// reads them: LC_ALL, then LC_MESSAGES, then LANG.
locale_pick :: proc(lc_all, lc_messages, lang: string) -> Language {
	for value in ([3]string{lc_all, lc_messages, lang}) {
		if value == "" {
			continue
		}
		switch {
		case strings.has_prefix(value, "ru"):
			return .Russian
		case strings.has_prefix(value, "tr"):
			return .Turkish
		}
		return .English
	}
	return .English
}

// Picks the language from the environment and fills its texts.
locale_begin :: proc() {
	lc_all := os.get_env("LC_ALL", context.temp_allocator)
	lc_messages := os.get_env("LC_MESSAGES", context.temp_allocator)
	lang := os.get_env("LANG", context.temp_allocator)
	locale_use(locale_pick(lc_all, lc_messages, lang))
}

// Each language's texts, keyed by the English; English needs none.
@(private = "file")
locale_table :: proc(language: Language) -> [][2]string {
	switch language {
	case .English:
		return nil
	case .Russian:
		return RU_TEXTS[:]
	case .Turkish:
		return TR_TEXTS[:]
	}
	return nil
}

// Switches the language.
locale_use :: proc(language: Language) {
	locale_end()
	locale_language = language
	table := locale_table(language)
	if len(table) == 0 {
		return
	}
	locale_texts = make(map[string]string, len(table))
	for pair in table {
		assert(pair[0] not_in locale_texts, "a text is in the table twice")
		locale_texts[pair[0]] = pair[1]
	}
}

locale_end :: proc() {
	delete(locale_texts)
	locale_texts = nil
	locale_language = .English
}

// The text in the picked language; the English when it has none.
tr :: proc(en: string) -> string {
	if locale_language == .English || en == "" {
		return en
	}
	if text, ok := locale_texts[en]; ok {
		return text
	}
	return en
}
