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

    /// For a bank transaction: expenses first for money out, income for money in.
    public init(_ accounts: [Overview.Account], for item: PendingBankTransaction, search: String = "") {
        let isMoneyIn = AmountText.direction(item.amount) == .positive
        self.init(
            accounts,
            groups: (isMoneyIn ? [Self.income, Self.expenses] : [Self.expenses, Self.income]) + [Self.transfer],
            currency: accounts.first { $0.id == item.accountId }?.currency, except: item.accountId, search: search, anyCurrency: true)
    }

    /// What a receipt was for. Equipment, say, is not an expense.
    public static func spending(_ book: Overview, search: String = "", anyCurrency: Bool = false) -> CategoryList {
        CategoryList(
            book.accounts, groups: [expenses, (say("Something you own or owe"), ["ASSET", "LIABILITY"])],
            currency: book.book.currency, except: nil, search: search, anyCurrency: anyCurrency)
    }

    /// What a receipt was paid from.
    public static func paying(_ book: Overview, search: String = "", anyCurrency: Bool = false) -> CategoryList {
        CategoryList(
            book.accounts,
            groups: [
                (say("Cards"), ["CREDIT"]), (say("Bank and cash"), ["BANK", "CASH"]),
                (say("Other"), ["ASSET", "LIABILITY", "EQUITY"]),
            ],
            currency: book.book.currency, except: nil, search: search, anyCurrency: anyCurrency)
    }

    /// What an income was for.
    static func earning(_ book: Overview, search: String, anyCurrency: Bool = false) -> CategoryList {
        CategoryList(
            book.accounts, groups: [income, (say("Something you own or owe"), ["ASSET", "LIABILITY", "EQUITY"])],
            currency: book.book.currency, except: nil, search: search, anyCurrency: anyCurrency)
    }

    /// Where an income went.
    static func receiving(_ book: Overview, search: String, anyCurrency: Bool = false) -> CategoryList {
        CategoryList(
            book.accounts,
            groups: [
                (say("Bank and cash"), ["BANK", "CASH"]), (say("Cards"), ["CREDIT"]), (say("Other"), ["ASSET", "LIABILITY", "EQUITY"]),
            ],
            currency: book.book.currency, except: nil, search: search, anyCurrency: anyCurrency)
    }

    /// Where the income and the expenses of a year go when it is closed.
    static func equity(_ book: Overview, search: String) -> CategoryList {
        CategoryList(book.accounts, groups: [(say("Equity"), ["EQUITY"])], currency: book.book.currency, except: nil, search: search, anyCurrency: true)
    }

    /// What somebody owns, such as what was written off of it.
    static func owned(_ book: Overview, search: String) -> CategoryList {
        CategoryList(book.accounts, groups: [(say("Something you own"), ["ASSET"])], currency: book.book.currency, except: nil, search: search)
    }

    static func costs(_ book: Overview, search: String) -> CategoryList {
        CategoryList(book.accounts, groups: [expenses], currency: book.book.currency, except: nil, search: search)
    }

    /// Every account there is, the ones with money in them first.
    static func everything(_ book: Overview, except: Guid?, search: String, anyCurrency: Bool = false, shares: Bool = false) -> CategoryList {
        let groups: [Group] = [
            (say("Bank and cash"), ["BANK", "CASH"]), (say("Cards"), ["CREDIT"]), (say("Other"), ["ASSET", "LIABILITY", "EQUITY", "PAYABLE", "RECEIVABLE"]), expenses, income,
        ]
        return CategoryList(
            book.accounts, groups: shares ? groups + [holdings] : groups, currency: book.book.currency, except: except, search: search, anyCurrency: anyCurrency, shares: shares)
    }

    init(_ sections: [Section]) { self.sections = sections }

    init(nothing: Void) { sections = [] }

    private typealias Group = (title: String, types: Set<String>)
    private static let expenses: Group = (say("Expenses"), ["EXPENSE"])
    private static let income: Group = (say("Income"), ["INCOME"])
    private static let holdings: Group = (say("Shares and funds"), ["STOCK", "MUTUAL"])
    private static let transfer: Group = (
        say("Transfer to another account"),
        ["ASSET", "BANK", "CASH", "CREDIT", "EQUITY", "LIABILITY", "PAYABLE", "RECEIVABLE", "STOCK", "MUTUAL"])

    private init(
        _ accounts: [Overview.Account], groups: [Group], currency: String?, except: Guid?, search: String, anyCurrency: Bool = false, shares: Bool = false
    ) {
        let words = search.split(whereSeparator: \.isWhitespace)
        let usable = accounts.filter { account in
            !account.hidden && !account.placeholder && account.id != except
                && (currency == nil || account.currency == currency || anyCurrency && account.isShares != true || shares && account.isShares == true)
                && words.allSatisfy { account.path.localizedStandardContains($0) }
        }
        sections = groups.map { group in
            Section(title: group.title, rows: usable.filter { group.types.contains($0.type) }.map { account in
                let above = account.path.split(separator: ":").dropLast()
                // "Expenses" under the heading "Expenses" says nothing.
                let place = above.count > 1 ? above.dropFirst().joined(separator: " \u{203A} ") : nil
                let unit = anyCurrency && account.currency != currency ? account.currency : nil
                let parts = [place, unit].compactMap(\.self)
                return Row(id: account.id, name: account.name, place: parts.isEmpty ? nil : parts.joined(separator: " \u{B7} "))
            })
        }.filter { !$0.rows.isEmpty }
    }
}
