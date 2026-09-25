#!/usr/bin/env bash
# Build QuranPlayer.ipa on Linux — no Mac, no cloud, no signing.
#
#   Scripts/build_ipa.sh <path/to/iPhoneOS.sdk>
#
# Pipeline (each value mirrors project.yml so the local and CI paths cannot
# drift — bundle IDs, product names, plists and resources all come from there):
#   1. QuranCore -> static library + .swiftmodule   (Swift 6 mode, as SwiftPM)
#   2. App       -> app executable                  (Swift 5 mode, per spec)
#   3. Widget    -> appex executable                (Widget/ + Shared/ + Theme)
#   4. assemble  -> Payload/QuranPlayer.app with PlugIns/QuranWidget.appex
#   5. package   -> QuranPlayer.ipa (unsigned; Sideloadly re-signs later)
#
# This is also the first time App/ and Widget/ have ever been type-checked
# against a real iOS SDK — expect compile fixes on a first run.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SDK="${1:?usage: build_ipa.sh <path/to/iPhoneOS.sdk>}"
TC="${SWIFT_TOOLCHAIN:-$HOME/.local/share/swift-6.4.0/swift-6.4.0-RELEASE-ubuntu26.04}"
SWIFTC="$TC/usr/bin/swiftc"
TRIPLE="arm64-apple-ios17.0"
OUT="$ROOT/build-ios"
APP_ID="com.quranplayer.app"
WIDGET_ID="com.quranplayer.app.widget"

[ -x "$SWIFTC" ] || { echo "error: swiftc not found at $SWIFTC"; exit 1; }
[ -d "$SDK" ] || { echo "error: SDK directory not found: $SDK"; exit 1; }

# The Swift driver hands darwin linking to a tool named `ld`; point that name
# at the ld64.lld shipping inside the toolchain — the only linker on this box
# that understands Mach-O and ld64 command lines.
mkdir -p "$OUT/hostbin"
ln -sf "$TC/usr/bin/ld64.lld" "$OUT/hostbin/ld"
export PATH="$OUT/hostbin:$PATH"

COMMON=(-target "$TRIPLE" -sdk "$SDK" -module-cache-path "$OUT/module-cache")

echo "==> [1/5] QuranCore (Swift 6 mode)"
mkdir -p "$OUT/lib"
mapfile -t QC_SRC < <(find "$ROOT/Sources/QuranCore" -name '*.swift' | sort)
"$SWIFTC" "${COMMON[@]}" \
    -module-name QuranCore -swift-version 6 -parse-as-library \
    -O -whole-module-optimization \
    -emit-module -emit-module-path "$OUT/lib/QuranCore.swiftmodule" \
    -emit-library -static \
    -o "$OUT/lib/libQuranCore.a" \
    "${QC_SRC[@]}"
echo "    ok: ${#QC_SRC[@]} files"

echo "==> [2/5] app executable (Swift 5 mode)"
mapfile -t APP_SRC < <(find "$ROOT/App" "$ROOT/Shared" -name '*.swift' | sort)
"$SWIFTC" "${COMMON[@]}" \
    -module-name QuranPlayer -swift-version 5 -parse-as-library \
    -O -whole-module-optimization \
    -I "$OUT/lib" -L "$OUT/lib" -lQuranCore \
    -o "$OUT/QuranPlayer" \
    "${APP_SRC[@]}"
echo "    ok: ${#APP_SRC[@]} files"

echo "==> [3/5] widget executable"
mapfile -t WID_SRC < <({
    find "$ROOT/Widget" "$ROOT/Shared" -name '*.swift'
    echo "$ROOT/App/Design/Theme.swift"
} | sort)
"$SWIFTC" "${COMMON[@]}" \
    -module-name QuranWidget -swift-version 5 -parse-as-library \
    -O -whole-module-optimization \
    -I "$OUT/lib" -L "$OUT/lib" -lQuranCore \
    -o "$OUT/QuranWidget" \
    "${WID_SRC[@]}"
echo "    ok: ${#WID_SRC[@]} files"

echo "==> [4/5] assemble bundle"
APP="$OUT/Payload/QuranPlayer.app"
APPEX="$APP/PlugIns/QuranWidget.appex"
rm -rf "$OUT/Payload"
mkdir -p "$APPEX"
cp "$OUT/QuranPlayer" "$APP/QuranPlayer"
cp "$OUT/QuranWidget" "$APPEX/QuranWidget"

# Substitute the Xcode-style build variables the plists still contain.
subst_plist() {
    sed -e "s|\$(EXECUTABLE_NAME)|$2|g" \
        -e "s|\$(PRODUCT_BUNDLE_IDENTIFIER)|$3|g" \
        -e "s|\$(PRODUCT_NAME)|$4|g" "$1"
}
subst_plist "$ROOT/App/Info.plist"    QuranPlayer "$APP_ID"    QuranPlayer > "$APP/Info.plist"
subst_plist "$ROOT/Widget/Info.plist" QuranWidget "$WIDGET_ID" QuranWidget  > "$APPEX/Info.plist"

# QuranData arrives as a folder reference (loader probes QuranData/<file>);
# the widget deliberately gets only the two 19 KB name tables, flattened at
# the bundle root (WidgetCatalog.load probes there first).
cp -R "$ROOT/QuranData" "$APP/QuranData"
cp "$ROOT/QuranData/chapters.json" "$APPEX/chapters.json"
cp "$ROOT/QuranData/reciters.json" "$APPEX/reciters.json"

echo "==> [5/5] package ipa"
rm -f "$ROOT/QuranPlayer.ipa"
(cd "$OUT" && python3 - <<'PY'
import os, zipfile
with zipfile.ZipFile("QuranPlayer.ipa", "w", zipfile.ZIP_DEFLATED) as z:
    for base, _dirs, files in os.walk("Payload"):
        for name in files:
            p = os.path.join(base, name)
            z.write(p, p)
PY
)
cp "$OUT/QuranPlayer.ipa" "$ROOT/QuranPlayer.ipa"

echo "==> verify (mirrors CI's bundle checks)"
fail() { echo "FAIL: $1"; exit 1; }
# `file` prints "Mach-O 64-bit executable arm64" (type before arch), so check
# the format and the architecture as separate conditions.
check_macho() {
    local info
    info=$(file "$1")
    echo "$info" | grep -q "Mach-O 64-bit" || fail "$2 is not 64-bit Mach-O: $info"
    echo "$info" | grep -qiE "arm64|aarch64" || fail "$2 is not arm64: $info"
}
check_macho "$APP/QuranPlayer"   "app binary"
check_macho "$APPEX/QuranWidget" "widget binary"
[ -f "$APP/QuranData/chapters.json" ]    || fail "missing app chapters.json"
[ -f "$APP/QuranData/reciters.json" ]    || fail "missing app reciters.json"
[ -f "$APP/QuranData/segments.json" ]    || fail "missing app segments.json"
[ "$(stat -c%s "$APP/QuranData/segments.json")" -gt 1572864 ] || fail "segments.json suspiciously small"
[ -f "$APPEX/chapters.json" ]            || fail "missing widget chapters.json"
[ -f "$APPEX/reciters.json" ]            || fail "missing widget reciters.json"
grep -q "quranplayer" "$APP/Info.plist"  || fail "URL scheme missing from Info.plist"
grep -q "com.apple.widgetkit-extension" "$APPEX/Info.plist" || fail "widget extension point missing"
echo "    ok"
echo "==> done: $ROOT/QuranPlayer.ipa ($(stat -c%s "$ROOT/QuranPlayer.ipa") bytes)"
