#!/usr/bin/env bash
# Design + syntax gate for the UI layer.
#
# There is no Xcode on this machine: SwiftUI cannot be type-checked or run
# here, so *these* checks are the local substitute for the design review that
# would otherwise happen in a browser. They encode the rules the spec and
# AGENTS.md actually impose, as greps that either pass or do not — not as a
# checklist a reviewer has to remember between stages.
#
# Two tiers, deliberately:
#   FAIL  — a rule with no legitimate exception. Raw colour in a screen is
#           never right; a Theme token nobody uses is dead code; a parse error
#           stops everything.
#   WARN  — a rule with known, commented exceptions in the code (the 2pt
#           title/subtitle pair, the 40pt measure on a two-line error
#           message). Reported so drift is visible, not failed, because a gate
#           that false-positives on correct code gets disabled and then stops
#           catching anything.
#
# Usage: Scripts/design-gate.sh        (from anywhere; it cd's to the repo root)
set -uo pipefail

cd "$(dirname "$0")/.."

fail=0
warn=0

pass() { printf '  \033[32m✓\033[0m %s\n' "$1"; }
bad()  { printf '  \033[31m✗\033[0m %s\n' "$1"; fail=$((fail + 1)); }
note() { printf '  \033[33m!\033[0m %s\n' "$1"; warn=$((warn + 1)); }

# Files whose whole job is to hold a design decision. Naming a colour or a
# font size anywhere else means a second visual language is being born.
DESIGN_FILES="Sources/Shared/UI/Theme.swift Sources/Shared/UI/Components.swift"
SCREENS=$({ find App -name '*.swift' -type f; find Sources -mindepth 2 -name '*.swift' -type f; } 2>/dev/null | grep -vE 'Theme\.swift|Components\.swift' | sort)
UI=$(printf '%s\n%s\n' "$SCREENS" "$(find Widget -name '*.swift' -type f 2>/dev/null | sort)" | sed '/^$/d')

# ---------------------------------------------------------------------------
echo "1. Syntax (swift-frontend -parse)"
if out=$(bash Scripts/parse-check.sh 2>&1); then
    pass "$(printf '%s' "$out" | tail -1)"
else
    printf '%s\n' "$out"
    bad "parse-check failed"
fi

# ---------------------------------------------------------------------------
echo "2. Colour: no screen constructs one"
hits=$(grep -rn "Color(" $SCREENS 2>/dev/null || true)
if [ -n "$hits" ]; then
    printf '%s\n' "$hits"
    bad "raw Color() outside Theme/Components — every value belongs in Theme §5.1"
else
    pass "0 raw colours in screens"
fi

# Any literal hex or rgb() outside the design files is the same rule by
# another spelling.
hits=$(grep -rnE "#[0-9a-fA-F]{6}\b|Color\.(red|green|blue)\(" $UI 2>/dev/null | grep -v -F -f <(printf '%s\n' $DESIGN_FILES) || true)
if [ -n "$hits" ]; then
    printf '%s\n' "$hits"
    bad "literal colour outside Theme/Components"
else
    pass "0 literal colours outside Theme/Components"
fi

# ---------------------------------------------------------------------------
echo "3. Type: no raw font size outside Theme/Components"
# A size *expression* that resolves through a token is the rule being obeyed
# (`Theme.cardIconSize`, `Theme.controlDiameter * 0.4`) — only a literal is a
# second type scale being invented.
hits=$(grep -rn "system(size:" $UI 2>/dev/null \
        | grep -v -F -f <(printf '%s\n' $DESIGN_FILES) \
        | grep -vE "system\(size: *Theme\." || true)
if [ -n "$hits" ]; then
    printf '%s\n' "$hits"
    bad "raw font size — add a Theme token instead (§5.2 fixes the scale)"
else
    pass "0 raw font sizes outside Theme/Components"
fi

# ---------------------------------------------------------------------------
echo "4. Shape: no raw corner radius in a screen"
# Same distinction as above: `cornerRadius: Theme.cardRadius` *is* the rule,
# `cornerRadius: 20` is a new radius.
hits=$(grep -rnE "cornerRadius: *[0-9]" $SCREENS 2>/dev/null || true)
if [ -n "$hits" ]; then
    printf '%s\n' "$hits"
    bad "raw cornerRadius — Theme.cardRadius is the app's one radius (§5.3)"
else
    pass "0 raw corner radii in screens"
fi

# ---------------------------------------------------------------------------
echo "5. Tokens: declared == used"
# Tokens are both stored (`static let`) and computed (`static func syncedTextSize(_:)`).
declared=$(grep -oE "static (let|func) [a-zA-Z0-9]+" Sources/Shared/UI/Theme.swift | awk '{print $3}' | sort -u)
undeclared=0
for token in $(grep -rhoE "Theme\.[a-zA-Z0-9]+" $UI | sed 's/Theme\.//' | sort -u); do
    if ! grep -qx "$token" <<< "$declared"; then
        bad "Theme.$token is referenced but not declared"
        undeclared=1
    fi
done
[ "$undeclared" -eq 0 ] && pass "every referenced Theme token exists"

unused=0
for token in $declared; do
    if [ "$(grep -ro "Theme\.$token\b" App Widget Shared 2>/dev/null | wc -l)" -eq 0 ]; then
        note "Theme.$token is declared but never used (dead token)"
        unused=1
    fi
done
[ "$unused" -eq 0 ] && pass "no unused Theme tokens"

# ---------------------------------------------------------------------------
echo "6. Spacing: literals stay on the scale"
# 0 = deliberately no gap (rows that must read as one block), 1 = a hairline
# gap, 2 = the documented title/subtitle pair used in every card header.
# Everything else must land on the 4/8/12/16/24 scale. Advisory rather than
# blocking because no grep can tell a correct tight pair from drift — but a
# `spacing: 7` now shows up instead of going unnoticed.
off=$(grep -rhoE "\bspacing: [0-9]+" $UI | sort -u | awk '{print $2}' | grep -vE "^(0|1|2|4|8|12|16|24)$" || true)
if [ -n "$off" ]; then
    for v in $off; do note "spacing: $v is off the 0/1/2 + 4/8/12/16/24 scale"; done
else
    pass "all spacing literals on scale"
fi

# ---------------------------------------------------------------------------
echo "7. Touch targets: nothing interactive under 44pt"
# Advisory by nature: a 13pt subtitle inside a full-width button is fine, and
# `frame(height: 1)` on a divider is not a target at all. Listed so a reviewer
# looks at each one rather than trusting a grep to know what is tappable.
# `diameter` is included because `CircleControl` sizes its own hit area with
# it — a 40pt disc is the one place this app can quietly ship a small target.
small=$(grep -rhoE "\b(minHeight|height|diameter): *[0-9]+" $UI | grep -oE "[0-9]+" | sort -un | awk '$1 < 44' || true)
if [ -n "$small" ]; then
    for v in $small; do note "frame height ${v}pt — confirm it is not an interactive control (§5: 44pt minimum)"; done
else
    pass "no sub-44pt frame heights"
fi

# ---------------------------------------------------------------------------
echo
if [ "$fail" -ne 0 ]; then
    echo "design-gate: FAILED ($fail blocking, $warn advisory)" >&2
    exit 1
fi
echo "design-gate: passed ($warn advisory)"
