// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// The American tax return.
extension LocalBook {
    /// Beside the book, as a GnuCash file has no place for it.
    struct TaxNotes: Codable {
        var settings = TaxSettings()
        /// By the number of the account. One counts as long as the book has the account for the report alone.
        var extras: [String: TaxExtraMark] = [:]
        /// What is written off over the years. Nil in a file from before there were any.
        var assets: [DepreciatedAsset]?
        /// The entry for each year.
        var depreciated: [String: Guid]?
        var houses: [RentalHouse]?
    }

    func taxNotes() throws -> TaxNotes {
        try books.tax(of: opened().id).flatMap { try? JSONDecoder().decode(TaxNotes.self, from: $0) } ?? TaxNotes()
    }

    func save(_ notes: TaxNotes) async throws {
        let id = try opened().id, data = try JSONEncoder().encode(notes)
        try await saving { try books.saveTax(data, of: id) }
    }

    func taxReturn() async throws -> GetTaxReturn.Reply {
        let store = try opened().store, notes = try taxNotes()
        let filer = try await store.taxFiler(), marks = try await store.taxMarks()
        var accounts: [GetTaxReturn.Account] = []
        for (account, path) in Self.flat(try await store.accounts()) {
            guard let side = Self.side(account.accountType), filer.isBusiness || side == .income || side == .expenses else { continue }
            var place = marks[account.guid].map { TaxPlace(code: $0.code, copy: $0.copy, isFromParent: $0.isFromParent) }
            if place.flatMap({ Int($0.code) }) == TaxLine.reportOnly, let extra = notes.extras[account.guid.rawValue] { place = TaxPlace(code: extra.line.rawValue, copy: extra.copy) }
            // What only holds other accounts has nothing to tell.
            if account.placeholder, place == nil { continue }
            accounts.append(.init(id: account.guid, name: account.name, path: path, side: side, place: place))
        }
        let assets = Self.flat(try await store.accounts()).filter { ["ASSET", "BANK"].contains($0.account.accountType) }
            .map { GetTaxReturn.Account(id: $0.account.guid, name: $0.account.name, path: $0.1, side: .assets, place: nil) }
        return .init(filer: filer.name, kind: TaxFilerKind(rawValue: filer.kind), accounts: accounts, settings: notes.settings, houses: notes.houses ?? [], assets: assets, year: taxYear)
    }

    private static func side(_ accountType: String) -> GetTaxReturn.Account.Side? {
        switch ReportPart(accountType: accountType) {
        case .income: .income
        case .expenses: .expenses
        case .assets: .assets
        case .liabilities, .equity: .debts
        case nil: nil
        }
    }

    /// In spring it is mostly about the year that ended.
    private var taxYear: Int {
        let today = when.dayOf(clock.now()).rawValue
        return (Int(today.prefix(4)) ?? 2_000) - (today.dropFirst(5) < "05" ? 1 : 0)
    }

    func saveRentalHouse(_ house: RentalHouse) async throws -> SaveRentalHouse.Reply {
        var house = house, notes = try taxNotes()
        house.address = Self.short(house.address)
        guard !house.address.isEmpty else { throw Self.invalid(say("Enter an address.")) }
        for (year, days) in house.days {
            guard days.rented >= 0, days.own >= 0, days.rented + days.own <= 366 else { throw Self.invalid(say("A year does not have that many days.")) }
            if Int(year) == nil { house.days[year] = nil }
        }
        guard house.carried?.values.allSatisfy({ $0.num >= 0 }) ?? true else { throw Self.invalid(say("The amount must be more than zero.")) }
        house.number = min(max(house.number, 1), 255)
        notes.houses = ((notes.houses ?? []).filter { $0.number != house.number } + [house]).sorted { $0.number < $1.number }
        try await save(notes)
        return .init()
    }

    func deleteRentalHouse(_ number: Int) async throws -> DeleteRentalHouse.Reply {
        var notes = try taxNotes()
        notes.houses?.removeAll { $0.number == number }
        try await save(notes)
        return .init()
    }

    func saveTaxFiler(_ call: SaveTaxFiler) async throws -> SaveTaxFiler.Reply {
        let store = try opened().store, filer = TaxFiler(name: Self.short(call.filer), kind: call.kind.rawValue)
        try await saving { try await store.setTaxFiler(filer) }
        return .init()
    }

    func saveTaxSettings(_ settings: TaxSettings) async throws -> SaveTaxSettings.Reply {
        var notes = try taxNotes(), new = settings
        (new.first, new.second) = (Self.short(settings.first), Self.short(settings.second))
        (new.share, new.meals) = (min(max(settings.share, 0), 100), min(max(settings.meals, 0), 100))
        notes.settings = new
        try await save(notes)
        return .init()
    }

    func guessTaxPlaces() async throws -> GuessTaxPlaces.Reply {
        let now = try await taxReturn(), english = Self.englishNames, used = try await opened().store.reportBook().usedAccounts
        // One that only holds others, such as "Expenses", needs no line, also when nobody said that it is only for that.
        func holds(_ account: GetTaxReturn.Account) -> Bool { now.accounts.contains { $0.path.hasPrefix(account.path + ":") } }
        let open = now.accounts.filter { ($0.place?.code.isEmpty ?? true) && (used.contains($0.id) || !holds($0)) }
        let guesses = open.map { account in
            let path = account.path.split(separator: ":").map { english[$0.trimmingCharacters(in: .whitespaces)] ?? String($0) }
            let guess = TaxGuess.guess(path, isIncome: account.isIncome, for: now.settings.use)
            return GuessTaxPlaces.Guess(account: account, place: guess.code.map { TaxPlace(code: $0) }, isSure: guess.isSure)
        }
        return .init(guesses: guesses)
    }

    /// The accounts that a new book starts with have names in the language of the app.
    private static var englishNames: [String: String] {
        var names: [String: String] = [:]
        func walk(_ accounts: [TemplateAccount]) {
            for account in accounts {
                names[say(Phrase(stringLiteral: account.name))] = account.name
                walk(account.children)
            }
        }
        for template in BookTemplates.all { walk(template.roots) }
        return names
    }

    func saveTaxPlace(_ call: SaveTaxPlace) async throws -> SaveTaxPlace.Reply {
        try await keep([call.account: call.place])
        return .init()
    }

    func saveTaxPlaces(_ places: [Guid: TaxPlace]) async throws -> SaveTaxPlaces.Reply {
        try await keep(places.mapValues { $0 })
        return .init()
    }

    private func keep(_ places: [Guid: TaxPlace?]) async throws {
        let store = try opened().store
        let accounts = Dictionary(Self.flat(try await store.accounts()).map { ($0.0.guid, $0.0.accountType) }) { first, _ in first }
        var marks: [Guid: TaxMark?] = [:], notes = try taxNotes(), isNoted = false
        let filer = try await store.taxFiler()
        for (id, place) in places {
            guard let type = accounts[id] else { throw Self.invalid(say("This account is no longer in your book")) }
            var mark: TaxMark?, extra: TaxExtraMark?
            if let place {
                let line = Int(place.code).flatMap { TaxLine.of($0, for: filer.kind) }
                extra = type == "EXPENSE" && !filer.isBusiness ? TaxExtra(rawValue: place.code).map { TaxExtraMark($0, copy: place.copy) } : nil
                let fits = ReportPart(accountType: type).map { line?.takes($0) == true } ?? false
                guard fits || Int(place.code) == TaxLine.reportOnly || extra != nil, (1...255).contains(place.copy) else { throw Self.invalid(say("This line does not fit the account.")) }
                mark = extra != nil ? TaxMark(code: "000") : TaxMark(code: place.code, copy: line?.hasCopies == true ? place.copy : 1, isFromParent: line?.takesPayer == true && place.isFromParent)
            }
            marks[id] = .some(mark)
            if notes.extras[id.rawValue] != extra { (notes.extras[id.rawValue], isNoted) = (extra, true) }
        }
        let isNew = marks.values.contains { $0 != nil }
        try await saving { [marks] in
            try await store.setTaxMarks(marks)
            // The program shows nothing until it knows who files.
            if isNew, try await store.taxFiler().kind.isEmpty {
                var filer = try await store.taxFiler()
                filer.kind = TaxFiler.person
                try await store.setTaxFiler(filer)
            }
        }
        if isNoted { try await save(notes) }
    }

    func runTaxReturn(_ call: RunTaxReturn) async throws -> RunTaxReturn.Reply {
        let store = try opened().store, book = try await store.reportBook()
        let filer = try await store.taxFiler(), marks = try await store.taxMarks(), names = book.names(), notes = try taxNotes()
        var options = TaxScheduleOptions()
        (options.accounts, options.movesEstimates, options.showsUnused) = (call.choices.accounts, call.choices.movesEstimates, call.choices.showsUnused)
        options.countsAtEnd = call.choices.countsAtEnd
        let found = try book.taxSchedule(
            marks, for: filer, from: call.from.rawValue, to: call.to.rawValue, options, details: try await store.transactionDetails(in: Set(marks.keys)))
        var extras: [Guid: TaxExtraMark] = [:]
        for id in marks.keys { extras[id] = notes.extras[id.rawValue] }
        let forms = filer.isBusiness ? [] : try found.scheduleC(notes.settings, extras: extras, showsUnused: call.choices.showsUnused)
        let houses = notes.houses ?? [], year = String(found.year)
        var limits = RentalLimits(year: notes.settings.rentalYears?[year] ?? .init(), free: Set(houses.filter { $0.isFree == true }.map(\.number)))
        for house in houses { limits.carried[house.number] = house.carried?[year] }
        let rentals = filer.isBusiness ? ScheduleE(houses: [], forms: []) : try found.scheduleE(extras: extras, known: houses.map(\.number), limits: limits, showsUnused: call.choices.showsUnused)
        let columns = rentals.houses.map { number in houses.first { $0.number == number } ?? RentalHouse(number: number, address: "") }
        func card(_ form: ScheduleC) throws -> RunTaxReturn.Business {
            RunTaxReturn.Business(
                copy: form.copy,
                sections: try form.sections.map { section in
                    .init(
                        part: section.part,
                        rows: try section.rows.map { row in
                            let parts = try row.parts.map { RunTaxReturn.Business.Part(id: $0.account, name: names[$0.account] ?? "", amounts: try $0.amounts.map(Self.cents)) }
                            return .init(line: row.line, name: row.name, amounts: try row.amounts.map(Self.cents), accounts: parts, isSum: row.isSum)
                        })
                })
        }
        let marked = notes.settings.savings ?? [:]
        let paid = filer.isBusiness || marked.isEmpty ? [:] : try book.paidIn(to: Set(marked.keys.compactMap(Guid.init)), from: call.from.rawValue, to: call.to.rawValue)
        let savings = try SavingsKind.allCases.compactMap { kind -> RunTaxReturn.Savings? in
            let own = paid.filter { marked[$0.key.rawValue] == kind }.sorted { (names[$0.key] ?? "") < (names[$1.key] ?? "") }
            guard !own.isEmpty else { return nil }
            let total = try own.reduce(Money.zero) { try Money.add($0, $1.value) }
            return .init(kind: kind, accounts: try own.map { .init(id: $0.key, name: names[$0.key] ?? "", amounts: [try Self.cents($0.value)]) }, total: try Self.cents(total))
        }
        let lines = try found.lines.map { line in
            RunTaxReturn.Line(
                code: line.code, copy: line.copy,
                payers: try line.payers.map { payer in
                    .init(
                        name: payer.name,
                        accounts: try payer.sheets.map { sheet in
                            .init(id: sheet.account, name: names[sheet.account] ?? "", entries: try sheet.rows.map { try Self.entry($0, names) }, before: try sheet.before.map(Self.cents), total: try Self.cents(sheet.total))
                        }, total: try Self.cents(payer.total))
                }, total: try Self.cents(line.total), isKnown: line.known != nil)
        }
        return .init(
            currency: try await currency(of: store), filer: filer.name, settings: notes.settings, businesses: try forms.map(card), rentals: try rentals.forms.map(card), houses: columns, needsIncome: rentals.needsIncome, savings: savings, year: found.year, lines: lines, unplaced: found.troubles.compactMap { names[$0.account] },
            txf: try (filer.isBusiness ? found : found.dividedForCouple(notes.settings)).txf(program: "Saldima", on: when.dayOf(clock.now()).rawValue), untold: found.untold.map(\.code),
            complete: try !book.lacksPrices(on: call.to.rawValue, .nearest))
    }

    private static func entry(_ row: TaxSchedule.Row, _ names: [Guid: String]) throws -> RunTaxReturn.Entry {
        guard let day = Day(row.day) else { throw ClientError.badReply }
        return .init(
            transaction: row.transaction, day: day, number: row.number, description: row.description, notes: row.notes, memo: row.memo,
            others: row.others.compactMap { names[$0] }, amount: try cents(row.amount))
    }
}
