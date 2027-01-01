// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaBook
import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

/// On a book in several currencies. It is June 16, 2027.
@MainActor
@Suite("Prices of other currencies and of shares")
struct PricesTests {
    private let phone = Phone()

    private func open() async throws -> PricesModel {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/currency-desktop.gnucash")
        _ = try await phone.books.add(Data(contentsOf: url), named: "Currencies.gnucash", clock: phone.clock, ids: phone.ids)
        let model = PricesModel(tools: phone.tools, clock: phone.clock, ids: phone.ids, when: phone.when) {}
        await model.load()
        return model
    }

    private func texts(_ model: PricesModel, _ code: String) -> [String] {
        model.sections.first { $0.title.contains("(\(code))") }?.prices.map { model.day(of: $0) + ": " + model.text($0) } ?? []
    }

    @Test("they stand by what they are of, the newest first")
    func list() async throws {
        let model = try await open()
        #expect(model.isUsed && model.units.map(\.code) == ["USD", "EUR", "GBP", "JPY", "KWD", "ACME", "FUND"])
        #expect(model.sections.map(\.title) == ["US Dollar (USD)", "Euro (EUR)", "Kuwaiti Dinar (KWD)", "Acme Widgets (ACME)", "Example Fund (FUND)"])
        #expect(texts(model, "EUR") == ["Dec 20, 2026: 1.18 USD", "Jun 30, 2026: 1.2025 USD", "Mar 31, 2026: 1.15 USD", "Jan 10, 2026: 1.10 USD"])
        #expect(texts(model, "ACME").first == "Nov 1, 2026: 131.0625 USD" && model.currencies.count == 5)
    }

    @Test("a new one counts at once, and there is one a day")
    func change() async throws {
        let model = try await open(), pound = try #require(model.units.first { $0.code == "GBP" })
        #expect(try await phone.tools.call(GetOverview()).totals.complete == false)
        var draft = try #require(model.newPrice())
        #expect(draft.unit.code == "EUR" && draft.currency.code == "USD")
        (draft.unit, draft.value) = (pound, "1.255")
        #expect(await model.save(draft))
        #expect(texts(model, "GBP") == ["Jun 16, 2027: 1.255 USD"])
        let overview = try await phone.tools.call(GetOverview())
        #expect(overview.totals.complete && overview.totals.assets.rawValue == "25237.83")

        var other = try #require(model.newPrice())
        (other.unit, other.value) = (pound, "1.3")
        #expect(await model.save(other))
        #expect(texts(model, "GBP") == ["Jun 16, 2027: 1.30 USD"])
        let kept = try #require(model.sections.first { $0.title.contains("GBP") }?.prices.first)
        var changed = model.draft(of: kept)
        let second = try #require(Day("2027-" + "01-02"))
        changed.date = try #require(phone.when.date(of: second))
        #expect(await model.save(changed))
        #expect(texts(model, "GBP") == ["Jan 2, 2027: 1.30 USD"])
        #expect(await model.delete(kept.id))
        #expect(texts(model, "GBP").isEmpty)
    }

    @Test("nonsense is refused")
    func refused() async throws {
        let model = try await open()
        var draft = try #require(model.newPrice())
        for value in ["0", "abc", "-1"] {
            draft.value = value
            #expect(await model.save(draft) == false)
            #expect(model.problem == "Enter a price above zero.")
        }
        (draft.value, draft.currency) = ("2", draft.unit)
        #expect(await model.save(draft) == false)
        #expect(model.problem == "Choose two different ones.")
        #expect(await model.delete(phone.ids.guid()) == false)
    }

    @Test("a book in one currency has no use for them")
    func plain() async throws {
        try await phone.addBook()
        let model = PricesModel(tools: phone.tools, clock: phone.clock, ids: phone.ids, when: phone.when) {}
        await model.load()
        #expect(model.isKnown && !model.isUsed && model.newPrice() == nil)
    }

    @Test("old ones go all at once, and the last of each quarter can stay")
    func old() async throws {
        let model = try await open(), euro = try #require(model.units.first { $0.code == "EUR" })
        var old = model.newOld()
        #expect(phone.when.dayOf(old.to).rawValue == "2026-12-31")
        (old.unit, old.alsoTyped) = (euro, true)
        #expect(await model.count(old) == 4)
        old.keep = .lastOfYear
        #expect(await model.count(old) == 3)
        old.keep = .lastOfQuarter
        #expect(await model.count(old) == 1)
        #expect(await model.delete(old))
        #expect(texts(model, "EUR") == ["Dec 20, 2026: 1.18 USD", "Jun 30, 2026: 1.2025 USD", "Mar 31, 2026: 1.15 USD"])
        old.keep = .none
        #expect(await model.delete(old) && texts(model, "EUR").isEmpty && !texts(model, "ACME").isEmpty)
    }
}
