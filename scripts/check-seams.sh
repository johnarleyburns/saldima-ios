#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# The packages hold every decision, so they must stay testable: no wall clock,
# no random ids, no network, and no Apple-only frameworks.
set -euo pipefail
cd "${CI_VALIDATE_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"

packages=(SaldimaCore SaldimaBook SaldimaClient SaldimaPresentation SaldimaTestKit)
fail=0

check() {
    local message="$1" pattern="$2" matches
    matches="$(grep -REn "$pattern" "${packages[@]}" --include='*.swift' |
        grep -v '^SaldimaCore/Production/' || true)"
    if [ -n "$matches" ]; then
        echo "Seam guard: $message" >&2
        printf '%s\n' "$matches" >&2
        fail=1
    fi
}

check "use Clock or IDGenerator, not the real ones" 'Date\(\)|Date\.now|UUID\(\)|Task\.sleep'
check "network belongs behind a port; the adapter lives in the app" 'URLSession'
check "Apple-only frameworks belong in the app target" \
    '^ *(@[a-z_]+ +)?(public +|internal +)?import +(SwiftUI|UIKit|Security|LocalAuthentication|AuthenticationServices|CryptoKit|StoreKit|Vision|VisionKit)\b'

faint="$(grep -REn 'foregroundStyle\(\.(red|orange|yellow|green)\)|borderedProminent' Saldima --include='*.swift' |
    grep -v '^Saldima/DesignSystem/' || true)"
if [ -n "$faint" ]; then
    echo "Seam guard: too faint to read; use saldimaProblem, saldimaWarning or mainButton()" >&2
    printf '%s\n' "$faint" >&2
    fail=1
fi

if ((fail)); then
    echo "Seam guard: FAILED" >&2
    exit 1
fi
# What only the tap tests need is not in the app that is uploaded, which would not be built with it.
outside="$(find Saldima -name '*.swift' ! -name 'TapTest*' -exec awk '
    /^[ \t]*#if DEBUG/ { inside = 1 }
    /^[ \t]*#(else|endif)/ { inside = 0 }
    /TapTest/ && !inside { print FILENAME ":" FNR ": " $0 }' {} \;)"
if [ -n "$outside" ]; then
    echo "TapTest outside #if DEBUG:" >&2
    printf '%s\n' "$outside"
    exit 1
fi
echo "Seam guard: OK"
