// SPDX-License-Identifier: AGPL-3.0-only
import Testing

import SaldimaCore
@testable import SaldimaPresentation

@Suite("The category that was chosen for the same name before")
struct PayeeHistoryTests {
    private let food = Guid(String(repeating: "a", count: 32))!, rent = Guid(String(repeating: "b", count: 32))!

    @Test("Names in every script are learned, with accents and without Latin letters", arguments: [
        ("HARBOR GROCERY #12", "Harbor Grocery 48"), ("Bäckerei Müller Köln", "BÄCKEREI MÜLLER"),
        ("Пятёрочка 1234", "ПЯТЁРОЧКА 77"), ("Σκλαβενίτης Αθήνα", "σκλαβενίτης"), ("西友", "西友"), ("이마트 성수점", "이마트 성수점"),
    ])
    func learns(before: String, now: String) {
        let history = PayeeHistory([(before, food), ("Elm Street Housing", rent)])
        #expect(history.account(for: now) == food)
        #expect(history.account(for: "Elm Street Housing May") == rent)
    }

    @Test("Without a word in common there is no guess")
    func knowsNothing() {
        #expect(PayeeHistory([("Пятёрочка", food)]).account(for: "西友") == nil)
    }
}
