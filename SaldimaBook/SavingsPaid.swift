// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

extension ReportBook {
    /// What somebody paid into an IRA or an HSA, account by account, with the accounts inside. It came from a bank, cash or a card. Dividends and gains in
    /// it are no payment, what an employer paid in from the wages is no deduction, and moving it from one such account to another is neither.
    public func paidIn(to accounts: Set<Guid>, from: String, to: String) throws -> [Guid: Money] {
        var owners: [Guid: Guid] = [:]
        func walk(_ nodes: [Node], in owner: Guid?) {
            for node in nodes {
                let own = accounts.contains(node.id) ? node.id : owner
                owners[node.id] = own
                walk(node.children, in: own)
            }
        }
        walk(roots, in: nil)
        var paid: [Guid: Money] = [:]
        for one in transactions where !one.voided {
            let day = String(one.date.prefix(10))
            guard day >= from, day <= to else { continue }
            var into: [Guid: Money] = [:], source = Money.zero
            for split in one.splits {
                if let owner = owners[split.accountGuid] {
                    into[owner] = try Money.add(into[owner] ?? .zero, split.value)
                } else if parts[split.accountGuid] == .assets || parts[split.accountGuid] == .liabilities {
                    source = try Money.subtract(source, split.value)
                }
            }
            for (owner, amount) in into.sorted(by: { $0.key.rawValue < $1.key.rawValue }) where amount.num > 0 && source.num > 0 {
                let part = try Money.subtract(amount, source).num > 0 ? source : amount
                source = try Money.subtract(source, part)
                paid[owner] = try Money.add(paid[owner] ?? .zero, part).normalized()
            }
        }
        return paid
    }
}
