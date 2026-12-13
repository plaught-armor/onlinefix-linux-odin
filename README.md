# ofl — OnlineFix Linux Launcher, in Odin

A fast, native Linux game launcher for Windows games that use
online-fix.me multiplayer fixes, run through Wine, Proton, GE-Proton or
umu-launcher. **[Download the AppImage](https://github.com/plaught-armor/onlinefix-linux-odin/releases/latest)**:
one 1.4 MB file, no Java, no install step, any x86_64 distro with
glibc 2.31 or newer.

- **Native and lightweight:** written in Odin with SDL3. Starts at once,
  runs on Wayland and X11, and draws without the GPU: the AppImage idles
  in under 20 MB of memory.
- **Drag and drop:** drop a game folder, an executable or an archive on
  the window to add it. Banners, icons and Steam app IDs are found for you.
- **Proton made simple:** picks the newest GE-Proton it finds, downloads
  one when there is none, and can run games in the Steam Linux Runtime
  or through umu-launcher.
- **Fix-aware:** applies Fix Repair archives with a backup of every file
  replaced, and warns when a game's fix is missing or was undone.
- **Per-game prefixes and settings,** with English, Russian and Turkish
  interfaces.
- **Updates itself:** the AppImage offers a new release in the window and
  installs it after checking its sha256.

Use it only with games you own. The launcher contains no games, fixes or
links to them.

An unofficial port of [onlinefix-linux](https://github.com/ZzEdovec/onlinefix-linux)
to Odin, with a microui + SDL3 window in place of the original's
JPHP/DevelNext on Java 8.

- Not made by or tied to the original's authors or to online-fix.me.
- Holds no game files or fixes: it only launches games already on disk.
- Shares the original's settings files, so both can be used on the same
  games.

## Screenshots

`docs/shots.sh` takes these from your own games list.

| | |
|---|---|
| ![The game list](docs/games.png) | ![A game's menu](docs/game-menu.png) |
| The game list | A game's menu |
| ![A game's Run settings](docs/game-run.png) | ![The Defaults tab: what new games start with](docs/defaults.png) |
| A game's Run settings | The Defaults tab: what new games start with |

## Install

Download `OnlineFix_Launcher-x86_64.AppImage` from a release, then:

    chmod +x OnlineFix_Launcher-x86_64.AppImage
    ./OnlineFix_Launcher-x86_64.AppImage install

- This copies it to `~/.local/bin/ofl` and adds OnlineFix Launcher to the
  app menu. The downloaded file can be deleted afterwards.
- `ofl uninstall` removes it again. Games, prefixes and Proton builds
  are kept.
- The AppImage also runs in place without installing.
- When a newer release is out, an Update pill shows at the bottom of
  the window. Pressing it downloads the release's AppImage, checks it
  against the sha256 GitHub lists for it, and puts it in place of the
  running file (installed or not); the pill fills as it downloads, and
  Restart then opens the new version.
  The check asks GitHub at most once an hour, when the launcher starts;
  Check for updates in Settings > About asks again at once. A build
  from source is never offered one.
  When the AppImage sits in a folder only root can write (`/opt`,
  `/usr/local/bin`), the release page opens instead, to download it by
  hand.

Requirements:

- x86_64 Linux with glibc 2.31 or newer (Ubuntu 20.04, Debian 11 and
  later).
- Steam, for its runtime and overlay.
- A system font such as Noto Sans or DejaVu Sans.

Optional: `unrar` to add `.rar` archives and Fix Repair archives, and
`winetricks` for the game menu's Winetricks entry. Without them the rest
works, and the launcher says what is missing when it is needed.

If the AppImage stops at start with an error about FUSE (some minimal
or immutable systems and containers lack it), run it as
`./OnlineFix_Launcher-x86_64.AppImage --appimage-extract-and-run install`,
or set `APPIMAGE_EXTRACT_AND_RUN=1`.

## Use

    ofl                   # the window
    ofl list              # the games and Proton builds
    ofl run <game>        # start a game by its Games.ini name and wait
    ofl <game>            # the same, as the original desktop shortcuts call it

### Adding a game

"Add game" asks for the game's folder and lists the programs in it.
Installers, redistributables and crash reporters are skipped; prefixes
and links are never walked into. A folder, program or archive can also
be dropped on the window; a dropped file is the one picked. When a game
from that folder is in the list already, a toast says so.

It reads the OnlineFix files beside the program:

- DLL overrides.
- The real and fake Steam ids.
- The FreeTP and `ExtraProtection` patches the original makes to the
  fix's ini.

The banner and icon come from Steam; when Steam has no icon, it is taken
from the program itself. Only `curl` is needed for either. The folder picker opens
in `downloadsPath` when it is set.

OnlineFix's Photon `Launcher.exe` (beside `launch_data.of*` or
`onlinefix.json`) needs `Newtonsoft.Json.dll`. The game's own copy is
linked in, else the bundled one (MIT, `assets/newtonsoft`) is written.

### Archives and installers

- **`.rar`** (or the first part of a split one): its programs are listed
  with `unrar`, which must be installed. Passwords tried: the one typed,
  none, then `online-fix.me`. It is unpacked into "Install to" (the
  installs folder by default) and can be removed once added.
- **Installer** (a `*.ftp` file beside a setup program): run silently
  with the picked Proton into "Install to", optionally followed by
  another program. The add form then opens on the installed folder. The
  installer's folder can be removed once added, unless something uses
  it.
- **Fix Repair** (a `.rar` that holds only OnlineFix's crack, no game):
  apply it with **Folders → Apply a Fix Repair archive** on the game. It
  is unpacked over the game folder that already holds most of its
  files. The files it replaces are first copied into
  `.ofl-backup/<date>/` in that folder. The game's DLL overrides and
  Steam IDs are then read again from the new crack.

After a game is added, after a Fix Repair, and on Play, the crack is
checked. A toast says to apply a Fix Repair when the game folder has no
OnlineFix files, when a DLL the overrides load is gone, or when a DLL
OnlineFix replaced is the original again, as after a game update. Play
still starts the game.

### Running a game

A game starts the way the original starts it:

- In the runtime picked for it: this system, the Steam Linux Runtime
  (SteamLinuxRuntime_4, sniper or soldier, picked from the GE-Proton
  version), or umu-launcher; see Settings below.
- With its settings: Steam overlay, WineD3D, Wayland, DLL overrides,
  extra environment and arguments.
- Steam is started first when it is not running, unless `noSteamRequest`
  is set. The Flatpak Steam is started with `flatpak run` when it is the
  Steam in use.
- A game with a Steam id runs with `SteamGameId` set, so its window class
  is `steam_app_<id>`. Its desktop shortcut carries the same
  `StartupWMClass`.

`argsBefore` and `argsAfter` split on spaces as the original does.
`"..."`, `'...'` or a backslash keep a space inside one argument.

A debug run writes the game's output to `~/.cache/ofl/<game>.log` and
opens it when the game ends. A plain run keeps Wine's errors only
(`WINEDEBUG=-all,err+module`) in `~/.cache/ofl/<game>.last.log`. When a
plain run closes within 15 seconds, or with an exit code other than 0,
the launcher reads that log and says what it found: a missing DLL (with
the Winetricks verb that installs it), anti-cheat, a Steam API failure,
a Vulkan driver error or an unhandled exception. Press that message to
see the log or to report the problem.

### Proton builds

Builds are looked for in:

- the launcher's Proton folder
- `compatibilitytools.d` of every Steam root (native and Flatpak)
- Heroic's `tools/proton` (native and Flatpak)
- Lutris's `runners/proton`
- `/usr/share/steam/compatibilitytools.d`
- `steamapps/common` of every Steam library

A build found anywhere is used in place and never downloaded again.

Which build a game gets:

- Its own choice, or the launcher's `defaultProton` when it has none.
- "GE-Proton Latest" means the newest release when it is installed, else
  the newest GE-Proton found (the launcher's own first).
- Only when no GE-Proton is installed at all does Play (or `ofl run`)
  download the newest release first.

The launcher settings' **Protons** tab sets the default build for new
games, then lists:

- the builds in the launcher's Proton folder or in Steam's
  `compatibilitytools.d` (where ProtonUp-Qt and the like put them), with
  Remove. Remove asks again first and says how many games use that
  build.
- builds found elsewhere (Steam's own Protons, the system's, Heroic's,
  Lutris's), which stay.
- GE-Proton releases not installed anywhere, with Download.

Downloads go to the Proton folder. A downloading build's row fills as
it downloads, with its percent at the right, then shows Unpacking... while
the archive unpacks. One cut off by the network keeps its
`.part` file, and the next Download continues from there; Stop throws
it away. The release list comes from GitHub and is cached for an hour
in `~/.cache/ofl/ge-releases.json`.

### Settings

Each setting says under its name what it does.

A game's settings (its menu, Run and Graphics tabs):

| Setting | Does |
|---|---|
| Runtime | What Proton runs in: This system, Steam Runtime or umu-launcher (see below). The switches under it change with it: those for one runtime show only while it is picked. |
| Use Steam Overlay | Steam's Shift+Tab overlay in the game, in any of the three runtimes; Steam must be running. |
| Skip umu's game fixes | umu-launcher only. umu applies none of its per-game fixes (`PROTONFIXES_DISABLE=1`), for a game a fix breaks. |
| Use WINED3D | `PROTON_USE_WINED3D=1`. DirectX is turned into OpenGL by Wine's own wined3d, in place of into Vulkan by DXVK. It helps old DirectX 8 and 9 games that glitch under DXVK, and a GPU without Vulkan. It is mostly much slower, so leave it off unless a game breaks without it. |
| Use native Wayland | `PROTON_ENABLE_WAYLAND=1`. Wine draws the game's window straight on the Wayland desktop, without XWayland (the layer that runs X11 programs on Wayland). It can give HDR, sharper fractional scaling and one layer less. It is still experimental: fullscreen, mouse capture or window placement break in some games. It needs a recent Proton (GE-Proton or Proton 10 and later) and does nothing on an X11 desktop. |

**This system, Steam Runtime or umu-launcher.** A game can run Proton
three ways. The Steam Linux Runtime is a small, fixed Linux system (a set of
libraries in a container) that Steam ships and that Valve builds and
tests Proton against; umu-launcher runs the same container without
Steam.

- **Steam Runtime** (the default, as in the original): the game runs
  inside the container the way Steam runs Proton games.
  - For: it behaves the same on any distribution, because the game sees
    Valve's libraries, not yours. It is what Proton is tested in.
  - Against: Steam must be installed and must have downloaded the
    runtime the Proton needs (SteamLinuxRuntime_4 for GE-Proton 11 and
    later, sniper for 8 to 10, soldier before that); when it has not,
    the game starts without it and says so. The container hides
    folders outside your home and some mods, injectors and overlays.
- **umu-launcher** (`umu-run`, as Lutris, Heroic and Faugus use): the
  same container, fetched and kept up to date by umu itself.
  - For: no Steam needed for the runtime. umu applies its database of
    per-game fixes (protonfixes) by the game's Steam id, and picks the
    runtime the Proton build asks for.
  - Against: umu must be installed (see Installing umu-launcher
    below). It checks for a newer runtime when a
    game starts, so a start can wait on a download (a few hundred MB
    the first time, into `~/.local/share/umu`). It sets `SteamAppId` to
    the game's own id, as Steam does; the other two ways leave it
    unset. One more program between the launcher and the game when
    something breaks. When `umu-run` is missing, the game runs in the
    Steam Linux Runtime instead.
- **This system**: Proton runs straight on your system's libraries.
  - For: starts a little faster, and sees everything the container
    hides.
  - Against: when your libraries and Proton disagree you get crashes
    the container would have kept away. Usually fine on an up-to-date
    distribution, not guaranteed.

Keep the Steam Runtime unless a game fails in it. Pick umu-launcher
when Steam is not installed, or when a game needs a fix umu knows.
Pick This system when a game fails inside the container and works
outside, or needs something the container blocks.

**Installing umu-launcher.** When `umu-run` is not found, the Runtime
dropdown (on a game's Run tab, or the Defaults tab) lists "Install
umu-launcher" in place of umu-launcher. It opens a form that says what
Install will do on your system, and does it (the button shows a moving
band while it works); Done then picks
umu-launcher as the runtime:

- Arch and systems built on it (Manjaro, EndeavourOS, CachyOS):
  `pacman -S umu-launcher`, so the system keeps it up to date.
- Fedora: the `.rpm` for your Fedora version from umu-launcher's newest
  GitHub release, installed with dnf.
- Debian 12 and 13, and Ubuntu 24.04 and 26.04 (and systems built on
  it, such as Linux Mint): the two `.deb` files for your version from
  that release, installed with apt.

These ask for your password through your desktop's usual dialog
(pkexec). Install for me only, and Install on any other system
(SteamOS, NixOS, Bazzite and other image-based systems, or when pkexec
is missing), needs no password: it puts the zipapp from that release
in `~/.local/share/OnlineFix Linux Launcher/umu/`, for your user only,
and needs python3. When an install fails the form says why and what to
do next; Details opens `umu-install.log` in the same folder, with what
the package manager said.

The launcher settings' Paths tab sets the folders for downloads,
installs, Proton builds and prefixes. Type a path, or press the folder
button at the right end of a box to pick one; an empty box means the
launcher's own folder under `~/.local/share/OnlineFix Linux Launcher`.

The launcher settings, Defaults tab, hold what a new game starts with.
Games added earlier keep their own settings. The runtime starts as
Steam Runtime and Use Steam Overlay starts on, as in the original; a
new game gets the Steam Runtime only when the runtime its Proton needs
is installed, and This system otherwise, and the overlay only when
Steam is installed and running when the game is added. In `Launcher.ini`, This system
is written as `gamesNoSteamRuntime`, umu-launcher as `gamesUsesUmu`,
Use Steam Overlay off as `gamesNoSteamOverlay`, and Skip umu's game
fixes as `gamesUmuNoFixes`.

The Launcher tab:

| Switch | Does |
|---|---|
| Fullscreen main window | Opens the launcher full screen. |
| Do not require running Steam | Plays a game without starting Steam first and waiting for it to sign in. |
| Don't fetch game art from Steam | New games get no cover or banner downloaded from Steam. |
| One prefix for all new games | See Prefixes below. |

### Prefixes

Each new game gets its own prefix, named after it, under the prefixes
folder.

"One prefix for all new games" (launcher settings, Launcher tab) gives
new games `<prefixes>/Shared` instead, so runtimes installed once serve
every game. The catch: those games share the prefix's Proton upgrades
and registry, and one game breaking the prefix breaks it for all.
Games added earlier keep their own prefix, and any game's prefix can be
changed in its settings.

### Removing a game

Removing a game never deletes:

- the home folder, the launcher's folders or Steam's
- the prefixes folder
- a folder another game uses

A prefix another game also runs in is kept; the game itself is still
removed.

### Languages

English, Russian or Turkish, picked from `LC_ALL`, `LC_MESSAGES` or
`LANG` as the original does. The Turkish follows the translation offered
in upstream issue #40 where it overlaps; the rest has not been checked
by a native speaker yet.

## Files

Shared with the original launcher:

- `~/.config/OFME-Linux/Games.ini`: the games and their settings.
- `~/.config/OFME-Linux/Launcher.ini`: launcher settings, under
  `[User Settings]`.
- `~/.local/share/OnlineFix Linux Launcher/protons`: the Proton builds.

Close the Java launcher before changing settings here: it saves its own
copy of Games.ini over yours.

`Launcher.ini` keys:

| Key | Meaning |
|---|---|
| `protonsPath`, `prefixesPath`, `installsPath`, `downloadsPath` | Folders; empty means the default |
| `defaultProton` | Build for games with none set |
| `noSteamRequest` | Do not start Steam first |
| `fullscreen` | Fullscreen main window |
| `gamesUsesWined3d`, `gamesUsesWayland` | Defaults for new games |
| `noSteamArt` | Do not fetch banners from Steam |
| `sharedPrefix` | One prefix for all new games |

## Build

Needs Odin (with `vendor:sdl3`, `vendor:microui`, `vendor:stb`) and SDL3.

    ./install.sh          # build, then `ofl install`
    ./install.sh remove   # `ofl uninstall`
    ./build.sh            # only build/ofl
    odin test src         # the tests
    ./package.sh          # build/OnlineFix_Launcher-x86_64.AppImage

About `package.sh`:

- It builds SDL3 from source once and links it into ofl statically,
  against glibc 2.31 with `zig cc`. It refuses a result that needs a newer glibc.
- It patches that SDL with `packaging/sdl-wayland-framebuffer.patch`,
  which gives SDL's Wayland backend a shared-memory window framebuffer.
  The launcher draws with SDL's software renderer into that framebuffer,
  so OpenGL and the GPU driver (about 50 MB of it) never load. A plain
  `./build.sh` links the system's SDL, which has no such framebuffer on
  Wayland: there the launcher falls back to SDL's OpenGL renderer. On X11
  every build draws in software. `SDL_RENDER_DRIVER=opengl ofl` picks the
  OpenGL renderer by hand, should a compositor not take the framebuffer.
- It needs zig, cmake, ninja, curl and patch, plus the headers SDL's backends
  build against (wayland, libX11, libxkbcommon, pipewire, ...).
- It downloads SDL and appimagetool into `build/`.
- It puts a lean AppImage runtime in front of the launcher, built once by
  `packaging/runtime.sh`: AppImage's own runtime, with zstd as its only
  decompressor, about 340 KB instead of 945 KB. That needs meson,
  autoconf, automake, libtool, make and patch as well.
- Fonts and SDL's video backends come from the user's system at run
  time.

### Screenshots without a desktop

    OFL_SHOT=build/shot.png OFL_SHOT_SHOW=panel build/ofl

This writes the window's picture after a few frames and closes.
`OFL_SHOT_SHOW` picks what shows:

| Value | Shows |
|---|---|
| (empty) | the game list |
| `panel` | the first game's menu |
| `game`, `launcher`, `remove`, `debug`, `umu` | that form |
| `protons`, `flags`, `about` | the launcher form's Protons, Launcher or About tab |
| `playing` | the first game's card marked as playing |
| `report` | the Report form |
| `crash`, `crash_report` | the first game closed for want of a DLL, and its report |

`OFL_SHOT_TAB=<n>` picks the open form's tab, counted from 0.
`OFL_SHOT_UMU=<n>` shows the umu-launcher form after an install that
exited with n. `OFL_SHOT_ADD=<folder>` opens the add form for that
folder instead. A screenshot run never asks GitHub for anything; run
as an AppImage, it shows an update only from the cached answer.

## Problems

Report problems with this port here, not on the original's tracker.

The launcher keeps its own log in `~/.cache/ofl/ofl.log` (moved to
`ofl.log.1` past 256 KB). Failed checks are written there before it stops.

**Report a problem**, in About or from a crash message, drafts an issue:
the system, the game's settings, the end of its log and of the launcher
log. Your home folder, user name and host name are replaced before you
see it. The draft is in `~/.cache/ofl/report.md`; **Edit** opens it, and
the form shows what you saved. It searches this repository's issues for
ones like it, so you can add to an issue as a comment rather than open
a new one. Nothing is sent until you press **Send**. With the GitHub CLI
signed in (`gh auth login`), Send posts it through `gh`. Without it, a
new issue opens in the browser filled in, and a comment is copied to the
clipboard and its issue opened for you to paste.

## Credits

- [onlinefix-linux](https://github.com/ZzEdovec/onlinefix-linux) by
  queinu project: the original launcher, whose behaviour, look and
  images (`assets/img`) this port follows.
- [SDL3](https://libsdl.org) (zlib), bundled in the AppImage.
- microui and stb, through Odin's vendor library (MIT / public domain).
- [Newtonsoft.Json](https://www.newtonsoft.com/json) (MIT,
  `assets/newtonsoft`).

## License

AGPL-3.0, as the original.
