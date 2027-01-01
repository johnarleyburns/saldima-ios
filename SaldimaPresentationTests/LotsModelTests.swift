// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

@MainActor
@Suite("The lots of an account")
struct LotsModelTests {
    private let phone = Phone()
    private let tools: LocalBook
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    init() { tools = phone.tools }

    private func open(_ name: String, _ type: String) async throws -> LotsModel {
        let file = try Data(contentsOf: Self.root.appendingPathComponent("Fixtures/books/\(name)"))
        _ = try await phone.books.add(file, named: name, clock: phone.clock, ids: phone.ids)
        let cache = SecureCache(files: FakeCacheFiles(), cryptography: FakeCryptography(), clock: phone.clock, key: Data(repeating: 1, count: 32))
        let overview = OverviewModel(tools: tools, cache: cache, clock: phone.clock, when: phone.when)
        await overview.refresh()
        let account = try #require(overview.overview?.accounts.first { $0.type == type })
        let model = LotsModel(account, tools: tools, when: phone.when) {}
        await model.load()
        #expect(model.isKnown && LotsModel.fits(account))
        return model
    }

    @Test("an entry goes into a lot and out again, and an empty lot can be deleted")
    func moving() async throws {
        let model = try await open("portfolio-desktop.gnucash", "STOCK")
        let before = model.open.count + model.closed.count, loose = try #require(model.loose.first)
        var draft = model.newDraft()
        draft.notes = "Bought & kept"
        #expect(await model.save(draft) && model.open.count + model.closed.count == before + 1)
        let lot = try #require(model.targets.first { $0.notes == "Bought & kept" })
        #expect(lot.title == draft.title && lot.sides.isEmpty && !lot.isClosed)
        #expect(await model.put(loose.id, into: lot.id))
        #expect(model.lot(lot.id)?.sides == [loose] && model.lot(lot.id)?.balance == loose.amount && !model.loose.contains(loose))
        #expect(await !model.delete(lot.id) && model.problem == "There are entries in this lot. Take them out first.")
        #expect(await model.put(loose.id, into: nil) && model.loose.contains(loose))
        var changed = model.draft(of: try #require(model.lot(lot.id)))
        (changed.title, changed.notes) = ("Other", "")
        #expect(await model.save(changed) && model.lot(lot.id)?.title == "Other" && model.lot(lot.id)?.notes == "")
        #expect(await model.delete(lot.id) && model.lot(lot.id) == nil)
        changed.title = " "
        #expect(await !model.save(changed) && model.problem == "Enter a name.")
    }

    @Test("the lots of invoices are only to look at")
    func business() async throws {
        let model = try await open("party-desktop.gnucash", "RECEIVABLE")
        let paid = try #require(model.closed.first), side = try #require(paid.sides.first)
        #expect(paid.isOfBusiness && model.text(paid.balance) == "$0.00" && !model.targets.contains(paid))
        #expect(await !model.put(side.id, into: nil))
        #expect(model.problem == "This belongs to an invoice, a bill or a payment, so it changes only with them.")
        #expect(await !model.delete(paid.id))
    }
}
