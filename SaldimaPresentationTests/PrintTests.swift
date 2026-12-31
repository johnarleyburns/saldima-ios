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

    private func desk(_ phone: Phone, _ book: String = "business-desktop") async throws -> (LocalBook, BusinessModel) {
        let data = try Data(contentsOf: Self.root.appendingPathComponent("Fixtures/books/\(book).gnucash"))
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
            model.kind = number == "B1" ? .bill : .invoice
            let id = try #require(model.documents.first { $0.number == number }?.id)
            let page = try #require(model.page(for: id))
            func answer(_ name: String) -> String? { printed.first { $0.first == name && $0.count == 2 }?.last }
            func value(_ name: String) -> String? { (page.facts + page.sums + [page.left]).first { $0.name == name }?.value }
            #expect(page.title.lowercased() == printed[0][0].replacing("#", with: "").lowercased())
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
                #expect(InvoiceNumber.money(own.quantity)?.normalized() == InvoiceNumber.money(row[2])?.normalized())
                #expect(own.isTaxed == row.contains("T"))
            }
            #expect(value("Total") == answer("Total Price"))
            #expect(value("Tax") == (answer("Tax") == "$0.00" ? nil : answer("Tax")))
            #expect(value("Amount due") == answer("Amount Due"))
            let paid = printed.filter { $0.count == 3 && $0[1].hasPrefix("Payment") }
            #expect(page.sums.filter { $0.name.hasPrefix("Payment") }.map(\.value) == paid.map { $0[2].replacing("-", with: "\u{2212}") })
        }
    }

    @Test("with everything on it, and as a tax invoice, it says what GnuCash's pages say", arguments: ["business-desktop", "party-desktop"])
    func styles(book: String) async throws {
        struct Pages: Decodable { let all, tax: [[String]] }
        let phone = Phone(), (_, model) = try await desk(phone, book)
        var page = PageChoices()
        page.parts = Set(PageChoices.Part.allCases)
        let answers = try JSONDecoder().decode([String: Pages].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/styles.json")))
            .filter { $0.key.hasPrefix(book) }
        #expect(answers.count >= 4)
        for style in [PageChoices.Style.usual, .tax] {
            page.style = style
            #expect(await model.savePage(page))
            #expect(model.pageChoices == page)
            for (name, one) in answers {
                let number = name.split(separator: " ").last.map(String.init) ?? "", printed = style == .tax ? one.tax : one.all
                // One that was never posted has no date there.
                guard let id = model.documents.first(where: { $0.number == number })?.id, let mine = model.page(for: id) else { continue }
                let head = try #require(printed.firstIndex { $0.first == "Date" }), titles = printed[head]
                let end = try #require(printed[(head + 1)...].firstIndex { $0[0].firstMatch(of: /^\d\d\/\d\d\/\d\d$/) == nil || $0.contains { $0.hasPrefix("Payment") } })
                #expect(end - head - 1 == mine.rows.count, "\(name)")
                func value(_ title: String) -> String? { mine.facts.first { $0.name == title }?.value }
                if style == .usual {
                    let partner = try #require(value("Customer number"))
                    #expect(printed.contains([partner]), "\(name)")
                    #expect((printed.first { $0[0] == "Job number:" }?.last).map { number in value("Job")?.hasPrefix(number + " ") == true } ?? (value("Job") == nil), "\(name)")
                    let taxes = printed[end...].drop { $0[0] != "Net Price" }.dropFirst().prefix { $0[0] != "Total Price" }
                    #expect(mine.sums.drop { $0.name != "Before tax" }.dropFirst().prefix { $0.name != "Total" }.map { [$0.name, $0.value] } == Array(taxes), "\(name)")
                }
                for row in printed[(head + 1)..<end] {
                    let own = try #require(mine.rows.first { $0.text == row[1] }, "\(name) \(row)")
                    if style == .usual {
                        #expect((own.tax.isEmpty ? "$0.00" : own.tax) == row[row.count - 2].replacing("-", with: "\u{2212}"), "\(name) \(row)")
                    } else if titles.contains("Tax Rate") {
                        #expect((own.taxRate.isEmpty ? "n/a" : own.taxRate) == row[row.count - 3] && own.whole == row[row.count - 1].replacing("-", with: "\u{2212}"), "\(name) \(row)")
                    }
                }
            }
        }
    }

    @Test("the look of reports is kept with the book, beside that of invoices")
    func look() async throws {
        let phone = Phone(), (tools, model) = try await desk(phone)
        let report = ReportModel(.balanceSheet, tools: tools, clock: phone.clock, when: phone.when)
        await report.load()
        #expect(model.reportPaper == ReportPaper() && !report.html(paper: model.reportPaper).contains("nth-child"))
        var page = PageChoices()
        (page.title, page.logo) = ("Rechnung", Data([1, 2, 3]))
        #expect(await model.savePage(page))
        #expect(await model.saveOwn(Self.card))
        var look = ReportLook()
        (look.font, look.color, look.hasStripes, look.hasBusiness, look.hasLogo, look.saysDay) = (.serif, .blue, true, true, true, true)
        (look.madeBy, look.madeFor, look.closing) = (" J. <Burns> ", "The board", "Not audited")
        #expect(await model.saveLook(look))
        #expect(model.pageChoices.title == "Rechnung" && model.pageChoices.reports?.madeBy == "J. <Burns>")
        let paper = model.reportPaper, html = report.html(paper: paper)
        #expect(paper.logo == page.logo && paper.own.first == Self.card.name)
        for part in ["nth-child(even)", "ui-serif", "#1f4e8c", "Prepared by J. &lt;Burns&gt;", "Prepared for The board", "Not audited", "Printed on ", "height: 76pt", "Juniper &amp; Sons"] {
            #expect(html.contains(part), "\(part)")
        }
        #expect(await model.saveLook(.init()))
        #expect(model.pageChoices.reports == nil && model.pageChoices.logo != nil && model.reportPaper == ReportPaper())
    }

    @Test("a word is found in a report")
    func search() async throws {
        let phone = Phone(), (tools, _) = try await desk(phone)
        let report = ReportModel(.accountSummary, tools: tools, clock: phone.clock, when: phone.when)
        await report.load()
        #expect(report.rows(with: " ") == report.rows && report.rows(with: "no such words").isEmpty)
        let some = try #require(report.rows.first { !$0.title.isEmpty && !$0.isHeading })
        let found = report.rows(with: some.title.lowercased())
        #expect(found.contains(some) && found.count < report.rows.count)
    }

    @Test("what is chosen for the page is kept with the book, and moves with it")
    func kept() async throws {
        let phone = Phone(), (_, model) = try await desk(phone)
        #expect(model.pageChoices == PageChoices())
        var page = PageChoices()
        (page.style, page.title, page.payable, page.contact, page.closing) = (.receipt, " Rechnung ", "Pay to", "Questions to", "Thank you\n<b>all</b>")
        page.parts = [.quantity, .price]
        // A file from before there were logos still counts.
        let old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(page)) as? [String: Any]
        #expect(old?["logo"] == nil && old?["logoHeight"] == nil)
        (page.logo, page.logoHeight) = (Data(repeating: 1, count: 2_000_001), 500)
        #expect(await model.savePage(page) == false)
        #expect(model.problem == "This picture is too large.")
        page.logo = Data([1, 2, 3])
        #expect(await model.saveOwn(Self.card))
        #expect(await model.savePage(page))
        let id = try #require(model.documents.first { $0.number == "1001" }?.id), mine = try #require(model.page(for: id)), html = mine.html()
        #expect(mine.isNarrow && mine.title == "Rechnung 1001" && mine.facts.map(\.name) == ["Date"])
        #expect(mine.closing == ["Pay to Juniper & Sons", "Questions to Bo Example 555 0100 bo@example.test", "Thank you\n<b>all</b>"])
        #expect(html.contains("3 \u{D7} $0.33") && html.contains("Thank you<br>&lt;b&gt;all") && !html.contains("01/05"))
        #expect(mine.sums.map(\.name) == ["Total"])
        // The room for it. The picture itself is drawn by whoever prints.
        #expect(mine.logo == Data([1, 2, 3]) && mine.logoHeight == 200 && html.contains("<body><div style=\"height: 212pt\"></div>"))
        // On a bill it is the word of whoever sent it.
        model.kind = .bill
        let bill = try #require(model.documents.first).id
        let printed = try #require(model.page(for: bill))
        #expect(printed.closing.isEmpty && printed.logo == nil && !printed.html().contains("height: 212pt"))
        let book = try #require(phone.books.open), copy = try phone.books.archive(book.id, clock: phone.clock)
        let again = try await phone.books.add(copy, named: "Copy.zip", clock: phone.clock, ids: phone.ids)
        #expect(again.id != book.id && phone.books.page(of: again.id) == phone.books.page(of: book.id) && phone.books.page(of: again.id) != nil)
        let beside = try await phone.books.addCopy(Data(contentsOf: phone.books.file(of: book.id)), named: "Beside", attachmentsOf: book.id, clock: phone.clock, ids: phone.ids)
        #expect(phone.books.page(of: beside.id) != nil)
    }

    @Test("headings of one's own, another place and color, and a word of thanks once it is paid")
    func extras() async throws {
        let phone = Phone(), (_, model) = try await desk(phone)
        #expect(await model.saveOwn(Self.card))
        let paid = try #require(model.documents.first { $0.number == "1001" }?.id), open = try #require(model.documents.first { $0.number == "1002" }?.id)
        var page = PageChoices(), more = PageExtras()
        more.words = ["tax": " GST ", "due": "To pay", "price": ""]
        (more.font, more.color, more.isTurned, more.saysDay, more.received) = (.serif, .blue, true, true, "Payment received, thank you!")
        page.more = more
        #expect(await model.savePage(page))
        #expect(model.pageChoices.more?.words == ["tax": "GST", "due": "To pay"])
        let one = try #require(model.page(for: open)), html = one.html()
        #expect(one.left.name == "To pay" && one.sums.map(\.name) == ["Before tax", "GST", "Total"] && one.columns.map(\.title).contains("GST"))
        #expect(html.contains("ui-serif") && html.contains("#1f4e8c") && !one.closing.contains("Payment received, thank you!") && one.closing.last?.hasPrefix("Printed on ") == true)
        let customer = try #require(html.range(of: "Example Client")), business = try #require(html.range(of: "Juniper"))
        #expect(customer.lowerBound < business.lowerBound)
        #expect(model.page(for: paid)?.closing.first == "Payment received, thank you!")
        // Nothing chosen is nothing kept, as in books from before.
        page.more = PageExtras()
        #expect(await model.savePage(page))
        #expect(model.pageChoices == PageChoices())
    }

    @Test("a discount says what it takes off")
    func takenOff() async throws {
        let phone = Phone(), (_, model) = try await desk(phone), form = DocumentFormModel(model)
        (form.newName, form.lines[0].text, form.lines[0].quantity, form.lines[0].price, form.lines[0].discount) = ("Ann", "Work", "3", "9.99", "10")
        await form.save()
        var page = PageChoices(), more = PageExtras()
        more.showsTakenOff = true
        page.more = more
        #expect(await model.savePage(page))
        let id = try #require(model.documents.first { $0.partnerName == "Ann" }?.id), printed = try #require(model.page(for: id))
        #expect(printed.rows.map(\.takenOff) == ["$3.00"] && printed.rows.map(\.amount) == ["$26.97"] && printed.columns.map(\.title).contains("Taken off"))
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
