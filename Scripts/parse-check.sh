#!/usr/bin/env bash
# Syntax-gate every Swift file in App/.
#
# There is no Xcode on this machine, so SwiftUI/UIKit/AVFoundation cannot be
# type-checked here. `-parse` still runs the real parser without resolving
# imports, which catches the whole class of errors a reviewer spots last:
# unbalanced braces, bad string interpolation, malformed property wrappers.
# Type errors remain CI's job (spec 12.3).
#
# Usage: Scripts/parse-check.sh [files...]   (defaults to App/**/*.swift)
set -uo pipefail

TOOLCHAIN="${SWIFT_TOOLCHAIN:-$HOME/.local/share/swift-6.4.0/swift-6.4.0-RELEASE-ubuntu26.04}"
BIN="$TOOLCHAIN/usr/bin"
FRONTEND="$BIN/swift-frontend"
export LD_LIBRARY_PATH="$HOME/.local/share/swift-6.4.0/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

if [ ! -x "$FRONTEND" ]; then
    echo "swift-frontend not found at $FRONTEND" >&2
    exit 2
fi

cd "$(dirname "$0")/.."

if [ "$#" -gt 0 ]; then
    files=("$@")
else
    mapfile -t files < <(find App -name '*.swift' -type f | sort)
fi

if [ "${#files[@]}" -eq 0 ]; then
    echo "no Swift files found under App/" >&2
    exit 2
fi

failures=0
for file in "${files[@]}"; do
    if ! errors="$("$FRONTEND" -frontend -parse "$file" 2>&1)"; then
        printf '%s\n' "$errors" | sed 's/\x1b\[[0-9;]*m//g'
        failures=$((failures + 1))
    fi
done

if [ "$failures" -ne 0 ]; then
    echo "parse-check: $failures of ${#files[@]} files failed" >&2
    exit 1
fi
echo "parse-check: ${#files[@]} files parsed clean"
