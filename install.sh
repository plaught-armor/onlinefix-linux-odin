#!/bin/sh
# Builds ofl and installs it for this user: the program in ~/.local/bin,
# its icon, and an app menu entry. Run again after pulling to update.
# `./install.sh remove` takes them away again (Games.ini and the
# prefixes are left alone).
set -e
cd "$(dirname "$0")"
bin="$HOME/.local/bin/ofl"
icon="$HOME/.local/share/icons/hicolor/128x128/apps/ofl.png"
entry="$HOME/.local/share/applications/ofl.desktop"

if [ "$1" = remove ]; then
	rm -f "$bin" "$icon" "$entry"
	echo "ofl removed"
	exit 0
fi

./build.sh
mkdir -p "$(dirname "$bin")" "$(dirname "$icon")" "$(dirname "$entry")"
# Copy to a new file and rename it over: a running ofl keeps its old one.
cp build/ofl "$bin.new"
mv -f "$bin.new" "$bin"
cp assets/img/game.png "$icon"
cat > "$entry" <<DESKTOP
[Desktop Entry]
Name=OnlineFix Launcher
GenericName=Game launcher
Comment=Play OnlineFix games with Proton
Exec=$bin
Icon=ofl
Terminal=false
Type=Application
Categories=Game;
DESKTOP
command -v update-desktop-database >/dev/null && update-desktop-database -q "$(dirname "$entry")" || true
echo "ofl installed: $bin, and OnlineFix Launcher in the app menu"
