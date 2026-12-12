#!/bin/sh
# Takes the README's screenshots into docs/: builds a demo home in
# build/demo with made-up games and art drawn here (no real game's name
# or art), then runs build/ofl in its screenshot mode against it.
# Needs ImageMagick (magick) and a built build/ofl.
set -e
cd "$(dirname "$0")/.."
demo=$PWD/build/demo
conf=$demo/.config/OFME-Linux
rm -rf "$demo"
mkdir -p "$conf/banners" "$conf/icons"

: >"$conf/Games.ini"
# name|from color|to color|letters
while IFS='|' read -r name from to letters; do
	[ -n "$name" ] || continue
	key=$(printf '%s' "$name" | tr -cd 'A-Za-z')
	mkdir -p "$demo/Games/$key"
	: >"$demo/Games/$key/$key.exe"
	magick -size 460x215 "gradient:$from-$to" \
		-fill 'rgba(255,255,255,0.12)' -draw 'circle 360,60 360,170' \
		-fill 'rgba(255,255,255,0.08)' -draw 'circle 90,190 90,280' \
		-fill 'rgba(0,0,0,0.18)' -draw 'polygon 0,215 180,120 330,215' \
		"$conf/banners/$key.png"
	magick -size 64x64 "gradient:$to-$from" \
		-font DejaVu-Sans-Bold -pointsize 26 -fill white -gravity center \
		-annotate +0+0 "$letters" "$conf/icons/$key.png"
	cat >>"$conf/Games.ini" <<INI
[$name]
executable=$demo/Games/$key/$key.exe
mainPath=$demo/Games/$key
prefixPath=
icon=$conf/icons/$key.png
banner=$conf/banners/$key.png
steamID=
argsBefore=
argsAfter=
environment=
overrides=
proton=
steamOverlay=false
steamRuntime=true
wined3d=false
nativeWayland=false

INI
done <<'GAMES'
Starfall Outpost|#1d3557|#e63946|SO
Moss and Iron|#2d6a4f|#95d5b2|MI
Tidebreaker|#023e8a|#48cae4|TB
Lantern Road|#6a040f|#f48c06|LR
Glass Orchard|#3c096c|#c77dff|GO
GAMES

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
