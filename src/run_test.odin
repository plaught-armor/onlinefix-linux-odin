package ofl

import "core:os"
import "core:testing"
import "core:time"

@(test)
steam_command_follows_flatpak :: proc(t: ^testing.T) {
	native := steam_command("/home/u/.steam/steam")
	testing.expect_value(t, len(native), 2)
	testing.expect_value(t, native[0], "steam")
	flatpak := steam_command("/home/u/.var/app/com.valvesoftware.Steam/.local/share/Steam")
	testing.expect_value(t, len(flatpak), 4)
	testing.expect_value(t, flatpak[0], "flatpak")
	testing.expect_value(t, flatpak[2], FLATPAK_STEAM)
}

@(test)
exit_unusual_cases :: proc(t: ^testing.T) {
	testing.expect(t, exit_unusual(2 * time.Second, 0, false))
	testing.expect(t, exit_unusual(time.Hour, 3, false))
	testing.expect(t, !exit_unusual(time.Hour, 0, false))
	// Close was pressed: neither a quick end nor a code is told.
	testing.expect(t, !exit_unusual(2 * time.Second, 1, true))
}

// game_ended keeps the code the process ended with.
@(test)
game_ended_keeps_exit_code :: proc(t: ^testing.T) {
	p, err := os.process_start({command = {"sh", "-c", "exit 3"}})
	testing.expect_value(t, err, nil)
	if err != nil {
		return
	}
	r := Running{process = p, started = time.now()}
	ended := false
	for _ in 0 ..< 500 {
		if game_ended(&r) {
			ended = true
			break
		}
		time.sleep(10 * time.Millisecond)
	}
	testing.expect(t, ended)
	testing.expect_value(t, r.exit_code, 3)
}

// Without Steam's overlay library the overlay is never ready, whether
// or not Steam runs.
@(test)
overlay_not_ready_without_steam :: proc(t: ^testing.T) {
	testing.expect(t, !overlay_ready("/nonexistent/steam"))
	testing.expect(t, !overlay_ready(""))
}
