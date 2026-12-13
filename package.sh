#!/usr/bin/env bash
# Builds build/OnlineFix_Launcher-x86_64.AppImage: one file to run, like the
# original's release, on any x86_64 distro with glibc 2.31 or newer.
#
# ofl is linked by `zig cc` against glibc 2.31, so the AppImage does not
# need the newer glibc of the machine it was built on. SDL3 is built from
# source once, kept in build/sdl3 and linked into ofl statically; its
# video backends (Wayland, X11, ...) are loaded from
# the user's system at run time, as SDL always does.
#
# Needs: odin, zig, cmake, ninja, curl, patch, and the development headers
# SDL's backends are built against (wayland, libX11, libxkbcommon, ...).
# appimagetool is taken from PATH or build/tools, and downloaded there
# when neither has it. The AppImage runtime is a lean one built once by
# packaging/runtime.sh into build/runtime; see there for what it needs.
set -euo pipefail
cd "$(dirname "$0")"

SDL_VERSION=3.4.22
GLIBC=2.31
TOOL_URL=https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-x86_64.AppImage
SDL_URL=https://github.com/libsdl-org/SDL/releases/download/release-$SDL_VERSION/SDL3-$SDL_VERSION.tar.gz

for need in odin zig cmake ninja curl objdump patch; do
	command -v "$need" >/dev/null || {
		echo "package.sh: $need not found" >&2
		exit 1
	}
done

mkdir -p build/tools build/sdl3
tool=build/tools/appimagetool
if ! [ -x "$tool" ]; then
	if command -v appimagetool >/dev/null; then
		tool=$(command -v appimagetool)
	else
		echo "downloading appimagetool from $TOOL_URL"
		curl -fL -o "$tool.part" "$TOOL_URL"
		chmod +x "$tool.part"
		mv "$tool.part" "$tool"
	fi
fi

# zig cc for the old glibc. CMake passes the linker a dependency file
# option zig refuses; the wrapper drops it.
zcc=$PWD/build/sdl3/zcc
cat > "$zcc" <<EOF
#!/bin/sh
skip=
for a in "\$@"; do
	shift
	if [ -n "\$skip" ]; then skip=; continue; fi
	case "\$a" in
	-Xlinker) case "\$1" in --dependency-file=*) skip=1; continue ;; esac ;;
	esac
	set -- "\$@" "\$a"
done
exec zig cc -target x86_64-linux-gnu.$GLIBC "\$@"
EOF
chmod +x "$zcc"

sdl_src=build/sdl3/SDL3-$SDL_VERSION
# The launcher only draws a window: audio, input devices, the GPU API and
# the rest are left out of the bundled SDL to keep the AppImage small.
# SDL is linked into ofl statically, its dynamic API turned off, so the
# linker drops what the launcher never calls. Its Wayland backend gets a
# shared-memory window framebuffer, so the launcher draws without OpenGL
# there too; the build is kept per version of that patch.
sdl_patch=packaging/sdl-wayland-framebuffer.patch
sdl_out=build/sdl3/b-$SDL_VERSION-$(sha256sum "$sdl_patch" | cut -c1-12)
if ! [ -f "$sdl_out/libSDL3.a" ]; then
	if ! [ -f "$sdl_src.tar.gz" ]; then
		echo "downloading SDL $SDL_VERSION from $SDL_URL"
		curl -fL -o "$sdl_src.tar.gz.part" "$SDL_URL"
		mv "$sdl_src.tar.gz.part" "$sdl_src.tar.gz"
	fi
	rm -rf "$sdl_src" "$sdl_out"
	tar xzf "$sdl_src.tar.gz" -C build/sdl3
	patch -d "$sdl_src" -p1 < "$sdl_patch"
	# SDL only lets its dynamic API be turned off by editing its header.
	sed -i 's/^#define SDL_DYNAMIC_API 1$/#define SDL_DYNAMIC_API 0/' "$sdl_src/src/dynapi/SDL_dynapi.h"
	grep -q '^#define SDL_DYNAMIC_API 0$' "$sdl_src/src/dynapi/SDL_dynapi.h"
	# The system's headers come after zig's glibc ones, for the backends'.
	CC=$zcc CFLAGS="-idirafter /usr/include -ffunction-sections -fdata-sections" \
	cmake -S "$sdl_src" -B "$sdl_out" -G Ninja \
		-DCMAKE_BUILD_TYPE=MinSizeRel -DSDL_SHARED=OFF -DSDL_STATIC=ON \
		-DSDL_TESTS=OFF -DSDL_EXAMPLES=OFF -DSDL_TEST_LIBRARY=OFF \
		-DSDL_AUDIO=OFF -DSDL_JOYSTICK=OFF -DSDL_HAPTIC=OFF -DSDL_HIDAPI=OFF \
		-DSDL_SENSOR=OFF -DSDL_CAMERA=OFF -DSDL_POWER=OFF -DSDL_TRAY=OFF \
		-DSDL_GPU=OFF -DSDL_RENDER_GPU=OFF -DSDL_VULKAN=OFF -DSDL_RENDER_VULKAN=OFF \
		-DSDL_OPENGLES=OFF -DSDL_KMSDRM=OFF -DSDL_OFFSCREEN=OFF -DSDL_DUMMYVIDEO=OFF \
		-DSDL_LIBUDEV=OFF -DSDL_X11_XTEST=OFF -DSDL_X11_XSCRNSAVER=OFF \
		-DSDL_X11_XSHAPE=OFF -DSDL_X11_XDBE=OFF >/dev/null
	ninja -C "$sdl_out"
fi

objs=build/aobj
rm -rf "$objs"
mkdir -p "$objs"
version=$(git describe --tags --always --dirty 2>/dev/null || echo 0.1.0)
odin build src -build-mode:obj -out:"$objs/ofl.o" -define:OFL_VERSION="$version" -o:size -vet -strict-style -warnings-as-errors
"$zcc" -O2 -c packaging/glibc_compat.c -o "$objs/glibc_compat.o"
stb=$(odin root)/vendor/stb/lib
"$zcc" "$objs"/*.o -o build/ofl-portable "$sdl_out/libSDL3.a" \
	"$stb/stb_image.a" "$stb/stb_image_resize.a" "$stb/stb_image_write.a" "$stb/stb_truetype.a" \
	-lm -lc -ldl -lpthread -pie -Wl,-z,now -Wl,-z,relro -Wl,--gc-sections -s
rm -rf "$objs"

# Refuse a build that still needs a newer glibc than the one aimed at.
newest() {
	objdump -T "$1" | grep -o 'GLIBC_[0-9.]*' | sed 's/GLIBC_//' | sort -uV | tail -1
}
v=$(newest build/ofl-portable)
if [ "$(printf '%s\n%s\n' "$v" "$GLIBC" | sort -V | tail -1)" != "$GLIBC" ]; then
	echo "package.sh: ofl needs glibc $v, newer than $GLIBC" >&2
	exit 1
fi

app=build/AppDir
rm -rf "$app"
mkdir -p "$app/usr/bin"
cp build/ofl-portable "$app/usr/bin/ofl"
cp assets/img/game.png "$app/ofl.png"
cat > "$app/ofl.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=OnlineFix Launcher
Exec=ofl
Icon=ofl
Categories=Game;
EOF
ln -s usr/bin/ofl "$app/AppRun"

[ -f build/runtime/runtime ] || ./packaging/runtime.sh

out=build/OnlineFix_Launcher-x86_64.AppImage
# The strongest zstd level, over 1 MiB blocks, for the smallest file.
ARCH=x86_64 "$tool" --appimage-extract-and-run -n \
	--runtime-file build/runtime/runtime --comp=zstd \
	--mksquashfs-opt=-Xcompression-level --mksquashfs-opt=22 \
	--mksquashfs-opt=-b --mksquashfs-opt=1048576 "$app" "$out"
rm -rf "$app" build/ofl-portable
echo "built $out"
