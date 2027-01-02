// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient
import SaldimaCore

/// Looks through the whole book, and through what the app can do.
@MainActor
@Observable
public final class FindModel {
    public enum State: String, CaseIterable, Identifiable, Sendable {
        case new = "n", cleared = "c", reconciled = "y", voided = "v"

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .new: say("Not reconciled")
            case .cleared: say("Cleared")
            case .reconciled: say("Reconciled")
            case .voided: say("Voided")
            }
        }
    }

    /// Only for entries.
    public struct Filter: Equatable, Sendable {
        public var account: Guid?
        public var from: Date?
        public var to: Date?
        /// As typed.
        public var least = ""
        public var most = ""
        public var state: State?

        public init() {}
    }

    /// What was typed.
    public var words = ""
    public var filter = Filter()
    public private(set) var rows: [ReceiptRow] = []
    /// There are more than are shown.
    public private(set) var hasMore = false
    public private(set) var isLooking = false
    public private(set) var trouble: LoadTrouble?
    /// What `rows` are for.
    private var answered: Question?
    private let tools: any ToolCaller
    private let overview: OverviewModel
    private let saved: SavedReportsModel
    private let help: HelpBook
    private let business: BusinessModel?
    private let clock: any Clock
    private let when: WhenText
    private static let limit = 100

    init(tools: any ToolCaller, overview: OverviewModel, saved: SavedReportsModel, help: HelpBook = HelpBook(), business: BusinessModel? = nil, clock: any Clock, when: WhenText) {
        self.business = business
        (self.tools, self.overview, self.saved, self.help, self.clock, self.when) = (tools, overview, saved, help, clock, when)
    }

    /// Everything that the answer depends on.
    public struct Question: Equatable, Sendable {
        let words: String
        let filter: Filter
        let book: String?
        let changes: Int

        public var isEmpty: Bool { words.isEmpty && filter == Filter() }
    }

    public var question: Question {
        Question(words: words.trimmingCharacters(in: .whitespacesAndNewlines), filter: filter, book: overview.overview?.book.id, changes: overview.changes)
    }

    public var today: Date { clock.now() }
    public var isFiltered: Bool { filter != Filter() }
    public var accounts: [Overview.Account] { (overview.overview?.accounts ?? []).sorted { $0.path < $1.path } }
    /// Nothing at all has these words.
    public var foundNothing: Bool { !question.isEmpty && answered == question && rows.isEmpty && features.isEmpty && reports.isEmpty && savedReports.isEmpty && foundAccounts.isEmpty && helpPages.isEmpty && foundPartners.isEmpty && foundDocuments.isEmpty }

    // MARK: At once

    public var features: [Feature] {
        isFiltered ? [] : Feature.allCases.filter { matches($0.title + " " + $0.otherWords) }
    }

    public var reports: [ReportName] {
        isFiltered ? [] : ReportModel.groups.flatMap(\.reports).filter { matches(ReportModel.title(of: $0)) }
    }

    /// The best few. All of them are in the help itself.
    public var helpPages: [HelpBook.Page] { isFiltered ? [] : Array(help.pages(about: question.words).prefix(5)) }

    public var savedReports: [SavedReport] { isFiltered ? [] : saved.reports.filter { matches($0.name) } }

    public var foundAccounts: [Overview.Account] {
        isFiltered ? [] : accounts.filter { matches($0.name) }
    }

    /// Customers, vendors, employees and jobs.
    public var foundPartners: [BusinessModel.Found] { isFiltered ? [] : Array((business?.partnersFound(matches) ?? []).prefix(20)) }
    /// Invoices, bills and vouchers, by number, name, notes or what is on them.
    public var foundDocuments: [BusinessModel.Found] { isFiltered ? [] : Array((business?.documentsFound(matches) ?? []).prefix(50)) }

    private func matches(_ text: String) -> Bool {
        let wanted = Self.plain(question.words).split(whereSeparator: \.isWhitespace)
        let text = Self.plain(text)
        return !wanted.isEmpty && wanted.allSatisfy { text.contains($0) }
    }

    private static func plain(_ text: String) -> String { text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }

    // MARK: Entries

    /// Whoever types faster than the book can be read gets the answer to the last question only.
    public func find() async {
        let asked = question
        guard asked != answered else { return }
        guard !asked.isEmpty, let currency = overview.overview?.book.currency else {
            (rows, hasMore, trouble, answered, isLooking) = ([], false, nil, asked, false)
            return
        }
        isLooking = true
        defer { if asked == question { isLooking = false } }
        let amount = Self.amount
        do {
            // One more than is shown, to know whether there are more.
            let reply = try await tools.call(SearchTransactions(
                query: asked.words.isEmpty ? nil : Self.query(asked.words), accountId: asked.filter.account, includeSubaccounts: true,
                from: asked.filter.from.map(when.dayOf), to: asked.filter.to.map(when.dayOf), minAmount: amount(asked.filter.least), maxAmount: amount(asked.filter.most),
                reconcileState: asked.filter.state?.rawValue, limit: Self.limit + 1))
            guard asked == question else { return }
            let now = clock.now()
            (rows, hasMore) = (reply.transactions.prefix(Self.limit).map { ReceiptRow($0, currency: currency, when: when, now: now) }, reply.transactions.count > Self.limit)
            (trouble, answered) = (nil, asked)
        } catch {
            if asked == question, let found = LoadTrouble(error) { trouble = found }
        }
    }

    static func amount(_ typed: String) -> Amount? { InvoiceNumber.money(AmountText.plain(typed)).flatMap { try? $0.written() }.flatMap { Amount($0) } }

    /// "1.234,50" from Germany is an amount too.
    private static func query(_ words: String) -> String {
        words.split(whereSeparator: \.isWhitespace).map { $0.allSatisfy { $0.isNumber || ".,-".contains($0) } ? AmountText.plain(String($0)) : String($0) }.joined(separator: " ")
    }

    func startOver() { (words, filter, rows, answered, hasMore, trouble) = ("", Filter(), [], nil, false, nil) }
}
