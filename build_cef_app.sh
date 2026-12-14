#!/bin/sh
# build_cef_app.sh: a Swift AppKit app with CEF inside. GITHUB ACTIONS ONLY, never on the Mac.
#   CEF_ROOT   the unpacked CEF distribution with build/libcef_dll_wrapper (fetch_cef.sh)
#   APP_NAME   bundle and executable name            (default "SGD CEF Lab")
#   BUNDLE_ID  main bundle id; helpers get .helper*  (default org.mantra.sgdceflab)
#   SWIFT_DIR  folder of the app's Swift files, main.swift holds `let VERSION = N` (default lab)
#   SIGN       codesign identity: "-" on the runner, "Mantra Apps" by default
# Output: build/$APP_NAME.app, signed inside-out.
set -e
cd "$(dirname "$0")"
: "${CEF_ROOT:?CEF_ROOT not set}"
APP_NAME="${APP_NAME:-SGD CEF Lab}"
BUNDLE_ID="${BUNDLE_ID:-org.mantra.sgdceflab}"
SWIFT_DIR="${SWIFT_DIR:-lab}"
S="${SIGN:-Mantra Apps}"
V=$(sed -n 's/^let VERSION = \([0-9]*\)/\1/p' "$SWIFT_DIR/main.swift")
TARGET=arm64-apple-macos12.0
OUT=build
APP="$OUT/$APP_NAME.app"
C="$APP/Contents"
WRAP="$CEF_ROOT/build/libcef_dll_wrapper/libcef_dll_wrapper.a"
FW="Chromium Embedded Framework.framework"

rm -rf "$OUT"
mkdir -p "$C/MacOS" "$C/Frameworks" "$C/Resources" "$OUT/obj"

# 1. the ObjC++ bridge
clang++ -target $TARGET -std=c++20 -O2 -fno-rtti -fobjc-arc -DNDEBUG -I"$CEF_ROOT" -Ibridge \
  -c bridge/CEFBridge.mm -o "$OUT/obj/CEFBridge.o"

# 2. the Swift app, linked with the bridge and the wrapper (the framework itself is loaded at run time)
swiftc -O -target $TARGET -import-objc-header bridge/CEFBridge.h "$SWIFT_DIR"/*.swift \
  "$OUT/obj/CEFBridge.o" "$WRAP" -lc++ -framework AppKit -o "$C/MacOS/$APP_NAME"

# 3. the helper executable
clang++ -target $TARGET -std=c++20 -O2 -fno-rtti -DNDEBUG -I"$CEF_ROOT" \
  bridge/process_helper.cc "$WRAP" -framework AppKit -o "$OUT/obj/helper"

# 4. bundle: framework, five helper apps, Info.plists
ditto "$CEF_ROOT/Release/$FW" "$C/Frameworks/$FW"
sed -e "s/__NAME__/$APP_NAME/g" -e "s/__ID__/$BUNDLE_ID/g" -e "s/__VERSION__/$V/g" plist/Info.plist > "$C/Info.plist"
for kind in "" GPU Renderer Plugin Alerts; do
  if [ -z "$kind" ]; then HN="$APP_NAME Helper"; HID="$BUNDLE_ID.helper"
  else HN="$APP_NAME Helper ($kind)"; HID="$BUNDLE_ID.helper.$(echo "$kind" | tr 'A-Z' 'a-z')"; fi
  H="$C/Frameworks/$HN.app/Contents"
  mkdir -p "$H/MacOS"
  cp "$OUT/obj/helper" "$H/MacOS/$HN"
  sed -e "s/__NAME__/$HN/g" -e "s/__ID__/$HID/g" -e "s/__VERSION__/$V/g" plist/helper-Info.plist > "$H/Info.plist"
done

# 5. sign inside-out (re-signing on the Mac: codesign --force --deep -s "Mantra Apps" works too)
for d in "$C/Frameworks/$FW/Libraries/"*.dylib; do [ -f "$d" ] && codesign --force -s "$S" "$d"; done
codesign --force -s "$S" "$C/Frameworks/$FW"
for h in "$C/Frameworks/"*Helper*.app; do codesign --force -s "$S" "$h"; done
codesign --force -s "$S" "$APP"
codesign --verify --deep --strict "$APP"
du -sh "$APP"
echo "built $APP (v$V)"
