package ofl

import "core:fmt"
import "core:os"
import "core:strings"

// A game's banner and icon from Steam, by its app ID: the banner is the
// store's header.jpg, the icon the one Steam's library and SteamDB show,
// whose file name the store's public IStoreBrowseService API gives. No
// key or account is needed. When the Steam icon cannot be had, the
// icon is taken from the game's program instead, as the original does;
// icon.odin reads both, so neither ffmpeg nor icoextract is needed.

// The launcher setting that keeps the launcher from fetching game art on
// its own; off by default, so art is fetched.
STEAM_ART_OFF_KEY :: "noSteamArt"

// Arguments: $1 the program, or empty; $2 the app ID, or empty; $3 the
// banner's path; $4 the icon's path; $5 this program, whose --icon makes
// the PNGs. Each picture is downloaded beside
// its place and moved in only when whole, so a failed fetch keeps the
// old one. Exits 1 when a Steam picture could not be had.
STEAM_ART_SCRIPT :: `
fail=0
got_icon=0
if [ -n "$2" ]; then
	mkdir -p "$(dirname "$3")" "$(dirname "$4")" || exit 1
	if curl -fsSL --max-time 30 -o "$3.part" "https://cdn.akamai.steamstatic.com/steam/apps/$2/header.jpg"; then
		mv -f "$3.part" "$3"
	else
		rm -f "$3.part"; fail=1
	fi
	hash=$(curl -fsSL --max-time 30 -G "https://api.steampowered.com/IStoreBrowseService/GetItems/v1" \
		--data-urlencode "input_json={\"ids\":[{\"appid\":$2}],\"context\":{\"language\":\"english\",\"country_code\":\"US\"},\"data_request\":{\"include_assets\":true}}" |
		sed -n 's/.*"community_icon":"\([0-9a-f]*\)".*/\1/p')
	if [ -n "$hash" ] &&
		curl -fsSL --max-time 30 -o "$4.jpg" "https://cdn.cloudflare.steamstatic.com/steamcommunity/public/images/apps/$2/$hash.jpg" &&
		"$5" --icon "$4.jpg" "$4.png" && mv -f "$4.png" "$4"; then
		got_icon=1
	else
		fail=1
	fi
	rm -f "$4.jpg" "$4.png"
fi
if [ "$got_icon" = 0 ] && [ -n "$1" ]; then
	mkdir -p "$(dirname "$4")"
	if "$5" --icon "$1" "$4.png"; then
		mv -f "$4.png" "$4"
	else
		rm -f "$4.png"
	fi
fi
exit $fail
`

// An app ID worth asking Steam about: digits only.
steam_id_valid :: proc(id: string) -> bool {
	return id != "" && len(id) <= 12 && strings.trim(id, "0123456789") == ""
}

// Whether the launcher may fetch game art when a game is added.
steam_art_on :: proc(w: ^Window) -> bool {
	s := ini_find(w.launcher, "User Settings")
	return s < 0 || !ini_bool(w.launcher, s, STEAM_ART_OFF_KEY)
}

// Where a game's Steam pictures are kept: one banner and one icon per
// app ID, so fetching again replaces them.
steam_art_paths :: proc(w: ^Window, id: string, allocator := context.temp_allocator) -> (banner, icon: string) {
	own := path_join({w.paths.home, ".config/OFME-Linux"}, context.temp_allocator)
	banner = path_join({own, "banners", fmt.tprintf("%s.jpg", id)}, allocator)
	icon = path_join({own, "icons", fmt.tprintf("steam-%s.png", id)}, allocator)
	return
}

// Starts the fetch in the background; the pictures show once it ends.
// id may be empty to take only the program's icon.
steam_art_start :: proc(w: ^Window, program, id, banner, icon: string) -> bool {
	assert(id == "" || steam_id_valid(id))
	// This program as it runs, not its AppImage: the mount stays while
	// the window is open, and a new one is not made for each icon.
	self, err := os.get_executable_path(context.temp_allocator)
	if err != nil {
		self = w.self
	}
	return helper_start(w, {"sh", "-c", STEAM_ART_SCRIPT, "ofl-art", program, id, banner, icon, self}, kind = .Steam_Art)
}

// After a fetch: the pictures are read again, and a failure is told.
steam_art_done :: proc(w: ^Window, ok: bool) {
	looks_drop(w)
	if !ok {
		toast(w, "Some of the game's art could not be fetched from Steam.")
	}
}
