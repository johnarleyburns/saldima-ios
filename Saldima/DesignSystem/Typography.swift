// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

/// Named text styles replacing ad hoc one-offs (e.g. `.title3
/// .monospacedDigit().weight(.semibold)` invented independently in
/// `AccountsView`'s old `SummaryCard`, or plain `.body`/`.caption`/
/// `.callout.monospacedDigit()` elsewhere). Every role is built on a
/// semantic `Font` text style (`.title3`, `.body`, `.caption`, ...) rather
/// than a fixed point size, so Dynamic Type keeps working.
///
/// There is no automated test for this file: `Font` values can only be
/// meaningfully exercised from a SwiftUI context, and this repo has no
/// SwiftUI view-testing target (see `DesignTokensTests` for where the
/// testable numeric tokens live instead). Verify these render as
/// expected, including at larger Dynamic Type sizes, on device.
extension Font {
    /// A card or section's own title (e.g. a report's "Income Statement").
    static let saldimaTitle = Font.headline

    /// The large title at the top of a screen (e.g. "Accounts").
    static let saldimaLargeTitle = Font.largeTitle.weight(.bold)

    /// Primary row/body text.
    static let saldimaBody = Font.body

    /// Secondary/metadata text (account type, hidden/placeholder tags).
    static let saldimaCaption = Font.caption

    /// A trailing amount in a dense list row (register, account tree,
    /// budget table): monospaced digits so columns of numbers align.
    static let saldimaAmount = Font.callout.monospacedDigit()

    /// A hero amount (e.g. a summary card's headline figure).
    static let saldimaAmountLarge = Font.title3.monospacedDigit().weight(.semibold)
}
