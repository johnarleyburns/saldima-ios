// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// Everything the app can do that has a page of its own, for the tab More and for Find. A new page belongs in here.
public enum Feature: String, CaseIterable, Identifiable, Sendable {
    case reports, taxReport, severalReports
    case invoices, customers, vendors, employees, jobs, salesTaxes, terms, business, importInvoices, depreciation
    case scheduled, budget, loan
    case importStatements, importEntries, reconcile, checks, banks
    case accounts, prices, securities, links, yearClosing, check, bookOptions
    case copy, backup, file, exportLists, importLists
    case assistant
    case help, tips

    public var id: String { rawValue }

    public struct Group: Identifiable, Sendable {
        public let title: String
        public let features: [Feature]

        public var id: String { title }
    }

    public static var groups: [Group] {
        [
            Group(title: say("Help"), features: [.help, .tips]),
            Group(title: say("Reports"), features: [.reports, .taxReport, .severalReports]),
            Group(title: say("Business"), features: [.invoices, .customers, .vendors, .employees, .jobs, .salesTaxes, .terms, .business, .importInvoices, .depreciation]),
            Group(title: say("Planning"), features: [.scheduled, .budget, .loan]),
            Group(title: say("Bank and cash"), features: [.importStatements, .importEntries, .reconcile, .checks, .banks]),
            Group(title: say("Book"), features: [.accounts, .prices, .securities, .links, .yearClosing, .check, .bookOptions]),
            Group(title: say("Files"), features: [.copy, .backup, .file, .exportLists, .importLists]),
            Group(title: say("Help from outside"), features: [.assistant]),
        ]
    }

    public var title: String {
        switch self {
        case .reports: say("All reports")
        case .taxReport: say("US tax return")
        case .severalReports: say("Several reports on one page")
        case .invoices: say("Invoices and bills")
        case .customers: say("Customers")
        case .vendors: say("Vendors")
        case .employees: say("Employees")
        case .jobs: say("Jobs")
        case .salesTaxes: say("Sales taxes")
        case .terms: say("Payment terms")
        case .business: say("Your business")
        case .importInvoices: say("Import invoices and bills")
        case .depreciation: say("Depreciation")
        case .scheduled: say("Scheduled")
        case .budget: say("Budget")
        case .loan: say("Loan calculator")
        case .importStatements: say("Import statements")
        case .importEntries: say("Import entries")
        case .reconcile: say("Reconcile")
        case .checks: say("Print checks")
        case .banks: say("Linked banks")
        case .accounts: say("All accounts")
        case .prices: say("Prices")
        case .securities: say("Shares and funds")
        case .links: say("Linked files and pages")
        case .yearClosing: say("Close a year")
        case .check: say("Check and repair")
        case .bookOptions: say("Book options")
        case .copy: say("Save a copy to Files")
        case .backup: say("Backup")
        case .file: say("GnuCash file")
        case .exportLists: say("Export to CSV")
        case .importLists: say("Import lists from CSV")
        case .assistant: say("Assistant")
        case .help: say("Help and tutorials")
        case .tips: say("Support Saldima")
        }
    }

    public var symbol: String {
        switch self {
        case .reports: "chart.bar.doc.horizontal"
        case .taxReport: "building.columns"
        case .severalReports: "rectangle.grid.1x2"
        case .invoices: "doc.text"
        case .customers: "person.2"
        case .vendors: "shippingbox"
        case .employees: "person.text.rectangle"
        case .jobs: "hammer"
        case .salesTaxes: "percent"
        case .terms: "calendar"
        case .business: "building.2"
        case .importInvoices, .importStatements: "square.and.arrow.down"
        case .importEntries: "square.and.arrow.down.on.square"
        case .depreciation: "arrow.down.right"
        case .scheduled: "repeat"
        case .budget: "target"
        case .loan: "function"
        case .reconcile: "checkmark.circle"
        case .checks: "banknote"
        case .banks: "link"
        case .accounts: "list.bullet"
        case .prices: "chart.line.uptrend.xyaxis"
        case .securities: "building.columns.circle"
        case .links: "paperclip"
        case .yearClosing: "calendar.badge.checkmark"
        case .check: "stethoscope"
        case .bookOptions: "slider.horizontal.3"
        case .copy: "square.and.arrow.up"
        case .backup: "externaldrive"
        case .file: "arrow.triangle.2.circlepath"
        case .exportLists: "tablecells"
        case .importLists: "tablecells.badge.ellipsis"
        case .assistant: "sparkles"
        case .help: "questionmark.circle"
        case .tips: "heart"
        }
    }

    /// Other words for it, some of them GnuCash's own. Only looked through, never shown.
    var otherWords: String {
        switch self {
        case .reports, .severalReports: say("balance sheet, income statement, cash flow, trial balance, chart, print, export, PDF")
        case .taxReport: say("Schedule C, tax return, TXF")
        case .invoices: say("billing, receivable, payable, credit note, expense voucher, payment, due")
        case .customers: say("client")
        case .vendors: say("supplier")
        case .employees: say("staff")
        case .jobs: say("project")
        case .salesTaxes: say("VAT, GST, tax table")
        case .terms: say("billing terms, discount, due date")
        case .business: say("company, logo, address")
        case .importInvoices, .importStatements: say("CSV, OFX, QFX, QIF, PDF, MT940, CAMT, download")
        case .depreciation: say("MACRS, section 179, bonus, equipment, building, Form 4562")
        case .scheduled: say("recurring, repeat, loan, mortgage, since last run")
        case .budget: say("plan, forecast")
        case .loan: say("mortgage, interest, payment, repayment, present value, future value")
        case .importEntries: say("Quicken, QIF, broker, shares, move from another program, categories")
        case .reconcile: say("statement, tick off")
        case .checks: say("cheque")
        case .banks: say("SimpleFIN, link a bank, refresh")
        case .accounts: say("chart of accounts, new account, category")
        case .prices: say("price database, exchange rate, currency, stock, share, online quotes")
        case .securities: say("security editor, stock, symbol, ISIN, CUSIP, market, ticker")
        case .links: say("document link, association, attachment, URL, file")
        case .yearClosing: say("close book, retained earnings")
        case .check: say("errors, imbalance, orphan")
        case .bookOptions: say("read-only, lock, days, red line, split action, number, properties")
        case .copy: say("export, share, zip")
        case .backup: say("iCloud Drive, password")
        case .file: say("sync, desktop, computer")
        case .exportLists: say("spreadsheet, Excel, account tree, transactions, table")
        case .importLists: say("spreadsheet, Excel, account tree, prices, customers, vendors, table")
        case .assistant: say("Claude, OpenAI, ChatGPT, OpenCode, key")
        case .help: say("manual, guide, how to, learn, support, question")
        case .tips: say("tip, donate, donation, thanks, purchase")
        }
    }
}
