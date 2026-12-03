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

    // RegisterView's dense six-column ledger wrapped its header and every
    // amount onto a second line on a real device at a larger-than-default
    // text size, after three prior PRs (#112/#113/#115) each verified
    // "fixed" only via default-size Simulator screenshots. These two
    // invariants are exactly what would silently undo that fix: clamping
    // at or above where accessibility sizes begin stops clamping anything,
    // and a scale factor of 0 or 1 stops shrinking anything.
    @Test("the register table's Dynamic Type clamp stays below where accessibility sizes begin")
    func registerTableClampBelowAccessibility() {
        #expect(DesignTokens.RegisterTable.maximumDynamicTypeStep < DesignTokens.RegisterTable.accessibilityDynamicTypeStep)
        #expect(DesignTokens.RegisterTable.maximumDynamicTypeStep >= 0)
    }

    @Test("the register table's minimum scale factor is a real shrink, not a no-op or illegible")
    func registerTableScaleFactorRange() {
        #expect(DesignTokens.RegisterTable.minimumScaleFactor > 0)
        #expect(DesignTokens.RegisterTable.minimumScaleFactor < 1)
    }
}
