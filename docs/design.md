<!-- SPDX-License-Identifier: AGPL-3.0-only -->
# Design

Saldima looks like an app that Apple could have made: system components, few colours, and everything else out of the way.
The numbers live in `SaldimaCore/DesignTokens.swift`, where they are tested. `Saldima/DesignSystem` turns them into what
screens use. `scripts/check-design.sh` fails when a screen brings its own font, colour or distance.

| What | Rule | Checked by |
| --- | --- | --- |
| Text | Only the styles of `Typography.swift`. Each is one of the system's, so it grows with the text size. No fixed sizes | guard |
| Colour | System colours for text and backgrounds. Our own are the accent, problem, warning and the charts, each for light and dark | guard |
| Contrast | 4.5 : 1 for words, 3 : 1 for charts. With Increase Contrast, 7 : 1 for words | `DesignTokensTests` |
| Meaning | Never by colour alone: a sign, a word or a symbol stands beside it. Lines of a chart get shapes with Differentiate Without Color. The numbers of every chart stand below it | by eye |
| Distances | `Spacing` | guard |
| Glass | Only what floats: the system's bars, the button or the sum at the bottom of a list, and a spinner. Never a row or a card. One prominent button on a screen | by eye |
| Bars at the bottom | `safeAreaBar`, so that the list fades below them | guard |
| Bars at the top | No background of our own | guard |
| Fingers | 44 points | Apple's check |
| Swipes | What a swipe does is in the menu of a long press, too | by eye |
| Motion | None where Reduce Motion is on | by eye |
| VoiceOver | A symbol that says something has a label, and one that does not is hidden | Apple's check |

Apple's check is `performAccessibilityAudit`. The tap tests run it on the main screens, light, dark, and with the largest
text, for the size of buttons, labels and traits. What it says about contrast and clipped text is mostly about the system's
own parts, so the first is measured in a test and the second is looked at in the pictures.

## The icon

`python3 scripts/make-icon.py` draws all of it. See `design/icon/README.md`.
