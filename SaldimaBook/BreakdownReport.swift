// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

// Every rule here was found by running GnuCash 5.16 on two made-up books, and is held by Fixtures/answers/breakdowns.json.

/// The transactions of one account, with a column for each account that they touch.
public struct Breakdown: Equatable, Sendable {
    public struct Row: Equatable, Sendable {
        public let transaction: Guid
        public let day: String
        public let number: String
        public let description: String
        /// One for each account, and nil where it is not touched. Income, debts and capital read as positive.
        public let amounts: [Money?]
    }

    public let accounts: [Guid]
    public let rows: [Row]
    public let totals: [Money]
}

extension ReportBook {
    /// Of each account by itself.
    public var names: [Guid: String] {
        var names: [Guid: String] = [:]
        func walk(_ node: Node) {
            names[node.id] = node.name
            for child in node.children { walk(child) }
        }
        for root in roots { walk(root) }
        return names
    }

    /// `words` have to be in the description just like that. More than `mostColumns` accounts are refused.
    public func breakdown(
        of account: Guid, from: String, to: String, words: String = "", mostColumns: Int = 10, details: [Guid: TransactionDetails] = [:], order: @escaping Order = { $0.localizedCompare($1) }
    ) throws -> Breakdown {
        let found = transactions.filter { one in
            !one.voided && one.date.prefix(10) >= from && one.date.prefix(10) <= to && one.splits.contains { $0.accountGuid == account } && (words.isEmpty || one.description.contains(words))
        }
        let touched = Set(found.flatMap(\.splits).map(\.accountGuid)), kinds: [ReportPart] = [.assets, .liabilities, .equity, .expenses, .income]
        // All of one kind stand together, whatever they are in.
        let accounts = touched.compactMap { id in parts[id].map { (id: id, part: $0, kind: kinds.firstIndex(of: $0) ?? 0, place: places[id] ?? 0) } }
            .sorted { ($0.kind, $0.place) < ($1.kind, $1.place) }
        guard accounts.count <= mostColumns else { throw ReportError.tooManyColumns }
        var totals = accounts.map { _ in Money.zero }
        let rows = try inRegisterOrder(found, details, order).map { one in
            let amounts = try accounts.map { node -> Money? in
                let own = one.splits.filter { $0.accountGuid == node.id }
                return own.isEmpty || foreign.contains(node.id) ? nil : try own.reduce(Money.zero) { try Money.add($0, node.part.natural($1.value)) }.normalized()
            }
            for (index, amount) in amounts.enumerated() { totals[index] = try Money.add(totals[index], amount ?? .zero) }
            return Breakdown.Row(transaction: one.guid, day: String(one.date.prefix(10)), number: details[one.guid]?.number ?? "", description: one.description, amounts: amounts)
        }
        return .init(accounts: accounts.map(\.id), rows: rows, totals: totals.map { $0.normalized() })
    }
}
