// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaBook
import SaldimaClient
import SaldimaCore

/// The balance sheet and the income statement, from the entries themselves.
extension LocalBook {
    func statement(_ call: GetStatement) async throws -> GetStatement.Reply {
        let store = try opened().store
        let accounts = Self.flat(try await store.accounts()).map(\.account)
        let kinds = Dictionary(uniqueKeysWithValues: accounts.map { ($0.guid, Kind($0.accountType)) })
        let foreign = Set(try await store.foreignAccounts().keys)
        // They empty a finished year, which would make its income statement say nothing.
        let closing = call.from == nil ? [] : try await store.closingTransactions()
        let (from, to) = (call.from?.rawValue ?? "", call.to.rawValue)

        var own: [Guid: Money] = [:]
        for transaction in try await store.transactions() {
            let day = transaction.date.prefix(10)
            guard day >= from, day <= to, !closing.contains(transaction.guid) else { continue }
            for split in transaction.splits {
                own[split.accountGuid] = try Self.sum(own[split.accountGuid] ?? .zero, split.value)
            }
        }
        var isComplete = true
        for id in foreign where own[id].map({ $0.num != 0 }) ?? false {
            // Shares that were bought say nothing about a year's income.
            if call.from == nil || kinds[id] == .income || kinds[id] == .expense { isComplete = false }
            own[id] = nil
        }

        func section(_ group: GetStatement.Group, _ kind: Kind) throws -> (lines: [GetStatement.Line], total: Money) {
            func natural(_ money: Money) -> Money { kind.isCreditNormal ? money.negated() : money }
            let members = accounts.filter { kinds[$0.guid] == kind && !foreign.contains($0.guid) }
            let known = Set(members.map(\.guid))
            func parent(_ account: SaldimaBook.Account) -> Guid? { account.parentGuid.flatMap { known.contains($0) ? $0 : nil } }
            var totals: [Guid: Money] = [:], used: Set<Guid> = [], whole = Money.zero
            // Children come after their parents, so going backwards adds them up.
            for account in members.reversed() {
                let balance = own[account.guid] ?? .zero
                whole = try Self.sum(whole, balance)
                let total = try Self.sum(totals[account.guid] ?? .zero, balance)
                totals[account.guid] = total
                if balance.num != 0 { used.insert(account.guid) }
                guard let above = parent(account) else { continue }
                totals[above] = try Self.sum(totals[above] ?? .zero, total)
                if used.contains(account.guid) { used.insert(above) }
            }
            let lines = try members.filter { used.contains($0.guid) }.map { account in
                GetStatement.Line(
                    id: account.guid, parentId: parent(account), name: account.name, placeholder: account.placeholder,
                    balance: try Self.cents(natural(own[account.guid] ?? .zero)),
                    total: try Self.cents(natural(totals[account.guid] ?? .zero)))
            }
            return (lines, natural(whole))
        }

        let currency = try await currency(of: store)
        let income = try section(.income, .income), expenses = try section(.expenses, .expense)
        let earnings = try Self.sum(income.total, expenses.total.negated())
        guard call.from == nil else {
            return .init(
                currency: currency,
                sections: [
                    .init(group: .income, lines: income.lines, total: try Self.cents(income.total)),
                    .init(group: .expenses, lines: expenses.lines, total: try Self.cents(expenses.total)),
                ],
                net: try Self.cents(earnings), complete: isComplete)
        }
        let assets = try section(.assets, .asset), liabilities = try section(.liabilities, .liability)
        let equity = try section(.equity, .equity)
        let owned = try Self.sum(equity.total, earnings)
        return .init(
            currency: currency,
            sections: [
                .init(group: .assets, lines: assets.lines, total: try Self.cents(assets.total)),
                .init(group: .liabilities, lines: liabilities.lines, total: try Self.cents(liabilities.total)),
                .init(group: .equity, lines: equity.lines, total: try Self.cents(owned)),
            ],
            earnings: try Self.cents(earnings), net: try Self.cents(try Self.sum(assets.total, liabilities.total.negated())),
            otherSide: try Self.cents(try Self.sum(liabilities.total, owned)), complete: isComplete)
    }
}
