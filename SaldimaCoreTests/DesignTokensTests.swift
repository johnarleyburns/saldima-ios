// SPDX-License-Identifier: AGPL-3.0-only
import Testing

@testable import SaldimaCore

// `Saldima/DesignSystem/` (the SwiftUI-facing spacing/radius wrappers) has
// no automated coverage: the app target isn't part of the SPM package, so
// `swift test` never touches it (see docs/architecture -- only SaldimaCore/
// SaldimaSync are testable). The actual numeric logic therefore lives here,
// portable and testable, with the app layer as a thin CGFloat/Font wrapper.
@Suite("Design tokens")
struct DesignTokensTests {
    @Test("spacing scale is a fixed, ascending set of named values")
    func spacingScale() {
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

    @Test("concentric radius subtracts the container's padding from its radius")
    func concentricRadiusBasic() {
        // Matches the mockup's --r-card (18) with its 16pt row padding.
        #expect(DesignTokens.ConcentricRadius.derive(containerRadius: 18, padding: 6) == 12)
        #expect(DesignTokens.ConcentricRadius.derive(containerRadius: 24, padding: 8) == 16)
    }

    @Test("concentric radius never goes negative when padding exceeds the container radius")
    func concentricRadiusClampsAtZero() {
        #expect(DesignTokens.ConcentricRadius.derive(containerRadius: 4, padding: 10) == 0)
        #expect(DesignTokens.ConcentricRadius.derive(containerRadius: 0, padding: 0) == 0)
    }

    @Test("the shared card radius constant matches the mockup's --r-card")
    func cardRadiusConstant() {
        #expect(DesignTokens.CornerRadii.card == 18)
    }

    @Test("the shared floating-dock radius constant matches the mockup's --dock radius, and is rounder than the card")
    func dockRadiusConstant() {
        // Matches the mockup's `.dock { border-radius: 24px; }` (the
        // register summary bar and Reconcile's Difference/Finish dock),
        // distinct from -- and larger than -- `.card`'s own 18px.
        #expect(DesignTokens.CornerRadii.dock == 24)
        #expect(DesignTokens.CornerRadii.dock > DesignTokens.CornerRadii.card)
    }
}
