// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Takes in statements that were downloaded from a bank. It records nothing: their
/// lines wait in Review, like those of a bank service.
@MainActor
@Observable
public final class ImportModel: Identifiable {
    public struct File: Equatable, Identifiable, Sendable {
        public let id: Int
        public let name: String
        /// "31 transactions, Jan 2 to Jan 31", or why it cannot be read.
        public let summary: String
        public let isUsable: Bool
    }

    private struct Source {
        let name: String
        let data: Data
        var statement: Result<StatementFile, ImportFormatError>
        /// The words of a PDF. Only an assistant can tell what they mean.
        var pages: [String]?
        /// What a file with several accounts, categories or shares would do. Nil for all others.
        var ledger: TakeLedger.Reply?
        /// One could be read if somebody says what the columns are.
        var table: (titles: [String], map: CsvColumnMap?)?

        var needsReading: Bool { if case .failure = statement { pages != nil } else { false } }
    }

    public private(set) var isWorking = false
    public private(set) var problem: String?
    /// What came of it, once it is done.
    public private(set) var outcome: String?
    public private(set) var account: Guid?
    /// For cards, where many banks write a purchase as a positive amount.
    public var isTurnedAround = false
    public private(set) var isDayFirst: Bool

    /// What the assistant is reading.
    public private(set) var reading: String?

    private var sources: [Source] = []
    private var targets: [String: TakeLedger.Target] = [:]
    private var columns: CsvColumnMap?
    private var work: Task<Void, Never>?
    private let pages: (any StatementPages)?
    private let readings: Readings?
    private let tools: any ToolCaller
    private let overview: OverviewModel
    private let clock: any Clock
    private let when: WhenText
    private let onAdded: @MainActor () async -> Void

    public init(
        to account: Guid? = nil, tools: any ToolCaller, overview: OverviewModel, clock: any Clock, when: WhenText,
        pages: (any StatementPages)? = nil, readings: Readings? = nil, onAdded: @escaping @MainActor () async -> Void = {}
    ) {
        self.tools = tools
        self.pages = pages
        self.readings = readings
        self.overview = overview
        self.clock = clock
        self.when = when
        self.onAdded = onAdded
        isDayFirst = !when.monthFirst
        let options = Self.options(overview)
        self.account = account.flatMap { id in options.contains { $0.id == id } ? id : nil }
            ?? (options.count == 1 ? options[0].id : nil)
    }

    public nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }

    // MARK: What was picked

    public func read(_ files: [(name: String, data: Data)]) async {
        isWorking = true
        defer { isWorking = false }
        (problem, outcome, targets, columns) = (nil, nil, [:], nil)
        sources = await Self.read(files.flatMap { StatementFile.files(in: $0.data, named: $0.name) }, isDayFirst, coins, pages)
        // What was read before, but not added because the phone was locked, say.
        for index in sources.indices where sources[index].needsReading {
            guard let known = readings?.of(sources[index].data) else { continue }
            sources[index].statement = .success(known)
        }
        await tryLedgers()
        guessDirection()
    }

    public func setDayFirst(_ isDayFirst: Bool) async {
        self.isDayFirst = isDayFirst
        let others = sources.indices.filter { sources[$0].pages == nil }
        let again = await Self.read(others.map { (sources[$0].name, sources[$0].data) }, isDayFirst, coins, pages, columns)
        for (index, source) in zip(others, again) { sources[index] = source }
        await tryLedgers()
    }

    @concurrent private static func read(
        _ files: [(name: String, data: Data)], _ isDayFirst: Bool, _ coins: Int64, _ reader: (any StatementPages)?, _ columns: CsvColumnMap? = nil
    ) async -> [Source] {
        var sources: [Source] = []
        for file in files {
            let result: Result<StatementFile, ImportFormatError>
            var pages: [String]?
            do {
                if isPdfData(file.data), let reader {
                    let found = try await reader.pages(of: file.data)
                    guard found.contains(where: { $0.contains(where: \.isNumber) }) else {
                        throw ImportFormatError(say("No text was found in this PDF."))
                    }
                    pages = found
                    throw ImportFormatError(found.count == 1 ? say("1 page") : say("\(count: found.count) pages"))
                }
                result = .success(try StatementFile(file.data, named: file.name, dayFirst: isDayFirst, coins: coins, columns: columns))
            } catch {
                result = .failure(error as? ImportFormatError ?? ImportFormatError(say("This file could not be read.")))
            }
            var source = Source(name: file.name, data: file.data, statement: result, pages: pages)
            if pages == nil { source.table = StatementFile.columns(of: file.data, named: file.name) }
            sources.append(source)
        }
        return sources
    }

    // MARK: Several accounts at once

    /// What they would do. Files of a bank are left as they are.
    private func tryLedgers() async {
        for index in sources.indices where sources[index].pages == nil {
            let source = sources[index]
            do {
                guard try await Self.isLedger(source.data, source.name) else { continue }
                sources[index].ledger = try await tools.call(TakeLedger(file: source.data, fileName: source.name, dayFirst: isDayFirst, targets: targets, isTrial: true))
                sources[index].table = nil
            } catch {
                let words = if case .refused(let message) = LoadTrouble(error) { message } else { (error as? ImportFormatError)?.message ?? say("This file could not be read.") }
                sources[index].statement = .failure(ImportFormatError(words))
            }
        }
    }

    @concurrent private static func isLedger(_ data: Data, _ name: String) async throws -> Bool { try LedgerFile(data, named: name, dayFirst: false) != nil }

    /// The names in the files, each once, and where they go.
    public var places: [TakeLedger.Place] {
        var seen: Set<String> = []
        return sources.compactMap(\.ledger).flatMap(\.places).filter { seen.insert($0.id).inserted }
    }

    public var hasLedger: Bool { sources.contains { $0.ledger != nil } }
    public var hasStatement: Bool { !statements.isEmpty }
    public var ledgerCounts: (new: Int, known: Int) { sources.compactMap(\.ledger).reduce((0, 0)) { ($0.0 + $1.new, $0.1 + $1.known) } }

    public func title(of place: TakeLedger.Place) -> String { place.id.isEmpty ? say("Without a category") : place.id == LedgerFile.unnamed ? sources.first { $0.ledger?.places.contains(place) == true }?.name ?? "" : place.id }

    /// What one can go to.
    public func choices(for place: TakeLedger.Place) -> [CategoryList.Row] {
        guard let book = overview.overview else { return [] }
        let types: Set<String> = switch place.kind {
        case .account: ["BANK", "CREDIT", "CASH", "ASSET", "LIABILITY"]
        case .category: ["INCOME", "EXPENSE", "EQUITY"]
        case .shares: ["STOCK", "MUTUAL"]
        case .unplaced: ["BANK", "INCOME", "EXPENSE"]
        }
        return book.accounts.filter { ($0.id == place.target?.accountId) || types.contains($0.type) && !$0.placeholder && !$0.hidden }
            .map { .init(id: $0.id, name: place.kind == .account ? $0.name : $0.path, place: nil) }
    }

    public func choose(_ target: TakeLedger.Target?, for place: TakeLedger.Place) async {
        guard let target else { return }
        targets[place.id] = target
        await tryLedgers()
    }

    // MARK: Columns

    public var columnTitles: [String] { sources.first { $0.table != nil }?.table?.titles ?? [] }
    /// Nobody can tell what the columns are.
    public var needsColumns: Bool { sources.contains { source in source.table != nil && (try? source.statement.get()) == nil } }
    public var columnMap: CsvColumnMap? { columns ?? sources.first { $0.table != nil }?.table?.map }

    public func choose(columns map: CsvColumnMap) async {
        columns = map
        for index in sources.indices where sources[index].table != nil {
            let again = await Self.read([(sources[index].name, sources[index].data)], isDayFirst, coins, pages, map)
            if let new = again.first { sources[index] = new }
        }
        guessDirection()
    }

    // MARK: PDFs

    /// How many only an assistant can read.
    public var unread: Int { sources.count(where: \.needsReading) }

    /// Lets the assistant read them, one after the other. What it has read stays when it is stopped.
    public func read(with assistant: any Assistant) async {
        guard !isWorking, unread > 0 else { return }
        let work = Task { await self.readAll(with: assistant) }
        self.work = work
        await work.value
        self.work = nil
    }

    public func stopReading() { work?.cancel() }

    private func readAll(with assistant: any Assistant) async {
        (isWorking, problem) = (true, nil)
        defer { (isWorking, reading) = (false, nil) }
        let waiting = sources.indices.filter { sources[$0].needsReading }
        for (count, index) in waiting.enumerated() {
            guard !Task.isCancelled, let pages = sources[index].pages else { return }
            reading = waiting.count == 1 ? say("Reading \(sources[index].name)")
                : say("Reading \(sources[index].name), \(count: count + 1) of \(count: waiting.count)")
            do {
                let statement = try await StatementReader(pages: pages, coins: coins).read(by: assistant)
                readings?.keep(statement, of: sources[index].data)
                sources[index].statement = .success(statement)
            } catch let doubt as StatementReader.Doubt {
                sources[index].statement = .failure(ImportFormatError(say("\(doubt.text) Nothing was taken from it.")))
            } catch is CancellationError {
                return
            } catch {
                return problem = (error as? AssistantTrouble ?? .unreadable).text(assistant.name)
            }
        }
    }

    /// Statements that do not follow each other.
    public var gaps: [String] {
        StatementChain.gaps(sources.compactMap { source in (try? source.statement.get()).map { (source.name, $0) } }, when)
    }

    /// What a PDF says is known to be the right way round.
    private func isTurned(_ source: Source) -> Bool { isTurnedAround && source.pages == nil }

    /// Whether there is anything to turn round.
    public var canTurnAround: Bool { sources.contains { $0.pages == nil && $0.ledger == nil && (try? $0.statement.get()) != nil } }

    private var statements: [StatementFile] { sources.filter { $0.ledger == nil }.compactMap { try? $0.statement.get() } }

    public var files: [File] {
        sources.enumerated().map { index, source in
            if let ledger = source.ledger {
                let all = ledger.new + ledger.known, count = all == 1 ? say("1 transaction") : say("\(count: all) transactions")
                let span = ledger.from.flatMap { first in ledger.to.map { say("\(when.fullDay(first)) to \(when.fullDay($0))") } }
                return File(id: index, name: source.name, summary: [count, span].compactMap(\.self).joined(separator: ", "), isUsable: true)
            }
            switch source.statement {
            case .success(let statement):
                let days = statement.rows.compactMap { Day($0.date) }
                let count = statement.rows.isEmpty ? say("No transactions")
                    : statement.rows.count == 1 ? say("1 transaction") : say("\(count: statement.rows.count) transactions")
                if let opening = statement.opening, let first = Day(opening.date), let last = statement.balance.flatMap({ Day($0.date) }) {
                    return File(
                        id: index, name: source.name,
                        summary: say("\(count), \(when.fullDay(first)) to \(when.fullDay(last)). It adds up to the closing balance."),
                        isUsable: true)
                }
                let span = days.min().flatMap { first in days.max().map { say("\(when.fullDay(first)) to \(when.fullDay($0))") } }
                return File(id: index, name: source.name, summary: [count, span].compactMap(\.self).joined(separator: ", "), isUsable: true)
            case .failure(let error):
                return File(id: index, name: source.name, summary: error.message, isUsable: false)
            }
        }
    }

    /// The dates could be read either way, so it is asked.
    public var asksForDates: Bool { statements.contains(where: \.hasUnclearDates) || sources.contains { $0.ledger?.asksForDates == true } }

    public var warnings: [String] { statements.flatMap(\.warnings) + sources.compactMap(\.ledger).flatMap(\.warnings) }

    /// To compare with the statement before anything is added.
    public var totals: (moneyIn: String, moneyOut: String)? {
        guard !statements.isEmpty else { return nil }
        var (moneyIn, moneyOut) = (Money.zero, Money.zero)
        let rows = sources.filter { $0.ledger == nil }.flatMap { source in
            ((try? source.statement.get())?.rows ?? []).map { (row: $0, isTurned: isTurned(source)) }
        }
        for (row, isTurned) in rows {
            let amount = isTurned ? row.amount.negated() : row.amount
            if amount.num > 0 { moneyIn = (try? Money.add(moneyIn, amount)) ?? moneyIn } else {
                moneyOut = (try? Money.add(moneyOut, amount.negated())) ?? moneyOut
            }
        }
        let currency = currency
        func text(_ money: Money) -> String {
            (try? money.written()).flatMap(Amount.init).map { AmountText.text($0, currency: currency) } ?? ""
        }
        return (text(moneyIn), text(moneyOut))
    }

    // MARK: Where it goes

    /// The accounts that have statements.
    public var accounts: [CategoryList.Row] { Self.options(overview) }

    private var currency: String { account.flatMap(overview.account)?.currency ?? overview.overview?.book.currency ?? "USD" }
    /// Hundredths, or thousandths for dinars. Yen are often written with two zeros behind them.
    private var coins: Int64 { Money.parts(of: currency) }

    public func choose(_ account: Guid?) {
        let before = coins
        self.account = account
        // What was rounded to cents is read once more.
        for index in sources.indices where coins != before && sources[index].pages == nil {
            guard let again = try? StatementFile(sources[index].data, named: sources[index].name, dayFirst: isDayFirst, coins: coins, columns: columns) else { continue }
            sources[index].statement = .success(again)
        }
        guessDirection()
    }

    private static func options(_ overview: OverviewModel) -> [CategoryList.Row] {
        guard let book = overview.overview else { return [] }
        let types = ["BANK", "CREDIT", "CASH", "ASSET", "LIABILITY"]
        return book.accounts.filter {
            types.contains($0.type) && !$0.placeholder && !$0.hidden && $0.isShares != true
                && !LocalBook.isUnplaced($0.name)
        }
        .sorted { (types.firstIndex(of: $0.type) ?? 0, $0.path) < (types.firstIndex(of: $1.type) ?? 0, $1.path) }
        .map { .init(id: $0.id, name: $0.name, place: $0.currency == book.book.currency ? nil : $0.currency) }
    }

    /// People buy more often than they pay a card off, so a card with mostly
    /// positive amounts is written the other way round.
    private func guessDirection() {
        let isCard = account.flatMap(overview.account)?.type == "CREDIT"
        let rows = sources.filter { $0.pages == nil && $0.ledger == nil }.compactMap { try? $0.statement.get() }.flatMap(\.rows)
        isTurnedAround = isCard && rows.count(where: { $0.amount.num > 0 }) * 2 > rows.count
    }

    public var canAdd: Bool {
        guard !isWorking, outcome == nil, !hasStatement || account != nil, !places.contains(where: { $0.target == nil }) else { return false }
        return hasStatement || ledgerCounts.new > 0
    }

    public func add() async {
        guard canAdd else { return }
        (isWorking, problem) = (true, nil)
        defer { isWorking = false }
        var (new, known, entered) = (0, 0, 0)
        do {
            for source in sources where source.ledger != nil {
                let reply = try await tools.call(TakeLedger(file: source.data, fileName: source.name, dayFirst: isDayFirst, targets: targets, isTrial: false))
                (entered, known) = (entered + reply.new, known + reply.known)
            }
            for source in sources where source.ledger == nil {
                guard let account, let statement = try? source.statement.get(), !statement.rows.isEmpty || statement.opening != nil else { continue }
                let isTurned = isTurned(source)
                func amount(_ money: Money) -> Amount? {
                    (try? (isTurned ? money.negated() : money).written()).flatMap(Amount.init)
                }
                let lines = statement.rows.compactMap { row in
                    Day(row.date).flatMap { day in amount(row.amount).map { AddStatement.Line(date: day, amount: $0, text: row.text) } }
                }
                func printed(_ balance: StatementFile.Balance?) -> AddStatement.Balance? {
                    balance.flatMap { balance in
                        Day(balance.date).flatMap { day in amount(balance.amount).map { .init(on: day, amount: $0) } }
                    }
                }
                let reply = try await tools.call(AddStatement(
                    accountId: account, lines: lines, opening: printed(statement.opening), balance: printed(statement.balance),
                    file: source.data, fileName: source.name))
                (new, known) = (new + reply.new, known + reply.known)
            }
        } catch {
            problem = if case .refused(let message) = LoadTrouble(error) { message } else {
                say("That did not work. Please try again. Nothing is added twice.")
            }
            return
        }
        outcome = [
            entered > 0 ? say("Added: \(count: entered)") : nil,
            new == 0 ? (entered > 0 ? nil : say("Nothing new")) : new == 1 ? say("1 transaction to review") : say("\(count: new) transactions to review"),
            known == 0 ? nil : known == 1 ? say("1 came before") : say("\(count: known) came before"),
        ].compactMap(\.self).joined(separator: ". ") + "."
        await onAdded()
    }
}

/// What an assistant has read, kept beside the book it was read for.
public struct Readings: Sendable {
    let books: PhoneBooks
    let book: String

    public init(books: PhoneBooks, book: String) {
        self.books = books
        self.book = book
    }

    func of(_ pdf: Data) -> StatementFile? {
        books.reading(LocalBook.digest(pdf), of: book).flatMap { try? JSONDecoder().decode(StatementFile.self, from: $0) }
    }

    /// It can always be read again, so a full phone is no trouble here.
    func keep(_ statement: StatementFile, of pdf: Data) {
        try? books.saveReading(JSONEncoder().encode(statement), as: LocalBook.digest(pdf), of: book)
    }
}
