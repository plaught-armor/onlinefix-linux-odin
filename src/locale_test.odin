package ofl

import "core:testing"

// The names that read the same in every language.
@(private = "file")
SAME_TEXTS := [?]string{"", "Proton", "SteamDB", "ProtonDB", "Steam", "Winetricks", "Steam Linux Runtime", "Steam Runtime", "umu-launcher"}

@(private = "file")
same_text :: proc(en: string) -> bool {
	for s in SAME_TEXTS {
		if s == en {
			return true
		}
	}
	return false
}

// The % verbs of a format, in order, as one string.
@(private = "file")
verbs :: proc(format: string, out: []u8) -> string {
	n := 0
	for i := 0; i < len(format) - 1; i += 1 {
		if format[i] == '%' && n + 1 < len(out) {
			out[n], out[n + 1] = '%', format[i + 1]
			n += 2
			i += 1
		}
	}
	return string(out[:n])
}

@(test)
locale_picked :: proc(t: ^testing.T) {
	testing.expect_value(t, locale_pick("", "", ""), Language.English)
	testing.expect_value(t, locale_pick("", "", "ru_RU.UTF-8"), Language.Russian)
	testing.expect_value(t, locale_pick("C", "", "ru_RU.UTF-8"), Language.English)
	testing.expect_value(t, locale_pick("", "ru_UA.UTF-8", "en_US.UTF-8"), Language.Russian)
	testing.expect_value(t, locale_pick("en_GB.UTF-8", "", ""), Language.English)
	testing.expect_value(t, locale_pick("", "", "tr_TR.UTF-8"), Language.Turkish)
}

@(test)
locale_tables_covered :: proc(t: ^testing.T) {
	locale_use(.Russian)
	defer locale_end()
	tables: [dynamic]string
	defer delete(tables)
	for s in START_ERROR_TEXT {append(&tables, s)}
	for s in SHORTCUT_LABELS {append(&tables, s)}
	for s in TAB_LABELS {append(&tables, s)}
	for s in LAUNCHER_TAB_LABELS {append(&tables, s)}
	for s in FORM_TITLES {append(&tables, s)}
	for s in UTILITIES {append(&tables, s)}
	for s in FOLDERS {append(&tables, s)}
	for g in GAME_TEXTS {append(&tables, g.label)}
	for p in LAUNCHER_PATHS {append(&tables, p.label)}
	for f in LAUNCHER_FLAGS {append(&tables, f.label, f.hint)}
	for f in GAME_FLAGS {append(&tables, f.label, f.hint)}
	for s in RUNTIME_LABELS {append(&tables, s)}
	for s in RUNTIME_HINTS {append(&tables, s)}
	for tile in TILES {append(&tables, tile.label)}
	append(&tables, ABOUT, ORIGINAL_BY)
	for en in tables {
		testing.expectf(t, same_text(en) || tr(en) != en, "no Russian for %q", en)
	}
	tr_ru: [32]u8
	tr_en: [32]u8
	for pair in RU_TEXTS {
		testing.expectf(t, pair[1] != "", "empty Russian for %q", pair[0])
		testing.expectf(t, verbs(pair[0], tr_en[:]) == verbs(pair[1], tr_ru[:]), "verbs differ in %q", pair[0])
	}
	testing.expect_value(t, tr("not in the table"), "not in the table")
}

// Turkish has every text Russian has, with the same format verbs. It
// reads TR_TEXTS itself: the Russian test holds the shared tr() table,
// and tests run at once.
@(test)
locale_turkish_complete :: proc(t: ^testing.T) {
	turkish := make(map[string]string, len(TR_TEXTS))
	defer delete(turkish)
	for pair in TR_TEXTS {
		turkish[pair[0]] = pair[1]
	}
	tr_tr: [32]u8
	tr_en: [32]u8
	testing.expect_value(t, len(TR_TEXTS), len(RU_TEXTS))
	for pair in RU_TEXTS {
		text, found := turkish[pair[0]]
		testing.expectf(t, found && (same_text(pair[0]) || text != pair[0] || pair[0] == "%s" || pair[0] == "Prefix" || pair[0] == "Program"), "no Turkish for %q", pair[0])
	}
	for pair in TR_TEXTS {
		testing.expectf(t, pair[1] != "", "empty Turkish for %q", pair[0])
		testing.expectf(t, verbs(pair[0], tr_en[:]) == verbs(pair[1], tr_tr[:]), "verbs differ in %q", pair[0])
	}
	testing.expect_value(t, turkish["Play"], "Oyna")
}
