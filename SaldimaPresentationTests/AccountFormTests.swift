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
@Suite("Accounts by hand")
struct AccountFormTests {
    private let phone = Phone()
    private let tools: LocalBook
    private let overview: OverviewModel

    init() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/currency-desktop.gnucash")
        _ = try await phone.books.add(Data(contentsOf: url), named: "Currencies.gnucash", clock: phone.clock, ids: phone.ids)
        tools = phone.tools
        let cache = SecureCache(files: FakeCacheFiles(), cryptography: FakeCryptography(), clock: phone.clock, key: Data(repeating: 1, count: 32))
        overview = OverviewModel(tools: tools, cache: cache, clock: phone.clock, when: phone.when)
        await overview.refresh()
    }

    private func account(_ name: String) throws -> Overview.Account { try #require(overview.overview?.accounts.first { $0.name == name }) }
    private func isThere(_ name: String) -> Bool { overview.overview?.accounts.contains { $0.name == name } == true }

    private func new(in parent: String? = nil) throws -> AccountFormModel {
        AccountFormModel(in: try parent.map(account), tools: tools, overview: overview, clock: phone.clock, when: phone.when) { [overview] in await overview.refreshAfterChange() }
    }

    private func form(_ name: String) async throws -> AccountFormModel {
        let model = AccountFormModel(changing: try account(name), tools: tools, overview: overview, clock: phone.clock, when: phone.when) { [overview] in await overview.refreshAfterChange() }
        await model.load()
        return model
    }

    @Test("more starting accounts leave alone what is there")
    func starting() async throws {
        let model = StartingAccountsModel(tools: tools) { [overview] in await overview.refreshAfterChange() }
        model.template = BookTemplates.all.first { $0.id == "property-rental" } ?? model.template
        await model.load()
        // The book has Assets and Income, so these are not offered.
        #expect(model.isKnown && !model.rows.contains { $0.id == ["Assets"] } && model.rows.allSatisfy(\.isChosen))
        let before = try #require(overview.overview?.accounts), old = Set(before.map(\.id))
        for row in model.rows where row.id.first != "Income" { if model.rows.first(where: { $0.id == row.id })?.isChosen == true { model.turn(row.id) } }
        #expect(model.rows.filter(\.isChosen).map(\.id) == [["Income", "Rental Income"], ["Income", "Late Fees"]])
        model.turn(["Income", "Late Fees"])
        await model.save()
        #expect(model.isDone && model.problem == nil)
        let new = try #require(overview.overview?.accounts).filter { !old.contains($0.id) }
        #expect(new.map(\.path) == ["Income:Rental Income"] && new.first?.parentId == before.first { $0.path == "Income" }?.id)
        await model.load()
        #expect(!model.rows.contains { $0.id == ["Income", "Rental Income"] })
    }

    @Test("a new one stands beside its kind, in any currency, with what was in it")
    func adds() async throws {
        let model = try new(), place = try account("Bank").parentId
        #expect(model.card.type == "BANK" && model.card.parentId == place && model.card.unit == "USD" && !model.canSave)
        #expect(model.units.prefix(4) == ["EUR", "GBP", "JPY", "KWD"] && model.units.contains("CHF") && model.units.contains("BHD"))
        (model.card.name, model.card.unit, model.opening) = ("Savings", "EUR", "1000.50")
        #expect(model.takesOpening && model.canSave)
        await model.save()
        #expect(model.isDone && model.problem == nil)
        let made = try account("Savings")
        #expect(made.id == model.made && made.currency == "EUR" && made.balance.rawValue == "1000.50")
        // GnuCash keeps one such account for each currency.
        let opening = try account("Opening Balances - EUR")
        #expect(opening.type == "EQUITY" && opening.currency == "EUR" && opening.balance.rawValue == "-1000.50")

        let card = try new()
        card.kind = "CREDIT"
        (card.card.name, card.opening) = ("Store card", "25")
        #expect(card.openingTitle == "Owed so far")
        await card.save()
        #expect(try account("Store card").balance.rawValue == "-25.00")
        let more = try new()
        (more.card.name, more.card.unit, more.opening) = ("Travel", "EUR", "10")
        await more.save()
        #expect(overview.overview?.accounts.count { $0.name == "Opening Balances - EUR" } == 1)
        #expect(try account("Opening Balances - EUR").balance.rawValue == "-1010.50")
    }

    @Test("it can be changed as far as GnuCash allows")
    func changes() async throws {
        let model = try await form("Food")
        #expect(model.isKnown && !model.canChangeUnit && !model.hasChanges && !model.kinds.contains("RECEIVABLE") && model.kinds.contains("INCOME"))
        #expect(!model.places("").sections.flatMap(\.rows).contains { $0.name == "Bank" || $0.name == "Food" })
        model.card.name = "Groceries"
        (model.card.code, model.card.about, model.card.notes, model.card.isHidden) = ("6100", "What we eat", "Not restaurants", true)
        await model.save()
        #expect(isThere("Groceries") && !isThere("Food"))
        let again = try await form("Groceries")
        #expect(again.card.code == "6100" && again.card.about == "What we eat" && again.card.notes == "Not restaurants" && again.card.isHidden)
        again.card.notes = ""
        again.card.isGroup = true
        await again.save()
        #expect(!again.isDone && again.problem?.contains("transactions of its own") == true)

        let twice = try await form("Paris")
        twice.card.name = "Groceries"
        await twice.save()
        #expect(twice.problem == "There is another account with that name in the same place.")
        twice.card.name = "Paris: food"
        await twice.save()
        #expect(twice.problem == "Give the account a name without a colon.")
    }

    @Test("a group cannot go into itself, and kinds stay where they belong")
    func places() async throws {
        let model = try await form("Assets")
        #expect(!model.places("").sections.flatMap(\.rows).contains { ["Assets", "Bank", "Broker"].contains($0.name) })
        let bank = try account("Bank").id, food = try account("Food").id, own = try account("Assets")
        await #expect(throws: ToolFailure.self) {
            try await tools.call(SaveAccount(id: own.id, card: .init(name: "Assets", type: "ASSET", parentId: bank, unit: "USD")))
        }
        await #expect(throws: ToolFailure.self) {
            try await tools.call(SaveAccount(id: nil, card: .init(name: "Odd", type: "BANK", parentId: food, unit: "USD")))
        }
        await #expect(throws: ToolFailure.self) {
            try await tools.call(SaveAccount(id: food, card: .init(name: "Food", type: "EXPENSE", unit: "EUR")))
        }
    }

    @Test("one with entries hands them over, and one without simply goes")
    func removes() async throws {
        let euro = try account("Euro bank").balance, model = try await form("Paris")
        #expect(model.needsPlaceForContents)
        let heirs = model.heirs("").sections.flatMap(\.rows).map(\.name)
        #expect(heirs.contains("Euro card") && !heirs.contains("Bank") && !heirs.contains("Paris"))
        await model.remove()
        #expect(!model.isDone && model.problem != nil)
        await model.remove(movingTo: try account("Euro sales").id)
        #expect(model.isDone && !isThere("Paris"))
        #expect(try account("Euro sales").balance.rawValue == "-484.83")
        #expect(try account("Euro bank").balance == euro)

        let fresh = try new(in: "Food")
        #expect(fresh.card.type == "EXPENSE")
        fresh.card.name = "Snacks"
        await fresh.save()
        let snacks = try await form("Snacks")
        #expect(!snacks.needsPlaceForContents)
        await snacks.remove()
        #expect(!isThere("Snacks"))
    }

    @Test("a balance outside its limits is told, and a debt is read the other way round")
    func limits() async throws {
        let bank = try await form("Bank")
        let has = try #require(Double(try account("Bank").balance.rawValue))
        bank.highest = "\(Int(has) - 1)"
        #expect(bank.hasChanges && bank.canSave)
        bank.lowest = "x"
        #expect(!bank.canSave)
        bank.lowest = "-500"
        await bank.save()
        #expect(try bank.isDone && account("Bank").limit == .above)
        let again = try await form("Bank")
        #expect(!again.hasChanges && again.lowest == "-500.00" && again.card.limits?.highest?.rawValue == "\(Int(has) - 1).00")
        again.highest = "-600"
        await again.save()
        #expect(again.problem == "The highest balance has to be more than the lowest.")
        (again.highest, again.lowest) = ("", "\(Int(has) + 1)")
        await again.save()
        #expect(try account("Bank").limit == .below)

        let card = try await form("Euro card"), owed = try #require(Double(try account("Euro card").balance.rawValue))
        #expect(owed < 0)
        card.highest = "1"
        await card.save()
        #expect(try account("Euro card").limit == .above)
        let off = try await form("Euro card")
        (off.highest, off.lowest) = ("", "")
        await off.save()
        #expect(try account("Euro card").limit == nil)

        // With what is inside it, shares at their price.
        let broker = try await form("Broker")
        broker.lowest = "0.01"
        await broker.save()
        #expect(try account("Broker").limit == .below)
        let inside = try await form("Broker")
        inside.limitsInside = true
        await inside.save()
        #expect(try account("Broker").limit == nil)
    }

    @Test("the ones inside get numbers and settings, and the form shows its own")
    func inside() async throws {
        let model = try await form("Broker"), numbers = try #require(model.inside())
        #expect(model.hasInside && numbers.count == 2 && numbers.examples == ["010", "020"] && numbers.allowedDigits == 2...9 && !numbers.canPassOn)
        numbers.interval = 1000
        #expect(numbers.examples == ["1000", "2000"])
        (numbers.interval, numbers.prefix) = (5, " 1 ")
        #expect(numbers.examples == ["1-005", "1-010"])
        await numbers.number()
        #expect(numbers.isDone && numbers.problem == nil)
        let acme = try await form("Acme")
        #expect(acme.card.code.hasPrefix("1-0") && !acme.hasInside && acme.inside() == nil)

        let settings = try #require(model.inside()), red = AccountColor(red: 224, green: 27, blue: 36)
        (settings.colorChoice, settings.color, settings.isHidden) = (.given, red, .yes)
        await settings.passOn()
        #expect(model.isKnown && !model.hasChanges && model.card.isHidden && model.card.color == red)
        #expect(try account("Acme").hidden && account("Acme").color == red)
        // An old choice is not left over, and one account can have its own.
        model.card.color = nil
        await model.save()
        #expect(try account("Broker").color == nil && account("Acme").color == red)
    }

    @Test("what is below one that goes moves up")
    func movesUp() async throws {
        let top = try account("Broker").parentId, model = try await form("Broker")
        #expect(model.known?.children == 2 && model.removalText.contains("move up"))
        await model.remove()
        #expect(model.problem == nil && !isThere("Broker"))
        #expect(try account("Acme").parentId == top)
    }
}
