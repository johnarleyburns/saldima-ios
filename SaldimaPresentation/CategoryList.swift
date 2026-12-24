// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaClient
import SaldimaCore

/// The accounts one bank transaction can go to, likeliest kind first.
public struct CategoryList: Equatable, Sendable {
    public struct Row: Equatable, Identifiable, Sendable {
        public let id: Guid
        public let name: String
        /// What it sits under, when that says more than the section does.
        public let place: String?
    }

    public struct Section: Equatable, Identifiable, Sendable {
        public let title: String
        public let rows: [Row]

        public var id: String { title }
    }

    public let sections: [Section]

    public init(_ accounts: [Overview.Account], for item: PendingBankTransaction, search: String = "") {
        let bank = accounts.first { $0.id == item.accountId }
        let words = search.split(whereSeparator: \.isWhitespace)
        let usable = accounts.filter { account in
            !account.hidden && !account.placeholder && account.id != item.accountId
                && (bank == nil || account.currency == bank?.currency)
                && words.allSatisfy { account.path.localizedStandardContains($0) }
        }
        func section(_ title: String, _ isIncluded: (String) -> Bool) -> Section {
            Section(title: title, rows: usable.filter { isIncluded($0.type) }.map { account in
                let above = account.path.split(separator: ":").dropLast()
                // "Expenses" under the heading "Expenses" says nothing.
                return Row(
                    id: account.id, name: account.name,
                    place: above.count > 1 ? above.dropFirst().joined(separator: " \u{203A} ") : nil)
            })
        }
        let spending = section("Expenses") { $0 == "EXPENSE" }
        let earning = section("Income") { $0 == "INCOME" }
        let transfer = section("Transfer to another account") { !["EXPENSE", "INCOME"].contains($0) }
        let isMoneyIn = AmountText.direction(item.amount) == .positive
        sections = (isMoneyIn ? [earning, spending, transfer] : [spending, earning, transfer])
            .filter { !$0.rows.isEmpty }
    }
}
