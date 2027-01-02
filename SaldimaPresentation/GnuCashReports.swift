// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaClient
import SaldimaCore

/// The reports that GnuCash keeps in its file "saved-reports-2.8": which one each is made from, and what was changed. The file is a
/// program there. Here it is only read, and nothing in it is run.
enum GnuCashReports {
    struct Found: Equatable {
        var reports: [SavedReport] = []
        /// Names of reports that Saldima has no page for.
        var unknown: [String] = []
        /// Options that Saldima does not have, as GnuCash names them.
        var leftOut: Set<String> = []
    }

    struct Template {
        let guid: Guid
        let name: String
        let report: ReportName

        init(_ guid: String, _ name: String, _ report: ReportName) { (self.guid, self.name, self.report) = (Guid(guid)!, name, report) }

        var hasColumns: Bool { name.hasSuffix("(Multicolumn)") }

        /// As GnuCash starts it, where that is not how Saldima does.
        var usual: ReportSettings {
            var now = ReportSettings()
            (now.choices, now.ledger, now.chart) = (.usual(for: report), .usual(for: report), .usual(for: report))
            if hasColumns { (now.choices.levels, now.choices.parents, now.choices.showsRates, now.choices.keepsUnits) = (nil, .total, true, true) }
            now.ledger.search.ignoresCase = false
            now.ledger.keepsUnits = [.transactionReport, .generalLedger, .reconciliationReport].contains(report)
            switch name {
            case "Balance Sheet (eguile)": (now.choices.levels, now.choices.prices, now.choices.showsEarnings) = (nil, .averageCost, true)
            case "Net Worth Linechart", "Income & Expense Linechart": now.chart.look = .line
            case "Assets", "Liabilities", "Income Accounts", "Expense Accounts": now.chart.view = .divided
            case "Income vs. Day of Week", "Expenses vs. Day of Week": now.chart.view = .weekdays
            case "Account Summary", "Future Scheduled Transactions Summary": now.choices.details = [.code]
            case "Investment Portfolio": now.portfolio.prices = .latest
            case "Budget Report", "Budget Flow", "Budget Balance Sheet", "Budget Income Statement", "Budget Profit & Loss": now.budgeting.addsUp = false
                if name == "Budget Report" { (now.budgeting.hasBefore, now.budgeting.hasAfter) = (true, true) }
            case "Budget Chart": now.budgeting.addsUp = true
            default: break
            }
            now.tax.showsTransactions = true
            return now
        }
    }

    /// The numbers are what the program itself says they are.
    static var templates: [Template] {
        [
        .init("c4173ac99b2b448289bf4d11c731af13", "Balance Sheet", .balanceSheet),
        .init("065d5d5a77ba11e8b31e83ada73c5eea", "Balance Sheet (Multicolumn)", .balanceSheet),
        .init("2e3751edeb7544e8a20fd19e9d08bb65", "Balance Sheet (eguile)", .balanceSheet),
        .init("0b81a3bdfd504aff849ec2e8630524bc", "Income Statement", .incomeStatement),
        .init("0e94fd0277ba11e8825d43e27232c9d4", "Income Statement (Multicolumn)", .incomeStatement),
        .init("8758ba23984c40dea5527f5f0ca2779e", "Profit & Loss", .profitAndLoss),
        .init("3298541c236b494998b236dfad6ad752", "Account Summary", .accountSummary),
        .init("216cd0cf6931453ebcce85415aba7082", "Trial Balance", .trialBalance),
        .init("c2a996c8970f43448654ca84f17dda24", "Equity Statement", .equityStatement),
        .init("f8748b813fab4220ba26e743aedf38da", "Cash Flow", .cashFlow),
        .init("2fe3b9833af044abb929a88d5a59620f", "Transaction Report", .transactionReport),
        .init("2e22929e5c5b4b769f615a815ef0c20f", "General Ledger", .generalLedger),
        .init("e45218c6d76f11e7b5ef0800277ef320", "Reconciliation Report", .reconciliationReport),
        .init("5bf27f249a0d11e7abc4cec278b6b50a", "Income and GST Statement", .taxStatement),
        .init("03603f0443494a6fa790b417f35d90d4", "Transaction Breakdown Report", .transactionBreakdown),
        // Only there when the program speaks German.
        .init("758b125c05e54531a7dec5f1ef0ef9c8", "Tax Report / TXF Export", .germanVat),
        .init("f8921f4e5c284d7caca81e239f468a68", "Tax Schedule Report/TXF Export", .taxReturn),
        .init("4166a20981985fd2b07ff8cb3b7d384e", "Customer Summary", .customerSummary),
        .init("9cf76bed17f14401b8e3e22d0079cb98", "Receivable Aging", .receivableAging),
        .init("e57770f2dbca46619d6dac4ac5469b50", "Payable Aging", .payableAging),
        .init("cbba1696c8c24744848062c7f1cf4a72", "Net Worth Barchart", .netWorth),
        .init("d8b63264186b11e19038001558291366", "Net Worth Linechart", .netWorth),
        .init("80769921e87943adade887b9835a7685", "Income/Expense Chart", .incomeAndExpenses),
        .init("e533c998186b11e1b2e2001558291366", "Income & Expense Linechart", .incomeAndExpenses),
        .init("5426e4d987f6444387fe70880e5b28a0", "Cash Flow Barchart", .cashFlowChart),
        .init("d5adcc61c62e4b8684dd8907448d7900", "Average Balance", .averageBalance),
        .init("321d940d487d4ccbb4bd0467ffbadbf2", "Balance Forecast", .balanceForecast),
        .init("e9cf815f79db44bcb637d0295093ae3d", "Assets Over Time", .assetChart),
        .init("5c7fd8a1fe9a4cd38884ff54214aa88a", "Assets", .assetChart),
        .init("faf410e8f8da481fbc09e4763da40bcc", "Liabilities Over Time", .liabilityChart),
        .init("3fe6dce77da24c66bdc8f8efdea7f9ac", "Liabilities", .liabilityChart),
        .init("44f81bee049b4b3ea908f8dac9a9474e", "Income Over Time", .incomeChart),
        .init("e1bd09b8a1dd49dd85760db9d82b045c", "Income Accounts", .incomeChart),
        .init("5e2d129f28d14df881c3e47e3053f604", "Income vs. Day of Week", .incomeChart),
        .init("b1f15b2052c149df93e698fe85a81ea6", "Expense Over Time", .expenseChart),
        .init("9bf1892805cb4336be6320fe48ce5446", "Expense Accounts", .expenseChart),
        .init("dde49fed4ca940959ae7d01b72742530", "Expenses vs. Day of Week", .expenseChart),
        .init("4a6b82e8678c4f3d9e85d9f09634ca89", "Investment Portfolio", .investments),
        .init("21d7cfc59fc74f22887596ebde7e462d", "Advanced Portfolio", .investmentGains),
        .init("ab2acc24afd14630a551f98f1a35fa81", "Investment Lots", .shareLots),
        .init("15d5b744176c4625a703720338725291", "IFRS weighted-average cost basis report", .averageCost),
        .init("e9418ff64f2c11e5b61d1c7508d793ed", "Securities", .securities),
        .init("1d241609fd4644caad765c95be20ff4c", "Price", .priceChart),
        .init("47f45d7d6d57b68518481c1fc8d4e4ba", "Future Scheduled Transactions Summary", .plannedSummary),
        .init("810ed4b25ef0486ea43bbd3dddb32b11", "Budget Report", .budgetReport),
        .init("583c313fcc484efc974c4c844404f454", "Budget Income Statement", .budgetIncome),
        .init("e5fa5ce805e840ecbeca4dba3fa4ead9", "Budget Profit & Loss", .budgetIncome),
        .init("ecc35ea9dbfa4e20ba389fc85d59cb69", "Budget Balance Sheet", .budgetBalance),
        .init("e6e34fa3b6e748debde3cb3bc76d3e53", "Budget Flow", .budgetFlow),
        .init("415cd38d39054d9e9c4040455290c2b1", "Budget Chart", .budgetChart),
        ]
    }

    // MARK: Reading

    static func read(_ text: String, today: Day, dayOf: (Date) -> Day, ids: any IDGenerator) throws -> Found {
        var found = Found(), used: Set<Guid> = []
        for whole in try SchemeValue.read(text) {
            var about: [String: SchemeValue] = [:]
            func lookUp(_ value: SchemeValue) {
                guard case .list(let parts) = value else { return }
                if parts.first == .symbol("gnc:define-report") {
                    for index in parts.indices.dropLast() { if case .symbol(let key) = parts[index].plain, parts[index] != parts[index].plain { about[key] = parts[index + 1] } }
                }
                parts.forEach(lookUp)
            }
            lookUp(whole)
            guard case .text(let parent)? = about["parent-type"] else { continue }
            var place: String?, sets: [String: SchemeValue] = [:], inner: [(template: String, name: String, sets: [String: SchemeValue])] = []
            func walk(_ value: SchemeValue) {
                guard case .list(let parts) = value else { return }
                if parent == columns.guid.rawValue, let (guid, name) = embedded(parts), guid != parent {
                    let outside = sets
                    sets = [:]
                    parts.forEach(walk)
                    inner.append((guid, name, sets))
                    return sets = outside
                }
                if parts.count == 4, parts[0] == .symbol("gnc:lookup-option"), case .text(let section) = parts[2], case .text(let name) = parts[3] { place = section + "/" + name }
                if parts.count == 3, parts[0] == .symbol("gnc:option-set-value"), let key = place {
                    sets[key] = parts[2].plain
                    place = nil
                }
                parts.forEach(walk)
            }
            walk(whole)
            func settings(_ template: Template, _ sets: [String: SchemeValue]) -> ReportSettings { Self.settings(template, sets, today: today, dayOf: dayOf, leftOut: &found.leftOut) }
            var name = ""
            if case .text(let words)? = about["name"] { name = words }
            let report: ReportName, chosen: ReportSettings
            if parent == columns.guid.rawValue {
                var parts: [SavedReport] = []
                for one in inner {
                    var title = ""
                    if case .text(let words)? = one.sets["General/Report name"], words != one.name { title = words }
                    guard let template = templates.first(where: { $0.guid.rawValue == one.template }) else {
                        found.unknown.append(title.isEmpty ? one.name : title)
                        continue
                    }
                    parts.append(SavedReport(id: ids.guid(), name: title, report: template.report, settings: settings(template, one.sets)))
                }
                guard !parts.isEmpty else {
                    found.unknown.append(name)
                    continue
                }
                var page = ReportSettings()
                page.parts = parts
                (report, chosen) = (.several, page)
                if name.isEmpty { name = columns.name }
            } else if let template = templates.first(where: { $0.guid.rawValue == parent }) {
                (report, chosen) = (template.report, settings(template, sets))
                if name.isEmpty { name = template.name }
            } else {
                found.unknown.append(name)
                continue
            }
            var id = ids.guid()
            // The same one again takes its own place.
            if case .text(let guid)? = about["report-guid"], let known = Guid(guid), used.insert(known).inserted { id = known }
            found.reports.append(SavedReport(id: id, name: name, report: report, settings: chosen))
        }
        return found
    }

    /// Several reports on one page.
    static let columns = Template("d8ba4a2e89e8479ca9f6eccdeb164588", "Multicolumn View", .several)

    /// A report on a page with several: the options that it starts with are named first.
    private static func embedded(_ parts: [SchemeValue]) -> (guid: String, name: String)? {
        guard parts.count > 2, parts[0] == .symbol("let"), case .list(let names) = parts[1], names.count == 1, case .list(let one) = names[0], one.count == 2, one[0] == .symbol("options"),
              case .list(let call) = one[1], call.count == 3, call[0] == .symbol("gnc:report-template-new-options/report-guid"), case .text(let guid) = call[1], case .text(let name) = call[2]
        else { return nil }
        return (guid, name)
    }

    private static func settings(_ template: Template, _ sets: [String: SchemeValue], today: Day, dayOf: (Date) -> Day, leftOut: inout Set<String>) -> ReportSettings {
        var settings = template.usual
        let dates = dateKeys(template)
        let fields = fields(template)
        for (key, value) in sets.sorted(by: { $0.key < $1.key }) where key != dates.from && key != dates.to {
            if let field = fields.first(where: { $0.key == key }) {
                if !field.write(value, &settings) { leftOut.insert(option(key)) }
            } else if !isOnlyLook(key) { leftOut.insert(option(key)) }
        }
        finish(template, sets, &settings)
        // Whoever left the days alone sees the year.
        let (from, to) = (dates.from.flatMap { sets[$0] }, sets[dates.to])
        if from != nil || to != nil { days(from, to, isOfOneDay: dates.from == nil, today: today, dayOf: dayOf, &settings) } else if template.report == .taxStatement { settings.period = "lastQuarter" }
        if template.report == .taxReturn, case .symbol(let which)? = sets["General/Alternate Period"], let period = ["1st-est": "estimateOne", "2nd-est": "estimateTwo", "3rd-est": "estimateThree", "4th-est": "estimateFour", "last-year": "lastYear"][which] {
            settings.period = period
        }
        return settings
    }

    private static func option(_ key: String) -> String { key.split(separator: "/", maxSplits: 1).last.map(String.init) ?? key }

    /// How wide a line is, or a style: a phone draws it its own way, and no number depends on it.
    static func isOnlyLook(_ key: String) -> Bool {
        let name = option(key)
        // The trial balance has always one line for each account, and the balance is what an account summary is for.
        return key.hasPrefix("__") || key == "Display/Account Balance" || name == "Number of columns" || name.hasPrefix("Plot ") || name.hasPrefix("Marker") || [
            "Report name", "Report Title", "Title", "Stylesheet", "Line Width", "Grid", "Data markers?", "Show table", "Show Table", "Show plot", "Display accounts as hyperlinks",
            "Show accounting-style rules", "Enable Links", "Add options summary", "Table for Exporting", "Add indenting columns", "Disable amount indenting", "Enable dual columns",
            "Single column Balance Sheet", "Show Totals", "Show Percents", "Report's currency", "Alternate Period", "Show reserve line", "Show target line", "Filter Type", "Filter By?", "Filter By\u{2026}",
            "Range start", "Range end", "Exact start period", "Exact end period", "Report for range of budget periods", "Format monetary cells", "Alternative row-style for shorts",
            "Proceeds Account", "Dividend Account", "Fees Account", "Cap Gains Account", "Chart type", "Chart location", "Show Chart", "Show ticker symbols", "Show listings",
            // How it is written, what is a link there, and columns that always stand here.
            "Account full name instead of indenting", "Chart Type", "Depth limit behavior", "Display amounts as hyperlinks", "Display as a two column report",
            "Do not print Action:Memo data", "Do not print full account names", "Enable chart", "Link", "Link to actual transactions",
            "Print TXF export parameters", "Print all Transfer To/From Accounts", "Show Actual", "Show Budget", "Show Company Address", "Show Difference",
            "Show Foreign Currencies", "Show Full Account Names", "Show Informal Debit/Credit Headers", "Show Money Out",
            "Show blanks instead of zeros in table cells", "Show long account names", "Show lot GUID column", "Show mnemonic in amounts",
            "Show original currency amount", "Step Size", "Suppress $0.00 values", "Use Full Account Name", "Use Full Other Account Name",
            // Since 5.17: the accounts can be left off the page, and what shows at the tip of the pointer.
            "Show Selected Accounts", "Show a grouped (indexed) tooltip", "Show only non-zero values in a tooltip",
            // A budget always has its total.
            "Show Column with Totals",
            // Shares by lot always have all of these.
            "Show date columns", "Show bought columns", "Show sold columns", "Show end columns", "Show realized gain columns", "Show unrealized gain columns", "Show CAGR columns",
            // Trading accounts are not seen here, and what they say stands with the gains.
            "Include Trading Accounts in report", "Include trading accounts total", "Label the trading accounts section",
            // An address is shown as a whole, and who is no longer active is told where the customers are.
            "Address Name", "Address 2", "Address 3", "Address 4", "Address Phone", "Address Fax", "Address Email", "Address Source", "Active",
            "Report format", "Negative amount format", "Font family", "Font size", "Template file", "CSS stylesheet file", "Extra Notes", "Show number of shares", "Show prices", "Share decimal places",
        ].contains(name)
    }

    private static func finish(_ template: Template, _ sets: [String: SchemeValue], _ settings: inout ReportSettings) {
        func number(_ key: String) -> Int? { if case .number(let digits)? = sets[key] { Double(digits).flatMap { Int(exactly: $0.rounded()) } } else { nil } }
        if template.report == .balanceForecast {
            if sets["Display/Show reserve line"] != .bool(true) { settings.chart.reserve = nil }
            if sets["Display/Show target line"] != .bool(true) { settings.chart.goal = nil }
        }
        if let filter = sets["Accounts/Filter Type"], case let chosen = Self.guids(sets["Accounts/Filter By\u{2026}"] ?? sets["Accounts/Filter By?"]), !chosen.isEmpty {
            if filter == .symbol("include") { settings.ledger.with = chosen }
            if filter == .symbol("exclude") { settings.ledger.without = chosen }
        }
        if sets["General/Report for range of budget periods"] == .bool(true) {
            let isManual = template.report == .budgetReport
            if !isManual || sets["General/Range start"] == .symbol("manual") { settings.budgeting.first = max(0, (number(isManual ? "General/Exact start period" : "General/Range start") ?? 1) - 1) }
            if !isManual || sets["General/Range end"] == .symbol("manual") { settings.budgeting.last = max(settings.budgeting.first ?? 0, (number(isManual ? "General/Exact end period" : "General/Range end") ?? 1) - 1) }
        }
    }

    // MARK: Days

    static func dateKeys(_ template: Template) -> (from: String?, to: String) {
        switch template.report {
        case .balanceSheet where !template.hasColumns: (nil, "General/Balance Sheet Date")
        case .accountSummary, .investments, .investmentGains: (nil, "General/Date")
        case .securities: (nil, "General/End Date")
        case .assetChart, .liabilityChart: (template.usual.chart.view == .divided ? nil : "General/Start Date", "General/End Date")
        case .trialBalance: ("General/Start of Adjusting/Closing", "General/Date of Report")
        case .receivableAging, .payableAging: (nil, "General/To")
        case .customerSummary, .taxReturn, .germanVat: ("General/From", "General/To")
        case .shareLots: ("General/Start date", "General/End date")
        default: ("General/Start Date", "General/End Date")
        }
    }

    private static let starts: [String: StatementPeriod] = [
        "start-this-month": .thisMonth, "start-prev-month": .lastMonth, "start-current-quarter": .thisQuarter, "start-prev-quarter": .lastQuarter, "start-cal-year": .thisYear,
        "start-prev-year": .lastYear, "start-accounting-period": .thisYear, "start-prev-fin-year": .thisYear,
    ]
    private static let ends: [String: StatementPeriod] = [
        "end-this-month": .thisMonth, "end-prev-month": .lastMonth, "end-current-quarter": .thisQuarter, "end-prev-quarter": .lastQuarter, "end-cal-year": .thisYear,
        "end-prev-year": .lastYear, "end-accounting-period": .thisYear, "end-prev-fin-year": .thisYear,
    ]

    private static func days(_ from: SchemeValue?, _ to: SchemeValue?, isOfOneDay: Bool, today: Day, dayOf: (Date) -> Day, _ settings: inout ReportSettings) {
        /// A name that moves with the time, or a day that stays.
        func part(_ value: SchemeValue?, _ usual: String) -> (name: String?, day: Day?) {
            guard let value else { return (usual, nil) }
            if case .pair(.symbol("relative"), .symbol(let name)) = value { return (name, nil) }
            if case .pair(.symbol("absolute"), .number(let seconds)) = value, let seconds = Double(seconds) { return (nil, dayOf(Date(timeIntervalSince1970: seconds))) }
            // As Saldima writes it.
            if case .list(let parts) = value, parts.count == 3, case .list(let day) = parts[2], day.count == 4, case .number(let d) = day[1], case .number(let m) = day[2], case .number(let y) = day[3] {
                func two(_ text: String) -> String { text.count < 2 ? "0" + text : text }
                return (nil, Day("\(y)-\(two(m))-\(two(d))"))
            }
            return (usual, nil)
        }
        let first = part(from, "start-accounting-period"), last = part(to, "end-accounting-period")
        let ending = last.name.flatMap { ends[$0] }
        if isOfOneDay {
            if let name = last.name { settings.period = (name == "today" || ending.map { [.thisMonth, .thisQuarter, .thisYear].contains($0) } ?? true ? .thisYear : ending ?? .thisYear).rawValue } else if let day = last.day {
                (settings.period, settings.from, settings.to) = ("custom", min(day, Day(day.rawValue.prefix(4) + "-01-01") ?? day), day)
            }
            return
        }
        let beginning = first.name.flatMap { starts[$0] }
        if let beginning, beginning == ending || last.name == "today" && [.thisMonth, .thisQuarter, .thisYear].contains(beginning) { return settings.period = beginning.rawValue }
        // Two that do not belong together: the days that they are now.
        let start = first.day ?? (first.name == "today" ? today : beginning?.days(today: today)?.from) ?? today
        let end = last.day ?? (last.name == "today" ? today : ending?.days(today: today)?.to) ?? today
        (settings.period, settings.from, settings.to) = ("custom", min(start, end), max(start, end))
    }

    // MARK: Writing

    /// A file that GnuCash reads when it starts.
    static func write(_ reports: [SavedReport], today: Day) -> String {
        reports.compactMap { saved -> String? in
            if saved.report == .several { return several(saved, today: today) }
            guard let template = template(for: saved) else { return nil }
            return whole(saved, template, options(of: saved, template, today: today))
        }.joined(separator: "\n")
    }

    private static func several(_ page: SavedReport, today: Day) -> String? {
        let parts = (page.settings.parts ?? []).compactMap { part in
            template(for: part).map { template in
                let guid = SchemeValue.text(template.guid.rawValue).written, title = SchemeValue.text(template.name).written
                return """
                      (let ((options (gnc:report-template-new-options/report-guid \(guid) \(title))))
                \(options(of: part, template, today: today).joined(separator: "\n"))
                        (list (gnc:restore-report-by-guid-with-custom-template #f \(guid) \(title) "" options) 1 1 #f))
                """
            }
        }
        guard !parts.isEmpty else { return nil }
        return whole(page, columns, [setting("General/Report name", SchemeValue.text(page.name).written), setting("__general/report-list", "(list\n\(parts.joined(separator: "\n")))")])
    }

    private static func setting(_ key: String, _ value: String) -> String {
        let parts = key.split(separator: "/", maxSplits: 1).map { SchemeValue.text(String($0)).written }
        return "    (let ((option (gnc:lookup-option options \(parts[0]) \(parts[1])))) (if option (gnc:option-set-value option \(value))))"
    }

    private static func options(of saved: SavedReport, _ template: Template, today: Day) -> [String] {
        let usual = template.usual
        var sets: [(String, SchemeValue)] = saved.name.isEmpty ? [] : [("General/Report name", .text(saved.name))]
        for field in fields(template) {
            guard let value = field.read(saved.settings), value != field.read(usual) else { continue }
            sets.append((field.key, value))
        }
        sets += extras(template, saved.settings)
        let dates = dateKeys(template), period = StatementPeriod(rawValue: saved.settings.period) ?? .thisYear
        func fixed(_ day: Day) -> SchemeValue {
            let parts = day.rawValue.split(separator: "-").map { String(Int($0) ?? 1) }
            return .list([.symbol("cons"), .list([.symbol("quote"), .symbol("absolute")]), .list([.symbol("gnc-dmy2time64"), .number(parts[2]), .number(parts[1]), .number(parts[0])])])
        }
        func moving(_ name: String) -> SchemeValue { .list([.symbol("quote"), .pair(.symbol("relative"), .symbol(name))]) }
        let names: (String, String)? = switch period {
        case .thisMonth: ("start-this-month", "end-this-month")
        case .lastMonth: ("start-prev-month", "end-prev-month")
        case .thisQuarter: ("start-current-quarter", "end-current-quarter")
        case .lastQuarter: ("start-prev-quarter", "end-prev-quarter")
        case .thisYear: ("start-cal-year", dates.from == nil ? "today" : "end-cal-year")
        case .lastYear: ("start-prev-year", "end-prev-year")
        default: nil
        }
        var days: [(String, SchemeValue)] = []
        if let names {
            if let from = dates.from { days.append((from, moving(names.0))) }
            days.append((dates.to, moving(names.1)))
        } else if let (first, last) = period.days(today: today) ?? saved.settings.from.flatMap({ from in saved.settings.to.map { (from, $0) } }) {
            if let from = dates.from { days.append((from, fixed(first))) }
            days.append((dates.to, fixed(last)))
        }
        return sets.map { key, value in
            // A list and a word would be run without the sign before them.
            switch value {
            case .symbol, .list, .pair: setting(key, "'" + value.written)
            default: setting(key, value.written)
            }
        } + (template.report.isBudget && template.report != .budgetChart ? [] : days.map { setting($0.0, $0.1.written) })
    }

    private static func whole(_ saved: SavedReport, _ template: Template, _ lines: [String]) -> String {
        let guid = SchemeValue.text(template.guid.rawValue).written, title = SchemeValue.text(template.name).written
        return """
        (gnc:define-report
          'version 1
          'name \(SchemeValue.text(saved.name).written)
          'report-guid "\(saved.id.rawValue)"
          'parent-type \(guid)
          'options-generator (lambda () (let ((options (gnc:report-template-new-options/report-guid \(guid) \(title))))
        \(lines.joined(separator: "\n"))
            options))
          'menu-path (list gnc:menuname-custom)
          'renderer (gnc:report-template-renderer/report-guid \(guid) \(title)))

        """
    }

    static func template(for saved: SavedReport) -> Template? {
        let same = templates.filter { $0.report == saved.report }
        guard same.count > 1 else { return same.first }
        let settings = saved.settings
        return same.first {
            $0.hasColumns == ((saved.report == .balanceSheet || saved.report == .incomeStatement) && (settings.choices.step != nil || settings.choices.keepsUnits))
                && $0.usual.choices.showsEarnings == (saved.report == .balanceSheet && settings.choices.step == nil && settings.choices.showsEarnings) && $0.usual.chart.view == settings.chart.view
                && ($0.usual.chart.look == settings.chart.look || ![.netWorth, .incomeAndExpenses].contains(saved.report))
        } ?? same.first
    }

    /// What takes two options there.
    private static func extras(_ template: Template, _ settings: ReportSettings) -> [(String, SchemeValue)] {
        var sets: [(String, SchemeValue)] = []
        if template.report == .balanceForecast {
            if settings.chart.reserve != nil { sets.append(("Display/Show reserve line", .bool(true))) }
            if settings.chart.goal != nil { sets.append(("Display/Show target line", .bool(true))) }
        }
        if template.report.isLedger, let chosen = settings.ledger.with ?? settings.ledger.without {
            sets += [("Accounts/Filter Type", .symbol(settings.ledger.with != nil ? "include" : "exclude")), ("Accounts/Filter By\u{2026}", list(chosen))]
        }
        if template.report == .budgetReport || template.report == .budgetIncome, let first = settings.budgeting.first, let last = settings.budgeting.last {
            sets.append(("General/Report for range of budget periods", .bool(true)))
            if template.report == .budgetReport {
                sets += [
                    ("General/Range start", .symbol("manual")), ("General/Exact start period", .number("\(first + 1)")), ("General/Range end", .symbol("manual")),
                    ("General/Exact end period", .number("\(last + 1)")),
                ]
            } else { sets += [("General/Range start", .number("\(first + 1)")), ("General/Range end", .number("\(last + 1)"))] }
        }
        return sets
    }
}
