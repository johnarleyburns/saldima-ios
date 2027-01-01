// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient
import SaldimaCore

/// Asks the connected assistant about the open book. It reads, and never writes.
@MainActor
@Observable
public final class AskModel {
    public struct Answer: Equatable, Sendable {
        public let question: String
        public let text: String
        public let entries: [ProposedEntry]
        public var moves: [ProposedMove]
        /// Amounts in it that are not from the book.
        public let unknown: [String]
        /// What to know about it.
        public let basis: String
    }

    /// What it is doing right now.
    public private(set) var asking: String?
    public private(set) var answer: Answer?
    public private(set) var problem: String?
    private var turn = 0
    private let tools: any ToolCaller
    private let overview: OverviewModel
    private let clock: any Clock
    private let when: WhenText
    /// So often it can ask for more.
    private static let rounds = 6

    init(tools: any ToolCaller, overview: OverviewModel, clock: any Clock, when: WhenText) { (self.tools, self.overview, self.clock, self.when) = (tools, overview, clock, when) }

    /// The answer stays until something else is asked.
    public func answer(to words: String) -> Answer? { answer?.question == Self.plain(words) ? answer : nil }

    private static func plain(_ words: String) -> String { words.trimmingCharacters(in: .whitespacesAndNewlines) }

    public func ask(_ assistant: any Assistant, _ words: String) async {
        let words = Self.plain(words)
        guard asking == nil, !words.isEmpty, let found = overview.overview else { return }
        turn += 1
        let turn = turn
        (answer, problem, asking) = (nil, nil, say("Asking \(assistant.name)"))
        defer { if turn == self.turn { asking = nil } }
        var question = BookQuestion(words, today: when.dayOf(clock.now()), currency: found.book.currency, accounts: found.accounts)
        do {
            var hasCorrected = false
            for round in 1... {
                let step = try question.read(try await assistant.answer(try question.question(isLast: round > Self.rounds)))
                guard turn == self.turn, overview.overview?.book.id == found.book.id else { return }
                switch step {
                case .looks(let looks):
                    guard round <= Self.rounds else { throw AssistantTrouble.unreadable }
                    asking = say("\(assistant.name) is looking through the book")
                    question.isWrong(nil)
                    for look in looks { question.add(try await result(of: look, for: &question)) }
                case .answer(let text):
                    let unknown = question.unknownAmounts(in: text)
                    if !unknown.isEmpty, !hasCorrected, round <= Self.rounds {
                        hasCorrected = true
                        question.isWrong("Your answer had amounts that are not in looked_up: \(unknown.joined(separator: "; ")). Look them up, or leave them out.")
                        continue
                    }
                    answer = Answer(question: words, text: text.text, entries: text.entries, moves: text.moves, unknown: unknown, basis: say("\(assistant.name) can be wrong. Look for yourself before you rely on it."))
                    return
                }
            }
        } catch is CancellationError {
        } catch {
            if turn == self.turn { problem = (error as? AssistantTrouble ?? .unreadable).text(assistant.name) }
        }
    }

    // MARK: Looking

    private func result(of look: BookQuestion.Look, for question: inout BookQuestion) async throws -> BookQuestion.Result {
        var result = BookQuestion.Result(look: look)
        let from = look.from.flatMap(Day.init), to = look.to.flatMap(Day.init)
        guard (from != nil) == (look.from != nil), (to != nil) == (look.to != nil), from.map({ one in to.map { one <= $0 } ?? true }) ?? true else {
            result.problem = "The days are not written as 2026-01-31, or are in the wrong order."
            return result
        }
        guard look.account == nil || question.account(look.account) != nil else {
            result.problem = "There is no account with this number."
            return result
        }
        do {
            switch look.what {
            case .entries: try await entries(look, from, to, &question, &result)
            case .names: try await names(from, to, &result)
            case .audit: try await findings(&question, &result)
            case .invoices: try await invoices(&result)
            case .reconciliations:
                result.lines = question.accounts.filter { ["BANK", "CREDIT"].contains($0.type) }.map {
                    .init(name: CategoryQuestion.masked($0.path), amount: $0.balance.rawValue, category: $0.reconciledOn.map { "last reconciled on " + $0.rawValue } ?? "never reconciled")
                }
            case .incomeStatement, .balanceSheet, .cashFlow:
                let report: ReportName = switch look.what {
                case .balanceSheet: .balanceSheet
                case .cashFlow: .cashFlow
                default: .incomeStatement
                }
                let last = to ?? question.today
                let found = try await tools.call(RunReport(report, from: from ?? Day(last.rawValue.prefix(4) + "-01-01") ?? last, to: last))
                result.lines = found.rows.compactMap { row in
                    guard let amount = row.amounts.first ?? nil else { return nil }
                    return .init(name: Self.name(of: row), depth: row.depth, amount: amount.rawValue)
                }
                result.sums_are_complete = found.complete
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            result.problem = "This could not be looked up."
        }
        return result
    }

    private static func name(of row: RunReport.Row) -> String {
        switch row.kind {
        case .account: CategoryQuestion.masked(row.name)
        case .subtotal: "total of " + CategoryQuestion.masked(row.name)
        case .heading(let part): "\(part)"
        case .total(let part): "total of \(part)"
        default: "\(row.kind)"
        }
    }

    private func entries(_ look: BookQuestion.Look, _ from: Day?, _ to: Day?, _ question: inout BookQuestion, _ result: inout BookQuestion.Result) async throws {
        let most = 20_000, account = question.account(look.account)
        let found = try await tools.call(SearchTransactions(
            query: look.words?.isEmpty == false ? look.words : nil, accountId: account?.id, includeSubaccounts: true, from: from, to: to, limit: most + 1)).transactions
        let counted = found.prefix(most).filter { !$0.voided }
        // Each account by itself, and its amounts in its own currency.
        var sums: [String: Money] = [:]
        for side in counted.flatMap(\.splits) { sums[side.accountPath] = try Money.add(sums[side.accountPath] ?? .zero, Money.parseExact(side.amount.rawValue)) }
        result.lines = try sums.sorted { $0.key < $1.key }.map { .init(name: CategoryQuestion.masked($0.key), depth: nil, amount: try $0.value.written()) }
        (result.count, result.sums_are_complete) = (counted.count, found.count <= most)
        result.entries = counted.prefix(BookQuestion.most).map { one in
            let sides = one.splits.compactMap { side in side.splitId.map { BookQuestion.Seen.Side(split: $0, account: side.accountGuid, isFree: side.reconcileState != .reconciled, amount: side.amount.rawValue) } }
            return .init(number: question.number(of: one.guid, one.description, sides), day: one.date.rawValue, text: CategoryQuestion.masked(one.description), sides: one.splits.map { .init(account: CategoryQuestion.masked($0.accountPath), amount: $0.amount.rawValue) })
        }
    }

    /// Who the money went to, and under what. The largest first.
    private func names(_ from: Day?, _ to: Day?, _ result: inout BookQuestion.Result) async throws {
        struct Name: Hashable { let text: String; let category: String }
        let most = 20_000, kinds = Dictionary((overview.overview?.accounts ?? []).map { ($0.id, $0) }) { one, _ in one }
        let found = try await tools.call(SearchTransactions(from: from, to: to, limit: most + 1)).transactions
        var sums: [Name: (sum: Money, count: Int)] = [:]
        for one in found.prefix(most) where !one.voided {
            for side in one.splits {
                guard let account = kinds[side.accountGuid], ["INCOME", "EXPENSE"].contains(account.type) || LocalBook.isUnplaced(account.name) else { continue }
                let name = Name(text: CategoryQuestion.masked(one.description), category: CategoryQuestion.masked(side.accountPath)), before = sums[name] ?? (.zero, 0)
                sums[name] = (try Money.add(before.sum, Money.parseExact(side.amount.rawValue)), before.count + 1)
            }
        }
        func size(_ money: Money) -> Double { abs(Double(money.num) / Double(money.denom)) }
        let sorted = sums.sorted { (-size($0.value.sum), $0.key.text, $0.key.category) < (-size($1.value.sum), $1.key.text, $1.key.category) }
        result.lines = try sorted.prefix(250).map { .init(name: $0.key.text, amount: try $0.value.sum.written(), category: $0.key.category, count: $0.value.count) }
        (result.count, result.sums_are_complete) = (sums.count, found.count <= most && sums.count <= 250)
    }

    private func findings(_ question: inout BookQuestion, _ result: inout BookQuestion.Result) async throws {
        let all = try await tools.call(AuditBook()).findings.filter { !$0.isFine }, paths = Dictionary((overview.overview?.accounts ?? []).map { ($0.id, CategoryQuestion.masked($0.path)) }) { one, _ in one }
        result.count = all.count
        // Some of each kind, so that many of one do not hide the others.
        for kind in AuditBook.Kind.allCases {
            for one in all.filter({ $0.kind == kind }).prefix(40) {
                var entry: Int?
                if let id = one.transactionId {
                    entry = question.number(of: id, one.words, [one.splitId.flatMap { split in one.accountId.map { .init(split: split, account: $0, isFree: true, amount: one.amount?.rawValue ?? "") } }].compactMap(\.self))
                }
                result.findings.append(.init(
                    problem: kind.rawValue, entry: entry, day: one.day?.rawValue, text: CategoryQuestion.masked(one.words), account: one.accountId.flatMap { paths[$0] },
                    amount: one.amount?.rawValue, usual_amount: one.usual?.rawValue, usual_account: one.betterId.flatMap { paths[$0] },
                    same_as_entry: one.otherId.flatMap { id in question.seen.firstIndex { $0.transaction == id }.map { $0 + 1 } }))
            }
        }
    }

    private func invoices(_ result: inout BookQuestion.Result) async throws {
        for (kind, words) in [(BusinessKind.invoice, "a customer owes"), (.bill, "is to be paid to")] {
            for one in try await tools.call(ListBusiness(kind: kind)).documents.prefix(300) {
                guard let open = try? Money.parseExact(one.open.rawValue), open.num != 0 else { continue }
                result.lines.append(.init(name: CategoryQuestion.masked(one.partnerName), amount: one.open.rawValue, category: words + (one.due.map { ", due " + $0.rawValue } ?? "")))
            }
        }
    }

    /// Makes the changes that somebody looked at, and no others.
    public func make(_ moves: [ProposedMove], changed: @MainActor () async -> Void) async {
        guard asking == nil, !moves.isEmpty else { return }
        problem = nil
        do {
            _ = try await tools.call(MoveSides(moves: moves.map(\.move)))
            answer?.moves.removeAll { moves.contains($0) }
            await changed()
        } catch {
            problem = if case .refused(let message) = LoadTrouble(error) { message } else { say("That was not saved. Please try again.") }
        }
    }

    func startOver() {
        turn += 1
        (answer, problem, asking) = (nil, nil, nil)
    }
}
