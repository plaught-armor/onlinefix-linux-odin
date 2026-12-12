# ofl — OnlineFix Linux Launcher, in Odin

An unofficial port of [onlinefix-linux](https://github.com/ZzEdovec/onlinefix-linux)
(JPHP/DevelNext on Java 8) to Odin, with a microui + SDL3 window. It is
not made by or tied to the original's authors or to online-fix.me, and
it holds no game files or fixes: it only launches games already on disk.

It reads and writes the original launcher's files, so both can be used on
the same games:

- `~/.config/OFME-Linux/Games.ini` — the games and their settings
- `~/.config/OFME-Linux/Launcher.ini` — `[User Settings]` (`protonsPath`, `prefixesPath`, `installsPath`, `downloadsPath`, `defaultProton`, `noSteamRequest`, `fullscreen`, `gamesUsesWined3d`, `gamesUsesWayland`, `noSteamArt`, `sharedPrefix`)
- `~/.local/share/OnlineFix Linux Launcher/protons` — the Proton builds

Close the Java launcher before changing settings here: it saves its own
copy of Games.ini over yours.

## Install

From a release, take `OnlineFix_Launcher-x86_64.AppImage` and run:

    chmod +x OnlineFix_Launcher-x86_64.AppImage
    ./OnlineFix_Launcher-x86_64.AppImage install

That copies it to `~/.local/bin/ofl` and adds OnlineFix Launcher to the
app menu; the downloaded file can then be deleted. `ofl uninstall`
takes them away again and keeps Games.ini, the prefixes and the Proton
builds. The AppImage also runs in place without installing.

It needs Steam (for its runtime and overlay; `noSteamRequest` skips
starting it) and fonts such as Noto Sans or DejaVu Sans from the system.

## Build

Needs Odin (with `vendor:sdl3`, `vendor:microui`, `vendor:stb`) and SDL3.

    ./install.sh          # build, then install to ~/.local/bin/ofl with an app menu entry
    ./install.sh remove   # take that away again (games and prefixes stay)
    ./build.sh            # only build/ofl
    odin test src         # the tests
    ./package.sh          # build/OnlineFix_Launcher-x86_64.AppImage

The AppImage runs on any x86_64 distro with glibc 2.31 or newer (Ubuntu
20.04, Debian 11 and later). `package.sh` links ofl, and an SDL3 it builds
from source once, against glibc 2.31 with `zig cc`, and refuses a result
that still needs a newer glibc. It needs zig, cmake, ninja and curl, plus
the headers SDL's backends build against (wayland, libX11, libxkbcommon,
pipewire, ...); it downloads SDL and appimagetool into `build/`. Fonts and
SDL's video and audio backends come from the user's system at run time.

## Use

    ofl                   # the window
    ofl list              # the games and Proton builds
    ofl run <game>        # start a game by its Games.ini name and wait
    ofl <game>            # the same, as the original desktop shortcuts call it

A game is started as the original does it: through the Steam Linux
Runtime when it is on (SteamLinuxRuntime_4, sniper or soldier, picked
from the GE-Proton version), with the Steam overlay, WineD3D, Wayland,
DLL overrides, extra environment and arguments of its settings. Steam is
started first when it is not running, unless `noSteamRequest` is set.
"GE-Proton Latest" is the newest build in the Proton folder. A game with
no Proton set uses the launcher's `defaultProton`.

Proton builds are looked for in the launcher's Proton folder, the
`compatibilitytools.d` of every Steam root (native and Flatpak),
Heroic's `tools/proton` (native and Flatpak), Lutris's
`runners/proton`, `/usr/share/steam/compatibilitytools.d`, and
`steamapps/common` of every Steam library. A build found anywhere is
used in place and never downloaded again.

The launcher settings' Proton tab lists the builds: the launcher's own
with Remove, those found elsewhere, and the GE-Proton releases installed
nowhere with Download. Remove asks again first, naming how many games
run with that build. Downloads go to the Proton folder; one cut off by
the network keeps its `.part` file and the next Download goes on from
there (Stop throws it away). The release
list comes from GitHub and is cached for an hour in
`~/.cache/ofl/ge-releases.json`. A "GE-Proton Latest" game runs with the
newest release when it is installed, else the newest GE-Proton found
(the launcher's own first). Only when no GE-Proton is installed at all
does Play (or `ofl run`) download the newest release first; a newer
release is otherwise left to the Proton tab. Steam is found at
`~/.steam/steam`, or the Flatpak's `~/.var/app/com.valvesoftware.Steam`.
A game with a Steam id runs with `SteamGameId` set, so its window class
is `steam_app_<id>`, and its desktop shortcut carries the same
`StartupWMClass`.

"Add game" asks for the game's folder, lists the programs in it (skipping
installers, redistributables and crash reporters, and never walking into
prefixes or following links), and reads the OnlineFix files beside them:
DLL overrides, the real and fake Steam ids, and the FreeTP and
`ExtraProtection` patches the original makes to the fix's ini. The
banner is fetched from Steam and the icon taken from the program with
`curl`, `icoextract` and `ffmpeg` when they are installed. As the
original does, OnlineFix's Photon `Launcher.exe` (beside
`launch_data.of*` or `onlinefix.json`) gets the `Newtonsoft.Json.dll` it
needs: the game's own copy is linked in, else the bundled one (MIT,
`assets/newtonsoft`) is written. The folder
picker opens in `downloadsPath` when it is set.

A `.rar` in the folder (the first part of a split archive) can be added
too: its programs are listed with `unrar` (which must be installed),
trying the typed password, none, then OnlineFix's `online-fix.me`. The
archive is unpacked into "Install to" (by default the installs folder),
and can be removed once added. A folder with a `*.ftp` file beside a
setup program is an installer: it is run silently with the picked
Proton into "Install to", optionally followed by another program, and
the add form then opens on the installed folder; the installer's folder
can be removed once added, unless the launcher or a game uses it.

`argsBefore` and `argsAfter` split on spaces as the original does; `"..."`,
`'...'` or a backslash keep a space in one argument.

Removing a game never deletes the home folder, the launcher's or Steam's
folders, the prefixes folder, or a folder another game uses. A prefix
another game also runs in is kept while the game itself is removed.

"One prefix for all new games" (`sharedPrefix`, launcher settings,
Launcher tab) gives each new game `<prefixes>/Shared` in place of a
prefix named after it, so runtimes installed once serve every game. The
games then share that prefix's Proton upgrades and its registry, and a
game that breaks the prefix breaks it for all of them. Games added
before keep their own prefix; a game's prefix can still be changed in
its settings.

The window follows the original's look: banner cards, the game menu that
slides in from the right with Play, Debug, Settings, Remove, Utilities,
Run, Folders, SteamDB, ProtonDB and Steam, and the shortcut switches.
The text is in English, Russian or Turkish, picked from `LC_ALL`,
`LC_MESSAGES` or `LANG` as the original does. The Turkish follows the
translation offered in upstream issue #40 where it overlaps; the rest
has not been checked by a native speaker yet.
A debug run writes the game's output to `~/.cache/ofl/<game>.log` and
opens it when the game ends.

To compare the window with the original without a desktop screenshot:

    OFL_SHOT=build/shot.png OFL_SHOT_SHOW=panel build/ofl

writes the window's picture after a few frames and closes. `OFL_SHOT_SHOW`
is empty for the game list, `panel` for the first game's menu, or `game`,
`launcher`, `remove` or `debug` for that form, or `protons` for the
launcher form's Proton tab. `OFL_SHOT_ADD=<folder>`
opens the add form for that folder instead.
