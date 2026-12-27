// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaBook
import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

@MainActor
@Suite("What is printed")
struct PrintTests {
    /// What the GnuCash program printed, from scripts/print-answers.py.
    private struct Answers: Decodable {
        let own: [String: String]
        let pages: [String: [[String]]]
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    private static let card = BusinessCard(
        name: "Juniper & Sons", address: "5 High St\nSpringfield", contact: "Bo Example", phone: "555 0100", fax: "555 0101", email: "bo@example.test",
        website: "https://example.test", taxNumber: "TAX-9")

    private func desk(_ phone: Phone) async throws -> (LocalBook, BusinessModel) {
        let data = try Data(contentsOf: Self.root.appendingPathComponent("Fixtures/books/business-desktop.gnucash"))
        _ = try await phone.books.add(data, named: "Business.gnucash", clock: phone.clock, ids: phone.ids)
        let tools = phone.tools
        let overview = OverviewModel(
            tools: tools, cache: SecureCache(files: FakeCacheFiles(), cryptography: FakeCryptography(), clock: phone.clock, key: Data(repeating: 1, count: 32)),
            clock: phone.clock, when: phone.when)
        await overview.refresh()
        let model = BusinessModel(tools: tools, overview: overview, clock: phone.clock, ids: phone.ids, when: phone.when)
        await model.load()
        return (tools, model)
    }

    /// "01/05/27" as the app writes it.
    private func day(_ text: String, _ model: BusinessModel) throws -> String {
        let parts = text.split(separator: "/")
        return model.dayText(try #require(Day("20\(parts[2])-\(parts[0])-\(parts[1])")))
    }

    @Test("every page says what GnuCash's own says")
    func sameAsDesktop() async throws {
        let phone = Phone()
        let (_, model) = try await desk(phone)
        #expect(await model.saveOwn(Self.card))
        let answers = try JSONDecoder().decode(Answers.self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/printed.json")))
        #expect(answers.pages.count == 5)
        for (number, printed) in answers.pages {
            let id = try #require(BusinessKind.allCases.lazy.flatMap { kind in
                model.kind = kind
                return model.documents
            }.first { $0.number == number }?.id)
            let page = try #require(model.page(for: id))
            func answer(_ name: String) -> String? { printed.first { $0.first == name && $0.count == 2 }?.last }
            func value(_ name: String) -> String? { (page.facts + page.sums + [page.left]).first { $0.name == name }?.value }
            #expect(page.title == printed[0][0].replacing("#", with: ""))
            #expect((page.state == "Draft") == printed.contains { $0[0].hasPrefix("Invoice in progress") })
            if page.state == nil {
                #expect(try value("Date") == day(#require(answer("Date:")), model))
                if !number.hasPrefix("CN") { #expect(try value("Due") == day(#require(answer("Due Date:")), model)) }
            }
            let head = try #require(printed.firstIndex { $0.first == "Date" })
            let from = try #require(printed.firstIndex { $0 == [Self.card.name] })
            #expect(page.own == printed[from..<head].map { $0[0] })
            #expect(page.partner == printed[(from - (number == "B1" ? 1 : 2))..<from].map { $0[0] })
            let net = try #require(printed.firstIndex { $0.first == "Net Price" })
            #expect(page.rows.map(\.text).sorted() == printed[(head + 1)..<net].map { $0[1] })
            for row in printed[(head + 1)..<net] {
                let own = try #require(page.rows.first { $0.text == row[1] })
                #expect(try own.date == day(row[0], model) && own.price == row[3] && own.amount == row.last)
                #expect(InvoiceNumber.money(own.quantity) == InvoiceNumber.money(row[2]))
                #expect(own.isTaxed == row.contains("T"))
            }
            #expect(value("Total") == answer("Total Price"))
            #expect(value("Tax") == (answer("Tax") == "$0.00" ? nil : answer("Tax")))
            #expect(value("Still open") == answer("Amount Due"))
            let paid = printed.filter { $0.count == 3 && $0[1].hasPrefix("Payment") }
            #expect(try page.sums.filter { $0.name.hasPrefix("Payment") }.map(\.value) == paid.map { $0[2].replacing("-", with: "\u{2212}") })
        }
    }

    @Test("on the cash basis, one that waits for its money is no draft, and keeps its date once it is paid")
    func cash() async throws {
        let phone = Phone()
        let (_, model) = try await desk(phone)
        await model.setCash(true)
        let id = try #require(model.documents.first { $0.number == "1003" }?.id)
        let before = try #require(model.page(for: id))
        #expect(before.state == nil && before.facts.map(\.name) == ["Date", "Due"] && before.left.value == "$100.00")
        let form = PaymentFormModel(try #require(model.document(id)), model)
        await form.save()
        #expect(form.isSaved)
        let after = try #require(model.page(for: id))
        #expect(after.facts.first == before.facts.first && after.left.value == "$0.00")
        // Nobody else needs to know which bank it is.
        #expect(!after.html().contains("Checking"))
    }

    @Test("what somebody typed stays text, and notes are only on it when asked for")
    func safe() async throws {
        let phone = Phone()
        let (_, model) = try await desk(phone)
        let form = DocumentFormModel(model)
        (form.newName, form.notes, form.reference) = ("<b>Ann</b> & Co", "Thank you\n<img src=x>", "PO \"7\"")
        (form.lines[0].text, form.lines[0].price, form.lines[0].discount) = ("<script>1</script>", "10", "10")
        await form.save()
        #expect(form.isSaved)
        let id = try #require(model.documents.first { $0.partnerName.hasPrefix("<b>") }?.id)
        let page = try #require(model.page(for: id)), html = page.html()
        #expect(html.contains("&lt;b&gt;Ann&lt;/b&gt; &amp; Co") && html.contains("PO &quot;7&quot;") && html.contains("&lt;script&gt;"))
        #expect(!html.contains("<script") && !html.contains("<img") && !html.contains("Thank you") && !html.contains("http"))
        #expect(page.rows.map(\.discount) == ["10%"])
        #expect(try #require(model.page(for: id, withNotes: true)).html().contains("Thank you<br>&lt;img"))
        #expect(html.contains("dir=\"ltr\"") && page.html(isRightToLeft: true).contains("dir=\"rtl\""))
    }

    @Test("the business is kept in the book where GnuCash keeps it, and other settings stay")
    func own() async throws {
        let phone = Phone()
        let (tools, model) = try await desk(phone)
        #expect(model.own == BusinessCard())
        var typed = Self.card
        (typed.name, typed.address) = ("  Juniper & Sons ", "5 High St\n\n Springfield \n")
        #expect(await model.saveOwn(typed))
        #expect(model.own == Self.card)
        #expect(try await tools.call(ListBusiness(kind: .bill)).own == Self.card)
        typed.fax = ""
        #expect(await model.saveOwn(typed))
        #expect(model.own.fax.isEmpty && model.own.phone == "555 0100")
        #expect(await model.saveOwn(.init()))
        #expect(model.own == BusinessCard())
    }
}
