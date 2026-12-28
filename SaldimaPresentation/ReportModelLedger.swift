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
        case .otherAccount: say("Other account")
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
        func text(_ amount: Amount?) -> String { amount.map { AmountText.text($0, currency: reply.currency) } ?? "" }
        var rows: [Row] = []
        func add(_ title: String, _ depth: Int, _ amount: Amount?, heading: Bool = false, total: Bool = false) {
            rows.append(Row(id: rows.count, title: title, depth: depth, amounts: [text(amount)], account: nil, isHeading: heading, isTotal: total))
        }
        for row in reply.summary?.rows ?? [] {
            add(row.group.map { name(of: $0, in: reply) } ?? say("Total"), 0, row.total, total: true)
            for (column, amount) in zip(reply.summary?.columns ?? [], row.amounts) where amount != nil { add(name(of: column, in: reply), 1, amount) }
            if let average = row.average { add(say("Average"), 1, average) }
        }
        let columns = ledger.columns, levels = [ledger.first, ledger.second].filter(\.makesGroups).count
        for line in shownLines(reply) {
            switch line.kind {
            case .heading(let level, let group):
                add(name(of: group, in: reply), level, nil, heading: true)
                if columns.contains(.balance), let balance = line.balance { rows[rows.count - 1].balance = say("Before: \(text(balance))") }
            case .total(let level, let group):
                add(say("Total \(name(of: group, in: reply))"), level, line.shown, total: true)
                rows[rows.count - 1].detail = turnover(line, reply)
            case .grandTotal:
                add(say("Total"), 0, line.shown, total: true)
                rows[rows.count - 1].detail = turnover(line, reply)
            case .entry, .otherSide:
                let isEntry = line.kind == .entry, description = isEntry && columns.contains(.description) ? line.description : ""
                var details: [String] = []
                if isEntry, columns.contains(.day), let day = line.day { details.append(when.fullDay(day)) }
                if isEntry, columns.contains(.number) { details.append(line.number) }
                details.append(memo(line))
                if columns.contains(.account), isEntry { details.append(name(of: line.account, in: reply)) }
                if columns.contains(.otherAccount), isEntry, !ledger.hasOtherSides { details.append(other(line, in: reply)) }
                if isEntry, columns.contains(.entered), let day = line.entered { details.append(say("Entered \(when.fullDay(day))")) }
                if columns.contains(.reconciled), let day = line.reconciled { details.append(say("Reconciled \(when.fullDay(day))")) }
                if line.isVoided { details.append(say("Voided")) }
                if isEntry, columns.contains(.running), let running = line.runningGrand { details.append(say("Running total \(text(running))")) }
                details.removeAll(where: \.isEmpty)
                let title = isEntry ? description.isEmpty ? details.isEmpty ? "" : details.removeFirst() : description : name(of: line.account, in: reply)
                add(title, isEntry ? levels : levels + 1, line.shown)
                rows[rows.count - 1].detail = details.joined(separator: " \u{B7} ")
                if columns.contains(.balance), isEntry { rows[rows.count - 1].balance = text(line.balance) }
                if isEntry, let id = line.transaction, let day = line.day {
                    rows[rows.count - 1].transaction = TransactionHeader(
                        id: id, title: line.description, amount: text(line.shown), date: day, currency: reply.currency, isVoided: line.isVoided, hasReceipt: false)
                }
            }
        }
        return rows
    }

    /// GnuCash's reconciliation report adds up what came in and what went out.
    private func turnover(_ line: RunLedger.Line, _ reply: RunLedger.Reply) -> String {
        guard report == .reconciliationReport, let (came, went) = line.moneyIn.flatMap({ one in line.moneyOut.map { (one, $0) } }) else { return "" }
        return [
            say("Money in") + ": " + AmountText.text(came, currency: reply.currency), say("Money out") + ": " + AmountText.text(went, currency: reply.currency),
        ].joined(separator: " \u{B7} ")
    }

    // MARK: As a table

    private struct Column {
        let title: String
        var isAmount = false
        let cell: (RunLedger.Line) -> String
    }

    private func tableColumns(_ reply: RunLedger.Reply, day: @escaping (Day) -> String, _ text: @escaping (Amount?) -> String) -> [Column] {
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
        if chosen.contains(.memo) || chosen.contains(.notes) { columns.append(Column(title: Self.name(of: chosen.contains(.memo) ? LedgerChoices.Column.memo : .notes)) { self.memo($0) }) }
        if chosen.contains(.account) || ledger.hasOtherSides { columns.append(Column(title: Self.name(of: LedgerChoices.Column.account)) { self.name(of: $0.account, in: reply) }) }
        if !ledger.hasOtherSides { add(.otherAccount) { self.other($0, in: reply) } }
        // The names of groups need a place.
        if columns.isEmpty { columns.append(Column(title: "") { _ in "" }) }
        if ledger.hasDebitAndCredit {
            func side(_ line: RunLedger.Line, isIn: Bool) -> String {
                if report == .reconciliationReport, let money = isIn ? line.moneyIn : line.moneyOut { return text(money) }
                guard let amount = line.amount, (AmountText.direction(amount) == .positive) == isIn else { return "" }
                return text(isIn ? amount : Amount(String(amount.rawValue.drop { $0 == "-" })))
            }
            columns.append(Column(title: report == .reconciliationReport ? say("Money in") : say("Debit"), isAmount: true) { side($0, isIn: true) })
            columns.append(Column(title: report == .reconciliationReport ? say("Money out") : say("Credit"), isAmount: true) { side($0, isIn: false) })
        } else {
            columns.append(Column(title: say("Amount"), isAmount: true) { text($0.shown) })
        }
        if chosen.contains(.balance) { columns.append(Column(title: Self.name(of: LedgerChoices.Column.balance), isAmount: true) { text($0.balance) }) }
        if chosen.contains(.running) {
            if ledger.first.makesGroups || ledger.second.makesGroups { columns.append(Column(title: say("Running subtotal"), isAmount: true) { text($0.runningGroup) }) }
            columns.append(Column(title: Self.name(of: LedgerChoices.Column.running), isAmount: true) { text($0.runningGrand) })
        }
        return columns
    }

    private func title(_ line: RunLedger.Line, _ reply: RunLedger.Reply) -> String {
        switch line.kind {
        case .heading(_, let group): name(of: group, in: reply)
        case .total(_, let group): say("Total \(name(of: group, in: reply))")
        case .grandTotal: say("Total")
        case .entry, .otherSide: ""
        }
    }

    func ledgerCsv(_ reply: RunLedger.Reply) -> String {
        // Days as in the file, which every spreadsheet knows.
        let columns = tableColumns(reply, day: { $0.rawValue }) { $0?.rawValue ?? "" }
        let head = [Self.field(say("Group"))] + columns.map { Self.field($0.title) }
        let lines = shownLines(reply).map { line in [Self.field(title(line, reply))] + columns.map { $0.isAmount ? $0.cell(line) : Self.field($0.cell(line)) } }
        return ([head] + lines).map { $0.joined(separator: ",") }.joined(separator: "\n") + "\n"
    }

    func ledgerTables(_ reply: RunLedger.Reply, start: String) -> String {
        func text(_ amount: Amount?) -> String { amount.map { AmountText.text($0, currency: reply.currency) } ?? "" }
        func cells(_ texts: [String], _ tag: String) -> String { texts.map { "<\(tag) class=\"n\">\(PrintedPage.safe($0))</\(tag)>" }.joined() }
        var page = ""
        if let summary = reply.summary {
            let hasAverage = summary.rows.contains { $0.average != nil }
            page += "<table><tr><th></th>" + cells(summary.columns.map { name(of: $0, in: reply) } + [say("Total")] + (hasAverage ? [say("Average")] : []), "th") + "</tr>"
            for row in summary.rows {
                let title = row.group.map { name(of: $0, in: reply) } ?? say("Total")
                page += "<tr\(row.group == nil ? " class=\"t\"" : "")><td>\(PrintedPage.safe(title))</td>"
                    + cells(row.amounts.map(text) + [text(row.total)] + (hasAverage ? [text(row.average)] : []), "td") + "</tr>"
            }
            page += "</table><p></p>"
        }
        let columns = tableColumns(reply, day: when.fullDay, text), words = columns.prefix { !$0.isAmount }.count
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
