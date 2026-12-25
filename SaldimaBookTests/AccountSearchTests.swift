// SPDX-License-Identifier: AGPL-3.0-only
import Testing

@testable import SaldimaBook
import SaldimaCore

// The Accounts tab's search box (the approved mockup's `.search` field,
// `data-panel="accounts"` line 536) is missing entirely from the real app --
// `AccountsView` has no way to filter the account tree at all. The matching
// predicate is pure substring logic with no SwiftUI dependency, so it lives
// here, portable and testable, with `AccountsView` as a thin `TextField`
// wrapper around it (matching `DesignTokens`' own precedent for keeping
// testable logic out of the untestable app target).
@Suite("Account search")
struct AccountSearchTests {
    @Test("an empty query matches every account")
    func emptyQueryMatchesEverything() {
        #expect(accountMatchesSearch(name: "Checking", code: "", query: ""))
        #expect(accountMatchesSearch(name: "Checking", code: "", query: "   "))
    }

    @Test("matches the account name case-insensitively, anywhere in the name")
    func matchesNameCaseInsensitively() {
        #expect(accountMatchesSearch(name: "Checking Account", code: "", query: "check"))
        #expect(accountMatchesSearch(name: "Checking Account", code: "", query: "CHECK"))
        #expect(accountMatchesSearch(name: "Checking Account", code: "", query: "Account"))
    }

    @Test("matches the account code")
    func matchesCode() {
        #expect(accountMatchesSearch(name: "Checking Account", code: "1010", query: "1010"))
    }

    @Test("a query that matches neither name nor code does not match")
    func nonMatchingQueryFails() {
        #expect(!accountMatchesSearch(name: "Checking Account", code: "1010", query: "savings"))
    }

    @Test("leading/trailing whitespace in the query is ignored")
    func trimsQueryWhitespace() {
        #expect(accountMatchesSearch(name: "Savings", code: "", query: "  savings  "))
    }
}
