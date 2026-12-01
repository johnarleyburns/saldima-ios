// SPDX-License-Identifier: AGPL-3.0-only
import CoreGraphics

import SaldimaCore

/// `CGFloat` spacing scale for SwiftUI layout, replacing hand-picked
/// padding values (18/12/10/8-style one-offs) found across feature files.
/// Backed by the portable, unit-tested values in
/// `SaldimaCore.DesignTokens.Spacing` -- see that type's doc comment for
/// why the actual numbers live there instead of here.
enum Spacing {
    static let xs = CGFloat(DesignTokens.Spacing.xs)
    static let s = CGFloat(DesignTokens.Spacing.s)
    static let m = CGFloat(DesignTokens.Spacing.m)
    static let l = CGFloat(DesignTokens.Spacing.l)
    static let xl = CGFloat(DesignTokens.Spacing.xl)
}
