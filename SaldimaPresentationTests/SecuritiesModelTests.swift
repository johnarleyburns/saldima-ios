// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaClient
@testable import SaldimaPresentation
import SaldimaTestKit

@MainActor
@Suite("The list of shares")
struct SecuritiesModelTests {
    @Test("one is changed, added and taken out")
    func edits() async throws {
        let phone = Phone(), url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/currency-desktop.gnucash")
        _ = try await phone.books.add(Data(contentsOf: url), named: "Currencies.gnucash", clock: phone.clock, ids: phone.ids)
        var changes = 0
        let model = SecuritiesModel(tools: phone.tools) { changes += 1 }
        await model.load()
        let held = try #require(model.securities?.first { $0.accounts > 0 })
        var draft = model.draft(of: held)
        #expect(!draft.canBeRemoved && draft.isComplete)
        #expect(await model.remove(draft) == false)
        (draft.security.card.name, draft.security.card.code) = ("Another name", " NEWS ")
        #expect(await model.save(draft))
        #expect(model.securities?.contains { $0.card == .init(market: held.card.market, code: "NEWS", name: "Another name") } == true && changes == 1)

        var new = model.new()
        #expect(!new.isComplete)
        (new.security.card.name, new.security.card.code) = ("Pine", "NEWS")
        new.security.card.market = held.card.market
        #expect(await model.save(new) == false)
        #expect(model.problem == "There are other shares with this symbol and market.")
        new.security.card.market = ""
        #expect(await model.save(new))
        let pine = try #require(model.securities?.first { $0.card.name == "Pine" })
        #expect(model.about(pine) == "NEWS, OTHER" && model.problem == nil)
        #expect(await model.remove(model.draft(of: pine)))
        #expect(model.securities?.contains { $0.card.name == "Pine" } == false && changes == 3)
        #expect(SecuritiesModel.parts(with: 12).prefix(3) == [1, 10, 12] && SecuritiesModel.parts(with: 10).count == 10)
    }
}
