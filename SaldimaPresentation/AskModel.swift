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
                    for look in looks { question.add(try await result(of: look, for: question)) }
                case .answer(let text):
                    let unknown = question.unknownAmounts(in: text)
                    if !unknown.isEmpty, !hasCorrected, round <= Self.rounds {
                        hasCorrected = true
                        question.isWrong("Your answer had amounts that are not in looked_up: \(unknown.joined(separator: "; ")). Look them up, or leave them out.")
                        continue
                    }
                    answer = Answer(question: words, text: text.text, entries: text.entries, unknown: unknown, basis: say("\(assistant.name) can be wrong. Look for yourself before you rely on it."))
                    return
                }
            }
        } catch is CancellationError {
        } catch {
            if turn == self.turn { problem = (error as? AssistantTrouble ?? .unreadable).text(assistant.name) }
        }
    }

    // MARK: Looking

    private func result(of look: BookQuestion.Look, for question: BookQuestion) async throws -> BookQuestion.Result {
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
            case .entries: try await entries(look, from, to, question, &result)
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

    private func entries(_ look: BookQuestion.Look, _ from: Day?, _ to: Day?, _ question: BookQuestion, _ result: inout BookQuestion.Result) async throws {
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
            .init(day: one.date.rawValue, text: CategoryQuestion.masked(one.description), sides: one.splits.map { .init(account: CategoryQuestion.masked($0.accountPath), amount: $0.amount.rawValue) })
        }
    }

    func startOver() {
        turn += 1
        (answer, problem, asking) = (nil, nil, nil)
    }
}
