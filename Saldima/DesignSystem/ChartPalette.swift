// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore

/// The colours of charts. What they are, and why, is in `DesignTokens.Chart`.
enum ChartPalette {
    static let income = Color(DesignTokens.Chart.income)
    static let expense = Color(DesignTokens.Chart.expense)
    static let categorical = DesignTokens.Chart.categorical.map { Color($0) }
    static let other = Color.secondary
}
