#!/usr/bin/env bash
# Builds build/runtime/runtime: the AppImage type2 runtime package.sh puts
# in front of the launcher's squashfs, in place of appimagetool's own.
#
# It is AppImage's runtime.c, from github.com/AppImage/type2-runtime at a
# pinned commit, built the way upstream builds it (static musl, libfuse 3
# with upstream's mount patch, squashfuse) but with zstd as its only
# decompressor and musl's own malloc. Upstream's also carries zlib and
# mimalloc; the launcher's AppImage is zstd only, so those are left out
# and the runtime is about 340 KB instead of 945 KB.
#
# Needs: zig, curl, meson, ninja, autoconf, automake, libtool, make, patch,
# strip.
# Every download is checked against its sha256.
set -euo pipefail
cd "$(dirname "$0")/.."

RT_COMMIT=fedfad51acc2860b2916a1eef32ba4a500ff31ef
RT_RAW=https://raw.githubusercontent.com/AppImage/type2-runtime/$RT_COMMIT
FUSE=fuse-3.15.0
SQFS=squashfuse-0.5.2
ZSTD=zstd-1.5.7

out=build/runtime
mkdir -p "$out"
out=$PWD/$out
pfx=$out/pfx

# fetch <url> <file> <sha256>: downloads url to file in build/runtime once.
fetch() {
	if ! [ -f "$out/$2" ]; then
		echo "downloading $1"
		curl -fL -o "$out/$2.part" "$1"
		mv "$out/$2.part" "$out/$2"
	fi
	echo "$3  $out/$2" | sha256sum -c --quiet -
}

fetch "$RT_RAW/src/runtime/runtime.c" runtime.c \
	e90a7685e1e11cd422bbc9cc0032c975ef9ca998e3c3708050c1c5134286f618
fetch "$RT_RAW/src/runtime/data_sections.ld" data_sections.ld \
	3d62a1eaa49c62569927a668d1c62d4b6ebf94a14db9b39ef99ea3d14cd79ab2
fetch "$RT_RAW/patches/libfuse/mount.c.diff" mount.c.diff \
	1c7fd9e26717545a476b226b083a9f9d05676c180edbd71a04bbd8a73599dc44
fetch "https://github.com/libfuse/libfuse/releases/download/$FUSE/$FUSE.tar.xz" "$FUSE.tar.xz" \
	70589cfd5e1cff7ccd6ac91c86c01be340b227285c5e200baa284e401eea2ca0
fetch "https://github.com/vasi/squashfuse/archive/${SQFS#squashfuse-}.tar.gz" "$SQFS.tar.gz" \
	db0238c5981dabbd80ee09ae15387f390091668ca060a7bc38047912491443d3
fetch "https://github.com/facebook/zstd/releases/download/v${ZSTD#zstd-}/$ZSTD.tar.gz" "$ZSTD.tar.gz" \
	eb33e51f49a15e023950cd7825ca74a4a2b43db8354825ac24fc1b7ee09e6fa3

# The sources are unpacked fresh on every run, so a half-done build
# never leaks into the next one.
rm -rf "$pfx" "$out/src"
mkdir -p "$pfx/include/squashfuse" "$pfx/lib" "$out/src"
tar xJf "$out/$FUSE.tar.xz" -C "$out/src"
tar xzf "$out/$SQFS.tar.gz" -C "$out/src"
tar xzf "$out/$ZSTD.tar.gz" -C "$out/src"

cc=$out/cc
cat > "$cc" <<'EOF'
#!/bin/sh
exec zig cc -target x86_64-linux-musl "$@"
EOF
chmod +x "$cc"
opt="-Os -ffunction-sections -fdata-sections"

# zstd: the decompressor alone, compiled straight from its sources.
z=$out/src/$ZSTD/lib
mkdir -p "$out/src/zobj"
for f in "$z"/common/*.c "$z"/decompress/*.c; do
	"$cc" $opt -DZSTD_DISABLE_ASM -DZSTD_LEGACY_SUPPORT=0 -DZSTD_STRIP_ERROR_STRINGS \
		-DZSTD_MULTITHREAD=0 -DZSTD_NO_TRACE -c "$f" -o "$out/src/zobj/$(basename "$f" .c).o"
done
zig ar rcs "$pfx/lib/libzstd.a" "$out/src/zobj"/*.o
cp "$z/zstd.h" "$z/zstd_errors.h" "$pfx/include/"

# libfuse 3, with upstream's patch to its mount code.
(
	cd "$out/src/$FUSE"
	patch -p1 < "$out/mount.c.diff"
	CC=$cc CFLAGS="$opt" meson setup b --prefix="$pfx" --libdir=lib -Ddefault_library=static \
		-Dutils=false -Dexamples=false -Dtests=false >/dev/null
	ninja -C b install >/dev/null
)

# squashfuse, zstd only. runtime.c also includes its private headers.
(
	cd "$out/src/$SQFS"
	./autogen.sh >/dev/null 2>&1
	CC=$cc CFLAGS="$opt" PKG_CONFIG_PATH="$pfx/lib/pkgconfig" ./configure --prefix="$pfx" \
		--disable-shared --enable-static --with-zstd="$pfx" --without-zlib --without-xz \
		--without-lzo --without-lz4 >/dev/null
	make -j"$(nproc)" >/dev/null
	make install >/dev/null
	cp ./*.h "$pfx/include/squashfuse/"
)

# Upstream's linker script places its marker sections after .interp, which
# a static musl link does not have, and aligns one of them to 0x404, which
# lld refuses: they go before .text instead, the marker right after the
# magic bytes as before.
sed -e 's/INSERT AFTER \.interp;/INSERT BEFORE .text;/' -e 's/ALIGN(0x404)/ALIGN(4)/' \
	"$out/data_sections.ld" > "$out/sections.ld"
grep -q 'INSERT BEFORE .text;' "$out/sections.ld"
"$cc" -std=gnu99 $opt -Wall -D_FILE_OFFSET_BITS=64 -DGIT_COMMIT="\"${RT_COMMIT:0:7}\"" \
	-T "$out/sections.ld" -Wl,--gc-sections -static \
	-I"$pfx/include" -I"$pfx/include/squashfuse" -I"$pfx/include/fuse3" \
	"$out/runtime.c" -L"$pfx/lib" -lsquashfuse -lsquashfuse_ll -lzstd -lfuse3 -lpthread \
	-o "$out/runtime.part"
strip --strip-all "$out/runtime.part"
# The type2 magic appimagetool and the AppImage tools look for: "AI", 2,
# in the ELF header's padding. After strip, which rewrites the header.
printf 'AI\002' | dd of="$out/runtime.part" bs=1 count=3 seek=8 conv=notrunc 2>/dev/null
mv "$out/runtime.part" "$out/runtime"
rm -rf "$pfx" "$out/src" "$cc"
echo "built $out/runtime"
