// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// GnuCash's Income and GST Statement: what was sold and bought, and the tax on both. It stands on the Transaction
/// Report. Every rule was found by running GnuCash 5.5, and is held by Fixtures/answers/gst.json.
public struct TaxOptions: Equatable, Sendable {
    public enum Form: String, CaseIterable, Sendable {
        case plain
        /// Business Activity Statement.
        case australia
        /// VAT Return.
        case unitedKingdom
    }

    public enum Column: Hashable, Sendable {
        case grossSales, netSales, salesTax, grossPurchases, netPurchases, purchaseTax
        case grossBalance, netBalance, payable
        /// One account of the sales or of the tax on them, and of the purchases or of the tax on them.
        case sale(Guid), purchase(Guid)
        /// "G1", "1A" and "1B" in Australia, "1" to "9" in the UK.
        case box(String)
    }

    /// In the order of their columns.
    public var sales: [Guid]
    public var purchases: [Guid]
    /// Those that are something owed are for sales, the others for purchases.
    public var taxes: [Guid]
    public var form = Form.plain
    /// The British form asks for trade with the EU by itself.
    public var euTaxes: Set<Guid> = []
    public var euGoods: Set<Guid> = []
    public var hasEachSale = false
    public var hasEachPurchase = false
    public var hasEachTax = false
    public var hasGrossBalance = false
    public var hasNetBalance = false
    public var hasPayable = false

    public init(sales: [Guid], purchases: [Guid], taxes: [Guid]) { (self.sales, self.purchases, self.taxes) = (sales, purchases, taxes) }

    /// GnuCash's words in the description of an account.
    public static func isEUTax(_ description: String) -> Bool { description.contains("*EUVAT*") }
    public static func isEUGoods(_ description: String) -> Bool { description.contains("*EUGOODS*") }

    /// As GnuCash starts it.
    public var ledger: LedgerOptions {
        var options = LedgerOptions(accounts: Set(sales).union(purchases))
        (options.first, options.second) = (LedgerOptions.Sort(.date, period: .none), LedgerOptions.Sort(.none))
        options.tax = self
        return options
    }

    func columns(_ isOwed: (Guid) -> Bool) -> [Column] {
        switch form {
        case .australia: return ["G1", "1A", "1B"].map { .box($0) }
        case .unitedKingdom: return (1...9).map { .box(String($0)) }
        case .plain: break
        }
        let forSales = taxes.filter(isOwed), forPurchases = taxes.filter { !isOwed($0) }
        var columns: [Column] = [.grossSales]
        columns += hasEachSale ? sales.map(Column.sale) : [.netSales]
        columns += hasEachTax ? forSales.map(Column.sale) : [.salesTax]
        columns.append(.grossPurchases)
        columns += hasEachPurchase ? purchases.map(Column.purchase) : [.netPurchases]
        columns += hasEachTax ? forPurchases.map(Column.purchase) : [.purchaseTax]
        if hasGrossBalance { columns.append(.grossBalance) }
        if hasNetBalance { columns.append(.netBalance) }
        if hasPayable { columns.append(.payable) }
        return columns
    }

    /// What one transaction says in each column. Nil where it has no side of that kind, which is not the same as nothing.
    /// Other currencies count at the price nearest to its day, whatever other prices are chosen, as in GnuCash.
    func amounts(_ transaction: StoredTransaction, _ columns: [Column], _ units: LedgerUnits, _ isOwed: (Guid) -> Bool) throws -> [Money?] {
        var bySide: [Guid: Money] = [:]
        let day = String(transaction.date.prefix(10))
        for split in transaction.splits {
            let worth = transaction.voided ? units.voided(split) : try units.worth(units.own(split), in: split.accountGuid, on: day)
            bySide[split.accountGuid] = try Money.add(bySide[split.accountGuid] ?? .zero, worth)
        }
        func sum(_ accounts: [Guid]) throws -> Money? {
            let found = accounts.compactMap { bySide[$0] }
            return found.isEmpty ? nil : try found.reduce(.zero, Money.add)
        }
        func difference(_ one: Column, _ other: Column) throws -> Money? {
            let (first, second) = (try amount(one), try amount(other))
            return first == nil && second == nil ? nil : try Money.subtract(first ?? .zero, second ?? .zero)
        }
        let forSales = taxes.filter(isOwed), forPurchases = taxes.filter { !isOwed($0) }
        func amount(_ column: Column) throws -> Money? {
            switch column {
            case .netSales, .box("6"): return try sum(sales)?.negated()
            case .salesTax, .box("1A"), .box("3"): return try sum(forSales)?.negated()
            case .grossSales, .box("G1"): return try sum(sales + forSales)?.negated()
            case .netPurchases, .box("7"): return try sum(purchases)
            case .purchaseTax, .box("1B"): return try sum(forPurchases)
            case .grossPurchases: return try sum(purchases + forPurchases)
            case .grossBalance: return try difference(.grossSales, .grossPurchases)
            case .netBalance: return try difference(.netSales, .netPurchases)
            case .payable: return try difference(.salesTax, .purchaseTax)
            case .sale(let id): return bySide[id]?.negated()
            case .purchase(let id): return bySide[id]
            case .box("1"): return try sum(forSales.filter { !euTaxes.contains($0) })?.negated()
            case .box("2"): return try sum(forSales.filter { euTaxes.contains($0) })?.negated()
            case .box("4"): return try sum(forPurchases.filter { !euTaxes.contains($0) })
            case .box("5"): return try difference(.box("3"), .box("4"))
            case .box("8"): return try sum(sales.filter { euGoods.contains($0) })?.negated()
            case .box("9"): return try sum(purchases.filter { euGoods.contains($0) })
            case .box: return nil
            }
        }
        return try columns.map { try amount($0) }
    }
}

extension ReportBook {
    /// What the amounts of each line of this statement are.
    public func taxColumns(_ options: TaxOptions) -> [TaxOptions.Column] { options.columns { parts[$0]?.isCreditNormal ?? false } }

    func taxAmounts(_ transaction: StoredTransaction, _ options: TaxOptions, _ columns: [TaxOptions.Column], _ units: LedgerUnits) throws -> [Money?] {
        try options.amounts(transaction, columns, units) { parts[$0]?.isCreditNormal ?? false }
    }

    /// GnuCash's General Journal: every transaction once, with all of its sides below it.
    public func journal(
        from: String, to: String, details: [Guid: TransactionDetails], order: @escaping Order = { $0.localizedCompare($1) }
    ) throws -> [LedgerLine] {
        let kept = transactions.filter { transaction in
            (from...to).contains(String(transaction.date.prefix(10))) && !transaction.voided && !transaction.splits.isEmpty
        }
        // As in GnuCash each side is in the unit of its account, and there is a total for each unit.
        let units = LedgerUnits(units, transactions, .nearest, only: nil)
        var lines: [LedgerLine] = [], totals: [CommodityRef?: Sums] = [:]
        for transaction in inRegisterOrder(kept, details, order) {
            let entry = Entry(transaction, transaction.splits[0], details[transaction.guid] ?? TransactionDetails(), amount: .zero)
            var line = try self.line(.entry, entry, .creditAccounts)
            (line.amount, line.shown, line.balance, line.account, line.reconciled, line.memo, line.other) = (nil, nil, nil, nil, nil, "", nil)
            lines.append(line)
            for split in transaction.splits {
                let unit = units.foreign(split.accountGuid), amount = units.own(split)
                try totals[unit, default: Sums()].add(amount, isTurned: false)
                var side = try self.line(.otherSide, Entry(transaction, split, entry.details, amount: amount), .creditAccounts)
                (side.unit, side.isShares) = (unit?.id, unit.map { $0.space != "CURRENCY" } ?? false)
                (side.balance, side.notes) = (nil, "")
                lines.append(side)
            }
        }
        // The book's own currency first, and shares last.
        func rank(_ unit: CommodityRef?) -> (Int, String) { unit.map { ($0.space == "CURRENCY" ? 1 : 2, $0.id) } ?? (0, "") }
        for (unit, sums) in totals.sorted(by: { rank($0.key) < rank($1.key) }) {
            var line = sums.line(.grandTotal)
            (line.unit, line.isShares) = (unit?.id, unit.map { $0.space != "CURRENCY" } ?? false)
            lines.append(line)
        }
        return lines
    }
}
