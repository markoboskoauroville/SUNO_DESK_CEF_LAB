#!/bin/sh
# fetch_cef.sh FILE SHA1 DEST: downloads the CEF binary distribution and builds
# libcef_dll_wrapper.a with CEF's own cmake. ON THE GITHUB RUNNER ONLY (never on the Mac).
# Result: DEST/root (include/, Release/Chromium Embedded Framework.framework,
#         build/libcef_dll_wrapper/libcef_dll_wrapper.a). A cache hit skips everything.
set -e
FILE="$1"; SHA="$2"; DEST="$3"
WRAP="$DEST/root/build/libcef_dll_wrapper/libcef_dll_wrapper.a"
if [ -f "$WRAP" ]; then echo "CEF cached: $(ls "$DEST/root/include/cef_version.h")"; exit 0; fi
rm -rf "$DEST"; mkdir -p "$DEST"
ENC=$(python3 -c 'import sys,urllib.parse;print(urllib.parse.quote(sys.argv[1]))' "$FILE")
curl -fL --retry 3 -o "$DEST/cef.tar.bz2" "https://cef-builds.spotifycdn.com/$ENC"
echo "$SHA  $DEST/cef.tar.bz2" | shasum -a 1 -c -
tar -xjf "$DEST/cef.tar.bz2" -C "$DEST"
rm "$DEST/cef.tar.bz2"
mv "$DEST"/cef_binary_* "$DEST/root"
cmake -S "$DEST/root" -B "$DEST/root/build" -G "Unix Makefiles" -DPROJECT_ARCH=arm64 -DCMAKE_BUILD_TYPE=Release
make -C "$DEST/root/build" -j"$(sysctl -n hw.ncpu)" libcef_dll_wrapper
ls -la "$WRAP"
