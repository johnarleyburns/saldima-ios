// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// Everything between the business and one customer, vendor or employee, or about one job, in a time.
public struct PartyReport: Equatable, Sendable {
    public struct Line: Equatable, Sendable {
        public enum Kind: Equatable, Sendable { case document, creditNote, payment }

        public struct Part: Equatable, Sendable {
            public let number: String
            public let amount: Money
        }

        public let kind: Kind
        public let day: String
        public let due: String?
        /// The number of the invoice, or of the check.
        public let number: String
        public let text: String
        /// Without the tax. Only of a document.
        public let net: Money?
        public let tax: Money?
        /// More is owed after it. A payment is negative.
        public let amount: Money
        public let balance: Money
        public let transaction: Guid
        public let document: Guid?
        /// The numbers of what a payment was for.
        public var paid: [String] { parts.map(\.number) }
        /// And how much of it each of them got.
        public let parts: [Part]
        /// Nothing of the document is open any more, today.
        public let isSettled: Bool
    }

    /// What was owed before the first day.
    public let before: Money
    public let lines: [Line]
    public let net: Money, tax: Money
    /// What the documents came to, and what was taken off.
    public let raised: Money, lowered: Money
    /// Owed at the end of the last day. Negative when it was paid ahead.
    public let balance: Money

    /// How old what is open at the end of the last day is.
    public struct Ages: Equatable, Sendable {
        /// Paid, but for nothing yet. Not positive.
        public let ahead: Money
        public let notDue: Money
        /// Up to 30, 60 and 90 days, and more.
        public let late: [Money]
    }

    public let ages: Ages
}

/// What each customer brought in.
public struct CustomerSummary: Equatable, Sendable {
    public struct Row: Equatable, Sendable {
        /// Nil for what has no customer.
        public let customer: Guid?
        public let name: String
        public let isActive: Bool
        public let sales: Money
        public let costs: Money
        public let profit: Money
        /// Hundredths of the sales, or nil without any.
        public let markup: Int?
    }

    public let rows: [Row]
    public let total: Row
}

extension BookStore {
    public func currency(ofParty party: Guid) throws -> String {
        guard let document else { throw BookStoreError.cannotOpen }
        let partner = document.jobs().first { $0.id == party }?.partner ?? party
        return BusinessKind.allCases.lazy.flatMap(document.owners).first { $0.guid == partner }?.currency ?? document.currency()?.code ?? "USD"
    }

    /// Its age is counted from the due day, or from the day of posting, when `isAgedByPosting`. GnuCash calls what is due
    /// today late, and what is 30 days late more than that. With `hasEdgesOfGnuCash` it is the same here, for the tests.
    public func partyReport(
        on party: Guid, isJob: Bool = false, from: String, to: String, isAgedByPosting: Bool = false, hasEdgesOfGnuCash: Bool = false
    ) throws -> PartyReport {
        // One that was once billed in another currency is reported on in the one that it has.
        let code = try currency(ofParty: party)
        let documents = try documents().filter { $0.currency == code && $0.posted != nil && $0.transaction != nil && (isJob ? $0.job == party : $0.partner == party) }
        var all: [Guid: StoredTransaction] = [:]
        for one in try transactions() { all[one.guid] = one }

        // What each payment took off, and from which documents.
        var paid: [Guid: (amount: Money, parts: [PartyReport.Line.Part])] = [:]
        for one in documents {
            for payment in one.payments {
                let old = paid[payment.id] ?? (.zero, [])
                paid[payment.id] = (try Money.add(old.amount, payment.amount), old.parts + [.init(number: one.number, amount: payment.amount.normalized())])
            }
        }
        var ahead: [(day: String, amount: Money)] = [], holders = Set(documents.compactMap(\.account))
        if !isJob {
            for part in try paidAhead(by: party) where part.currency == code {
                ahead.append((part.day, part.amount))
                holders.insert(part.account)
                let old = paid[part.transaction] ?? (.zero, [])
                paid[part.transaction] = (try Money.add(old.amount, part.amount), old.parts)
            }
        }

        typealias Draft = (transaction: StoredTransaction, document: BusinessDocument?, amount: Money, parts: [PartyReport.Line.Part])
        var drafts: [Guid: Draft] = [:]
        for one in documents {
            guard let id = one.transaction, let transaction = all[id] else { continue }
            drafts[id] = (transaction, one, try Money.subtract(one.total ?? .zero, one.card), [])
        }
        // A credit note that was set against an invoice moves nothing.
        for (id, payment) in paid where drafts[id] == nil && payment.amount.num != 0 {
            guard let transaction = all[id] else { continue }
            drafts[id] = (transaction, nil, payment.amount.negated(), payment.parts)
        }
        let details = try transactionDetails(in: Set(drafts.values.flatMap { $0.transaction.splits.map(\.accountGuid) }))
        let ordered = drafts.values.sorted { one, other in
            let days = (one.transaction.date.prefix(10), other.transaction.date.prefix(10))
            if days.0 != days.1 { return days.0 < days.1 }
            let numbers = (details[one.transaction.guid]?.number ?? "", details[other.transaction.guid]?.number ?? "")
            let result = ReportBook.compare(number: numbers.0, numbers.1)
            if result != .orderedSame { return result == .orderedAscending }
            let entered = (details[one.transaction.guid]?.entered ?? "", details[other.transaction.guid]?.entered ?? "")
            return entered.0 == entered.1 ? one.transaction.guid.rawValue < other.transaction.guid.rawValue : entered.0 < entered.1
        }

        var before = Money.zero, balance = Money.zero, lines: [PartyReport.Line] = []
        var net = Money.zero, tax = Money.zero, raised = Money.zero, lowered = Money.zero
        for one in ordered {
            let day = String(one.transaction.date.prefix(10))
            guard day <= to else { continue }
            balance = try Money.add(balance, one.amount)
            guard day >= from else {
                before = balance
                continue
            }
            let nets = try one.document?.worked.map { try $0.nets.reduce(.zero, Money.add).normalized() }
            let taxes = try one.document?.worked.map { try $0.taxes.map(\.amount).reduce(.zero, Money.add).normalized() }
            net = try Money.add(net, nets ?? .zero)
            tax = try Money.add(tax, taxes ?? .zero)
            if one.amount.num > 0 { raised = try Money.add(raised, one.amount) } else { lowered = try Money.add(lowered, one.amount.negated()) }
            var memos: [String] = []
            for side in one.transaction.splits where holders.contains(side.accountGuid) && !side.memo.isEmpty && !memos.contains(side.memo) { memos.append(side.memo) }
            lines.append(.init(
                kind: one.document.map { $0.isCreditNote ? .creditNote : .document } ?? .payment, day: day, due: one.document?.due.map { String($0.prefix(10)) },
                number: one.document?.number ?? details[one.transaction.guid]?.number ?? "", text: memos.joined(separator: ", "), net: nets, tax: taxes,
                amount: one.amount.normalized(), balance: balance.normalized(), transaction: one.transaction.guid, document: one.document?.id,
                parts: one.parts.sorted { $0.number < $1.number }, isSettled: one.document?.open.num == 0))
        }
        return PartyReport(
            before: before.normalized(), lines: lines, net: net.normalized(), tax: tax.normalized(), raised: raised.normalized(), lowered: lowered.normalized(),
            balance: balance.normalized(), ages: try Self.ages(documents, ahead, until: to, byPosting: isAgedByPosting, hasEdgesOfGnuCash))
    }

    static func ages(
        _ documents: [BusinessDocument], _ ahead: [(day: String, amount: Money)], until last: String, byPosting: Bool, _ hasEdgesOfGnuCash: Bool
    ) throws -> PartyReport.Ages {
        var early = try ahead.filter { $0.day.prefix(10) <= last }.map(\.amount).reduce(.zero, Money.add).negated()
        var notDue = Money.zero, late = [Money](repeating: .zero, count: 4)
        for one in documents {
            let paid = try one.payments.filter { $0.day.prefix(10) <= last }.map(\.amount).reduce(.zero, Money.add)
            guard let posted = one.posted?.prefix(10), posted <= last else {
                early = try Money.subtract(early, paid)
                continue
            }
            let open = try Money.subtract(Money.subtract(one.total ?? .zero, one.card), paid)
            let day = byPosting ? String(posted) : one.due.map { String($0.prefix(10)) } ?? String(posted)
            guard hasEdgesOfGnuCash ? day <= last : day < last else {
                notDue = try Money.add(notDue, open)
                continue
            }
            let index = min(3, (ReportBook.daysApart(day, last) - (hasEdgesOfGnuCash ? 0 : 1)) / 30)
            late[index] = try Money.add(late[index], open)
        }
        return .init(ahead: early.normalized(), notDue: notDue.normalized(), late: late.map { $0.normalized() })
    }

    /// Sales and costs by customer: what the income and expense accounts have in the transactions of their invoices. Nil is all of them.
    public func customerSummary(from: String, to: String, incomes: Set<Guid>? = nil, costs: Set<Guid>? = nil, showsInactive: Bool = false, showsUnused: Bool = false) throws -> CustomerSummary {
        let book = try reportBook()
        let owners = Dictionary(try documents().filter { $0.kind == .invoice }.compactMap { one in one.transaction.map { ($0, one.partner) } }, uniquingKeysWith: { first, _ in first })
        var sums: [Guid?: (sales: Money, costs: Money)] = [:]
        let customers = try partners(.invoice), shown = Set(customers.filter { showsInactive || $0.fields.isActive }.map(\.id))
        let units = LedgerUnits(book.units, book.transactions, .nearest, only: nil)
        for transaction in book.transactions where transaction.date.prefix(10) >= from && transaction.date.prefix(10) <= to && !book.isMarkedClosing(transaction.guid) {
            let owner = owners[transaction.guid].flatMap { shown.contains($0) ? $0 : nil }
            for side in transaction.splits {
                guard let part = book.parts[side.accountGuid], part == .income || part == .expenses,
                    (part == .income ? incomes : costs)?.contains(side.accountGuid) ?? true else { continue }
                let value = try units.worth(units.own(side), in: side.accountGuid, on: String(transaction.date.prefix(10)))
                var sum = sums[owner] ?? (.zero, .zero)
                if part == .income { sum.sales = try Money.subtract(sum.sales, value) } else { sum.costs = try Money.add(sum.costs, value) }
                sums[owner] = sum
            }
        }
        func row(_ customer: Partner?, _ sum: (sales: Money, costs: Money)) throws -> CustomerSummary.Row {
            let profit = try Money.subtract(sum.sales, sum.costs).normalized()
            var markup: Int?
            if sum.sales.num != 0 {
                let exact = try Money.multiply(Money.multiply(profit, Money(num: 100, denom: 1)), Money(num: sum.sales.num < 0 ? -sum.sales.denom : sum.sales.denom, denom: Int64(sum.sales.num.magnitude)))
                markup = Int(try exact.rounded(toFraction: 1).num)
            }
            return .init(
                customer: customer?.id, name: customer?.fields.name ?? "", isActive: customer?.fields.isActive ?? true, sales: sum.sales.normalized(),
                costs: sum.costs.normalized(), profit: profit, markup: markup)
        }
        func isUsed(_ sum: (sales: Money, costs: Money)?) -> Bool { sum.map { $0.sales.num != 0 || $0.costs.num != 0 } ?? false }
        var rows = try customers.filter { shown.contains($0.id) && (showsUnused || isUsed(sums[$0.id])) }.map { try row($0, sums[$0.id] ?? (.zero, .zero)) }
        if let rest = sums[nil], isUsed(rest) { rows.append(try row(nil, rest)) }
        let total = try sums.values.reduce((sales: Money.zero, costs: Money.zero)) { (try Money.add($0.sales, $1.sales), try Money.add($0.costs, $1.costs)) }
        return CustomerSummary(rows: rows, total: try row(nil, total))
    }
}
