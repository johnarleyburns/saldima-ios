// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaCore

// What screens make of these is in Saldima/DesignSystem, which only Macs can build.
@Suite("Design tokens")
struct DesignTokensTests {
    @Test("spacing scale is a fixed, ascending set of named values")
    func spacingScale() {
        #expect(DesignTokens.Spacing.xxs == 2)
        #expect(DesignTokens.Spacing.xs == 4)
        #expect(DesignTokens.Spacing.s == 8)
        #expect(DesignTokens.Spacing.m == 12)
        #expect(DesignTokens.Spacing.l == 16)
        #expect(DesignTokens.Spacing.xl == 24)
        let scale = [
            DesignTokens.Spacing.xs,
            DesignTokens.Spacing.s,
            DesignTokens.Spacing.m,
            DesignTokens.Spacing.l,
            DesignTokens.Spacing.xl,
        ]
        #expect(scale == scale.sorted())
    }

    @Test("contrast is measured the way WCAG does")
    func measure() {
        #expect(abs(DesignTokens.Tone.contrast(0x000000, 0xFFFFFF) - 21) < 0.001)
        #expect(DesignTokens.Tone.contrast(0x123456, 0x123456) == 1)
        // The system orange on white, which is why there is a palette at all.
        #expect(DesignTokens.Tone.contrast(0xFF9500, 0xFFFFFF) < 3)
    }

    @Test("every colour used for words stands out from everything it is put on, and more so with Increase Contrast")
    func readable() {
        let palette = DesignTokens.Palette.self
        func check(_ one: UInt32, _ other: UInt32, _ least: Double) { #expect(DesignTokens.Tone.contrast(one, other) >= least, "\(String(one, radix: 16)) on \(String(other, radix: 16))") }
        for tone in [palette.accent, palette.problem, palette.warning] {
            for ground in palette.backgrounds {
                check(tone.light, ground.light, 4.5)
                check(tone.dark, ground.dark, 4.5)
                check(tone.strongLight, ground.light, 7)
                check(tone.strongDark, ground.dark, 7)
            }
        }
        check(palette.onAccent.light, palette.accent.light, 4.5)
        check(palette.onAccent.dark, palette.accent.dark, 4.5)
        check(palette.onAccent.strongLight, palette.accent.strongLight, 7)
        check(palette.onAccent.strongDark, palette.accent.strongDark, 7)
    }

    @Test("every colour of a chart stands out from the card and the page")
    func charts() {
        for tone in DesignTokens.Chart.categorical + [DesignTokens.Chart.income, DesignTokens.Chart.expense] {
            for ground in DesignTokens.Palette.backgrounds {
                #expect(DesignTokens.Tone.contrast(tone.light, ground.light) >= 3)
                #expect(DesignTokens.Tone.contrast(tone.dark, ground.dark) >= 3)
            }
        }
    }

    @Test("the accent of the asset catalog is the one that the app uses")
    func asset() throws {
        struct Catalog: Decodable {
            struct Item: Decodable {
                struct Appearance: Decodable { let appearance: String, value: String }
                struct Shade: Decodable { let components: [String: String] }
                let color: Shade
                let appearances: [Appearance]?
            }
            let colors: [Item]
        }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let file = root.appendingPathComponent("Saldima/Resources/Assets.xcassets/AccentColor.colorset/Contents.json")
        let catalog = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: file))
        var found: [String: UInt32] = [:]
        for one in catalog.colors {
            let parts = ["red", "green", "blue"].compactMap { UInt32((one.color.components[$0] ?? "").dropFirst(2), radix: 16) }
            #expect(parts.count == 3)
            found[(one.appearances ?? []).map(\.value).sorted().joined(separator: " ")] = parts.reduce(0) { $0 << 8 | $1 }
        }
        let accent = DesignTokens.Palette.accent
        #expect(found == ["": accent.light, "dark": accent.dark, "high": accent.strongLight, "dark high": accent.strongDark])
    }
}
