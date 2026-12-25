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
    }

    public private(set) var isWorking = false
    public private(set) var problem: String?
    /// What came of it, once it is done.
    public private(set) var outcome: String?
    public private(set) var account: Guid?
    /// For cards, where many banks write a purchase as a positive amount.
    public var isTurnedAround = false
    public private(set) var isDayFirst: Bool

    private var sources: [Source] = []
    private let tools: any ToolCaller
    private let overview: OverviewModel
    private let clock: any Clock
    private let when: WhenText
    private let onAdded: @MainActor () async -> Void

    public init(
        to account: Guid? = nil, tools: any ToolCaller, overview: OverviewModel, clock: any Clock, when: WhenText,
        onAdded: @escaping @MainActor () async -> Void = {}
    ) {
        self.tools = tools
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
        (problem, outcome) = (nil, nil)
        sources = await Self.read(files, isDayFirst)
        guessDirection()
    }

    public func setDayFirst(_ isDayFirst: Bool) async {
        self.isDayFirst = isDayFirst
        sources = await Self.read(sources.map { ($0.name, $0.data) }, isDayFirst)
    }

    @concurrent private static func read(_ files: [(name: String, data: Data)], _ isDayFirst: Bool) async -> [Source] {
        files.map { file in
            let result: Result<StatementFile, ImportFormatError>
            do {
                result = .success(try StatementFile(file.data, named: file.name, dayFirst: isDayFirst))
            } catch {
                result = .failure(error as? ImportFormatError ?? ImportFormatError("This file could not be read."))
            }
            return Source(name: file.name, data: file.data, statement: result)
        }
    }

    private var statements: [StatementFile] { sources.compactMap { try? $0.statement.get() } }

    public var files: [File] {
        sources.enumerated().map { index, source in
            switch source.statement {
            case .success(let statement):
                let days = statement.rows.compactMap { Day($0.date) }
                let count = statement.rows.count == 1 ? "1 transaction" : "\(statement.rows.count) transactions"
                let span = days.min().flatMap { first in days.max().map { "\(when.fullDay(first)) to \(when.fullDay($0))" } }
                return File(id: index, name: source.name, summary: [count, span].compactMap(\.self).joined(separator: ", "), isUsable: true)
            case .failure(let error):
                return File(id: index, name: source.name, summary: error.message, isUsable: false)
            }
        }
    }

    /// The dates could be read either way, so it is asked.
    public var asksForDates: Bool { statements.contains(where: \.hasUnclearDates) }

    public var warnings: [String] { statements.flatMap(\.warnings) }

    /// To compare with the statement before anything is added.
    public var totals: (moneyIn: String, moneyOut: String)? {
        guard !statements.isEmpty else { return nil }
        var (moneyIn, moneyOut) = (Money.zero, Money.zero)
        for row in statements.flatMap(\.rows) {
            let amount = isTurnedAround ? row.amount.negated() : row.amount
            if amount.num > 0 { moneyIn = (try? Money.add(moneyIn, amount)) ?? moneyIn } else {
                moneyOut = (try? Money.add(moneyOut, amount.negated())) ?? moneyOut
            }
        }
        let currency = overview.overview?.book.currency ?? "USD"
        func text(_ money: Money) -> String {
            (try? money.formatted(fraction: 100)).flatMap(Amount.init).map { AmountText.text($0, currency: currency) } ?? ""
        }
        return (text(moneyIn), text(moneyOut))
    }

    // MARK: Where it goes

    /// The accounts that have statements.
    public var accounts: [CategoryList.Row] { Self.options(overview) }

    public func choose(_ account: Guid?) {
        self.account = account
        guessDirection()
    }

    private static func options(_ overview: OverviewModel) -> [CategoryList.Row] {
        guard let book = overview.overview else { return [] }
        let types = ["BANK", "CREDIT", "CASH", "ASSET", "LIABILITY"]
        return book.accounts.filter {
            types.contains($0.type) && !$0.placeholder && !$0.hidden && $0.currency == book.book.currency
                && !LocalBook.isUnplaced($0.name)
        }
        .sorted { (types.firstIndex(of: $0.type) ?? 0, $0.path) < (types.firstIndex(of: $1.type) ?? 0, $1.path) }
        .map { .init(id: $0.id, name: $0.name, place: nil) }
    }

    /// People buy more often than they pay a card off, so a card with mostly
    /// positive amounts is written the other way round.
    private func guessDirection() {
        let isCard = account.flatMap(overview.account)?.type == "CREDIT"
        let rows = statements.flatMap(\.rows)
        isTurnedAround = isCard && rows.count(where: { $0.amount.num > 0 }) * 2 > rows.count
    }

    public var canAdd: Bool { !isWorking && outcome == nil && account != nil && !statements.isEmpty }

    public func add() async {
        guard canAdd, let account else { return }
        (isWorking, problem) = (true, nil)
        defer { isWorking = false }
        var (new, known) = (0, 0)
        do {
            for source in sources {
                guard let statement = try? source.statement.get() else { continue }
                func amount(_ money: Money) -> Amount? {
                    (try? (isTurnedAround ? money.negated() : money).formatted(fraction: 100)).flatMap(Amount.init)
                }
                let lines = statement.rows.compactMap { row in
                    Day(row.date).flatMap { day in amount(row.amount).map { AddStatement.Line(date: day, amount: $0, text: row.text) } }
                }
                let balance = statement.balance.flatMap { balance in
                    Day(balance.date).flatMap { day in amount(balance.amount).map { AddStatement.Balance(on: day, amount: $0) } }
                }
                let reply = try await tools.call(AddStatement(
                    accountId: account, lines: lines, balance: balance, file: source.data, fileName: source.name))
                (new, known) = (new + reply.new, known + reply.known)
            }
        } catch {
            problem = if case .refused(let message) = LoadTrouble(error) { message } else {
                "That did not work. Please try again. Nothing is added twice."
            }
            return
        }
        outcome = [
            new == 0 ? "Nothing new" : new == 1 ? "1 transaction to review" : "\(new) transactions to review",
            known == 0 ? nil : known == 1 ? "1 came before" : "\(known) came before",
        ].compactMap(\.self).joined(separator: ". ") + "."
        await onAdded()
    }
}
