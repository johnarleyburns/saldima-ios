// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaClient
import SaldimaCore

public struct AccountRow: Equatable, Identifiable, Sendable {
    public enum Branch: Sendable {
        case none, open, closed
    }

    public let id: Guid
    public let name: String
    /// How far below the top it sits; the main groups are 0.
    public let depth: Int
    /// With everything below it.
    public let amount: String
    public let note: String?
    /// Whether there are accounts below it, and whether they show.
    public let branch: Branch
    /// Only groups others: it has no transactions of its own to look at.
    public let isGroup: Bool
    public let color: AccountColor?

    /// For VoiceOver: a minus sign on its own is easily missed.
    public var spoken: String {
        let said = AmountText.spoken(amount)
        return [name, note, said].compactMap(\.self).joined(separator: ", ")
    }
}

extension String {
    fileprivate var nonEmpty: String? { isEmpty ? nil : self }
}

/// The server's flat list as a tree that opens and closes.
public struct AccountTree: Equatable, Sendable {
    /// What shows now, from top to bottom.
    public let rows: [AccountRow]
    /// Whether showing hidden and unused accounts would add anything.
    public let leavesSomeOut: Bool
    /// Every account that has others below it, shown or not.
    public let branches: [Guid]

    /// The main groups start open and everything below them closed. `turned`
    /// holds the ones that are the other way round.
    public init(_ accounts: [Overview.Account], showsAll: Bool, turned: Set<Guid> = []) {
        let usual = Self.usual(accounts)
        leavesSomeOut = usual.count != accounts.count
        let listed = showsAll ? accounts : usual
        let known = Set(listed.map(\.id))
        let parents = Set(listed.compactMap(\.parentId)).intersection(known)
        branches = listed.map(\.id).filter(parents.contains)

        var place: [Guid: (depth: Int, showsBelow: Bool)] = [:]
        rows = listed.compactMap { account in
            // One whose parent is missing still has to be shown somewhere.
            let above = account.parentId.flatMap { place[$0] } ?? (depth: -1, showsBelow: true)
            let depth = above.depth + 1
            let isOpen = Self.startsOpen(depth) != turned.contains(account.id)
            place[account.id] = (depth, above.showsBelow && isOpen)
            guard above.showsBelow else { return nil }
            let branch: AccountRow.Branch = !parents.contains(account.id) ? .none : isOpen ? .open : .closed
            return Self.row(account, depth: depth, branch: branch)
        }
    }

    /// Whether it would show if everything above it were open.
    public func shows(_ account: Guid, among accounts: [Overview.Account]) -> Bool { Self.usual(accounts).contains { $0.id == account } }

    static func startsOpen(_ depth: Int) -> Bool { depth == 0 }

    /// What to turn so that every branch is open, or every one closed.
    static func turned(_ accounts: [Overview.Account], toShow open: Bool) -> Set<Guid> {
        let known = Set(accounts.map(\.id))
        return Set(accounts.filter { account in
            let isTop = account.parentId.map { !known.contains($0) } ?? true
            return startsOpen(isTop ? 0 : 1) != open
        }.map(\.id))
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

    private static func row(
        _ account: Overview.Account, depth: Int, branch: AccountRow.Branch
    ) -> AccountRow {
        let isDebt = ["LIABILITY", "CREDIT", "PAYABLE"].contains(account.type)
        let direction = AmountText.direction(account.total, negated: account.creditNormal)
        let note: String? = switch direction {
        case .positive where isDebt: say("You owe")
        case .negative where isDebt: say("In your favor")
        default: nil
        }
        return AccountRow(
            id: account.id,
            name: account.name,
            depth: depth,
            amount: AmountText.text(
                account.total, currency: account.currency, negated: account.creditNormal,
                sign: isDebt ? .none : .negativeOnly
            ),
            note: [note, account.limit.map { $0 == .above ? say("Above your limit") : say("Below your limit") }].compactMap(\.self).joined(separator: ", ").nonEmpty,
            branch: branch,
            isGroup: account.placeholder,
            color: account.color
        )
    }
}
