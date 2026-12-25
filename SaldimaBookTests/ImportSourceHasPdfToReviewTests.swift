// SPDX-License-Identifier: AGPL-3.0-only
import Testing

@testable import SaldimaBook
import SaldimaCore

/// `ImportStatementView`'s review screen splits in half to show the
/// source PDF alongside the extracted rows only when there actually is a
/// source PDF to show. Today that's exactly `.localAI` ("Process
/// Statement with Local AI"); QIF/OFX/CSV and a SimpleFIN "Sync now" never
/// have a source document. Exhaustive over `ImportSource.allCases` (it's
/// `CaseIterable`) so a newly added case is forced to make a real decision
/// here rather than silently defaulting either way.
@Suite("importSourceHasPdfToReview")
struct ImportSourceHasPdfToReviewTests {
    @Test("true only for .localAI, false for every other case")
    func exhaustiveOverEveryCase() {
        for source in ImportSource.allCases {
            let expected = source == .localAI
            #expect(
                importSourceHasPdfToReview(source) == expected,
                "importSourceHasPdfToReview(.\(source)) should be \(expected)"
            )
        }
    }
}
