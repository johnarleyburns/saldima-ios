// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaBook
import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

@MainActor
@Suite("Checks to print")
struct CheckModelTests {
    private let phone = Phone()
    private let tools: LocalBook

    init() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/check-desktop.gnucash")
        _ = try await phone.books.add(Data(contentsOf: url), named: "Checks.gnucash", clock: phone.clock, ids: phone.ids)
        tools = phone.tools
    }

    private func all() async throws -> CheckModel {
        let bank = try #require(try await tools.call(GetOverview()).accounts.first { $0.type == "BANK" }).id
        let model = CheckModel(account: bank, tools: tools, ids: phone.ids, when: phone.when)
        await model.load()
        return model
    }

    private func texts(_ sheet: [CheckText]) -> [[String]] { sheet.map(\.lines) }

    @Test("one payment says all that its entry says")
    func one() async throws {
        let list = try await all()
        #expect(list.checks.map { list.title($0) + ", " + list.detail($0) + ", " + list.amount($0) } == [
            "Cedar Tools, May 6, 2026 \u{B7} 1045, $21.00", "Birch Bakery, Apr 5, 2026 \u{B7} 1044, $0.07", "Alder Lane Homes, Mar 4, 2026 \u{B7} 1043, $900.00",
            "Juniper Supply Company, Feb 3, 2026 \u{B7} 1042, $1,234.56",
        ])
        #expect(list.sheets.isEmpty && !list.isSingle)
        let model = CheckModel(transaction: try #require(list.checks.last).id, tools: tools, ids: phone.ids, when: phone.when)
        await model.load()
        #expect(model.isSingle && model.picked.count == 1 && model.asksForAddress && model.address == "Juniper Supply Company" && model.places == ["Top", "Middle", "Bottom"])
        model.address += "\n12 Mill Road"
        #expect(texts(model.sheets[0]) == [
            ["Juniper Supply Company"], ["02/03/2026"], ["One Thousand Two Hundred Thirty Four and 56/100"], ["***1,234.56***"], ["Juniper Supply Company", "12 Mill Road"], ["Their invoice 77"]])
        model.choices.layout = "voucher"
        #expect(model.places.isEmpty && texts(model.sheets[0]).contains(["For the office"]))
        model.choices.layout = "letter-stubs"
        #expect(texts(model.sheets[0]).contains(["Expenses:Office", "Expenses:Meals"]) && texts(model.sheets[0]).contains(["$1,200.50", "$34.06"]))
        #expect(model.fileName == "Juniper Supply Company")
    }

    @Test("dates as one likes them")
    func dates() async throws {
        let model = try await all(), day = Day("2026-02-03")!
        #expect(CheckChoices.DateStyle.allCases.dropLast().map { model.text(day, $0) } == ["02/03/2026", "02/03/2026", "03/02/2026", "03.02.2026", "2026-02-03", "February 3, 2026"])
        for (pattern, text) in [("%d %b %y", "03 Feb 26"), ("%A, %e %B %Y", "Tuesday, 3 February 2026"), ("100%% %q", "100% %q"), ("", "")] {
            model.choices.pattern = pattern
            #expect(model.text(day, .pattern) == text)
        }
    }

    @Test("several on a sheet, with a layout of one's own that stays with the book")
    func several() async throws {
        let model = try await all()
        for check in model.checks { model.turn(check.id) }
        model.turn(model.checks[0].id)
        #expect(!model.asksForAddress && model.sheets.count == 1 && model.sheets[0].first?.lines == ["Juniper Supply Company"] && model.fileName == "Checks")
        model.choices.place = 1
        #expect(model.sheets.count == 2)
        #expect(!model.isOwn)
        model.makeOwn()
        #expect(model.isOwn && model.layout.title == "Own layout" && model.layout.items == CheckLayout.usual[0].items)
        var layout = model.layout
        (layout.title, layout.items) = ("Ours", [.init(.payee, 10, 20), .init(.number, 30, 40)])
        model.change(layout)
        #expect(texts(model.sheets[0]).prefix(2) == [["Juniper Supply Company"], ["1042"]])
        (model.choices.right, model.choices.dates) = (3.5, .iso)
        await model.keep()
        #expect(model.problem == nil)

        let again = try await all()
        #expect(again.choices == model.choices && again.layout.title == "Ours")
        // It goes with every copy of the book.
        let book = try #require(phone.books.open), copy = try phone.books.archive(book.id, clock: phone.clock)
        let other = try await phone.books.add(copy, named: "Copy.zip", clock: phone.clock, ids: phone.ids)
        #expect(phone.books.checks(of: other.id) == phone.books.checks(of: book.id) && phone.books.checks(of: other.id) != nil)

        // From GnuCash, and gone again.
        again.takeIn(Data(CheckLayout.usual[3].file.utf8))
        #expect(again.layout.title == "Quicken Wallet" && again.isOwn && again.choices.own.count == 2)
        again.takeIn(Data("Hello".utf8))
        #expect(again.problem == "This is not a check format of GnuCash.")
        again.deleteOwn()
        #expect(!again.isOwn && again.choices.own.map(\.title) == ["Ours"])
    }

    @Test("the address comes from the vendor of that name")
    func address() async throws {
        let done = try await tools.call(SavePartner(kind: .bill, id: phone.ids.guid(), card: .init(name: "Cedar Tools", address: ["7 Hill Street", "Austin TX"])))
        _ = done
        let model = try await all()
        model.turn(model.checks[0].id)
        #expect(model.address == "Cedar Tools\n7 Hill Street\nAustin TX")
        model.turn(model.checks[0].id)
        #expect(model.address.isEmpty)
    }
}
