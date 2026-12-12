#!/bin/sh
# Builds ofl and installs it for this user: the program in ~/.local/bin,
# its icon, and an app menu entry (`ofl install`). Run again after
# pulling to update. `./install.sh remove` takes them away again
# (Games.ini, the prefixes and the Proton builds are left alone).
# The AppImage installs itself the same way:
#   ./OnlineFix_Launcher-x86_64.AppImage install
set -e
cd "$(dirname "$0")"

if [ "$1" = remove ]; then
	exec "$HOME/.local/bin/ofl" uninstall
fi

./build.sh
build/ofl install
dir="$HOME/.local/share/applications"
command -v update-desktop-database >/dev/null && update-desktop-database -q "$dir" || true
