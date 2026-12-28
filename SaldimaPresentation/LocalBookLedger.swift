// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// The reports that list transactions.
extension LocalBook {
    func ledger(_ call: RunLedger) async throws -> RunLedger.Reply {
        let store = try opened().store
        let book = try await store.reportBook(), currency = try await currency(of: store), all = try await Self.withPaths(store.accounts())
        let choices = call.choices, (from, to) = (call.from.rawValue, call.to.rawValue)
        // Money that comes and goes. The general ledger has everything.
        let usual = all.filter { call.report == .generalLedger || ReportPart.isMoney($0.account.accountType) }
        var options = LedgerOptions(accounts: choices.accounts ?? Set(usual.map(\.account.guid)))
        (options.first, options.second) = (Self.sort(choices.first), Self.sort(choices.second))
        (options.accountSearch, options.search) = (Self.search(choices.accountSearch), Self.search(choices.search))
        (options.with, options.without, options.state, options.hasOtherSides) = (choices.with, choices.without, choices.state?.rawValue, choices.hasOtherSides)
        options.day = .init(rawValue: choices.day.rawValue) ?? .posted
        options.signs = .init(rawValue: choices.signs.rawValue) ?? .creditAccounts
        options.voids = .init(rawValue: choices.voids.rawValue) ?? .without
        options.closing = .init(rawValue: choices.closing.rawValue) ?? .without

        let details = try await store.transactionDetails(in: options.hasOtherSides ? Set(all.map(\.account.guid)) : options.accounts)
        let lines: [LedgerLine], summary: LedgerSummary?
        do {
            lines = try book.ledger(from: from, to: to, options, details: details)
            summary = choices.hasSummary ? try book.ledgerSummary(of: lines, options) : nil
        } catch ReportError.badPattern {
            throw Self.invalid(say("The words to look for are not a valid pattern."))
        }
        let names = Dictionary(uniqueKeysWithValues: all.map {
            ($0.account.guid, RunLedger.AccountName(name: $0.account.name, path: $0.path, code: $0.account.code))
        })
        return .init(
            currency: currency, lines: try lines.map(Self.line), summary: try summary.map(Self.summary), accounts: names,
            complete: !book.leavesSomeOut(until: to))
    }

    private static func withPaths(_ accounts: [Account], _ above: String = "") -> [(account: Account, path: String)] {
        accounts.flatMap { account in
            let path = above.isEmpty ? account.name : above + ":" + account.name
            return [(account, path)] + withPaths(account.children, path)
        }
    }

    private static func sort(_ sort: LedgerChoices.Sort) -> LedgerOptions.Sort {
        .init(
            .init(rawValue: sort.key.rawValue) ?? .none, isDescending: sort.isDescending, period: .init(rawValue: sort.period.rawValue) ?? .none,
            hasSubtotals: sort.hasSubtotals)
    }

    private static func search(_ search: LedgerChoices.Search) -> LedgerOptions.Search {
        var found = LedgerOptions.Search(search.text)
        (found.isRegularExpression, found.excludes, found.ignoresCase) = (search.isRegularExpression, search.excludes, search.ignoresCase)
        return found
    }

    private static func group(_ group: LedgerLine.Group) throws -> RunLedger.Group {
        switch group {
        case .account(let id): return .account(id)
        case .split: return .split
        case .state(let state): return .state(.init(rawValue: state))
        case .text(let text): return .text(text)
        case .period(let period, let from, let to):
            guard let from = Day(from), let to = Day(to) else { return .text("") }
            return .period(.init(rawValue: period.rawValue) ?? .none, from: from, to: to)
        }
    }

    private static func line(_ line: LedgerLine) throws -> RunLedger.Line {
        let kind: RunLedger.Line.Kind = switch line.kind {
        case .heading(let level, let one): .heading(level, try group(one))
        case .entry: .entry
        case .otherSide: .otherSide
        case .total(let level, let one): .total(level, try group(one))
        case .grandTotal: .grandTotal
        }
        var new = RunLedger.Line(kind)
        new.transaction = line.transaction
        (new.day, new.entered, new.reconciled) = (Day(line.day), Day(line.entered), line.reconciled.flatMap(Day.init))
        (new.number, new.description, new.memo, new.notes) = (line.number, line.description, line.memo, line.notes)
        (new.isVoided, new.account) = (line.state == "v", line.account)
        switch line.other {
        case .account(let id): new.otherAccount = id
        case .split: new.hasSeveralOthers = true
        case nil: break
        }
        new.amount = try line.amount.map(cents)
        new.shown = try line.shown.map(cents)
        new.moneyIn = try line.moneyIn.map(cents)
        new.moneyOut = try line.moneyOut.map(cents)
        new.balance = try line.balance.map(cents)
        new.runningGroup = try (line.runningInner ?? line.runningOuter).map(cents)
        new.runningGrand = try line.runningGrand.map(cents)
        return new
    }

    private static func summary(_ summary: LedgerSummary) throws -> RunLedger.Summary {
        var rows = try summary.rows.map { row in
            RunLedger.Summary.Row(
                group: try group(row.group), amounts: try row.amounts.map { try $0.map(cents) }, total: try cents(row.total), average: try row.average.map(cents))
        }
        rows.append(.init(group: nil, amounts: summary.columns.map { _ in nil }, total: try cents(summary.total), average: try summary.average.map(cents)))
        return .init(columns: try summary.columns.map(group), rows: rows)
    }
}
