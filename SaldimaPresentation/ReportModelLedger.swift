// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaClient
import SaldimaCore

/// A report that lists transactions: on the screen one line with its details below, on paper and in a spreadsheet a table.
extension ReportModel {
    public static func name(of key: LedgerChoices.Key) -> String {
        switch key {
        case .none: say("None")
        case .account: say("Account")
        case .accountCode: say("Account code")
        case .date: say("Date")
        case .reconciledDay: say("Day of reconciling")
        case .state: say("State", about: "reconciled or not")
        case .register: say("As in the register")
        case .otherAccount: say("Other account")
        case .otherAccountCode: say("Code of the other account")
        case .amount: say("Amount")
        case .description: say("Description")
        case .number: say("Number")
        case .memo: say("Memo")
        case .notes: say("Notes")
        }
    }

    public static func name(of period: LedgerChoices.Period) -> String {
        switch period {
        case .none: say("None")
        case .day: say("Day")
        case .week: say("Week")
        case .month: say("Month")
        case .quarter: say("Quarter")
        case .year: say("Year")
        }
    }

    public static func name(of column: LedgerChoices.Column) -> String {
        switch column {
        case .day: say("Date")
        case .entered: say("Day of entry")
        case .reconciled: say("Day of reconciling")
        case .number: say("Number")
        case .description: say("Description")
        case .memo: say("Memo")
        case .notes: say("Notes")
        case .account: say("Account")
        case .accountCode: say("Account code")
        case .otherAccount: say("Other account")
        case .otherAccountCode: say("Code of the other account")
        case .invoice: say("Invoice")
        case .shares: say("Shares, or other currency")
        case .price: say("Price of one")
        case .balance: say("Balance")
        case .running: say("Running total")
        }
    }

    public static func name(of state: LedgerChoices.State?) -> String {
        switch state {
        case .open: say("Not reconciled")
        case .cleared: say("Cleared")
        case .reconciled: say("Reconciled")
        case nil: say("Voided")
        }
    }

    public static func name(of form: LedgerChoices.TaxForm) -> String {
        switch form {
        case .plain: say("Sales, purchases and tax")
        case .australia: say("Australia: Business Activity Statement")
        case .unitedKingdom: say("United Kingdom: VAT Return")
        }
    }

    public static func name(of detail: LedgerChoices.TaxDetail) -> String {
        switch detail {
        case .eachSale: say("Each sales account by itself")
        case .eachPurchase: say("Each purchase account by itself")
        case .eachTax: say("Each tax account by itself")
        case .grossBalance: say("Sales less purchases, with tax")
        case .netBalance: say("Sales less purchases, without tax")
        case .payable: say("Tax to pay")
        }
    }

    /// The boxes of the forms, which are in English.
    private static let boxes = [
        "G1": "G1 Total sales with GST", "1A": "1A GST on sales", "1B": "1B GST on purchases", "1": "Box 1 VAT on sales",
        "2": "Box 2 VAT on goods from the EU", "3": "Box 3 Total VAT due", "4": "Box 4 VAT reclaimed on purchases", "5": "Box 5 VAT to pay",
        "6": "Box 6 Total sales without VAT", "7": "Box 7 Total purchases without VAT", "8": "Box 8 Goods to the EU", "9": "Box 9 Goods from the EU",
    ]

    private func name(of column: RunLedger.TaxColumn, in reply: RunLedger.Reply) -> String {
        switch column {
        case .grossSales: say("Sales with tax")
        case .netSales: say("Sales without tax")
        case .salesTax: say("Tax on sales")
        case .grossPurchases: say("Purchases with tax")
        case .netPurchases: say("Purchases without tax")
        case .purchaseTax: say("Tax on purchases")
        case .grossBalance: say("Balance with tax")
        case .netBalance: say("Balance without tax")
        case .payable: say("Tax to pay")
        case .account(let id): name(of: id, in: reply)
        case .box(let box): Self.boxes[box] ?? box
        }
    }

    private func name(of account: Guid?, in reply: RunLedger.Reply) -> String {
        guard let account, let known = reply.accounts[account] else { return "" }
        let name = ledger.hasFullNames ? known.path : known.name
        return ledger.hasCodes && !known.code.isEmpty ? known.code + " " + name : name
    }

    private func name(of group: RunLedger.Group, in reply: RunLedger.Reply) -> String {
        switch group {
        case .account(let id): name(of: id, in: reply)
        case .split: say("Several accounts")
        case .state(let state): Self.name(of: state)
        case .text(let text): text.isEmpty ? say("None") : text
        case .period(let period, let from, let to):
            switch period {
            case .none, .day: when.fullDay(from)
            case .month: when.month(of: from)
            case .year: String(from.rawValue.prefix(4))
            case .week, .quarter: say("\(when.fullDay(from)) to \(when.fullDay(to))")
            }
        }
    }

    private func other(_ line: RunLedger.Line, in reply: RunLedger.Reply) -> String {
        line.hasSeveralOthers ? say("Several accounts") : name(of: line.otherAccount, in: reply)
    }

    private func code(_ account: Guid?, _ reply: RunLedger.Reply) -> String { account.flatMap { reply.accounts[$0]?.code } ?? "" }
    private func invoice(_ line: RunLedger.Line, _ reply: RunLedger.Reply) -> String { line.transaction.flatMap { reply.invoices[$0] } ?? "" }
    private func price(_ line: RunLedger.Line) -> String { line.price.map { AmountText.typed($0) + " " + (line.priceCurrency ?? "") } ?? "" }

    /// The memo, or the notes where there is none.
    private func memo(_ line: RunLedger.Line) -> String {
        let memo = ledger.columns.contains(.memo) ? line.memo : ""
        return memo.isEmpty && ledger.columns.contains(.notes) ? line.notes : memo
    }

    private func shownLines(_ reply: RunLedger.Reply) -> [RunLedger.Line] {
        reply.lines.filter { line in
            switch line.kind {
            case .heading, .entry, .otherSide: !ledger.hasOnlyTotals
            case .grandTotal: ledger.hasGrandTotal
            case .total: true
            }
        }
    }

    // MARK: On the screen

    func ledgerRows(_ reply: RunLedger.Reply) -> [Row] {
        /// The journal has lines in other units.
        var unit = reply.currency
        func text(_ amount: Amount?) -> String { amount.map { AmountText.text($0, currency: unit) } ?? "" }
        var rows: [Row] = []
        func add(_ title: String, _ depth: Int, _ amount: Amount?, heading: Bool = false, total: Bool = false) {
            rows.append(Row(id: rows.count, title: title, depth: depth, amounts: [text(amount)], account: nil, isHeading: heading, isTotal: total))
        }
        for summary in reply.summaries {
            unit = summary.unit ?? reply.currency
            for row in summary.rows {
                add(row.group.map { name(of: $0, in: reply) } ?? say("Total"), 0, row.total, total: true)
                for (column, amount) in zip(summary.columns, row.amounts) where amount != nil { add(name(of: column, in: reply), 1, amount) }
                if let average = row.average { add(say("Average"), 1, average) }
            }
        }
        let names = reply.columns.map { name(of: $0, in: reply) }
        func parts(_ line: RunLedger.Line) -> [Part] { zip(names, line.columns).compactMap { name, amount in amount.map { Part(title: name, amount: text($0)) } } }
        /// A tax statement has its own amounts.
        func own(_ line: RunLedger.Line) -> Amount? { report == .taxStatement || line.kind == .grandTotal && report == .generalJournal ? nil : line.shown }
        let columns = ledger.columns, levels = [ledger.first, ledger.second].filter(\.makesGroups).count
        for line in shownLines(reply) {
            unit = line.own == nil ? line.unit ?? reply.currency : reply.currency
            switch line.kind {
            case .heading(let level, let group):
                add(name(of: group, in: reply), level, nil, heading: true)
                if ledger.hasDescriptions, case .account(let id) = group, let about = reply.accounts[id]?.description { rows[rows.count - 1].detail = about }
                if columns.contains(.balance), let balance = line.balance { rows[rows.count - 1].balance = say("Before: \(text(balance))") }
            case .total(let level, let group):
                add(say("Total \(name(of: group, in: reply))"), level, own(line), total: true)
                rows[rows.count - 1].parts = parts(line)
                rows[rows.count - 1].detail = turnover(line, reply)
            case .grandTotal:
                add(say("Total"), 0, own(line), total: true)
                rows[rows.count - 1].parts = parts(line)
                rows[rows.count - 1].detail = turnover(line, reply)
            case .entry, .otherSide:
                let isEntry = line.kind == .entry, description = isEntry && columns.contains(.description) ? line.description : ""
                var details: [String] = []
                if isEntry, columns.contains(.day), let day = line.day { details.append(when.fullDay(day)) }
                if isEntry, columns.contains(.number) { details.append(line.number) }
                details.append(memo(line))
                if columns.contains(.invoice), isEntry { details.append(invoice(line, reply)) }
                if columns.contains(.accountCode), isEntry { details.append(code(line.account, reply)) }
                if columns.contains(.account), isEntry { details.append(name(of: line.account, in: reply)) }
                if columns.contains(.otherAccountCode), isEntry, !ledger.hasOtherSides { details.append(code(line.otherAccount, reply)) }
                if columns.contains(.otherAccount), isEntry, !ledger.hasOtherSides { details.append(other(line, in: reply)) }
                if let count = line.count.map({ AmountText.typed($0) }) {
                    let price = price(line), hasCount = columns.contains(.shares), hasPrice = columns.contains(.price) && !price.isEmpty
                    if hasCount || hasPrice { details.append(hasCount && hasPrice ? say("\(count) at \(price)") : hasPrice ? say("At \(price)", about: "a price") : count) }
                }
                if let own = line.own, let unit = line.unit { details.append(AmountText.text(own, currency: unit)) }
                if isEntry, columns.contains(.entered), let day = line.entered { details.append(say("Entered \(when.fullDay(day))")) }
                if columns.contains(.reconciled), let day = line.reconciled { details.append(say("Reconciled \(when.fullDay(day))")) }
                if line.isVoided { details.append(say("Voided")) }
                if isEntry, columns.contains(.running), let running = line.runningGrand { details.append(say("Running total \(text(running))")) }
                details.removeAll(where: \.isEmpty)
                let title = isEntry ? description.isEmpty ? details.isEmpty ? "" : details.removeFirst() : description : name(of: line.account, in: reply)
                add(title, isEntry ? levels : levels + 1, own(line))
                rows[rows.count - 1].parts = parts(line)
                rows[rows.count - 1].detail = details.joined(separator: " \u{B7} ")
                if columns.contains(.balance), isEntry { rows[rows.count - 1].balance = text(line.balance) }
                if isEntry, let id = line.transaction, let day = line.day {
                    rows[rows.count - 1].transaction = TransactionHeader(
                        id: id, title: line.description, amount: text(own(line)), date: day, currency: reply.currency, isVoided: line.isVoided, hasReceipt: false)
                }
            }
        }
        return rows
    }

    /// These add up what came in and what went out.
    private var hasTurnover: Bool { report == .reconciliationReport || report == .generalJournal || report == .register }
    private var sides: (came: String, went: String) { report == .reconciliationReport ? (say("Money in"), say("Money out")) : (say("Debit"), say("Credit")) }

    private func turnover(_ line: RunLedger.Line, _ reply: RunLedger.Reply) -> String {
        guard hasTurnover, let (came, went) = line.moneyIn.flatMap({ one in line.moneyOut.map { (one, $0) } }) else { return "" }
        return [
            sides.came + ": " + AmountText.text(came, currency: line.unit ?? reply.currency), sides.went + ": " + AmountText.text(went, currency: line.unit ?? reply.currency),
        ].joined(separator: " \u{B7} ")
    }

    // MARK: As a table

    private struct Column {
        let title: String
        var isAmount = false
        let cell: (RunLedger.Line) -> String
    }

    private func tableColumns(_ reply: RunLedger.Reply, day: @escaping (Day) -> String, _ write: @escaping (Amount?, String) -> String) -> [Column] {
        func text(_ amount: Amount?, _ line: RunLedger.Line) -> String { write(amount, line.own == nil ? line.unit ?? reply.currency : reply.currency) }
        let chosen = ledger.columns
        var columns: [Column] = []
        func add(_ column: LedgerChoices.Column, _ cell: @escaping (RunLedger.Line) -> String) {
            if chosen.contains(column) { columns.append(Column(title: Self.name(of: column), cell: cell)) }
        }
        func entry(_ text: @escaping (RunLedger.Line) -> String) -> (RunLedger.Line) -> String { { $0.kind == .entry ? text($0) : "" } }
        add(.day, entry { $0.day.map(day) ?? "" })
        add(.entered, entry { $0.entered.map(day) ?? "" })
        add(.reconciled) { $0.reconciled.map(day) ?? "" }
        add(.number, entry { $0.number })
        add(.description, entry { $0.description })
        add(.invoice, entry { self.invoice($0, reply) })
        if chosen.contains(.memo) || chosen.contains(.notes) { columns.append(Column(title: Self.name(of: chosen.contains(.memo) ? LedgerChoices.Column.memo : .notes)) { self.memo($0) }) }
        if chosen.contains(.account) || ledger.hasOtherSides { columns.append(Column(title: Self.name(of: LedgerChoices.Column.account)) { self.name(of: $0.account, in: reply) }) }
        add(.accountCode) { self.code($0.account, reply) }
        if !ledger.hasOtherSides {
            add(.otherAccount) { self.other($0, in: reply) }
            add(.otherAccountCode) { self.code($0.otherAccount, reply) }
        }
        add(.shares) { $0.count.map { AmountText.typed($0) } ?? "" }
        add(.price) { self.price($0) }
        // The names of groups need a place.
        if columns.isEmpty { columns.append(Column(title: "") { _ in "" }) }
        if report == .taxStatement {
            for (index, column) in reply.columns.enumerated() {
                columns.append(Column(title: name(of: column, in: reply), isAmount: true) { index < $0.columns.count ? text($0.columns[index], $0) : "" })
            }
            return columns
        }
        if ledger.hasDebitAndCredit {
            func side(_ line: RunLedger.Line, isIn: Bool) -> String {
                if hasTurnover, let money = isIn ? line.moneyIn : line.moneyOut { return text(money, line) }
                let isSide = line.kind == .entry || line.kind == .otherSide
                guard let amount = line.amount, (AmountText.direction(amount) == .positive || isSide && AmountText.direction(amount) == .zero) == isIn else { return "" }
                return text(isIn ? amount : Amount(String(amount.rawValue.drop { $0 == "-" })), line)
            }
            columns.append(Column(title: sides.came, isAmount: true) { side($0, isIn: true) })
            columns.append(Column(title: sides.went, isAmount: true) { side($0, isIn: false) })
        } else {
            columns.append(Column(title: say("Amount"), isAmount: true) { text($0.shown, $0) })
        }
        if chosen.contains(.balance) { columns.append(Column(title: Self.name(of: LedgerChoices.Column.balance), isAmount: true) { text($0.balance, $0) }) }
        if chosen.contains(.running) {
            if ledger.first.makesGroups || ledger.second.makesGroups { columns.append(Column(title: say("Running subtotal"), isAmount: true) { text($0.runningGroup, $0) }) }
            columns.append(Column(title: Self.name(of: LedgerChoices.Column.running), isAmount: true) { text($0.runningGrand, $0) })
        }
        return columns
    }

    private func title(_ line: RunLedger.Line, _ reply: RunLedger.Reply) -> String {
        switch line.kind {
        case .heading(_, let group):
            if ledger.hasDescriptions, case .account(let id) = group, let about = reply.accounts[id]?.description, !about.isEmpty { name(of: group, in: reply) + " \u{B7} " + about } else { name(of: group, in: reply) }
        case .total(_, let group): say("Total \(name(of: group, in: reply))")
        case .grandTotal: say("Total")
        case .entry, .otherSide: ""
        }
    }

    func ledgerCsv(_ reply: RunLedger.Reply) -> String {
        // Days as in the file, which every spreadsheet knows.
        var columns = tableColumns(reply, day: { $0.rawValue }) { amount, _ in amount?.rawValue ?? "" }
        // Numbers alone would not say what they are.
        if reply.lines.contains(where: { $0.unit != nil && $0.own == nil }) { columns.append(Column(title: say("Currency")) { line in line.kind == .entry && self.report == .generalJournal ? "" : line.unit ?? reply.currency }) }
        let head = [Self.field(say("Group"))] + columns.map { Self.field($0.title) }
        let lines = shownLines(reply).map { line in [Self.field(title(line, reply))] + columns.map { $0.isAmount ? $0.cell(line) : Self.field($0.cell(line)) } }
        return ([head] + lines).map { $0.joined(separator: ",") }.joined(separator: "\n") + "\n"
    }

    func ledgerTables(_ reply: RunLedger.Reply, start: String) -> String {
        func cells(_ texts: [String], _ tag: String) -> String { texts.map { "<\(tag) class=\"n\">\(PrintedPage.safe($0))</\(tag)>" }.joined() }
        var page = ""
        for summary in reply.summaries {
            func text(_ amount: Amount?) -> String { amount.map { AmountText.text($0, currency: summary.unit ?? reply.currency) } ?? "" }
            let hasAverage = summary.rows.contains { $0.average != nil }
            page += "<table><tr><th></th>" + cells(summary.columns.map { name(of: $0, in: reply) } + [say("Total")] + (hasAverage ? [say("Average")] : []), "th") + "</tr>"
            for row in summary.rows {
                let title = row.group.map { name(of: $0, in: reply) } ?? say("Total")
                page += "<tr\(row.group == nil ? " class=\"t\"" : "")><td>\(PrintedPage.safe(title))</td>"
                    + cells(row.amounts.map(text) + [text(row.total)] + (hasAverage ? [text(row.average)] : []), "td") + "</tr>"
            }
            page += "</table><p></p>"
        }
        let columns = tableColumns(reply, day: when.fullDay) { amount, unit in amount.map { AmountText.text($0, currency: unit) } ?? "" }, words = columns.prefix { !$0.isAmount }.count
        page += "<table><tr>" + columns.map { "<th\($0.isAmount ? " class=\"n\"" : "")>\(PrintedPage.safe($0.title))</th>" }.joined() + "</tr>"
        for line in shownLines(reply) {
            let isGroup = line.kind != .entry && line.kind != .otherSide
            var style = "", first = "", rest = columns[...]
            if isGroup {
                var level = 0
                switch line.kind {
                case .heading(let own, _): (style, level) = (" class=\"h\"", own)
                case .total(let own, _): (style, level) = (" class=\"t\"", own)
                default: style = " class=\"t\""
                }
                first = "<td colspan=\"\(max(words, 1))\" style=\"padding-\(start): \(level * 14)pt\">\(PrintedPage.safe(title(line, reply)))</td>"
                rest = columns.dropFirst(words)
            }
            page += "<tr\(style)>\(first)" + rest.map { "<td\($0.isAmount ? " class=\"n\"" : "")>\(PrintedPage.safe($0.cell(line)))</td>" }.joined() + "</tr>"
        }
        return page + "</table>"
    }
}
