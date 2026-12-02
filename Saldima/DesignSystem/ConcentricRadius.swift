// SPDX-License-Identifier: AGPL-3.0-only
import CoreGraphics

import SaldimaCore

/// The single concentric-radius convention for the design system: a
/// child surface's corner radius is derived from its container's own
/// radius minus the padding between them, so nested shapes stay visually
/// "concentric" per Apple's WWDC25 Liquid Glass guidance, instead of each
/// screen picking its own 18/12/10/8-style radius independently.
///
/// The actual subtraction lives in the portable, unit-tested
/// `SaldimaCore.DesignTokens.ConcentricRadius`; this is a `CGFloat`
/// wrapper for SwiftUI call sites.
enum ConcentricRadius {
    /// The design system's own container radius (matches the approved
    /// mockup's `--r-card: 18px`), for `SaldimaCard` and similar surfaces.
    static let card = CGFloat(DesignTokens.CornerRadii.card)

    /// The floating-glass-dock radius (matches the mockup's
    /// `.dock { border-radius: 24px; }`), for `SaldimaGlassDock`.
    static let dock = CGFloat(DesignTokens.CornerRadii.dock)

    /// A child's radius given its container's radius and the padding
    /// separating them.
    static func derive(containerRadius: CGFloat, padding: CGFloat) -> CGFloat {
        CGFloat(
            DesignTokens.ConcentricRadius.derive(
                containerRadius: Double(containerRadius),
                padding: Double(padding)
            )
        )
    }
}
