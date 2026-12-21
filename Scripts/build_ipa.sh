#!/usr/bin/env bash
# Build QuranPlayer.ipa on Linux — no Mac, no cloud, no signing.
#
#   Scripts/build_ipa.sh <path/to/iPhoneOS.sdk>
#
# Pipeline (each value mirrors project.yml so the local and CI paths cannot
# drift — bundle IDs, product names, plists and resources all come from there):
#   1. QuranCore -> static library + .swiftmodule   (Swift 6 mode, as SwiftPM)
#   2. App       -> app executable                  (Swift 5 mode, per spec)
#   3. Widget    -> appex executable                (Widget/ + Shared UI/)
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

# Two sessions building at once both write $OUT and clobber each other's
# objects; the loser then dies on a half-written archive.  Fail fast instead:
# whoever gets the lock builds, the other is told to wait rather than race.
LOCK="$OUT/.build.lock"
mkdir -p "$OUT"
exec 9>"$LOCK"
flock -n 9 || { echo "error: another build is already running (lock: $LOCK)"; exit 75; }

# Compile diagnostics go to a per-step log, not stdout.  A full App/Widget
# type-check emits up to ~160 KB / 1500 lines; streaming that into a session
# floods the context and stalls the UI.  On failure only the tail is shown.
LOGDIR="$OUT/logs"
mkdir -p "$LOGDIR"
run_step() {
    local name="$1" log="$LOGDIR/$1.log" rc=0; shift
    "$@" >"$log" 2>&1 || rc=$?
    if [ "$rc" -eq 0 ]; then
        echo "    ok: $name"
        return 0
    fi
    echo "    FAILED: $name  (full log: $log, exit $rc)"
    echo "    ---- last 40 lines of $log ----"
    tail -40 "$log"
    return "$rc"
}

# The Swift driver hands darwin linking to a tool named `ld`; point that name
# at the ld64.lld shipping inside the toolchain — the only linker on this box
# that understands Mach-O and ld64 command lines.
mkdir -p "$OUT/hostbin"
# lld is a single multi-flavor binary that selects its emulation (ELF vs
# Mach-O/ld64) from argv[0]; clang invokes the linker as `ld`, which would
# select the ELF flavor and reject every ld64 flag.  A wrapper that spoofs
# argv[0] selects the ld64 flavor.
#
# rm first: a previous run's `ln -sf` variant left `ld` as a symlink into
# the toolchain; a bare redirection would follow it and overwrite the real
# lld binary with this wrapper, exec-looping every subsequent link forever.
rm -f "$OUT/hostbin/ld"
# ld64.lld 21 ignores the legacy -iphoneos_version_min that clang's darwin
# driver emits here, then rejects the link with "must specify
# -platform_version".  Bake the modern flag into the wrapper: platform,
# deployment target derived from the triple, SDK version from SDKSettings.
SDK_VER=$(python3 - "$SDK" <<'PY'
import json, plistlib, sys, os
d = sys.argv[1]
try:
    v = json.load(open(os.path.join(d, "SDKSettings.json")))["Version"]
except Exception:
    v = plistlib.load(open(os.path.join(d, "SDKSettings.plist"), "rb"))["Version"]
print(v)
PY
)
MINVER="${TRIPLE##*-ios}.0"   # arm64-apple-ios17.0 -> 17.0.0
# Swift's #available lowering references ___isPlatformVersionAtLeast, which no
# SDK tbd declares: it is provided by compiler-rt's os_version_check.c.o, and
# real Xcode links libclang_rt.ios.a into every binary.  Our toolchain ships no
# darwin clang_rt, so the arm64 slice (extracted from the Xcode toolchain into
# .ios-sdk/clangrt/) is appended as a trailing input; archives are lazy, so it
# only contributes that one member.  Its deps (dispatch/pthread/libc/dyld/xpc)
# are all declared by the multi-doc libSystem.B.tbd.
CLANG_RT="$ROOT/.ios-sdk/clangrt/libclang_rt.arm64.a"
if [ ! -f "$CLANG_RT" ]; then
    echo "error: missing $CLANG_RT (arm64 slice of libclang_rt.ios.a)" >&2
    exit 1
fi
cat > "$OUT/hostbin/ld" <<SH
#!/usr/bin/env bash
exec -a "ld64.lld" "$TC/usr/bin/ld64.lld" -platform_version ios "$MINVER" "$SDK_VER" "\$@" "$CLANG_RT"
SH
chmod +x "$OUT/hostbin/ld"
ln -sf "$TC/usr/bin/llvm-ar"  "$OUT/hostbin/llvm-ar"

# The Swift driver creates static libraries with Apple's libtool, which no
# Linux box has.  `libtool -static -o out in...` is just an ar invocation, and
# llvm-ar (unlike GNU ar) writes the BSD `__.SYMDEF` symbol table that ld64
# expects for Mach-O members.
cat > "$OUT/hostbin/libtool" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
out="" inputs=()
while [ $# -gt 0 ]; do
    case "$1" in
        -static|-s) ;;
        -o) out="$2"; shift ;;
        -*) ;;               # ignore any other flag
        *) inputs+=("$1") ;;
    esac
    shift
done
[ -n "$out" ] || { echo "libtool shim: missing -o" >&2; exit 1; }
exec llvm-ar rcs "$out" "${inputs[@]}"
SH
chmod +x "$OUT/hostbin/libtool"
export PATH="$OUT/hostbin:$PATH"

COMMON=(-target "$TRIPLE" -sdk "$SDK" -module-cache-path "$OUT/module-cache")

echo "==> [1/5] QuranCore (Swift 6 mode)"
mkdir -p "$OUT/lib"
mapfile -t QC_SRC < <(find "$ROOT/Sources/Shared" -maxdepth 1 -name '*.swift' | sort)
run_step quran-core "$SWIFTC" "${COMMON[@]}" \
    -module-name QuranCore -swift-version 6 -parse-as-library \
    -O -whole-module-optimization \
    -emit-module -emit-module-path "$OUT/lib/QuranCore.swiftmodule" \
    -emit-library -static \
    -o "$OUT/lib/libQuranCore.a" \
    "${QC_SRC[@]}"
echo "    compiled ${#QC_SRC[@]} files"

echo "==> [2/5] app executable (Swift 5 mode)"
mapfile -t APP_SRC < <({
    find "$ROOT/App" -name '*.swift'
    find "$ROOT/Sources" -mindepth 2 -name '*.swift'
} | sort)
run_step app "$SWIFTC" "${COMMON[@]}" \
    -module-name QuranPlayer -swift-version 5 -parse-as-library \
    -O -whole-module-optimization \
    -I "$OUT/lib" -L "$OUT/lib" -lQuranCore \
    -o "$OUT/QuranPlayer" \
    "${APP_SRC[@]}"
echo "    compiled ${#APP_SRC[@]} files"

echo "==> [3/5] widget executable"
mapfile -t WID_SRC < <({
    find "$ROOT/Widget" -name '*.swift'
    echo "$ROOT/Sources/Shared/UI/Theme.swift"
    echo "$ROOT/Sources/Shared/UI/WidgetSnapshot.swift"
} | sort)
run_step widget "$SWIFTC" "${COMMON[@]}" \
    -module-name QuranWidget -swift-version 5 -parse-as-library \
    -O -whole-module-optimization \
    -I "$OUT/lib" -L "$OUT/lib" -lQuranCore \
    -o "$OUT/QuranWidget" \
    "${WID_SRC[@]}"
echo "    compiled ${#WID_SRC[@]} files"

echo "==> [4/5] assemble bundle"
APP="$OUT/Payload/QuranPlayer.app"
APPEX="$APP/PlugIns/QuranWidget.appex"
rm -rf "$OUT/Payload"
mkdir -p "$APPEX"
cp "$OUT/QuranPlayer" "$APP/QuranPlayer"
cp "$OUT/QuranWidget" "$APPEX/QuranWidget"

# Substitute the Xcode-style build variables the plists still contain.
RELEASE="$(tr -d '[:space:]' < "$ROOT/VERSION")"

subst_plist() {
    sed -e "s|\$(EXECUTABLE_NAME)|$2|g" \
        -e "s|\$(PRODUCT_BUNDLE_IDENTIFIER)|$3|g" \
        -e "s|\$(PRODUCT_NAME)|$4|g" \
        -e "s|\$(QURAN_VERSION)|${RELEASE}.0|g" \
        -e "s|\$(QURAN_BUILD)|${RELEASE}|g" "$1"
}
subst_plist "$ROOT/App/Info.plist"    QuranPlayer "$APP_ID"    QuranPlayer > "$APP/Info.plist"
subst_plist "$ROOT/Widget/Info.plist" QuranWidget "$WIDGET_ID" QuranWidget  > "$APPEX/Info.plist"

# QuranData arrives as a folder reference (loader probes QuranData/<file>);
# the widget deliberately gets only the two 19 KB name tables, flattened at
# the bundle root (WidgetCatalog.load probes there first).
cp -R "$ROOT/Resources/QuranData" "$APP/QuranData"
cp "$ROOT/Resources/QuranData/chapters.json" "$APPEX/chapters.json"
cp "$ROOT/Resources/QuranData/reciters.json" "$APPEX/reciters.json"

# Reciter hero photographs. HeroImage probes `Bundle.main` for
# `reciters/{id}.jpg` (Sources/Shared/UI/Components.swift), so they must sit at the
# app bundle root — NOT under QuranData/. Reciters without a photo (ids 88,
# 52) fall back to the designed gradient; that is intentional, not missing.
if [ -d "$ROOT/Resources/Assets.xcassets/Reciters" ]; then
    mkdir -p "$APP/reciters"
    cp "$ROOT"/Resources/Assets.xcassets/Reciters/*.jpg "$APP/reciters/"
fi

# The Mushaf's face. `UIAppFonts` names it at the bundle root, and
# UIFont(name:) resolves it there, so a subdirectory copy would register
# nothing. The notice travels with it because the font is redistributed
# unmodified.
if [ -f "$ROOT/Resources/Fonts/UthmanicHafs1Ver18.ttf" ]; then
    cp "$ROOT/Resources/Fonts/UthmanicHafs1Ver18.ttf" "$APP/UthmanicHafs1Ver18.ttf"
    cp "$ROOT/Resources/Fonts/KFGQPC-Uthmanic-HAFS-NOTICE.txt" "$APP/KFGQPC-Uthmanic-HAFS-NOTICE.txt"
fi

# The surah cartouche and bismillah artwork. `Image(name)` resolves a bare
# bundle image at the root, same as the font and the icon files.
# The home-screen photograph. Loose at the bundle root because the parallax
# background loads it by name at runtime.
if [ -f "$ROOT/Resources/Assets.xcassets/HomeBackground/home-bg.jpg" ]; then
    cp "$ROOT/Resources/Assets.xcassets/HomeBackground/home-bg.jpg" "$APP/home-bg.jpg"
fi

if [ -f "$ROOT/Resources/Assets.xcassets/Podcast/podcast-mark.png" ]; then
    cp "$ROOT/Resources/Assets.xcassets/Podcast/podcast-mark.png" "$APP/podcast-mark.png"
fi

if [ -d "$ROOT/Resources/Assets.xcassets/MushafArtwork" ]; then
    cp "$ROOT"/Resources/Assets.xcassets/MushafArtwork/*.png "$APP/"
fi

# App icon. CFBundleIcons -> CFBundlePrimaryIcon -> CFBundleIconFiles
# ("AppIcon") resolves to files at the bundle root; iOS picks by suffix
# (@3x/@2x/none) and uses -1024 for the App Store / large contexts. PNGs are
# RGB, no alpha — a transparent icon is rejected at sign time.
if [ -d "$ROOT/Resources/Assets.xcassets/AppIcon.appiconset" ]; then
    cp "$ROOT"/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon*.png "$APP/"
fi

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
# The tajweed edition is the Mushaf's reason to exist. A missing file would
# silently degrade every page to plain text, so it is a hard bundle failure.
[ -f "$APP/home-bg.jpg" ]                || fail "missing home-bg.jpg"
[ -f "$APP/podcast-mark.png" ]           || fail "missing podcast-mark.png"
[ -f "$APP/QuranData/tajweed.json" ]     || fail "missing app tajweed.json"
[ "$(stat -c%s "$APP/QuranData/tajweed.json")" -gt 2000000 ] || fail "tajweed.json suspiciously small"
[ -f "$APP/UthmanicHafs1Ver18.ttf" ] || fail "missing UthmanicHafs1Ver18.ttf"
grep -q "UthmanicHafs1Ver18.ttf" "$APP/Info.plist" || fail "UIAppFonts missing the Uthmani face"
[ -f "$APPEX/chapters.json" ]            || fail "missing widget chapters.json"
[ -f "$APPEX/reciters.json" ]            || fail "missing widget reciters.json"
# Hero photographs must land at the bundle root under reciters/ (HeroImage
# probes Bundle.main, not QuranData/). Six of the eight ship a photo.
for rid in 97 9 6 2 129 24; do
    [ -f "$APP/reciters/$rid.jpg" ] || fail "missing reciter hero reciters/$rid.jpg"
done
# Icon: all four sizes must be present, or iOS falls back to the wireframe.
for icon in AppIcon.png "AppIcon@2x.png" "AppIcon@3x.png" AppIcon-1024.png; do
    [ -f "$APP/$icon" ] || fail "missing app icon $icon"
done
grep -q "CFBundlePrimaryIcon" "$APP/Info.plist" || fail "CFBundleIcons missing from Info.plist"
grep -q "quranplayer" "$APP/Info.plist"  || fail "URL scheme missing from Info.plist"
grep -q "com.apple.widgetkit-extension" "$APPEX/Info.plist" || fail "widget extension point missing"
echo "    ok"
echo "==> done: $ROOT/QuranPlayer.ipa ($(stat -c%s "$ROOT/QuranPlayer.ipa") bytes)"
