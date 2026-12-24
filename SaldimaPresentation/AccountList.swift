// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaClient
import SaldimaCore

public struct AccountRow: Equatable, Identifiable, Sendable {
    public let id: Guid
    public let name: String
    /// How far below its section it sits; the first level is 0.
    public let depth: Int
    public let amount: String
    public let note: String?
    /// How current it is, for an account kept against a bank.
    public let dates: String?

    /// For VoiceOver: a minus sign on its own is easily missed.
    public var spoken: String {
        let said = amount.hasPrefix("\u{2212}") ? "minus \(amount.dropFirst())" : amount
        return [name, note, said, dates].compactMap(\.self).joined(separator: ", ")
    }
}

public struct AccountSection: Equatable, Identifiable, Sendable {
    public let id: Guid
    public let title: String
    public let rows: [AccountRow]
}

/// Turns the server's flat list into the sections on the Accounts screen.
public struct AccountList: Equatable, Sendable {
    public let sections: [AccountSection]
    /// Whether "Show all" would add anything.
    public let leavesSomeOut: Bool

    public init(
        _ accounts: [Overview.Account], showsAll: Bool,
        dates: (Overview.Account) -> String? = { _ in nil }
    ) {
        let everything = Self.sections(accounts, dates)
        let usual = Self.sections(Self.usual(accounts), dates)
        sections = showsAll ? everything : usual
        leavesSomeOut = everything != usual
    }

    /// Without hidden accounts and all below them, and without income and
    /// expense accounts nothing ever happened in.
    private static func usual(_ accounts: [Overview.Account]) -> [Overview.Account] {
        var leftOut = Set<Guid>()
        return accounts.filter { account in
            let isUnused = ["INCOME", "EXPENSE"].contains(account.type)
                && AmountText.direction(account.total) == .zero
                && AmountText.direction(account.balance) == .zero
            // A total of zero can still be two busy accounts that cancel out.
                && !accounts.contains { $0.parentId == account.id && AmountText.direction($0.total) != .zero }
            let isBelowHidden = account.parentId.map(leftOut.contains) ?? false
            if account.hidden || isBelowHidden { leftOut.insert(account.id) }
            return !account.hidden && !isBelowHidden && !isUnused
        }
    }

    private static func sections(
        _ accounts: [Overview.Account], _ dates: (Overview.Account) -> String?
    ) -> [AccountSection] {
        var place: [Guid: (section: Int, depth: Int)] = [:]
        var found: [(top: Overview.Account, below: [AccountRow])] = []
        for account in accounts {
            // One whose parent is missing still has to be shown somewhere.
            if let parent = account.parentId.flatMap({ place[$0] }) {
                found[parent.section].below.append(
                    row(account, depth: parent.depth, showing: account.total, dates: dates(account)))
                place[account.id] = (parent.section, parent.depth + 1)
            } else {
                place[account.id] = (found.count, 0)
                found.append((account, []))
            }
        }
        return found.compactMap { top, below in
            // Money kept directly in "Expenses" must not vanish into a heading.
            let isAlone = below.isEmpty && !["INCOME", "EXPENSE", "EQUITY"].contains(top.type)
            let holdsMoney = AmountText.direction(top.balance) != .zero
            let own = isAlone || holdsMoney ? [row(top, depth: 0, showing: top.balance, dates: dates(top))] : []
            let rows = own + below
            return rows.isEmpty ? nil : AccountSection(id: top.id, title: top.name, rows: rows)
        }
    }

    private static func row(
        _ account: Overview.Account, depth: Int, showing amount: Amount, dates: String?
    ) -> AccountRow {
        let isDebt = ["LIABILITY", "CREDIT", "PAYABLE"].contains(account.type)
        let direction = AmountText.direction(amount, negated: account.creditNormal)
        var notes: [String] = []
        if isDebt, direction == .positive { notes.append("You owe") }
        if isDebt, direction == .negative { notes.append("In your favor") }
        if account.bankLinked { notes.append("Bank linked") }
        return AccountRow(
            id: account.id,
            name: account.name,
            depth: depth,
            amount: AmountText.text(
                amount, currency: account.currency, negated: account.creditNormal,
                sign: isDebt ? .none : .negativeOnly
            ),
            note: notes.isEmpty ? nil : notes.joined(separator: " \u{B7} "),
            dates: dates
        )
    }
}
