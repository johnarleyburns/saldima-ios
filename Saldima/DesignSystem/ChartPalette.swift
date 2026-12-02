// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import UIKit

private func hex(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> UIColor {
    UIColor(red: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
}

extension Color {
    /// A color with independent light/dark values, for the handful of
    /// chart series colors below that have no asset-catalog entry.
    init(light: UIColor, dark: UIColor) {
        self = Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        })
    }
}

/// Colors for Reports' Swift Charts views (the redesign's Phase 3). Two
/// families:
///
/// - `income`/`expense` are the approved mockup's own validated series
///   colors (`--series-in`/`--series-out`), used verbatim for the monthly
///   income/expense trend chart.
/// - `categorical` is the data-viz skill's validated 8-slot categorical
///   palette (adjacent-pair colorblind-safe in both light and dark), for
///   the expense-by-category chart, which can have more than two series.
///   `ReportCharts.expenseByCategory` never emits more than 8 slices --
///   a 9th category folds into "Other" (`other`, neutral gray) rather
///   than generating a 9th hue.
enum ChartPalette {
    static let income = Color(light: hex(0x1f, 0x8a, 0x65), dark: hex(0x35, 0xb0, 0x7f))
    static let expense = Color(light: hex(0xc4, 0x6a, 0x1c), dark: hex(0xd9, 0x85, 0x3c))

    static let categorical: [Color] = [
        Color(light: hex(0x25, 0x7d, 0xe0), dark: hex(0x33, 0x8c, 0xed)),
        Color(light: hex(0xf4, 0x72, 0x30), dark: hex(0xe7, 0x66, 0x24)),
        Color(light: hex(0x00, 0xb8, 0x94), dark: hex(0x00, 0xa8, 0x88)),
        Color(light: hex(0xf2, 0xa6, 0x00), dark: hex(0xd2, 0x8e, 0x05)),
        Color(light: hex(0xee, 0x7f, 0xac), dark: hex(0xe2, 0x4d, 0x8b)),
        Color(light: hex(0x00, 0x8a, 0x17), dark: hex(0x0a, 0xac, 0x23)),
        Color(light: hex(0x6a, 0x4c, 0xe2), dark: hex(0x98, 0x87, 0xef)),
        Color(light: hex(0xec, 0x46, 0x47), dark: hex(0xeb, 0x62, 0x63)),
    ]
    static let other = Color.secondary

    /// Budget vs. actual comparison (Budgets' meter and Reports' Budget
    /// Report chart): planned spend vs. real spend, not a multi-category
    /// identity series, so it reuses the categorical palette's first slot
    /// plus a neutral gray rather than inventing a third palette.
    static let budgeted = categorical[0]
    static let actual = Color.secondary
}
