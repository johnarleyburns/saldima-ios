// SPDX-License-Identifier: AGPL-3.0-only
import Observation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Who files the American tax return, and on which line each account goes.
@MainActor
@Observable
public final class TaxReturnModel {
    public struct Form: Equatable, Identifiable, Sendable {
        public let title: String
        public let lines: [TaxLine]
        public var id: String { title }
    }

    public private(set) var trouble: LoadTrouble?
    public var problem: String?
    public private(set) var isWorking = false
    /// As it is typed.
    public var filer = ""
    private var reply: GetTaxReturn.Reply?
    private let tools: any ToolCaller
    private let changed: @MainActor () async -> Void

    public init(tools: any ToolCaller, changed: @escaping @MainActor () async -> Void) { (self.tools, self.changed) = (tools, changed) }

    public var isKnown: Bool { reply != nil }
    public var kind: TaxFilerKind { reply?.kind ?? .person }
    public func accounts(ofIncome isIncome: Bool) -> [GetTaxReturn.Account] { accounts(on: isIncome ? .income : .expenses) }
    public func accounts(on side: GetTaxReturn.Account.Side) -> [GetTaxReturn.Account] { reply?.accounts.filter { $0.side == side } ?? [] }

    public static func name(of side: GetTaxReturn.Account.Side) -> String {
        switch side {
        case .income: say("Income")
        case .expenses: say("Expenses")
        case .assets: say("Assets")
        case .debts: say("Liabilities and equity")
        }
    }
    public func account(_ id: Guid) -> GetTaxReturn.Account? { reply?.accounts.first { $0.id == id } }

    public func load() async {
        do {
            let new = try await tools.call(GetTaxReturn())
            if filer.isEmpty || filer == reply?.filer { filer = new.filer }
            (reply, trouble) = (new, nil)
        } catch {
            if let found = LoadTrouble(error) { trouble = found }
        }
    }

    // MARK: Words

    public static func name(of use: TaxUse) -> String {
        switch use {
        case .everything: say("Private and business together")
        case .business: say("A sole proprietorship (Schedule C)")
        case .jointVenture: say("A business of a married couple (qualified joint venture)")
        case .rental: say("Rental property (Schedule E)")
        case .household: say("Private: wages, deductions and contributions")
        }
    }

    public static func name(of kind: RentalKind) -> String {
        switch kind {
        case .family: say("House or apartment for one family")
        case .severalFamilies: say("House for several families")
        case .shortTerm: say("Vacation or short-term rental")
        case .commercial: say("Commercial property")
        case .land: say("Land")
        case .ownBusiness: say("Rented to your own business")
        case .other: say("Other", about: "kind of property")
        }
    }

    public static func name(of filing: LossFiling) -> String {
        switch filing {
        case .whole: say("Single, or married on one return")
        case .apart: say("Married, two returns, living apart all year")
        case .separate: say("Married, two returns, living together")
        }
    }

    public static func name(of kind: SavingsKind?) -> String {
        switch kind {
        case .ira: say("Traditional IRA")
        case .spouse: say("Traditional IRA of the other spouse")
        case .health: say("Health savings account (HSA)")
        case nil: say("None of these")
        }
    }

    /// As somebody types it.
    public static func typed(_ amount: Money?) -> String { amount.map { AmountText.typed((try? $0.written()) ?? "") } ?? "" }
    public static func money(_ text: String) -> Money? { AmountText.read(text, in: "USD").flatMap { try? Money.parseExact($0.rawValue) } }

    /// Of the two of a couple, also before somebody typed them.
    public static func names(of settings: TaxSettings) -> [String] {
        [settings.first.isEmpty ? say("First spouse") : settings.first, settings.second.isEmpty ? say("Second spouse") : settings.second]
    }

    public static func name(of kind: TaxFilerKind) -> String {
        switch kind {
        case .person: say("A person (Form 1040)")
        case .partnership: say("A partnership (Form 1065)")
        case .corporation: say("A corporation (Form 1120)")
        case .smallCorporation: say("An S corporation (Form 1120-S)")
        case .nobody: say("No return", about: "who files taxes")
        }
    }

    /// Where the account goes, as in "Schedule C: Advertising".
    public func words(_ account: GetTaxReturn.Account) -> String {
        account.place.map(words) ?? ""
    }

    public func words(_ place: TaxPlace) -> String {
        if let extra = TaxExtra(rawValue: place.code) { return extra.form + (place.copy > 1 ? " (\(place.copy))" : "") + ": " + extra.name }
        guard !place.code.isEmpty else { return say("On the return, but without a line") }
        guard let line = Int(place.code).flatMap({ TaxLine.of($0, for: kind.rawValue) }) else { return ReportModel.title(ofTax: place.code, isKnown: false) }
        return line.form + (place.copy > 1 ? " (\(place.copy))" : "") + ": " + line.name
    }

    /// Lines of Schedule C and E that have no number in a TXF file.
    public func extras(for account: GetTaxReturn.Account, matching word: String = "") -> [TaxExtra] {
        guard account.side == .expenses, !kind.isBusiness else { return [] }
        let word = word.trimmingCharacters(in: .whitespaces)
        return TaxExtra.allCases.filter { word.isEmpty || "\($0.form) \($0.name)".localizedStandardContains(word) }
    }

    /// The lines that an account can go on, form by form. A word finds a name, a form or a number.
    public func forms(for account: GetTaxReturn.Account, matching word: String = "") -> [Form] {
        let word = word.trimmingCharacters(in: .whitespaces)
        var forms: [Form] = []
        for line in TaxLine.lines(for: kind.rawValue) where Self.takes(line, account.side) {
            guard word.isEmpty || "\(line.form) \(line.name) \(line.code)".localizedStandardContains(word) else { continue }
            if let last = forms.last, last.title == line.form {
                forms[forms.count - 1] = Form(title: last.title, lines: last.lines + [line])
            } else {
                forms.append(Form(title: line.form, lines: [line]))
            }
        }
        return forms
    }

    private static func takes(_ line: TaxLine, _ side: GetTaxReturn.Account.Side) -> Bool {
        switch side {
        case .income: line.takesIncome
        case .expenses: line.takesExpenses
        case .assets: line.holds == .assets
        case .debts: line.holds == .debts
        }
    }

    // MARK: Changes

    public func saveFiler(kind: TaxFilerKind? = nil) async {
        let kind = kind ?? self.kind
        guard let reply, filer != reply.filer || kind != reply.kind else { return }
        await save { try await self.tools.call(SaveTaxFiler(self.filer, kind: kind)) }
    }

    public func place(_ place: TaxPlace?, for account: Guid) async {
        guard self.account(account)?.place != place else { return }
        await save { try await self.tools.call(SaveTaxPlace(account, place: place)) }
    }

    public var settings: TaxSettings { reply?.settings ?? TaxSettings() }

    public func save(_ settings: TaxSettings) async {
        guard reply != nil, settings != self.settings else { return }
        // What the book is for says which lines are likely.
        if settings.use != self.settings.use { guesses = nil }
        await save { try await self.tools.call(SaveTaxSettings(settings)) }
    }

    public var assets: [GetTaxReturn.Account] { reply?.assets ?? [] }

    // MARK: Houses

    public var houses: [RentalHouse] { reply?.houses ?? [] }
    /// The one that a return is mostly about now.
    public var year: Int { reply?.year ?? 0 }
    /// Somebody rents something out, or is about to say so.
    public var hasHouses: Bool { settings.use == .rental || !houses.isEmpty || reply?.accounts.contains { $0.place.map(isRental) == true } == true }

    public func isRental(_ place: TaxPlace) -> Bool { (TaxExtra(rawValue: place.code)?.form ?? Int(place.code).flatMap(TaxLine.of)?.form) == "Schedule E" }

    /// With the first number that is free.
    public func newHouse() -> RentalHouse {
        let used = Set(houses.map(\.number))
        return RentalHouse(number: (1...).first { !used.contains($0) } ?? 1, address: "", days: [String(year): RentalDays()])
    }

    public func detail(_ house: RentalHouse) -> String {
        let days = house.days[String(year)].map { say("Days rented") + ": \($0.rented)" }
        return [Self.name(of: house.kind), days].compactMap(\.self).joined(separator: " \u{B7} ")
    }

    public func save(_ house: RentalHouse) async -> Bool {
        await save { try await self.tools.call(SaveRentalHouse(house)) }
        return problem == nil
    }

    public func delete(_ house: RentalHouse) async -> Bool {
        await save { try await self.tools.call(DeleteRentalHouse(house.number)) }
        return problem == nil
    }

    /// Another line of the same form stays with the same house or business.
    public func place(_ code: String, after now: TaxPlace?) -> TaxPlace {
        func form(_ code: String) -> String? { TaxExtra(rawValue: code)?.form ?? Int(code).flatMap(TaxLine.of)?.form }
        guard let now, now.copy > 1, let old = form(now.code), old == form(code) else { return TaxPlace(code: code) }
        return TaxPlace(code: code, copy: now.copy)
    }

    // MARK: Lines for all accounts at once

    /// Nil until somebody asks. Nothing of it counts before it is applied.
    public private(set) var guesses: [GuessTaxPlaces.Guess]?
    /// Accounts that have a line already, and keep it.
    public var kept: Int { reply?.accounts.filter { !($0.place?.code.isEmpty ?? true) }.count ?? 0 }
    /// First what somebody should look at, then what goes on the return, then the rest.
    public var unsure: [GuessTaxPlaces.Guess] { guesses?.filter { !$0.isSure } ?? [] }
    public var placed: [GuessTaxPlaces.Guess] { guesses?.filter { $0.isSure && $0.place != nil } ?? [] }
    public var left: [GuessTaxPlaces.Guess] { guesses?.filter { $0.isSure && $0.place == nil } ?? [] }
    public var hasPlaces: Bool { guesses?.contains { $0.place != nil } ?? false }

    public func guess() async {
        do {
            (guesses, problem) = (try await tools.call(GuessTaxPlaces()).guesses, nil)
        } catch {
            problem = if case .refused(let message) = LoadTrouble(error) { message } else { say("Please try again. If it keeps happening, update the app.") }
        }
    }

    public func guess(for account: Guid) -> GuessTaxPlaces.Guess? { guesses?.first { $0.id == account } }

    public func change(_ account: Guid, to place: TaxPlace?) {
        guard let index = guesses?.firstIndex(where: { $0.id == account }) else { return }
        guesses?[index].place = place
    }

    /// Returns whether all of them are on their lines.
    public func applyGuesses() async -> Bool {
        var places: [Guid: TaxPlace] = [:]
        for guess in guesses ?? [] { places[guess.id] = guess.place }
        guard !places.isEmpty else { return false }
        await save { [places] in try await self.tools.call(SaveTaxPlaces(places)) }
        guard problem == nil else { return false }
        guesses = nil
        return true
    }

    private func save<Reply>(_ work: () async throws -> Reply) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            _ = try await work()
            problem = nil
            await load()
            await changed()
        } catch {
            problem = if case .refused(let message) = LoadTrouble(error) { message } else { say("That was not saved. Please try again.") }
        }
    }
}
