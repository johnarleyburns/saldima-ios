// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore

/// Every cell that GnuCash 5.5 drew for `ledger-desktop.gnucash`, from scripts/ledger-answers.py.
@Suite("Reports of transactions")
struct LedgerReportTests {
    enum Choice: Decodable, Hashable {
        case yes(Bool), text(String), names([String])

        init(from decoder: any Decoder) throws {
            let one = try decoder.singleValueContainer()
            self = if let flag = try? one.decode(Bool.self) { .yes(flag) } else if let names = try? one.decode([String].self) {
                .names(names)
            } else { .text(try one.decode(String.self)) }
        }
    }

    struct Case: Decodable {
        let report: String
        let options: [String: Choice]
        let table: [[String]]
        let rows: [[String]]

        func text(_ key: String) -> String? { if case .text(let text) = options[key] { text } else { nil } }
        func flag(_ key: String, _ usual: Bool) -> Bool { if case .yes(let flag) = options[key] { flag } else { usual } }
        func names(_ key: String) -> [String]? { if case .names(let names) = options[key] { names } else { nil } }
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    /// The words that GnuCash has for all of this, in the places where it puts them.
    private struct Page {
        let one: Case
        let options: LedgerOptions
        let paths: [Guid: String], codes: [Guid: String], types: [Guid: String]
        let ids: [String: Guid]

        var isLedger: Bool { one.report == "General Ledger" }
        var isReconciliation: Bool { one.report == "Reconciliation Report" }

        init(_ one: Case, accounts: [Account], paths: [Guid: String], codes: [Guid: String]) {
            var types: [Guid: String] = [:]
            func walk(_ accounts: [Account]) { for account in accounts { types[account.guid] = account.accountType; walk(account.children) } }
            walk(accounts)
            let ids = Dictionary(uniqueKeysWithValues: paths.map { (String($1.split(separator: ".").last ?? ""), $0) })
            func chosen(_ key: String) -> Set<Guid> { Set((one.names(key) ?? []).compactMap { ids[$0] }) }
            let keys: [String: LedgerOptions.Key] = [
                "account-name": .account, "account-code": .accountCode, "date": .date, "reconciled-date": .reconciledDay, "reconciled-status": .state,
                "register-order": .register, "corresponding-acc-name": .otherAccount, "corresponding-acc-code": .otherAccountCode, "amount": .amount,
                "description": .description, "number": .number, "memo": .memo, "notes": .notes, "none": .none,
            ]
            let periods: [String: LedgerOptions.Period] = ["none": .none, "daily": .day, "weekly": .week, "monthly": .month, "quarterly": .quarter, "yearly": .year]
            let accounts = chosen("Accounts/Accounts")
            var options = switch one.report {
            case "General Ledger": LedgerOptions.generalLedger(accounts)
            case "Reconciliation Report": LedgerOptions.reconciliation(accounts)
            default: LedgerOptions.transactions(accounts)
            }
            func sort(_ sort: inout LedgerOptions.Sort, _ name: String) {
                if let key = one.text("Sorting/\(name) Key") { sort.key = keys[key] ?? .none }
                sort.isDescending = one.text("Sorting/\(name) Sort Order") == "descend"
                sort.hasSubtotals = one.flag("Sorting/\(name) Subtotal", sort.hasSubtotals)
                if let period = one.text("Sorting/\(name) Subtotal for Date Key") { sort.period = periods[period] ?? .none }
            }
            sort(&options.first, "Primary")
            sort(&options.second, "Secondary")
            func search(_ search: inout LedgerOptions.Search, _ text: String, _ pattern: String) {
                search.text = one.text("Filter/\(text)") ?? ""
                search.excludes = one.flag("Filter/\(text) excludes matched strings", false)
                search.ignoresCase = one.flag("Filter/\(text) is case insensitive", false)
                search.isRegularExpression = one.flag("Filter/Use regular expressions for \(pattern)", false)
            }
            search(&options.accountSearch, "Account Name Filter", "account name filter")
            search(&options.search, "Transaction Filter", "transaction filter")
            switch one.text("Accounts/Filter Type") {
            case "include": options.with = chosen("Accounts/Filter By…")
            case "exclude": options.without = chosen("Accounts/Filter By…")
            default: break
            }
            options.state = one.text("Filter/Reconciled Status").flatMap { ["unreconciled": "n", "cleared": "c", "reconciled": "y"][$0] }
            options.voids = ["void-only": .only, "both": .with][one.text("Filter/Void Transactions") ?? ""] ?? .without
            options.closing = ["closing-only": .only, "include-both": .with][one.text("Filter/Closing transactions") ?? ""] ?? .without
            if let day = one.text("General/Date Filter") { options.day = day == "entered" ? .entered : .reconciled }
            options.signs = ["income-expense": .incomeAndExpenses][one.text("Display/Sign Reverses") ?? ""] ?? .creditAccounts
            options.hasOtherSides = one.text("Display/Detail Level") == "multi-line"
            options.prices = ["pricedb-before": .before, "pricedb-latest": .latest, "average-cost": .averageCost, "weighted-average": .weighted][one.text("Currency/Price Source") ?? ""] ?? .nearest
            (self.one, self.options, self.paths, self.codes, self.types, self.ids) = (one, options, paths, codes, types, ids)
        }

        /// "\u{20AC}" for a page that is all in euros.
        var sign = "$"

        func dollars(_ money: Money?) throws -> String {
            guard let money else { return "" }
            let text = try money.formatted(fraction: 100), isNegative = text.hasPrefix("-"), parts = (isNegative ? text.dropFirst() : text[...]).split(separator: ".")
            var whole = String(parts[0]), groups: [String] = []
            while whole.count > 3 {
                groups.insert(String(whole.suffix(3)), at: 0)
                whole.removeLast(3)
            }
            return (isNegative ? "-" : "") + sign + ([whole] + groups).joined(separator: ",") + "." + parts[1]
        }

        func day(_ day: String?) -> String {
            guard let day, day.count == 10 else { return "" }
            return "\(day.dropFirst(5).prefix(2))/\(day.suffix(2))/\(day.dropFirst(2).prefix(2))"
        }

        func name(_ id: Guid, code: Bool, full: Bool) -> String {
            let path = paths[id] ?? "", name = full ? path : String(path.split(separator: ".").last ?? "")
            return (code ? (codes[id] ?? "") + " " : "") + name
        }

        func words(_ group: LedgerLine.Group) -> String {
            switch group {
            case .account(let id): return name(id, code: one.flag("Sorting/Show Account Code", isLedger), full: one.flag("Sorting/Show Full Account Name", false))
            case .split: return "Split Transaction"
            case .state(let state): return ["y": "Reconciled", "c": "Cleared", "n": "Unreconciled", "v": "Voided"][state] ?? state
            case .text(let text): return text
            case .period(let period, let from, let to):
                let year = String(from.prefix(4)), month = Int(from.dropFirst(5).prefix(2)) ?? 1
                switch period {
                case .none, .day: return day(from)
                case .week: return "\(day(from)) to \(day(to))"
                case .month:
                    let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
                    return "\(months[month - 1]) \(year)"
                case .quarter: return "Q\((month + 2) / 3) \(year)"
                case .year: return year
                }
            }
        }

        func draw(_ lines: [LedgerLine]) throws -> [[String]] {
            guard !lines.isEmpty else { return [] }
            let levels = [options.first, options.second].filter(\.makesGroups).count
            func shows(_ key: String, _ usual: Bool) -> Bool { one.flag("Display/\(key)", usual) }
            var columns: [(title: String, cell: (LedgerLine) throws -> String)] = []
            func isEntry(_ line: LedgerLine) -> Bool { line.kind == .entry }
            if shows("Date", true) { columns.append(("Date", { isEntry($0) ? day($0.day) : "" })) }
            if shows("Date Entered", false) { columns.append(("Date Entered", { isEntry($0) ? day($0.entered) : "" })) }
            if shows("Reconciled Date", isReconciliation) { columns.append(("Reconciled Date", { day($0.reconciled) })) }
            if shows("Num", !isLedger) { columns.append(("Num", { isEntry($0) ? $0.number : "" })) }
            if shows("Description", true) { columns.append(("Description", { isEntry($0) ? $0.description : "" })) }
            if shows("Memo", !isLedger && !isReconciliation) {
                let hasNotes = shows("Notes", true)
                columns.append((hasNotes ? "Memo/Notes" : "Memo", { $0.memo.isEmpty && hasNotes ? $0.notes : $0.memo }))
            }
            if shows("Account Name", false) || shows("Account Code", false) {
                let (hasName, hasCode, isFull) = (shows("Account Name", false), shows("Account Code", false), shows("Use Full Account Name", true))
                columns.append(("Account", { line in
                    line.account.map { hasName ? name($0, code: hasCode, full: isFull) : codes[$0] ?? "" } ?? ""
                }))
            }
            let (hasOther, hasOtherCode) = (shows("Other Account Name", !isLedger), shows("Other Account Code", false))
            if hasOther || hasOtherCode, !options.hasOtherSides {
                let isFull = shows("Use Full Other Account Name", false)
                columns.append(("Transfer from/to", { line in
                    switch line.other {
                    case .split: "Split Transaction"
                    case .account(let id): hasOther ? name(id, code: hasOtherCode, full: isFull) : codes[id] ?? ""
                    case nil: ""
                    }
                }))
            }
            let isSingle = one.text("Display/Amount") == "single"
            if isSingle {
                columns.append(("Amount", { line in
                    // GnuCash's totals keep the sign of the book.
                    switch line.kind {
                    case .total, .grandTotal: try dollars(line.amount)
                    default: try dollars(line.shown)
                    }
                }))
            } else {
                func side(_ line: LedgerLine, isIn: Bool) throws -> String {
                    if isReconciliation, let money = isIn ? line.moneyIn : line.moneyOut { return money.num == 0 ? "" : try dollars(money) }
                    // A side that is worth nothing came in, but a total of nothing stands on the right.
                    let isSide = line.kind == .entry || line.kind == .otherSide
                    guard let money = line.amount, (isSide && money.num == 0 || money.num > 0) == isIn else { return "" }
                    return try dollars(isIn ? money : money.negated())
                }
                columns.append((isReconciliation ? "Funds In" : "Debit", { try side($0, isIn: true) }))
                columns.append((isReconciliation ? "Funds Out" : "Credit", { try side($0, isIn: false) }))
            }
            if shows("Account Balance", isLedger) { columns.append((options.carriesBalance ? "Running Balance" : "Account Balance", { try dollars($0.balance) })) }
            let running = one.text("Display/Running Totals")
            if running == "all" || running == "sub" {
                if levels > 1 { columns.append(("Running Secondary Subtotal", { try dollars($0.runningInner) })) }
                if levels > 0 { columns.append((!options.first.makesGroups ? "Running Secondary Subtotal" : levels > 1 ? "Running Primary Subtotal" : "Running Subtotal", { try dollars($0.runningOuter) })) }
            }
            if running == "all" || running == "grand" { columns.append((levels > 0 ? "Running Grand Total" : "Running Total", { try dollars($0.runningGrand) })) }

            let hasBalance = shows("Account Balance", isLedger)
            var rows = [Array(repeating: "", count: levels) + columns.map(\.title)]
            for line in lines {
                var cells = Array(repeating: "", count: levels) + (try columns.map { try $0.cell(line) })
                switch line.kind {
                case .entry, .otherSide: break
                case .heading(let level, let group):
                    cells[level] = words(group) + (line.balance != nil && hasBalance ? ": Balance b/f" : "")
                    if one.flag("Sorting/Show Informal Debit/Credit Headers", false), !isSingle, case .account(let id) = group, let first = columns.firstIndex(where: { $0.title == "Debit" }) {
                        let key = [options.first, options.second].filter(\.makesGroups)[level].key
                        if key == .account || key == .accountCode {
                            let names = [
                                "BANK": ["Deposit", "Withdrawal"], "CASH": ["Receive", "Spend"], "ASSET": ["Increase", "Decrease"], "CREDIT": ["Payment", "Charge"],
                                "LIABILITY": ["Decrease", "Increase"], "EQUITY": ["Decrease", "Increase"], "INCOME": ["Charge", "Income"], "EXPENSE": ["Expense", "Rebate"],
                            ][types[id] ?? ""] ?? []
                            cells.replaceSubrange(levels + first..<levels + first + 2, with: names)
                        }
                    }
                case .total(let level, let group): cells[level + 1] = "Total For " + words(group).trimmingCharacters(in: .whitespaces)
                case .grandTotal:
                    if !one.flag("Display/Grand Total", !isLedger) { continue }
                    cells[0] = "Grand Total"
                }
                cells = cells.map { $0.trimmingCharacters(in: .whitespaces) }
                if cells.contains(where: { !$0.isEmpty }) { rows.append(cells) }
            }
            return rows
        }

        func draw(_ summary: LedgerSummary) throws -> [[String]] {
            let hasColumns = summary.columns.count > 1
            var rows = [[""] + summary.columns.map(words) + ["Total"] + (hasColumns ? ["Average"] : [])]
            for row in summary.rows { rows.append([words(row.group)] + (try (row.amounts + [row.total] + (hasColumns ? [row.average] : [])).map(dollars))) }
            // Without the grand total, GnuCash leaves only the corner empty.
            let hasTotal = one.flag("Display/Grand Total", true)
            if hasTotal || !summary.columns.isEmpty {
                let corner = try hasTotal ? ([summary.total] + (hasColumns ? [summary.average] : [])).map(dollars) : Array(repeating: "", count: hasColumns ? 2 : 1)
                rows.append(["Total"] + (try summary.sums.map(dollars)) + corner)
            }
            rows = rows.map { $0.map { $0.trimmingCharacters(in: .whitespaces) } }
            return rows
        }
    }

    @Test("each cell is what GnuCash draws, with every option")
    func pages() async throws {
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/ledger.json")))
        #expect(cases.count > 300)
        let store = try BookStore(url: Self.root.appendingPathComponent("Fixtures/books/ledger-desktop.gnucash"))
        let book = try await store.reportBook(), accounts = try await store.accounts()
        let details = try await store.transactionDetails(in: Set(book.paths().keys))
        await store.close()
        // GnuCash ran without a language, which puts "Z" before "a", and names accounts with a dot between them there.
        let plain: ReportBook.Order = { $0 == $1 ? .orderedSame : Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) ? .orderedAscending : .orderedDescending }
        var wrong = 0
        for one in cases {
            let page = Page(one, accounts: accounts, paths: book.paths(separator: "."), codes: book.codes())
            let lines = try book.ledger(
                from: #require(one.text("General/Start Date")), to: #require(one.text("General/End Date")), page.options, details: details, order: plain)
            let mine = try page.draw(lines)
            if mine != one.rows {
                wrong += 1
                let place = zip(mine, one.rows).enumerated().first { $0.element.0 != $0.element.1 }
                if wrong <= 12 { Issue.record("\(one.report) \(one.options)\nline \(place?.offset ?? -1) of \(mine.count), \(one.rows.count)\nmine  \(place?.element.0 ?? [])\nright \(place?.element.1 ?? [])") }
            }
            guard one.flag("Display/Subtotal Table", false), page.options.first.makesGroups, let summary = try book.ledgerSummary(of: lines, page.options, isAsShown: false, order: plain) else { continue }
            let table = try page.draw(summary)
            #expect(table == one.table, "\(one.options)")
        }
        #expect(wrong == 0)
    }

    @Test("other currencies and shares are listed at what they were worth, and one account in its own currency")
    func currencies() async throws {
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/currency-ledger.json")))
        #expect(cases.count == 84)
        let store = try BookStore(url: Self.root.appendingPathComponent("Fixtures/books/currency-desktop.gnucash"))
        let book = try await store.reportBook(), accounts = try await store.accounts()
        let details = try await store.transactionDetails(in: Set(book.paths().keys))
        await store.close()
        let plain: ReportBook.Order = { $0 == $1 ? .orderedSame : Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) ? .orderedAscending : .orderedDescending }
        var wrong = 0
        for one in cases {
            var page = Page(one, accounts: accounts, paths: book.paths(separator: "."), codes: book.codes())
            if let only = book.onlyUnit(of: page.options.accounts) { page.sign = ["EUR": "\u{20AC}", "GBP": "\u{A3}"][only.code] ?? only.code }
            let lines = try book.ledger(
                from: #require(one.text("General/Start Date")), to: #require(one.text("General/End Date")), page.options, details: details, order: plain)
            let mine = try page.draw(lines)
            // Its totals keep parts of a cent that its lines do not show. Here the lines come to the totals.
            func cents(_ text: String) -> Int? { text.contains(".") ? Int(text.filter { $0.isNumber || $0 == "-" }) : nil }
            func isSame(_ one: [String], _ other: [String]) -> Bool {
                one.count == other.count && zip(one, other).allSatisfy { mine, right in
                    mine == right || cents(mine).flatMap { mine in cents(right).map { abs(mine - $0) <= 2 } } == true
                }
            }
            if mine.count != one.rows.count || !zip(mine, one.rows).allSatisfy(isSame) {
                wrong += 1
                let place = zip(mine, one.rows).enumerated().first { !isSame($0.element.0, $0.element.1) }
                if wrong <= 12 { Issue.record("\(one.options)\nline \(place?.offset ?? -1) of \(mine.count), \(one.rows.count)\nmine  \(place?.element.0 ?? [])\nright \(place?.element.1 ?? [])") }
            }
        }
        #expect(wrong == 0)
    }

    private struct UnitCase: Decodable {
        enum Cell: Decodable, Equatable {
            case number(Double), text(String)

            init(from decoder: any Decoder) throws {
                let one = try decoder.singleValueContainer()
                self = if let number = try? one.decode(Double.self) { .number(number) } else { .text(try one.decode(String.self)) }
            }
        }

        let options: [String: Choice]
        let rows: [[Cell]]
    }

    /// scripts/own-units-answers.py
    @Test("each account in its own currency or in shares, with a total for each, how many there were and at what price")
    func ownUnits() async throws {
        let cases = try JSONDecoder().decode([UnitCase].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/own-units.json")))
        #expect(cases.count == 40)
        let store = try BookStore(url: Self.root.appendingPathComponent("Fixtures/books/currency-desktop.gnucash"))
        let book = try await store.reportBook(), accounts = try await store.accounts(), details = try await store.transactionDetails(in: Set(book.paths().keys))
        await store.close()
        let plain: ReportBook.Order = { $0 == $1 ? .orderedSame : Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) ? .orderedAscending : .orderedDescending }
        for case_ in cases {
            let one = Case(report: "Transaction Report", options: case_.options, table: [], rows: []), page = Page(one, accounts: accounts, paths: book.paths(separator: "."), codes: book.codes())
            var options = page.options
            options.keepsUnits = true
            let lines = try book.ledger(from: #require(one.text("General/Start Date")), to: #require(one.text("General/End Date")), options, details: details, order: plain)
            func number(_ money: Money?) -> Double? { money.map { Double($0.num) / Double($0.denom) } }
            // Entries: the day, the words, and the numbers. Totals: their numbers, in any order, as GnuCash has no fixed one.
            var mine: [([String], [Double])] = [], right: [([String], [Double])] = []
            for line in lines {
                switch line.kind {
                case .heading: mine.append(([], []))
                case .entry:
                    let levels = [options.first, options.second].filter(\.makesGroups).count
                    let running = [levels > 1 ? line.runningInner : nil, levels > 0 ? line.runningOuter : nil, line.runningGrand]
                    mine.append(([page.day(line.day), line.description], ([line.count ?? line.amount, line.count == nil ? try Money(num: 1, denom: 1) : line.price, line.shown] + running).compactMap(number)))
                case .total, .grandTotal:
                    let amount = number(line.amount) ?? 0
                    if let last = mine.last, last.0 == ["Total"], lines.contains(where: { $0.kind == line.kind }), line.unit != nil, mine.count > 0, isSameTotal(line, lines) { mine[mine.count - 1].1.append(amount) } else { mine.append((["Total"], [amount])) }
                case .otherSide: break
                }
            }
            for row in case_.rows {
                let texts = row.compactMap { if case .text(let text) = $0 { text } else { nil } }, numbers = row.compactMap { if case .number(let number) = $0 { number } else { nil } }
                if texts.isEmpty { right[right.count - 1].1 += numbers } else if texts[0].hasPrefix("Total") || texts[0] == "Grand Total" { right.append((["Total"], numbers)) } else if numbers.isEmpty { right.append(([], [])) } else {
                    // Its price of a dinar is written as a fraction.
                    right.append((Array(texts.prefix(2)), numbers))
                }
            }
            #expect(mine.count == right.count, "\(case_.options)")
            for (one, other) in zip(mine, right) {
                let isTotal = one.0 == ["Total"], numbers = (isTotal ? one.1.sorted() : one.1, isTotal ? other.1.sorted() : other.1)
                var ours = numbers.0
                if !isTotal, ours.count == numbers.1.count + 1 { ours.remove(at: 1) }
                // It writes how many dinars there were with two places only.
                #expect(one.0 == other.0 && ours.count == numbers.1.count && zip(ours, numbers.1).allSatisfy { abs($0 - $1) < 0.0051 }, "\(case_.options) \(one) \(other)")
            }
        }
    }

    /// Whether the line before it is a total of the same group in another unit.
    private func isSameTotal(_ line: LedgerLine, _ lines: [LedgerLine]) -> Bool {
        guard let place = lines.firstIndex(of: line), place > 0 else { return false }
        return lines[place - 1].kind == line.kind
    }

    @Test("a moment is the day that it was here")
    func moments() throws {
        let chicago = try #require(TimeZone(identifier: "America/Chicago")), tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
        #expect(ReportBook.localDay("2026-01-01 02:00:00 +0000", in: chicago) == "2025-12-31")
        #expect(ReportBook.localDay("2025-12-31 15:00:00 +0000", in: tokyo) == "2026-01-01")
        #expect(ReportBook.localDay("2026-01-31", in: tokyo) == "2026-01-31")
    }

    @Test("in a big book every line of the ledger adds up to the balances")
    func big() async throws {
        let store = try BookStore(url: Self.root.appendingPathComponent("Fixtures/books/gronewald-gl-2024-12.gnucash"))
        let book = try await store.reportBook(), all = Set(book.paths().keys), details = try await store.transactionDetails(in: all)
        await store.close()
        let lines = try book.ledger(from: "0000-01-01", to: "9999-12-31", .generalLedger(all), details: details)
        #expect(lines.count { $0.kind == .entry } > 1000)
        // Both sides of everything are there.
        #expect(lines.last?.kind == .grandTotal && lines.last?.amount?.num == 0)
        var last: [Guid: Money] = [:]
        for line in lines where line.kind == .entry { if let account = line.account, let balance = line.balance { last[account] = balance } }
        for line in lines { if case .total(_, .account(let id)) = line.kind, let part = book.parts[id] { #expect(line.amount.map { part.natural($0).normalized() } == last[id]) } }
    }
}
