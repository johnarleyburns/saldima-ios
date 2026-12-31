// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient
import SaldimaCore

/// Everything in the book that is linked to a page on the web or a file on a computer. Photos of receipts have a tab.
@MainActor
@Observable
public final class LinksModel {
    public struct Row<Owner: Hashable & Sendable>: Identifiable, Sendable {
        public let owner: Owner
        public let title: String
        /// "example.com" or "lease.pdf"
        public let link: String
        public let page: URL?

        public var id: Owner { owner }
    }

    public private(set) var trouble: LoadTrouble?
    private var found: [SearchTransactions.Found]?
    private let tools: any ToolCaller
    private let overview: OverviewModel
    private let business: BusinessModel
    private let clock: any Clock
    private let when: WhenText

    public init(tools: any ToolCaller, overview: OverviewModel, business: BusinessModel, clock: any Clock, when: WhenText) {
        (self.tools, self.overview, self.business, self.clock, self.when) = (tools, overview, business, clock, when)
    }

    public var isKnown: Bool { found != nil }
    public var isEmpty: Bool { entries.isEmpty && documents.isEmpty }

    public var entries: [Row<TransactionHeader>] {
        let currency = overview.overview?.book.currency ?? "USD", now = clock.now()
        return (found ?? []).compactMap { one in
            guard let link = one.docLink, let name = Self.name(of: link) else { return nil }
            let row = ReceiptRow(one, currency: currency, when: when, now: now)
            return Row(owner: row.header, title: "\(row.header.title), \(row.detail)", link: name, page: BookTransaction.page(link))
        }
    }

    public var documents: [Row<Guid>] {
        business.linked.compactMap { one in
            Self.name(of: one.link).map { Row(owner: one.id, title: one.title, link: $0, page: BookTransaction.page(one.link)) }
        }
    }

    private static func name(of link: String) -> String? {
        BookTransaction.page(link).map { $0.host() ?? link } ?? BookTransaction.linkedFile(link)
    }

    public func load() async {
        do {
            found = try await tools.call(SearchTransactions(hasDocLink: true, limit: 5_000)).transactions
            await business.load()
            trouble = nil
        } catch {
            trouble = LoadTrouble(error)
        }
    }
}
