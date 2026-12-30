#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Screens use the text styles, colours and distances of Saldima/DesignSystem, and glass only where it is listed.
set -euo pipefail
cd "${CI_VALIDATE_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"

bad() {
    local found
    found="$(grep -RnE "$2" Saldima --include='*.swift' | grep -v '^Saldima/DesignSystem/' || true)"
    [ -z "$found" ] && return
    printf 'Design gate: %s\n%s\n' "$1" "$found" >&2
    exit 1
}

bad "use a text style of Typography.swift" '\.font\(\.(system|largeTitle|title|title2|title3|headline|subheadline|body|callout|footnote|caption|caption2)\b'
bad "use a colour of DesignSystem" 'Color\((red|hue|white|\.sRGB|\.displayP3)|UIColor\(red|#colorLiteral|Color\.(red|orange|yellow|green|mint|teal|cyan|blue|indigo|purple|pink|brown|white|black|accentColor)\b|foregroundStyle\(\.(red|orange|yellow|green|blue|white|black)\)'
bad "use a distance of Spacing" 'spacing: [1-9]|\.padding\((\.[a-z]+, )?[0-9]'
bad "a bar at the bottom needs safeAreaBar, so that the list fades below it" 'safeAreaInset\('
bad "bars draw their own background" 'toolbarBackground\(|UINavigationBarAppearance|UITabBarAppearance'
echo "Design gate: OK"
