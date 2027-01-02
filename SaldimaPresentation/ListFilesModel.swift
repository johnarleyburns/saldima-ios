// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient
import SaldimaCore

/// Writes the accounts or the entries of the book as a table, or the accounts as a book.
@MainActor
@Observable
public final class ListExportModel {
    public nonisolated static func title(of list: ExportList.List) -> String {
        switch list {
        case .accounts: say("All accounts")
        case .entries: say("Entries, one line for each account")
        case .shortEntries: say("One line for each entry")
        }
    }

    /// Nil for a GnuCash file, with accounts only or with everything.
    public var list: ExportList.List? = .accounts {
        didSet { if list != nil { isDatabase = false } }
    }
    public var isDatabase = false
    /// All that can be chosen on one list: the tables, the accounts alone, and the whole book in SQLite.
    public enum What: Hashable, CaseIterable, Sendable {
        case accounts, entries, shortEntries, bareAccounts, database

        public var title: String {
            switch self {
            case .accounts: ListExportModel.title(of: .accounts)
            case .entries: ListExportModel.title(of: .entries)
            case .shortEntries: ListExportModel.title(of: .shortEntries)
            case .bareAccounts: say("Accounts only, as a GnuCash file")
            case .database: say("The whole book, in GnuCash's SQLite format")
            }
        }

        var list: ExportList.List? {
            switch self {
            case .accounts: .accounts
            case .entries: .entries
            case .shortEntries: .shortEntries
            case .bareAccounts, .database: nil
            }
        }
    }

    public var what: What {
        get { What.allCases.first { $0.list == list && ($0 == .database) == isDatabase } ?? .accounts }
        set { (list, isDatabase) = (newValue.list, newValue == .database) }
    }

    /// What somebody should know about the file.
    public var hint: String {
        switch what {
        case .bareAccounts: say("For another book with the same accounts, such as one for the next year. No amounts, entries, customers or invoices are in it.")
        case .database: say("Desktop GnuCash opens this file and can keep working in it. Receipts are not in it. A backup of the book has them.")
        default: say("The file has the same columns as the one that desktop GnuCash exports. Whoever has it can read it.")
        }
    }
    public var hasDays = false
    public var from: Date
    public var to: Date
    public private(set) var isWorking = false
    public var problem: String?
    /// Ready to be saved.
    public private(set) var file: (name: String, data: Data, isBook: Bool)?

    private let tools: any ToolCaller
    private let bookName: String
    private let when: WhenText

    init(tools: any ToolCaller, bookName: String, clock: any Clock, when: WhenText) {
        (self.tools, self.bookName, self.when) = (tools, bookName, when)
        let today = when.dayOf(clock.now())
        to = clock.now()
        from = Day(today.rawValue.prefix(4) + "-01-01").flatMap(when.date) ?? clock.now()
    }

    public var takesDays: Bool { list == .entries || list == .shortEntries }

    public func make() async {
        guard !isWorking else { return }
        (isWorking, problem) = (true, nil)
        defer { isWorking = false }
        let limits = takesDays && hasDays ? (when.dayOf(from), when.dayOf(to)) : nil
        do {
            guard let list else {
                if isDatabase {
                    file = ((bookName.isEmpty ? "GnuCash" : bookName) + ".sqlite.gnucash", try await tools.call(ExportDatabase()).file, true)
                    return
                }
                file = ([bookName, say("Accounts")].filter { !$0.isEmpty }.joined(separator: " ") + ".gnucash", try await tools.call(ExportAccounts()).file, true)
                return
            }
            let made = try await tools.call(ExportList(list, from: limits?.0, to: limits?.1))
            guard made.count > 0 else { return problem = say("There is nothing to export on these days.") }
            let what = list == .accounts ? say("Accounts") : say("Entries")
            // The mark at the start tells Excel that it is UTF-8.
            file = ([bookName, what].filter { !$0.isEmpty }.joined(separator: " "), Data(("\u{FEFF}" + made.csv).utf8), false)
        } catch {
            problem = say("The book could not be read. Please try again.")
        }
    }

    public func forget() { file = nil }
}

/// Takes in a list of accounts, prices, customers or vendors, and shows first what it would do.
@MainActor
@Observable
public final class ListImportModel {
    public static func title(of list: TakeList.List) -> String {
        switch list {
        case .accounts: say("Accounts")
        case .entries: say("Entries")
        case .prices: say("Prices")
        case .customers: say("Customers")
        case .vendors: say("Vendors")
        }
    }

    /// What the file has to have in it.
    public static func columns(of list: TakeList.List) -> String {
        switch list {
        case .accounts: say("A CSV file as GnuCash and Export to CSV write it, with the columns Type, Full Account Name, Account Code, Description, Notes, Symbol and Namespace.")
        case .entries: say("A QIF file, as Quicken writes it, a QFX or OFX file of a broker, or the list of entries that GnuCash and Export to CSV write. Categories, parts of an entry, several accounts and shares come along.")
        case .prices: say("A CSV file with the columns date and price, and if you like symbol, namespace and currency.")
        case .customers, .vendors: say("A CSV file with GnuCash's columns, or with headings such as id, company, name, addr1, phone, email and notes.")
        }
    }

    public struct Row: Equatable, Identifiable, Sendable {
        public let id: Int
        public let title: String
        public let summary: String
        public let isUsable: Bool
    }

    /// What the file calls an account or a category, and where it goes.
    public struct Place: Equatable, Identifiable, Sendable {
        public let id: String
        public let title: String
        public let goes: String
        public let isKnown: Bool
    }

    public private(set) var list: TakeList.List
    public private(set) var dayFirst: Bool
    public private(set) var unit: UnitCard?
    public private(set) var replacesPrices = false
    public private(set) var reply: TakeList.Reply?
    public private(set) var isWorking = false
    public private(set) var problem: String?
    public private(set) var outcome: String?
    private var file: Data?
    private let tools: any ToolCaller
    private let when: WhenText
    private let changed: @MainActor () async -> Void
    private let overview: OverviewModel?
    /// Only for entries, which have a page of their own.
    public let isForEntries: Bool
    private var fileName = ""
    private var accounts: [String: Guid] = [:]

    init(_ list: TakeList.List = .accounts, tools: any ToolCaller, overview: OverviewModel? = nil, when: WhenText, changed: @escaping @MainActor () async -> Void) {
        (self.list, self.overview, isForEntries) = (list, overview, list == .entries)
        (self.tools, self.when, self.changed, dayFirst) = (tools, when, changed, !when.monthFirst)
    }

    public var isRead: Bool { file != nil }
    public var asksForDates: Bool { reply?.asksForDates == true }
    public var units: [UnitCard] { reply?.units ?? [] }

    public func name(of unit: UnitCard) -> String {
        let name = unit.isCurrency ? when.locale.localizedString(forCurrencyCode: unit.code) ?? "" : unit.name
        return name.isEmpty || name == unit.code ? unit.code : "\(name) (\(unit.code))"
    }

    public var rows: [Row] {
        (reply?.rows ?? []).enumerated().map { index, row in
            let said = switch row.fate {
            case .new: say("New")
            case .changed: say("Changes what is in your book")
            case .same: say("Is in your book already")
            case .unusable: ""
            }
            return Row(
                id: index, title: row.title.isEmpty ? say("Row \(count: index + 1)") : row.title, summary: [row.note, said].filter { !$0.isEmpty }.joined(separator: ", "),
                isUsable: row.fate == .new || row.fate == .changed)
        }
    }

    public var usable: Int { reply?.rows.count { $0.fate == .new || $0.fate == .changed } ?? 0 }
    public var canAdd: Bool { !isWorking && outcome == nil && usable > 0 }

    // MARK: What can be chosen

    public func choose(_ list: TakeList.List) async {
        guard list != self.list else { return }
        (self.list, file, reply, problem, outcome, unit) = (list, nil, nil, nil, nil, nil)
    }

    public func read(_ data: Data?, named name: String = "") async {
        guard let data else { return problem = say("This file could not be read.") }
        (file, outcome, unit, fileName, accounts) = (data, nil, nil, name, [:])
        await look()
        // With only one to choose from, there is nothing to ask.
        if units.count == 1 { await setUnit(units[0]) }
    }

    public func setDayFirst(_ isFirst: Bool) async {
        dayFirst = isFirst
        await look()
    }

    public func setUnit(_ unit: UnitCard?) async {
        self.unit = unit
        await look()
    }

    // MARK: Accounts of the file

    public var places: [Place] {
        (reply?.places ?? []).map { place in
            let goes = place.account.map { overview?.account($0)?.path ?? "" } ?? place.newPath.map { say("New account") + ": " + $0 }
                ?? (place.name.isEmpty ? say("Without a category") : say("Choose an account"))
            return Place(id: place.name, title: place.name.isEmpty ? say("Without a category") : place.name, goes: goes, isKnown: place.account != nil || place.newPath != nil || place.name.isEmpty)
        }
        .sorted { ($0.isKnown ? 1 : 0, $0.title.lowercased()) < ($1.isKnown ? 1 : 0, $1.title.lowercased()) }
    }

    public func choices(search: String) -> CategoryList {
        overview?.overview.map { .everything($0, except: nil, search: search, anyCurrency: true) } ?? CategoryList(nothing: ())
    }

    public func put(_ place: String, in account: Guid) async {
        accounts[place] = account
        await look()
    }

    public func setReplaces(_ replaces: Bool) async {
        replacesPrices = replaces
        await look()
    }

    private func call(_ file: Data, isTrial: Bool) -> TakeList {
        var call = TakeList(list, file: file, dayFirst: dayFirst, unit: unit, replacesPrices: replacesPrices, isTrial: isTrial)
        (call.fileName, call.accounts) = (fileName, accounts)
        return call
    }

    private func look() async {
        guard let file else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            (reply, problem) = (try await tools.call(call(file, isTrial: true)), nil)
        } catch {
            (reply, problem) = (nil, Self.words(error))
            self.file = nil
        }
    }

    public func add() async {
        guard canAdd, let file else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let done = try await tools.call(call(file, isTrial: false)), new = done.rows.count { $0.fate == .new }, changes = done.rows.count { $0.fate == .changed }
            outcome = [new > 0 ? say("Added: \(count: new)") : nil, changes > 0 ? say("Changed: \(count: changes)") : nil].compactMap(\.self).joined(separator: ", ")
            problem = nil
            await changed()
        } catch {
            problem = Self.words(error)
        }
    }

    private static func words(_ error: any Error) -> String {
        if case .refused(let message) = LoadTrouble(error) { message } else { say("This file could not be read.") }
    }
}
