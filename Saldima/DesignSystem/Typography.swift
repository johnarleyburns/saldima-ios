// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

/// The text styles of the app. Each is one of the system's own, so that all of them grow with the text size that somebody
/// has chosen. Digits have one width, so that amounts line up.
extension Font {
    /// The name of the app, on the pages before a book is open.
    static let saldimaLargeTitle = Font.largeTitle.weight(.bold)
    /// The title of a page that asks for one thing.
    static let saldimaHeading = Font.title2.weight(.bold)
    /// What a card or a row is about, when it stands out.
    static let saldimaTitle = Font.headline
    static let saldimaBody = Font.body
    /// A hint or a problem, in a sentence.
    static let saldimaNote = Font.callout
    static let saldimaCaption = Font.caption
    /// Small print, and the arrow at the end of a row.
    static let saldimaSmall = Font.footnote

    static let saldimaAmount = Font.callout.monospacedDigit()
    /// The one that a screen is about, such as what is left to reconcile.
    static let saldimaAmountLarge = Font.title3.monospacedDigit().weight(.semibold)

    /// Long lists: all accounts, statements, what is ticked off.
    static let saldimaRowTitle = Font.subheadline
    static let saldimaRowAmount = Font.subheadline.monospacedDigit()
}
