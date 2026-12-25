// SPDX-License-Identifier: AGPL-3.0-only

import Testing

@testable import SaldimaBook
import SaldimaCore

@Suite("Import duplicate detection")
struct ImportDuplicatesTests {
    private var existing: [ExistingEntry] {
        [ExistingEntry(date: "2024-01-10", amount: try! Money(num: 1000, denom: 100))]
    }

    @Test("flags the same amount within three days")
    func flagsWithinWindow() throws {
        #expect(
            isLikelyDuplicate(
                date: "2024-01-13",
                amount: try Money(num: 10, denom: 1),
                existing: existing
            )
        )
    }

    @Test("does not flag a different amount or a distant date")
    func doesNotFlagMismatches() throws {
        #expect(
            !isLikelyDuplicate(date: "2024-01-13", amount: try Money(num: 1001, denom: 100), existing: existing)
        )
        #expect(
            !isLikelyDuplicate(date: "2024-01-14", amount: try Money(num: 1000, denom: 100), existing: existing)
        )
        #expect(
            !isLikelyDuplicate(date: "2024-01-10", amount: try Money(num: -1000, denom: 100), existing: existing)
        )
    }

    @Test("ignores entries with unreadable dates")
    func ignoresUnreadableDates() throws {
        #expect(
            !isLikelyDuplicate(date: "not-a-date", amount: try Money(num: 1000, denom: 100), existing: existing)
        )
        #expect(
            !isLikelyDuplicate(
                date: "2024-01-10",
                amount: try Money(num: 1000, denom: 100),
                existing: [ExistingEntry(date: "not-a-date", amount: try Money(num: 1000, denom: 100))]
            )
        )
    }

    @Test("exactly three days away still counts, four does not")
    func windowBoundary() throws {
        let anchor = [ExistingEntry(date: "2024-01-10", amount: try! Money(num: 500, denom: 100))]
        #expect(isLikelyDuplicate(date: "2024-01-13", amount: try Money(num: 500, denom: 100), existing: anchor))
        #expect(isLikelyDuplicate(date: "2024-01-07", amount: try Money(num: 500, denom: 100), existing: anchor))
        #expect(!isLikelyDuplicate(date: "2024-01-14", amount: try Money(num: 500, denom: 100), existing: anchor))
        #expect(!isLikelyDuplicate(date: "2024-01-06", amount: try Money(num: 500, denom: 100), existing: anchor))
    }
}

@Suite("SimpleFIN id-based duplicate detection")
struct ImportDuplicatesSimplefinTests {
    @Test("an exact SimpleFIN id match is a duplicate even outside the fuzzy amount+date window")
    func exactIdMatchBeatsTheFuzzyWindow() throws {
        // Amount and date both land well outside `isLikelyDuplicate`'s own
        // 3-day/exact-amount window, so a plain `isLikelyDuplicate` check
        // on this same data would say "not a duplicate" -- proving the id
        // check is a real, independent signal, not just the old heuristic
        // renamed.
        let candidate = ImportRow(
            date: "2024-02-01",
            amount: try Money(num: 4321, denom: 100),
            reference: "TXN-already-posted"
        )
        let existing = [ExistingEntry(date: "2024-01-01", amount: try Money(num: 1, denom: 100))]
        #expect(!isLikelyDuplicate(candidate, existing: existing), "sanity: the fuzzy heuristic alone would miss this")
        #expect(
            isLikelyDuplicateSimplefinRow(
                candidate,
                existingSimplefinIds: ["TXN-already-posted"],
                existing: existing
            )
        )
    }

    @Test("falls back to the fuzzy heuristic for a row with no id slot match")
    func fuzzyFallbackWhenNoIdMatches() throws {
        let withinWindow = [ExistingEntry(date: "2024-01-10", amount: try! Money(num: 1000, denom: 100))]

        // No `reference` at all (e.g. a malformed SimpleFIN record) --
        // still caught by the fuzzy fallback.
        let noReference = ImportRow(date: "2024-01-13", amount: try Money(num: 1000, denom: 100))
        #expect(isLikelyDuplicateSimplefinRow(noReference, existingSimplefinIds: [], existing: withinWindow))

        // Has a `reference`, but it was never tagged on any existing
        // transaction -- e.g. this exact SimpleFIN transaction was synced
        // and posted before `saldima/simplefin-id` tagging shipped, or it
        // duplicates a manually entered/QIF/CSV row that never carries a
        // SimpleFIN id. Still caught by the fuzzy fallback.
        let untaggedReference = ImportRow(
            date: "2024-01-13",
            amount: try Money(num: 1000, denom: 100),
            reference: "TXN-never-tagged"
        )
        #expect(
            isLikelyDuplicateSimplefinRow(untaggedReference, existingSimplefinIds: [], existing: withinWindow)
        )

        // And when the fuzzy heuristic itself would say "no", the id-aware
        // wrapper agrees.
        let genuinelyNew = ImportRow(
            date: "2024-06-01",
            amount: try Money(num: 999, denom: 100),
            reference: "TXN-brand-new"
        )
        #expect(
            !isLikelyDuplicateSimplefinRow(genuinelyNew, existingSimplefinIds: [], existing: withinWindow)
        )
    }
}
