#!/bin/sh
# Takes the README's screenshots into docs/: copies your games list into
# a demo home in build/demo, with prefix paths left out so no folder
# names show, then runs build/ofl in its screenshot mode against it.
# Your own settings are only read. Needs a built build/ofl.
set -e
cd "$(dirname "$0")/.."
games=${1:-$HOME/.config/OFME-Linux/Games.ini}
demo=$PWD/build/demo
conf=$demo/.config/OFME-Linux
rm -rf "$demo"
mkdir -p "$conf"
sed 's/^prefixPath=.*/prefixPath=/' "$games" >"$conf/Games.ini"

cat >"$conf/Launcher.ini" <<'INI'
[User Settings]
installsPath=
protonsPath=
prefixesPath=
gamesUsesWined3d=false
gamesUsesWayland=false
fullscreen=false
noSteamRequest=false
noSteamArt=true
INI

shot() { # name, what shows, tab
	HOME=$demo OFL_SHOT=docs/$1.png OFL_SHOT_SHOW=$2 OFL_SHOT_TAB=$3 build/ofl >/dev/null 2>&1
	echo "docs/$1.png"
}
shot games "" ""
shot game-menu panel ""
shot game-run game 1
shot new-games launcher 2
