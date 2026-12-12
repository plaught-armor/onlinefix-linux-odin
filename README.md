# ofl — OnlineFix Linux Launcher, in Odin

An unofficial port of [onlinefix-linux](https://github.com/ZzEdovec/onlinefix-linux)
to Odin, with a microui + SDL3 window in place of the original's
JPHP/DevelNext on Java 8.

- Not made by or tied to the original's authors or to online-fix.me.
- Holds no game files or fixes: it only launches games already on disk.
- Shares the original's settings files, so both can be used on the same
  games.

## Install

Download `OnlineFix_Launcher-x86_64.AppImage` from a release, then:

    chmod +x OnlineFix_Launcher-x86_64.AppImage
    ./OnlineFix_Launcher-x86_64.AppImage install

- This copies it to `~/.local/bin/ofl` and adds OnlineFix Launcher to the
  app menu. The downloaded file can be deleted afterwards.
- `ofl uninstall` removes it again. Games, prefixes and Proton builds
  are kept.
- The AppImage also runs in place without installing.

Requirements:

- x86_64 Linux with glibc 2.31 or newer (Ubuntu 20.04, Debian 11 and
  later).
- Steam, for its runtime and overlay.
- A system font such as Noto Sans or DejaVu Sans.

## Use

    ofl                   # the window
    ofl list              # the games and Proton builds
    ofl run <game>        # start a game by its Games.ini name and wait
    ofl <game>            # the same, as the original desktop shortcuts call it

### Adding a game

"Add game" asks for the game's folder and lists the programs in it.
Installers, redistributables and crash reporters are skipped; prefixes
and links are never walked into.

It reads the OnlineFix files beside the program:

- DLL overrides.
- The real and fake Steam ids.
- The FreeTP and `ExtraProtection` patches the original makes to the
  fix's ini.

The banner comes from Steam, and the icon from the program itself when
`curl`, `icoextract` and `ffmpeg` are installed. The folder picker opens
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

### Running a game

A game starts the way the original starts it:

- Through the Steam Linux Runtime when that is on (SteamLinuxRuntime_4,
  sniper or soldier, picked from the GE-Proton version).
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

The launcher settings' **Proton** tab lists:

- the launcher's own builds, with Remove. Remove asks again first and
  says how many games use that build.
- builds found elsewhere.
- GE-Proton releases not installed anywhere, with Download.

Downloads go to the Proton folder. One cut off by the network keeps its
`.part` file, and the next Download continues from there; Stop throws
it away. The release list comes from GitHub and is cached for an hour
in `~/.cache/ofl/ge-releases.json`.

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

- It builds SDL3 from source once, then links it and ofl against glibc
  2.31 with `zig cc`. It refuses a result that needs a newer glibc.
- It needs zig, cmake, ninja and curl, plus the headers SDL's backends
  build against (wayland, libX11, libxkbcommon, pipewire, ...).
- It downloads SDL and appimagetool into `build/`.
- Fonts and SDL's video and audio backends come from the user's system
  at run time.

### Screenshots without a desktop

    OFL_SHOT=build/shot.png OFL_SHOT_SHOW=panel build/ofl

This writes the window's picture after a few frames and closes.
`OFL_SHOT_SHOW` picks what shows:

| Value | Shows |
|---|---|
| (empty) | the game list |
| `panel` | the first game's menu |
| `game`, `launcher`, `remove`, `debug` | that form |
| `protons`, `flags`, `about` | the launcher form's Proton, Launcher or About tab |
| `playing` | the first game's card marked as playing |

`OFL_SHOT_ADD=<folder>` opens the add form for that folder instead.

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
