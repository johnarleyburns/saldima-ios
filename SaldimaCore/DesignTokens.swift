// SPDX-License-Identifier: AGPL-3.0-only

/// Pure, portable design tokens shared by `Saldima/DesignSystem/`.
///
/// This lives in `SaldimaCore` rather than `Saldima/DesignSystem/` only
/// because the app target has no automated test coverage (it isn't an SPM
/// target `swift test` can reach -- see `docs/architecture`): keeping the
/// actual numeric logic here, with no SwiftUI/CGFloat dependency, is what
/// makes it testable at all. `Saldima/DesignSystem/Spacing.swift` and
/// `ConcentricRadius.swift` are thin `CGFloat` wrappers around these
/// `Double` values for SwiftUI call sites.
public enum DesignTokens {
    /// A handful of named spacing constants, replacing hand-picked padding
    /// values scattered across feature files.
    public enum Spacing {
        public static let xs: Double = 4
        public static let s: Double = 8
        public static let m: Double = 12
        public static let l: Double = 16
        public static let xl: Double = 24
    }

    /// Fixed corner radii for the design system's own container shapes
    /// (e.g. `SaldimaCard`), matching the approved mockup's `--r-card`.
    public enum CornerRadii {
        public static let card: Double = 18
        /// The design system's floating-glass-dock radius (the register's
        /// summary bar, Reconcile's Difference/Finish dock), matching the
        /// approved mockup's `.dock { border-radius: 24px; }` -- rounder
        /// than `.card`'s 18px, since a floating pill-like dock reads
        /// differently from a content-layer card.
        public static let dock: Double = 24
    }

    /// Derives a child surface's corner radius from its container's own
    /// radius and the padding between them, per Apple's WWDC25 Liquid
    /// Glass concentricity guidance: nested shapes stay visually
    /// "concentric" when the inner radius equals the outer radius minus
    /// the gap separating them. Never negative.
    public enum ConcentricRadius {
        public static func derive(containerRadius: Double, padding: Double) -> Double {
            max(0, containerRadius - padding)
        }
    }

    /// `RegisterView`'s dense six-column ledger (Date/Num/R/Deposit/
    /// Withdrawal/Balance) over fixed-width columns. A real device
    /// screenshot (2026-12-03) showed the "Withdrawal" header and every
    /// Balance-column amount wrapping onto a second line, plus a large
    /// blank band below the header -- after three separate PRs
    /// (#112/#113/#115) each claimed to fix a RegisterView header/layout
    /// bug and each verified only via iOS Simulator screenshots at the
    /// simulator's *default* text size. `Font.saldimaCaption`/
    /// `.saldimaAmount` (`Saldima/DesignSystem/Typography.swift`) are
    /// built on semantic `Font` text styles with no cap, so Dynamic Type
    /// scales them without limit -- exactly reproducing both symptoms at
    /// any larger accessibility text-size setting, which the simulator's
    /// default-size screenshots never exercised.
    ///
    /// GnuCash desktop's own register keeps a fixed, compact font
    /// regardless of the OS text-size setting. `RegisterView` doesn't go
    /// that far -- Dynamic Type still scales the table normally up
    /// through `maximumDynamicTypeStep` -- but clamps there instead of
    /// letting the six fixed-width columns keep growing into the
    /// accessibility range, where they no longer fit.
    public enum RegisterTable {
        /// An index into SwiftUI's `DynamicTypeSize`, ordered exactly as
        /// that type orders its cases: xSmall=0, small=1, medium=2,
        /// large=3, xLarge=4, xxLarge=5, xxxLarge=6, accessibility1=7,
        /// accessibility2=8, accessibility3=9, accessibility4=10,
        /// accessibility5=11. `Saldima/DesignSystem/RegisterTableScale.swift`
        /// maps this to the real `DynamicTypeSize` case; it lives here,
        /// as a plain `Int`, only so the choice is testable on Linux
        /// (`SwiftUI` doesn't exist there).
        public static let maximumDynamicTypeStep = 5 // .xxLarge

        /// The step index where SwiftUI's accessibility content sizes
        /// begin. `maximumDynamicTypeStep` must stay below this, or the
        /// clamp does nothing and the bug above reproduces again.
        public static let accessibilityDynamicTypeStep = 7

        /// Once Dynamic Type is clamped at `maximumDynamicTypeStep`, a
        /// real device's font metrics for a given column width can still
        /// be tighter than the simulator's -- this is the belt-and-
        /// suspenders half of the fix: header and amount cells shrink
        /// toward this factor (combined with a one-line limit) rather
        /// than wrap, the same pattern this file's `summaryFigure` in
        /// `RegisterView` already uses successfully for the floating
        /// summary dock. Must stay strictly between 0 (illegibly tiny)
        /// and 1 (no shrinking at all, i.e. back to wrapping).
        public static let minimumScaleFactor: Double = 0.6
    }
}
