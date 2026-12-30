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
        let accounts = all.map(\.account), tax = call.report == .taxStatement ? try await self.tax(choices, accounts, store) : nil
        // Money that comes and goes. The general ledger and the journal have everything.
        let usual = accounts.filter { call.report == .generalLedger || call.report == .generalJournal || ReportPart.isMoney($0.accountType) }
        let chosen = choices.accounts ?? Set(usual.map(\.guid))
        var options = tax?.ledger ?? (call.report == .register ? .register(chosen) : LedgerOptions(accounts: chosen))
        (options.first, options.second) = (Self.sort(choices.first), Self.sort(choices.second))
        (options.accountSearch, options.search) = (Self.search(choices.accountSearch), Self.search(choices.search))
        (options.with, options.without, options.state, options.hasOtherSides) = (choices.with, choices.without, choices.state?.rawValue, choices.hasOtherSides)
        options.day = .init(rawValue: choices.day.rawValue) ?? .posted
        options.signs = .init(rawValue: choices.signs.rawValue) ?? .creditAccounts
        options.voids = .init(rawValue: choices.voids.rawValue) ?? .without
        options.closing = .init(rawValue: choices.closing.rawValue) ?? .without
        options.keepsUnits = choices.keepsUnits && book.hasOtherUnits && call.report != .taxStatement && call.report != .generalJournal

        // One account in euros is listed in euros.
        let only = call.report == .taxStatement || call.report == .generalJournal || options.keepsUnits ? nil : book.onlyUnit(of: options.accounts)
        options.prices = Self.source(choices.prices)
        let details = try await store.transactionDetails(in: options.hasOtherSides ? Set(all.map(\.account.guid)) : options.accounts)
        let lines: [LedgerLine]
        var summaries: [RunLedger.Summary] = []
        do {
            lines = call.report == .generalJournal
                ? try book.journal(from: from, to: to, details: details) : try book.ledger(from: from, to: to, options, details: details)
            if choices.hasSummary {
                var units: [String?] = []
                for line in lines where line.kind == .grandTotal && !units.contains(line.unit) { units.append(line.unit) }
                for unit in units {
                    let own = lines.filter { $0.unit == unit }, coins = own.first?.isShares == true ? 10_000 : Money.parts(of: unit ?? only?.code ?? currency)
                    guard let summary = try book.ledgerSummary(of: own, options, cents: own.first?.isShares == true ? 10_000 : 100) else { continue }
                    summaries.append(try Self.summary(summary, coins, unit))
                }
            }
        } catch ReportError.badPattern {
            throw Self.invalid(say("The words to look for are not a valid pattern."))
        }
        let names = Dictionary(uniqueKeysWithValues: all.map {
            ($0.account.guid, RunLedger.AccountName(name: $0.account.name, path: $0.path, code: $0.account.code, description: $0.account.description))
        })
        var reply = RunLedger.Reply(
            currency: only?.code ?? currency, lines: try lines.map { try Self.line($0, only?.isCurrency == false ? 10_000 : Money.parts(of: only?.code ?? currency)) }, summaries: summaries,
            columns: tax.map { book.taxColumns($0).map(Self.column) } ?? [], accounts: names,
            complete: try call.report == .generalJournal ? true : call.report == .taxStatement ? !book.lacksPrices(on: to, .nearest) : only != nil || options.keepsUnits || !book.lacksPrices(on: to, options.prices),
            hasPrices: book.hasOtherUnits && only == nil && call.report != .taxStatement && call.report != .generalJournal)
        if choices.columns.contains(.invoice) {
            for document in try await store.documents() { if let entry = document.transaction { reply.invoices[entry] = document.number } }
        }
        return reply
    }

    private func tax(_ choices: LedgerChoices, _ accounts: [Account], _ store: BookStore) async throws -> TaxOptions {
        func chosen(_ ids: Set<Guid>?, _ isUsual: (Account) -> Bool) -> [Guid] {
            accounts.filter { account in ids.map { $0.contains(account.guid) } ?? isUsual(account) }.map(\.guid)
        }
        let taxed = Set(try await store.taxTables().flatMap(\.entries).map(\.accountGuid))
        var tax = TaxOptions(
            sales: chosen(choices.sales) { $0.accountType == "INCOME" }, purchases: chosen(choices.purchases) { $0.accountType == "EXPENSE" },
            taxes: chosen(choices.taxes) { taxed.contains($0.guid) })
        tax.form = .init(rawValue: choices.taxForm.rawValue) ?? .plain
        tax.euTaxes = Set(accounts.filter { TaxOptions.isEUTax($0.description) }.map(\.guid))
        tax.euGoods = Set(accounts.filter { TaxOptions.isEUGoods($0.description) }.map(\.guid))
        let details = choices.taxDetails
        (tax.hasEachSale, tax.hasEachPurchase, tax.hasEachTax) = (details.contains(.eachSale), details.contains(.eachPurchase), details.contains(.eachTax))
        (tax.hasGrossBalance, tax.hasNetBalance, tax.hasPayable) = (details.contains(.grossBalance), details.contains(.netBalance), details.contains(.payable))
        return tax
    }

    private static func column(_ column: TaxOptions.Column) -> RunLedger.TaxColumn {
        switch column {
        case .grossSales: .grossSales
        case .netSales: .netSales
        case .salesTax: .salesTax
        case .grossPurchases: .grossPurchases
        case .netPurchases: .netPurchases
        case .purchaseTax: .purchaseTax
        case .grossBalance: .grossBalance
        case .netBalance: .netBalance
        case .payable: .payable
        case .sale(let id), .purchase(let id): .account(id)
        case .box(let box): .box(box)
        }
    }

    static func withPaths(_ accounts: [Account], _ above: String = "") -> [(account: Account, path: String)] {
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

    private static func line(_ line: LedgerLine, _ fraction: Int64) throws -> RunLedger.Line {
        // Shares need more places than money does.
        func cents(_ amount: Money) throws -> Amount { try decimal(amount, line.isShares ? 10_000 : line.unit.map { Money.parts(of: $0) } ?? fraction) }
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
        new.unit = line.unit
        if let own = line.own { (new.own, new.unit) = (try decimal(own.amount, own.isCurrency ? Money.parts(of: own.unit) : 10_000), own.unit) }
        new.columns = try line.columns.map { try $0.map(cents) }
        new.count = try line.count.map { try shortened($0, atLeast: 0) }
        new.price = try line.price.map { try shortened($0, atLeast: 2) }
        new.priceCurrency = line.priceCurrency
        return new
    }

    /// "131.0625", with no more places than it needs.
    static func shortened(_ money: Money, atLeast places: Int) throws -> String {
        var text = try money.formatted(fraction: 1_000_000)
        while text.hasSuffix("0"), let point = text.firstIndex(of: "."), text.distance(from: point, to: text.endIndex) - 1 > places { text.removeLast() }
        return text.hasSuffix(".") ? String(text.dropLast()) : text
    }

    private static func summary(_ summary: LedgerSummary, _ fraction: Int64, _ unit: String?) throws -> RunLedger.Summary {
        func cents(_ amount: Money) throws -> Amount { try decimal(amount, fraction) }
        var rows = try summary.rows.map { row in
            RunLedger.Summary.Row(
                group: try group(row.group), amounts: try row.amounts.map { try $0.map(cents) }, total: try cents(row.total), average: try row.average.map(cents))
        }
        rows.append(.init(group: nil, amounts: try summary.sums.map(cents), total: try cents(summary.total), average: try summary.average.map(cents)))
        return .init(columns: try summary.columns.map(group), rows: rows, unit: unit)
    }
}
