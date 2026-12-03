// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore

/// `DynamicTypeSize`/`minimumScaleFactor` wrapper for `RegisterView`'s dense
/// six-column ledger, backed by the portable, unit-tested values in
/// `SaldimaCore.DesignTokens.RegisterTable` -- see that type's doc comment
/// for why the actual numbers (and the bug they fix) live there instead of
/// here, matching `Spacing.swift`/`ConcentricRadius.swift`'s own pattern.
enum RegisterTableScale {
    /// `DynamicTypeSize`'s own cases, in the same order that type defines
    /// them, so `DesignTokens.RegisterTable.maximumDynamicTypeStep` (a
    /// plain `Int` -- `SwiftUI` doesn't exist on Linux, where that value
    /// is tested) indexes into it correctly.
    private static let steps: [DynamicTypeSize] = [
        .xSmall, .small, .medium, .large, .xLarge, .xxLarge, .xxxLarge,
        .accessibility1, .accessibility2, .accessibility3, .accessibility4, .accessibility5,
    ]

    /// The largest `DynamicTypeSize` the register's dense table scales to
    /// before clamping instead of letting Date/Num/R/Deposit/Withdrawal/
    /// Balance wrap onto a second line.
    static let maximum: DynamicTypeSize = steps[DesignTokens.RegisterTable.maximumDynamicTypeStep]

    static let minimumScaleFactor = DesignTokens.RegisterTable.minimumScaleFactor
}
