// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaBook
import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

@MainActor
@Suite("Looking into an account, and for customers and invoices")
struct LookingTests {
    private let phone = Phone()

    private func open(_ name: String) async throws -> (tools: LocalBook, overview: OverviewModel, cache: SecureCache) {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/\(name)-desktop.gnucash")
        _ = try await phone.books.add(Data(contentsOf: url), named: "Book.gnucash", clock: phone.clock, ids: phone.ids)
        let tools = phone.tools, cache = SecureCache(files: FakeCacheFiles(), cryptography: FakeCryptography(), clock: phone.clock, key: Data(repeating: 1, count: 32))
        let overview = OverviewModel(tools: tools, cache: cache, clock: phone.clock, when: phone.when)
        await overview.refresh()
        return (tools, overview, cache)
    }

    @Test("an account can be searched, sorted and shown with those inside")
    func account() async throws {
        let (tools, overview, cache) = try await open("ledger"), accounts = try #require(overview.overview).accounts
        let expenses = try #require(accounts.first { $0.name == "Expenses" }), model = ActivityModel(account: expenses, tools: tools, cache: cache, clock: phone.clock, when: phone.when)
        await model.load()
        #expect(model.days.isEmpty && !model.isFiltered)
        model.filter.hasInside = true
        await model.look(accounts)
        let rows = try #require(model.found).flatMap(\.rows)
        #expect(rows.count > 4 && rows.map(\.entry.date) == rows.map(\.entry.date).sorted(by: >), "\(rows.count)")
        #expect(rows.contains { $0.detail.hasPrefix("Rent \u{00B7} ") }, "\(rows.map(\.detail))")
        model.filter.order = .largest
        await model.look(accounts)
        let sizes = try #require(model.found).flatMap(\.rows).map { abs(Double($0.entry.amount.rawValue) ?? 0) }
        #expect(model.found?.count == 1 && sizes == sizes.sorted(by: >) && sizes.count == rows.count)
        model.filter = .init()
        model.filter.words = "rent"
        await model.look(accounts)
        #expect(model.found?.isEmpty == true)
        model.filter.hasInside = true
        await model.look(accounts)
        #expect(model.found?.flatMap(\.rows).isEmpty == false && model.found?.flatMap(\.rows).allSatisfy { $0.title.lowercased().contains("rent") || $0.detail.contains("Rent") } == true)
        model.filter = .init()
        await model.look(accounts)
        #expect(model.found == nil)
    }

    @Test("customers and invoices are found by their names and numbers")
    func business() async throws {
        let (tools, overview, _) = try await open("business"), saved = SavedReportsModel(tools: tools, clock: phone.clock, ids: phone.ids, when: phone.when)
        let find = FindModel(tools: tools, overview: overview, saved: saved, clock: phone.clock, when: phone.when)
        let reply = try await tools.call(ListBusiness(kind: .invoice)), one = try #require(reply.documents.first { $0.posted != nil })
        find.words = one.partnerName
        await find.find()
        #expect(find.foundBusiness.contains { $0.isPartner && $0.title == one.partnerName } && find.foundBusiness.contains { $0.id == one.id && !$0.amount.isEmpty })
        find.words = one.number
        await find.find()
        #expect(find.foundBusiness.contains { $0.id == one.id } && !find.foundNothing)
        find.words = "zzzz nobody"
        await find.find()
        #expect(find.foundBusiness.isEmpty)
    }
}
