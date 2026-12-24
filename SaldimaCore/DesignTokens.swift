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
}
