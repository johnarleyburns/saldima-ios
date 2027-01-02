// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

@Suite("Invoices from a file")
struct InvoiceFileTests {
    private func read(_ text: String, dayFirst: Bool = false) throws -> InvoiceFile {
        try InvoiceFile(Data(text.utf8), dayFirst: dayFirst, today: "2027-06-16")
    }

    /// num/denom as one number, in millionths.
    private func millionths(_ text: String) -> Int64? { InvoiceFile.number(text).map { $0.num * (1_000_000 / $0.denom) } }

    @Test("numbers are read exactly, however the file writes them", arguments: [
        ("200", 200_000_000), ("0.125", 125_000), ("1,234.50", 1_234_500_000), ("1.234,50", 1_234_500_000), ("$20", 20_000_000),
        ("-5.5", -5_500_000), ("(5.5)", -5_500_000), ("1,5", 1_500_000), ("1,234", 1_234_000_000), ("1,234,567", 1_234_567_000_000),
        (".5", 500_000), ("1 000,25", 1_000_250_000),
    ] as [(String, Int64)])
    func numbers(text: String, expected: Int64) { #expect(millionths(text) == expected) }

    @Test("what is no number is refused, never guessed", arguments: ["", "abc", "1.2.3,4,5x", "-", "1e5", "12345678901234567890"])
    func noNumber(text: String) { #expect(InvoiceFile.number(text) == nil) }

    @Test("GnuCash's own file has no headings and says the head once")
    func desktop() throws {
        let file = try read("""
            1001,2027-01-05,000001,PO 7,"Thanks, all",2027-01-05,Representation,Hours,Income:Fees,1.5,200.00,,,,,,,2027-01-06,2027-02-05,Assets:Accounts Receivable,,
            1001,,,,,2027-01-05,Copies,,Income:Fees,3,0.33,,,,,,,,,,,
            1002,2027-01-07,000002,,,2027-01-07,Letter,,Income:Fees,1,75.00,,,,,,,,,,,
            """)
        #expect(file.items.map(\.number) == ["1001", "1002"])
        let first = try #require(file.items.first)
        #expect(first.partnerNumber == "000001" && first.reference == "PO 7" && first.notes == "Thanks, all")
        #expect(first.posted == "2027-01-06" && first.due == "2027-02-05" && first.problem == nil)
        #expect(first.lines.map(\.text) == ["Representation", "Copies"] && first.lines.map(\.account) == ["Income:Fees", "Income:Fees"])
        #expect(file.items.last?.posted == nil)
    }

    @Test("with headings, the columns can be in any order")
    func headings() throws {
        let file = try read("Rate,Invoice Number,Client Name,Invoice Date,Due Date,Description,Qty\n75.00,7,Example,03/25/2027,04/24/2027,Letter,2\n")
        let one = try #require(file.items.first)
        #expect(one.number == "7" && one.partnerName == "Example" && one.opened == "2027-03-25" && one.due == "2027-04-24")
        #expect(one.posted == nil && !file.hasUnclearDates)
    }

    @Test("one clear date settles all of them, and otherwise the person does")
    func dates() throws {
        let clear = try read("id,owner_name,date_opened,price\n1,A,03/04/2027,5\n2,A,25/04/2027,5\n")
        #expect(clear.items.map(\.opened) == ["2027-04-03", "2027-04-25"])
        let open = "id,owner_name,date_opened,price\n1,A,03/04/2027,5\n"
        #expect(try read(open).hasUnclearDates && read(open).items.map(\.opened) == ["2027-03-04"])
        #expect(try read(open, dayFirst: true).items.map(\.opened) == ["2027-04-03"])
    }

    @Test("what cannot be taken says why, and holds nothing else up")
    func problems() throws {
        let file = try read("""
            id,owner_name,date_opened,price,quantity,discount,taxable,tax_table
            1,A,2027-01-05,free,1,,,
            2,A,2027-01-05,5,1,10,,
            3,A,2027-01-05,5,1,,Y,Sales
            4,A,2027-01-05,5,1,,,
            4,B,2027-01-05,5,1,,,
            5,A,2027-01-05,5,1,,,
            ,A,2027-01-05,5,1,,,

            """)
        #expect(file.items.map { $0.problem != nil } == [true, false, false, true, false])
        #expect(file.items[1].lines.first?.discount == LineDiscount(amount: try Money(num: 10, denom: 1), isPercent: true))
        #expect(file.items[2].lines.first?.tax == "Sales")
        #expect(file.warnings == ["Row 7 has no invoice number."])
        #expect(throws: ImportFormatError.self) { try read("Date,Description,Amount\n2027-01-05,Shop,5\n") }
    }
}

@Suite("Invoices and bills on the phone")
@MainActor
struct InvoiceModelTests {
    private let phone = Phone()

    private func desk() async throws -> (tools: LocalBook, overview: OverviewModel, model: BusinessModel) {
        try await phone.addBook()
        let tools = phone.tools
        let overview = OverviewModel(
            tools: tools, cache: SecureCache(files: FakeCacheFiles(), cryptography: FakeCryptography(), clock: phone.clock, key: Data(repeating: 1, count: 32)),
            clock: phone.clock, when: phone.when)
        await overview.refresh()
        let model = BusinessModel(tools: tools, overview: overview, clock: phone.clock, ids: phone.ids, when: phone.when) {
            await overview.refreshAfterChange()
        }
        await model.load()
        return (tools, overview, model)
    }

    private func income(_ overview: OverviewModel) throws -> Guid {
        try #require(overview.overview?.accounts.first { $0.type == "INCOME" && !$0.placeholder }?.id)
    }

    private func sums(_ tools: LocalBook) async throws -> [String: String] {
        let accounts = try await tools.call(GetOverview()).accounts
        return Dictionary(accounts.filter { $0.type == "RECEIVABLE" || $0.type == "BANK" }.map { ($0.type, $0.balance.rawValue) }) { first, _ in first }
    }

    @Test("written, posted, paid in part, and every step is taken back")
    func life() async throws {
        let (tools, overview, model) = try await desk()
        #expect(!model.isUsed && model.summary == "Nothing open")
        let form = DocumentFormModel(model)
        form.newName = "Example Client"
        #expect(form.canSave)
        form.lines[0].text = "Tax return"
        form.lines[0].quantity = "1.5"
        form.lines[0].price = "1,200.00"
        form.lines[0].account = try income(overview)
        form.addLine()
        form.lines[1].text = "Copies"
        form.lines[1].price = "ten"
        #expect(!form.canSave && form.total == nil)
        form.lines[1].price = "0.99"
        #expect(form.lines[1].account == form.lines[0].account && form.total == "$1,800.99")
        await form.save()
        #expect(form.isSaved && form.problem == nil)
        // Pressing Save twice makes no second one.
        await form.save()
        let draft = try #require(model.documents.first)
        #expect(model.documents.count == 1 && model.partners.count == 1 && draft.number == "000001")
        #expect(model.sections.map(\.title) == ["Drafts"] && draft.canEdit)
        #expect(try await sums(tools)["RECEIVABLE"] == "0.00")

        let days = model.postingDays(draft)
        await model.post(draft.id, on: days.day, due: days.due)
        #expect(model.problem == nil)
        let posted = try #require(model.document(draft.id))
        #expect(posted.open.rawValue == "1800.99" && posted.due?.rawValue == "2027-07-16" && !posted.canEdit)
        #expect(model.summary == "$1,800.99 to come in")
        #expect(try await sums(tools)["RECEIVABLE"] == "1800.99")

        let payment = PaymentFormModel(posted, model)
        #expect(payment.amount == "1800.99" && payment.canSave)
        payment.amount = "2000"
        await payment.save()
        #expect(!payment.isSaved && payment.problem == "That is more than what is open.")
        payment.amount = "800.99"
        await payment.save()
        #expect(payment.isSaved)
        let paid = try #require(model.document(draft.id))
        #expect(paid.open.rawValue == "1000.00" && paid.payments.map(\.amount.rawValue) == ["800.99"])
        #expect(try await sums(tools) == ["RECEIVABLE": "1000.00", "BANK": "800.99"])
        await model.unpost(draft.id)
        #expect(model.problem == "It has payments. Take those back first.")

        await model.takeBack(payment: try #require(paid.payments.first?.id))
        await model.unpost(draft.id)
        #expect(model.problem == nil && model.document(draft.id)?.posted == nil)
        await model.deletePartner(try #require(model.partners.first?.id))
        #expect(model.problem?.contains("cannot be deleted") == true)
        await model.delete(draft.id)
        await model.deletePartner(try #require(model.partners.first?.id))
        #expect(!model.isUsed && model.partners.isEmpty)
        #expect(try await sums(tools) == ["RECEIVABLE": "0.00", "BANK": "0.00"])
    }

    @Test("lines change places, and stay there")
    func order() async throws {
        let (_, overview, model) = try await desk()
        let form = DocumentFormModel(model)
        form.newName = "A"
        for (index, text) in ["One", "Two", "Three"].enumerated() {
            if index > 0 { form.addLine() }
            (form.lines[index].text, form.lines[index].price, form.lines[index].account) = (text, "10", try income(overview))
        }
        let last = form.lines[2].id
        #expect(!form.canMove(last, by: 1) && form.canMove(last, by: -1))
        form.move(last, by: -1)
        form.move(last, by: -1)
        form.move(last, by: -1)
        #expect(form.lines.map(\.text) == ["Three", "One", "Two"])
        await form.save()
        #expect(form.isSaved && model.documents.first?.lines.map(\.text) == ["Three", "One", "Two"])
    }

    @Test("everything that is linked to something, in one list")
    func links() async throws {
        let (tools, overview, model) = try await desk()
        let id = phone.ids.guid(), day = try #require(Day("2027-06-01"))
        _ = try await tools.call(SaveDocument(
            kind: .bill, id: id, partner: .new(.init(name: "Paper Mill"), number: ""), number: "77", opened: day, reference: "", notes: "",
            lines: [.init(date: day, text: "Paper", quantity: "1", price: "50", accountId: try #require(overview.overview?.accounts.first { $0.type == "EXPENSE" && !$0.placeholder }?.id))]))
        let list = LinksModel(tools: tools, overview: overview, business: model, clock: phone.clock, when: phone.when)
        await list.load()
        #expect(list.isKnown && list.isEmpty)
        _ = try await tools.call(LinkDocument(id: id, link: "https://example.com/77"))
        let store = try await tools.opened().store
        let bank = try #require(overview.overview?.accounts.first { $0.type == "BANK" && !$0.placeholder }?.id)
        try await phone.post(store, "2027-05-02", "Lease", from: try income(overview), to: bank, 10_00, link: "file:///home/me/The%20lease.pdf")
        try await phone.post(store, "2027-05-03", "Pens", from: try income(overview), to: bank, 10_00, link: "receipts/00000000-0000-0000-0000-000000000001.jpg")
        await list.load()
        #expect(list.documents.map(\.title) == ["Bill 77, Paper Mill"] && list.documents.map(\.link) == ["example.com"])
        #expect(list.documents.first?.page != nil)
        #expect(list.entries.map(\.link) == ["The lease.pdf"] && list.entries.first?.page == nil)
    }

    /// What GnuCash 5.16 writes for the same lines with "Accumulate Splits" off and on, and a memo.
    @Test("each line can stay by itself, with a memo and in the account that was chosen")
    func postsSeparately() async throws {
        let (tools, overview, model) = try await desk()
        let store = try await tools.opened().store, day = try #require(Day("2027-06-01")), fees = try income(overview)
        let other = try await store.createAccount(.init(name: "Owed by friends", type: .receivable), ids: phone.ids)
        var sides: [[String]] = []
        for (number, isSeparate) in [("1", true), ("2", false)] {
            let id = phone.ids.guid()
            _ = try await tools.call(SaveDocument(
                kind: .invoice, id: id, partner: .new(.init(name: "A" + number), number: ""), number: number, opened: day, reference: "", notes: "",
                lines: [
                    .init(date: day, text: "Representation", quantity: "1.5", price: "200", accountId: fees),
                    .init(date: day, text: "More work", quantity: "1", price: "50", accountId: fees),
                ]))
            await overview.refreshAfterChange()
            await model.load()
            #expect(model.holders(try #require(model.document(id))).contains { $0.id == other })
            await model.post(id, on: phone.clock.now(), due: phone.clock.now(), account: other, memo: " My memo ", isSeparate: isSeparate)
            #expect(model.problem == nil)
            let entry = try #require(try await store.transactions().first { $0.description == "A" + number })
            sides.append(try entry.splits.map { "\($0.accountGuid == other ? "owed" : "fees") \(try $0.value.written()) \($0.memo)" }.sorted())
        }
        #expect(sides == [["fees -300.00 Representation", "fees -50.00 More work", "owed 350.00 My memo"], ["fees -350.00 My memo", "owed 350.00 My memo"]])
    }

    @Test("a payment that belongs to an invoice cannot be bent, and a posted invoice not deleted from the register")
    func protected() async throws {
        let (tools, overview, model) = try await desk()
        let id = phone.ids.guid(), day = try #require(Day("2027-06-01"))
        _ = try await tools.call(SaveDocument(
            kind: .invoice, id: id, partner: .new(.init(name: "A"), number: ""), number: "9", opened: day, reference: "", notes: "",
            lines: [.init(date: day, text: "Work", quantity: "1", price: "50", accountId: try income(overview))]))
        _ = try await tools.call(MoveDocument(id: id, step: .post(on: day, due: day)))
        await overview.refreshAfterChange()
        let bank = try #require(overview.overview?.accounts.first { $0.type == "BANK" && !$0.placeholder }?.id)
        let payment = phone.ids.guid(), amount = try #require(Amount("50.00")), other = try #require(Amount("40.00")), minus = try #require(Amount("-40.00"))
        _ = try await tools.call(PayDocument(id: id, paymentId: payment, amount: amount, date: day, accountId: bank))
        await model.load()
        #expect(model.sections.map(\.title) == ["Paid"])
        let holder = try #require(overview.overview?.accounts.first { $0.type == "RECEIVABLE" }?.id)
        await #expect(throws: ToolFailure.self) {
            _ = try await tools.call(ChangeEntry(
                transactionId: payment, date: day, description: "A",
                sides: [.init(accountId: bank, amount: other), .init(accountId: holder, amount: minus)]))
        }
        // From each to the invoice, and neither is reversed behind its back.
        let posted = try #require(try await tools.call(GetAccountActivity(accountId: holder)).entries.first { $0.transactionId != payment }?.transactionId)
        for one in [payment, posted] {
            let paper = try #require(try await tools.call(GetTransaction(transactionId: one)).transaction.paper)
            #expect(paper == .init(id: id, kind: .invoice, number: "9", isCreditNote: false))
            await #expect(throws: ToolFailure.self) { _ = try await tools.call(ReverseEntry(transactionId: one, date: day)) }
        }
        // Its day and its words are free.
        _ = try await tools.call(ChangeEntry(transactionId: payment, date: try #require(Day("2027-06-02")), description: "A, by check"))
        await model.load()
        #expect(model.document(id)?.payments.first?.date.rawValue == "2027-06-02")
    }

    private let file = """
        id,owner_id,owner_name,email,date_opened,desc,quantity,price,account
        1001,1,Example Client,a@example.com,2027-05-01,Tax return,1.5,200.00,No such account
        1001,,,,,Copies,3,0.33,
        1002,2,Another Client,,2027-05-02,Letter,1,75.00,

        """

    @Test("a file adds drafts with their customers; the same file again adds nothing; a changed one changes the draft")
    func imports() async throws {
        let (tools, overview, model) = try await desk()
        let first = InvoiceImportModel(model)
        first.read(Data(file.utf8))
        #expect(first.problem == nil && first.usable == 2 && !first.posts && first.needsFallback)
        #expect(first.rows.map(\.amount) == ["$300.99", "$75.00"])
        #expect(first.rows.first?.summary == "May 1, 2027, 2 lines, New customer")
        first.fallback = try income(overview)
        await first.add()
        #expect(first.outcome == "2 invoices added as drafts." && first.problem == nil)
        #expect(model.documents.map(\.number).sorted() == ["1001", "1002"] && model.partners.map(\.number) == ["2", "1"])
        #expect(try await sums(tools)["RECEIVABLE"] == "0.00")

        let second = InvoiceImportModel(model)
        second.read(Data(file.utf8))
        #expect(second.usable == 0 && !second.canAdd)

        let third = InvoiceImportModel(model)
        third.read(Data(file.replacing("75.00", with: "80.00").utf8))
        #expect(third.usable == 1)
        await third.add()
        #expect(model.documents.count == 2 && model.documents.first { $0.number == "1002" }?.total?.rawValue == "80.00")

        let fourth = InvoiceImportModel(model)
        fourth.read(Data(file.replacing("75.00", with: "80.00").utf8))
        fourth.posts = true
        #expect(fourth.usable == 2)
        await fourth.add()
        #expect(fourth.outcome == "2 invoices added and posted.")
        #expect(try await sums(tools)["RECEIVABLE"] == "380.99")
        let fifth = InvoiceImportModel(model)
        fifth.read(Data(file.utf8))
        fifth.posts = true
        #expect(fifth.usable == 0)
    }

    @Test("sales tax and a discount, from the form to the payment")
    func salesTax() async throws {
        let (tools, overview, model) = try await desk()
        let form = DocumentFormModel(model)
        (form.newName, form.lines[0].text, form.lines[0].price) = ("Example Client", "Goods", "100")
        form.lines[0].account = try income(overview)
        #expect(form.taxRates.isEmpty && form.total == "$100.00" && form.taxText == nil)
        let tax = form.newTax()
        #expect(!tax.canSave)
        (tax.name, tax.parts[0].amount) = ("Texas", "8.25")
        await tax.save()
        #expect(tax.isSaved && tax.problem == nil)
        form.lines[0].tax = tax.taxId
        #expect(form.taxRates.map(form.name) == ["Texas (8.25%)"] && form.total == "$108.25" && form.taxText == "$8.25")
        form.lines[0].discount = "ten"
        #expect(!form.canSave && form.total == nil)
        form.lines[0].discount = "10"
        #expect(form.total == "$97.43" && form.extras(form.lines[0]) == "10% off, Texas (8.25%)")
        form.lines[0].isPercent = false
        #expect(form.total == "$97.43" && form.extras(form.lines[0]) == "$10.00 off, Texas (8.25%)")
        form.lines[0].isTaxIncluded = true
        #expect(form.total == "$89.18")
        form.lines[0].isTaxIncluded = false
        form.addLine()
        #expect(form.lines[1].tax == tax.taxId)
        await form.save()
        #expect(form.isSaved && form.problem == nil)

        let draft = try #require(model.documents.first)
        #expect(draft.total?.rawValue == "97.43" && draft.canEdit && draft.lines.map(\.amount.rawValue) == ["90.00"])
        #expect(draft.taxes.map(\.account) == ["Sales tax"] && draft.taxes.map(\.amount.rawValue) == ["7.43"])
        let again = DocumentFormModel(model, editing: draft)
        #expect(again.lines[0].discount == "10" && !again.lines[0].isPercent && again.lines[0].tax == tax.taxId && again.total == "$97.43")
        let days = model.postingDays(draft)
        await model.post(draft.id, on: days.day, due: days.due)
        #expect(model.problem == nil)
        #expect(try await sums(tools)["RECEIVABLE"] == "97.43")

        // Hidden for new ones, and still named on this one.
        #expect(model.taxRates.count == 1)
        #expect(try model.extras(#require(model.document(draft.id)?.lines.first)) == ["$10.00 off", "Texas (8.25%)"])
        await model.deleteTax(tax.taxId)
        #expect(model.problem?.contains("cannot be deleted") == true)
        let same = TaxFormModel(model)
        (same.name, same.parts[0].amount) = ("texas", "5")
        await same.save()
        #expect(!same.isSaved && same.problem == "There is a sales tax with this name already.")
    }

    @Test("a credit note is written, used for an invoice, and the rest is given back", arguments: [false, true])
    func creditNote(isCash: Bool) async throws {
        let (tools, overview, model) = try await desk()
        await model.setCash(isCash)
        func write(_ price: String, isCredit: Bool) async throws -> Guid {
            let form = DocumentFormModel(model, isCreditNote: isCredit)
            if let known = model.partners.first { form.partner = known.id } else { form.newName = "Example Client" }
            (form.lines[0].text, form.lines[0].price, form.lines[0].account) = ("Goods", price, try income(overview))
            #expect(form.total == "$\(price)" && form.isCreditNote == isCredit)
            let before = Set(model.documents.map(\.id))
            await form.save()
            #expect(form.isSaved && form.problem == nil)
            let id = try #require(model.documents.first { !before.contains($0.id) }?.id)
            if !isCash { await model.post(id, on: phone.clock.now(), due: phone.clock.now()) }
            return id
        }
        let invoice = try await write("100.00", isCredit: false), note = try await write("130.00", isCredit: true)
        let written = try #require(model.document(note))
        #expect(written.isCreditNote && written.total?.rawValue == "130.00" && written.open.rawValue == "-130.00")
        #expect(written.lines.first?.quantity == "1" && model.openText(written) == "$130.00" && model.uses(of: written).map(\.id) == [invoice])
        await model.use(note, for: invoice)
        #expect(model.problem == nil)
        let paid = try #require(model.document(invoice)), left = try #require(model.document(note))
        #expect(paid.open.rawValue == "0.00" && paid.payments.map(\.account) == ["Credit note \(note == left.id ? left.number : "")"])
        #expect(left.open.rawValue == "-30.00" && left.payments.map(\.amount.rawValue) == ["100.00"])
        #expect(left.payments.map(\.account) == ["Invoice \(paid.number)"] && model.uses(of: left).isEmpty)
        let back = PaymentFormModel(left, model)
        #expect(!back.comesIn && back.amount == "30.00" && back.open == "$30.00")
        await back.save()
        #expect(back.isSaved && back.problem == nil)
        #expect(try await sums(tools) == ["RECEIVABLE": "0.00", "BANK": "-30.00"])
        #expect(model.document(note)?.open.rawValue == "0.00" && model.summary == "Nothing open")
    }

    @Test("a deposit of more than is open: the rest is kept, and pays the next invoice")
    func ahead() async throws {
        let (tools, _, model, review) = try await review(
            [("2027-06-02", "MOBILE DEPOSIT", "350.00")], invoices: [("1001", "Martha Quinn", "300"), ("1002", "Martha Quinn", "20")])
        let deposit = try #require(review.rows.first)
        let list = try #require(review.several(for: deposit))
        #expect(list.rest == nil && !list.canFinish)
        for row in list.rows { list.toggle(row.id) }
        #expect(list.rest == "$30.00" && !list.canFinish)
        list.keepsRest = true
        #expect(list.canFinish)
        list.finish()
        await review.pay(deposit.id)
        #expect(review.problem == nil && review.rows.isEmpty)
        #expect(model.ahead.map(\.title) == ["Martha Quinn"] && model.ahead.map(\.amount) == ["$30.00"])
        #expect(try await sums(tools) == ["RECEIVABLE": "-30.00", "BANK": "350.00"])

        // The next one, by hand, is paid with it and with too much again.
        let form = DocumentFormModel(model)
        form.partner = model.partners.first?.id
        (form.lines[0].text, form.lines[0].price) = ("More", "50")
        await form.save()
        let next = try #require(model.documents.first { $0.total?.rawValue == "50.00" })
        #expect(model.ahead(for: next) == "$30.00")
        await model.useAhead(for: next.id)
        let left = try #require(model.document(next.id))
        #expect(model.problem == nil && left.open.rawValue == "20.00" && model.ahead.isEmpty && model.ahead(for: left) == nil)
        let payment = PaymentFormModel(left, model)
        #expect(payment.rest == nil)
        payment.amount = "25"
        #expect(payment.rest == "$5.00")
        await payment.save()
        #expect(!payment.isSaved && payment.problem == "That is more than what is open.")
        payment.keepsRest = true
        await payment.save()
        #expect(payment.isSaved && model.ahead.map(\.amount) == ["$5.00"])
        #expect(try await sums(tools) == ["RECEIVABLE": "-5.00", "BANK": "375.00"])
    }

    @Test("a customer's jobs can be chosen for a new invoice, with their reference")
    func jobs() async throws {
        let (_, overview, model) = try await desk()
        #expect(model.newJob() == nil)
        let first = DocumentFormModel(model)
        (first.newName, first.lines[0].text, first.lines[0].price, first.lines[0].account) = ("Example Client", "Goods", "100", try income(overview))
        #expect(first.jobs.isEmpty)
        await first.save()
        var job = try #require(model.newJob())
        #expect(await !model.saveJob(job) && model.problem == "Enter a name.")
        (job.name, job.reference) = ("Roof", "PO 77")
        #expect(await model.saveJob(job) && model.jobs.map(\.number) == ["000001"])
        var twin = try #require(model.newJob())
        (twin.name, twin.number) = ("Fence", "000001")
        #expect(await !model.saveJob(twin) && model.problem == "There is another job with the number 000001.")

        let form = DocumentFormModel(model)
        form.partner = job.partnerId
        #expect(form.jobs.map(\.name) == ["Roof"])
        form.job = job.id
        #expect(form.reference == "PO 77")
        form.job = nil
        #expect(form.reference.isEmpty)
        form.reference = "Mine"
        form.job = job.id
        #expect(form.reference == "Mine")
        (form.lines[0].text, form.lines[0].price) = ("Shingles", "500")
        await form.save()
        let made = try #require(model.documents.first { $0.total?.rawValue == "500.00" })
        #expect(form.isSaved && model.job(made.jobId)?.name == "Roof" && made.partnerName == "Example Client")

        // One that is done is not offered any more, but stays where it is.
        job = try #require(model.jobs.first)
        job.isActive = false
        #expect(await model.saveJob(job))
        let again = DocumentFormModel(model, editing: made), new = DocumentFormModel(model)
        new.partner = job.partnerId
        #expect(again.job == job.id && again.jobs.count == 1 && again.reference == "Mine" && new.jobs.isEmpty)
        #expect(await !model.deleteJob(job.id) && model.problem?.contains("cannot be deleted") == true)
        again.partner = nil
        #expect(again.job == nil)
    }

    @Test("one is copied as a draft of today, and is linked to a page on the web")
    func copied() async throws {
        let (_, overview, model) = try await desk(), first = DocumentFormModel(model), earning = try income(overview)
        (first.newName, first.reference, first.notes, first.number) = ("Ann Example", "PO 9", "Thanks", "A7")
        first.opened = phone.clock.now().addingTimeInterval(-60 * 86_400)
        (first.lines[0].text, first.lines[0].quantity, first.lines[0].price, first.lines[0].discount, first.lines[0].account) = ("Work", "2.5", "40", "10", earning)
        await first.save()
        let old = try #require(model.documents.first)
        await model.link(old.id, to: "example.com/po9")
        #expect(model.document(old.id).flatMap(model.page)?.absoluteString == "https://example.com/po9")
        await model.link(old.id, to: "file:///etc/hosts")
        #expect(model.problem != nil)
        await model.post(old.id, on: phone.clock.now(), due: phone.clock.now())

        let copy = DocumentFormModel(model, copying: try #require(model.document(old.id)))
        #expect(copy.isNew && copy.kind == .invoice && copy.partner == old.partnerId && copy.reference == "PO 9" && copy.notes == "Thanks" && copy.number.isEmpty)
        #expect(copy.total == first.total)
        await copy.save()
        #expect(model.documents.count == 2)
        let new = try #require(model.documents.first { $0.id != old.id }), today = phone.when.dayOf(phone.clock.now())
        #expect(new.posted == nil && new.opened == today && new.number != "A7" && new.lines.map(\.date) == [today] && new.lines[0].quantity == "2.5")
        #expect(new.link == "https://example.com/po9" && model.document(old.id)?.lines.count == 1)
        await model.link(new.id, to: "")
        #expect(model.document(new.id)?.link == "")
    }

    @Test("a customer has a usual discount and a credit limit, and what is due soon is told")
    func usual() async throws {
        let (_, overview, model) = try await desk()
        let first = DocumentFormModel(model), earning = try income(overview)
        (first.newName, first.lines[0].text, first.lines[0].price, first.lines[0].account) = ("Ann Example", "Work", "100", earning)
        await first.save()
        let ann = try #require(model.partners.first { $0.card.name == "Ann Example" })
        var text = PartnerText(ann)
        #expect(text.isComplete && text.discount.isEmpty && text.creditLimit.isEmpty)
        (text.discount, text.creditLimit, text.fax, text.shipName, text.shipAddress) = ("x", "1000.50", "555", "Bob", "1 Quay\nPort")
        #expect(!text.isComplete)
        text.discount = "5"
        await model.savePartner(ann.id, text)
        #expect(model.problem == nil)
        let extras = try #require(model.partners.first { $0.id == ann.id }?.card.extras)
        #expect(extras == PartnerExtrasCard(fax: "555", shipName: "Bob", shipAddress: ["1 Quay", "Port"], discount: "5", creditLimit: "1000.5"))

        let second = DocumentFormModel(model)
        #expect(second.lines[0].discount.isEmpty)
        second.partner = ann.id
        #expect(second.lines.count == 1 && second.lines[0].discount == "5" && second.lines[0].isPercent)
        (second.lines[0].text, second.lines[0].price, second.lines[0].account) = ("More", "200", earning)
        #expect(second.total == "$190.00")
        second.due = phone.clock.now().addingTimeInterval(6 * 86_400)
        await second.save()
        let draft = try #require(model.documents.first { $0.lines.first?.text == "More" })
        await model.post(draft.id, on: phone.clock.now(), due: second.due)
        #expect(model.summary == "$190.00 to come in, $190.00 due within a week")
    }

    @Test("what an employee spent, partly with the card of the business, is written, printed and paid back", arguments: [true, false])
    func voucher(isCash: Bool) async throws {
        let (tools, overview, model) = try await desk()
        await model.setCash(isCash)
        #expect(model.kinds == [.invoice, .bill])
        _ = try await tools.call(AddBankAccount(name: "Company card", isCard: true))
        await overview.refreshAfterChange()
        let card = try #require(model.cards.first)
        let spending = try #require(overview.overview?.accounts.first { $0.type == "EXPENSE" && !$0.placeholder }?.id)
        model.kind = .voucher
        let first = DocumentFormModel(model)
        (first.newName, first.lines[0].text, first.lines[0].price, first.lines[0].account) = ("Pat Example", "Taxi", "25.50", spending)
        #expect(first.card == nil && first.dueText == "Jun 16, 2027")
        await first.save()
        #expect(first.isSaved && model.kinds == [.invoice, .bill, .voucher] && model.partners.map(\.card.name) == ["Pat Example"])
        let pat = try #require(model.partners.first)
        var text = PartnerText(pat)
        text.cardAccount = card.id
        await model.savePartner(pat.id, text)
        #expect(model.problem == nil && model.partners.first?.card.cardAccountId == card.id)

        let draft = try #require(model.documents.first), form = DocumentFormModel(model, editing: draft)
        #expect(form.card == card.name)
        form.addLine()
        (form.lines[1].text, form.lines[1].price, form.lines[1].tax) = ("Meal", "24", phone.ids.guid())
        form.lines[1].isByCard = true
        #expect(form.lines[1].tax == nil && form.total == "$49.50")
        await form.save()
        var made = try #require(model.documents.first)
        #expect(form.isSaved && made.card?.rawValue == "24.00" && made.lines.map(\.isByCard) == [false, true] && made.total?.rawValue == "49.50")
        let page = try #require(model.page(for: made.id))
        #expect(page.title == "Expense voucher 000001" && page.left.value == "$25.50" && page.sums.last?.name == "Paid by card")
        if isCash {
            #expect(!model.canPost(made))
        } else {
            let days = model.postingDays(made)
            #expect(model.canPost(made) && days.day == days.due)
            await model.post(made.id, on: days.day, due: days.due)
        }
        made = try #require(model.documents.first)
        #expect(model.problem == nil && made.open.rawValue == "25.50" && model.summary.hasPrefix("$25.50 to pay"))
        let payment = PaymentFormModel(made, model)
        #expect(payment.amount == "25.50" && !payment.comesIn)
        await payment.save()
        #expect(payment.isSaved && model.document(made.id)?.open.rawValue == "0.00")
        let accounts = try await tools.call(GetOverview()).accounts
        #expect(accounts.first { $0.id == spending }?.balance.rawValue.hasSuffix("49.50") == true)
        #expect(accounts.first { $0.id == card.id }?.balance.rawValue.hasSuffix("24.00") == true)

        // One that the card paid all of can be posted at once, on either basis.
        let last = DocumentFormModel(model)
        last.partner = pat.id
        (last.lines[0].text, last.lines[0].price, last.lines[0].account, last.lines[0].isByCard) = ("Hotel", "99", spending, true)
        await last.save()
        let paid = try #require(model.documents.first { $0.number == "000002" })
        #expect(model.canPost(paid) && !model.canPay(paid))
    }

    @Test("what was bought for a customer is offered on the next invoice")
    func costs() async throws {
        let (_, overview, model) = try await desk()
        await model.setCash(true)
        let spending = try #require(overview.overview?.accounts.first { $0.type == "EXPENSE" && !$0.placeholder }?.id)
        let first = DocumentFormModel(model)
        (first.newName, first.lines[0].text, first.lines[0].price, first.lines[0].account) = ("Example Client", "Work", "100", try income(overview))
        #expect(first.chargeChoices.isEmpty)
        await first.save()
        let customer = try #require(model.partners.first?.id)
        model.kind = .bill
        let bill = DocumentFormModel(model)
        (bill.newName, bill.lines[0].text, bill.lines[0].price, bill.lines[0].account) = ("Paper House", "Paper", "12.50", spending)
        bill.lines[0].quantity = "2"
        bill.addLine()
        (bill.lines[1].text, bill.lines[1].price, bill.lines[1].isCharged) = ("Pens", "5", false)
        #expect(bill.chargeChoices.map(\.name) == ["Example Client"])
        bill.chargeTo = customer
        await bill.save()
        #expect(bill.isSaved && model.documents.first.flatMap(model.chargeName) == "Example Client")

        model.kind = .invoice
        let form = DocumentFormModel(model)
        #expect(form.costs.isEmpty)
        form.partner = customer
        #expect(form.costs.map(\.text) == ["Paper"])
        form.addCosts()
        #expect(form.costs.isEmpty && form.lines.map(\.text) == ["Paper"] && form.lines[0].isShared && form.total == "$25.00")
        form.partner = nil
        #expect(form.lines.count == 1 && !form.lines[0].isShared)
        form.partner = customer
        form.addCosts()
        (form.lines[0].price, form.lines[0].account) = ("15", try income(overview))
        await form.save()
        #expect(form.isSaved && form.problem == nil && model.costs.isEmpty)
        let made = try #require(model.documents.first { $0.total?.rawValue == "30.00" })
        #expect(DocumentFormModel(model, editing: made).lines[0].isShared)
        model.kind = .bill
        let source = try #require(model.documents.first)
        #expect(source.total?.rawValue == "30.00" && source.chargedOn == made.number && !source.canEdit)
        await model.delete(source.id)
        #expect(model.problem == "A line of it is on an invoice. Take it off there first.")
        // It can still be paid.
        let payment = PaymentFormModel(source, model)
        await payment.save()
        #expect(payment.isSaved && model.document(source.id)?.open.rawValue == "0.00")
    }

    @Test("a withdrawal for an employee pays back the voucher")
    func voucherFromBank() async throws {
        let day = try #require(Day("2027-06-01")), later = try #require(Day("2027-06-03"))
        let voucher = LocalBook.Waiting(id: phone.ids.guid(), kind: .voucher, number: "7", partner: "Pat Example", opened: day, open: try Money(num: 25_50, denom: 100).normalized(), currency: "USD")
        let bill = LocalBook.Waiting(id: phone.ids.guid(), kind: .bill, number: "8", partner: "Paper House", opened: day, open: try Money(num: 25_50, denom: 100).normalized(), currency: "USD")
        #expect(LocalBook.payment(try Money(num: -25_50, denom: 100), on: later, "ZELLE PAT EXAMPLE", [voucher, bill])?.kind == .voucher)
        #expect(LocalBook.payment(try Money(num: -25_50, denom: 100), on: later, "PAPER HOUSE", [voucher, bill])?.kind == .bill)
        #expect(LocalBook.payment(try Money(num: -25_50, denom: 100), on: later, "SOMEBODY", [voucher, bill]) == nil)
        #expect(LocalBook.payment(try Money(num: 25_50, denom: 100), on: later, "PAT EXAMPLE", [voucher, bill]) == nil)
    }

    @Test("payment terms say when something is due, and a customer has them for new invoices")
    func terms() async throws {
        let (_, overview, model) = try await desk()
        let form = DocumentFormModel(model)
        (form.newName, form.lines[0].text, form.lines[0].price) = ("Example Client", "Goods", "100")
        form.lines[0].account = try income(overview)
        let day = try #require(Day("2027-06-20"))
        form.opened = try #require(model.when.date(of: day))
        let terms = form.newTerms()
        #expect(!terms.canSave)
        (terms.name, terms.days, terms.discount, terms.discountDays) = ("Net 10", "10", "2", "5")
        await terms.save()
        #expect(terms.isSaved && model.terms.map(model.detail) == ["Due after 10 days, 2% off within 5 days"])
        form.terms = terms.termsId
        #expect(form.dueText == "Jun 30, 2027")
        await form.save()
        let draft = try #require(model.documents.first), partner = try #require(model.partners.first)
        #expect(draft.due?.rawValue == "2027-06-30" && draft.termsId == terms.termsId && partner.termsId == nil)
        var card = PartnerText(partner)
        card.terms = terms.termsId
        await model.savePartner(partner.id, card)
        let next = DocumentFormModel(model)
        next.partner = partner.id
        #expect(next.terms == terms.termsId)

        // On a day of the next month.
        let edited = TermsFormModel(model, editing: model.terms.first)
        #expect(edited.discount == "2" && edited.discountDays == "5" && edited.days == "10")
        (edited.isDays, edited.days, edited.cutoff) = (false, "15", "0")
        await edited.save()
        #expect(model.document(draft.id)?.due?.rawValue == "2027-07-15")
        await model.deleteTerms(terms.termsId)
        #expect(model.problem?.contains("cannot be deleted") == true)
    }

    @Test("a file with sales tax waits for the tax, and is then taken as it is")
    func importsTax() async throws {
        let (_, overview, model) = try await desk()
        let text = "id,owner_name,date_opened,desc,price,discount,taxable,tax_table\n7,A,2027-05-01,Goods,100,10%,Y,Texas\n"
        let first = InvoiceImportModel(model)
        first.read(Data(text.utf8))
        #expect(first.usable == 0 && first.rows.first?.summary.contains("Your book has no sales tax \"Texas\"") == true)
        let tax = TaxFormModel(model)
        (tax.name, tax.parts[0].amount) = ("Texas", "8.25")
        await tax.save()
        let second = InvoiceImportModel(model)
        second.read(Data(text.utf8))
        second.fallback = try income(overview)
        #expect(second.usable == 1 && second.rows.first?.amount == "$97.43")
        await second.add()
        #expect(model.documents.first?.total?.rawValue == "97.43")
        let third = InvoiceImportModel(model)
        third.read(Data(text.utf8))
        third.fallback = second.fallback
        #expect(third.usable == 0)
    }

    @Test("another program's customer 1 is not taken for this book's")
    func strangers() async throws {
        let (_, overview, model) = try await desk()
        let first = InvoiceImportModel(model)
        first.read(Data(file.utf8))
        first.fallback = try income(overview)
        await first.add()
        let second = InvoiceImportModel(model)
        second.read(Data("id,owner_id,owner_name,date_opened,price\n1003,1,Somebody Else,2027-05-03,5\n1001,9,Somebody Else,2027-05-03,5\n".utf8))
        #expect(second.usable == 1 && second.rows.last?.summary.hasSuffix("Your book has 1001 for Example Client") == true)
        await second.add()
        #expect(second.problem == nil && model.partners.count == 3)
        #expect(model.documents.first { $0.number == "1003" }?.partnerName == "Somebody Else")
    }

    // MARK: Paid by what the bank sent

    /// A review of a statement with these lines, on the cash basis, and one invoice for each amount.
    private func review(_ lines: [(String, String, String)], invoices: [(String, String, String)]) async throws
        -> (tools: LocalBook, overview: OverviewModel, model: BusinessModel, review: ReviewModel)
    {
        let (tools, overview, model) = try await desk()
        await model.setCash(true)
        #expect(model.isCash == true)
        let fees = try income(overview), day = try #require(Day("2027-05-20"))
        for (number, name, price) in invoices {
            _ = try await tools.call(SaveDocument(
                kind: .invoice, id: phone.ids.guid(), partner: .new(.init(name: name), number: ""), number: number, opened: day, reference: "",
                notes: "", lines: [.init(date: day, text: "Tax return", quantity: "1", price: price, accountId: fees)]))
        }
        await model.load()
        let bank = try #require(overview.overview?.accounts.first { $0.type == "BANK" && !$0.placeholder }?.id)
        let csv = "Date,Description,Amount\n" + lines.map { "\($0.0),\($0.1),\($0.2)\n" }.joined()
        let importing = ImportModel(
            to: bank, tools: tools, overview: overview, clock: phone.clock, when: phone.when)
        await importing.read([("May.csv", Data(csv.utf8))])
        await importing.add()
        let review = ReviewModel(tools: tools, overview: overview, clock: phone.clock, when: phone.when)
        review.openDocuments = { model.open($0) }
        review.onPaid = { await model.load() }
        await overview.refresh()
        await review.load()
        return (tools, overview, model, review)
    }

    @Test("a deposit is offered the invoice it can only be, pays it with one tap, and comes back when that is undone")
    func deposit() async throws {
        let (tools, _, model, review) = try await review(
            [("2027-06-02", "ZELLE FROM MARTHA QUINN", "300.00"), ("2027-06-03", "DEPOSIT", "75.00"), ("2027-06-04", "RENT", "-300.00")],
            invoices: [("1001", "Martha Quinn", "300"), ("1002", "Paul Reyes", "300"), ("1003", "Ana Ortiz", "75")])
        #expect(model.sections.map(\.title) == ["Not paid"] && model.summary == "$675.00 to come in, $675.00 due within a week")
        #expect(try await sums(tools)["RECEIVABLE"] == "0.00")
        let said = Dictionary(uniqueKeysWithValues: review.rows.map { ($0.title, $0.choice) })
        #expect(said["ZELLE FROM MARTHA QUINN"] == .payment("Pays invoice 1001, Martha Quinn"))
        #expect(said["DEPOSIT"] == .payment("Pays invoice 1003, Ana Ortiz") && said["RENT"] == .undecided)
        #expect(review.ready.isEmpty)
        let row = try #require(review.rows.first { $0.title.hasPrefix("ZELLE") })
        await review.pay(row.id)
        #expect(review.problem == nil && review.rows.count == 2)
        let paid = try #require(model.documents.first { $0.number == "1001" })
        #expect(paid.posted?.rawValue == "2027-06-02" && paid.payments.map(\.date.rawValue) == ["2027-06-02"])
        #expect(try await sums(tools) == ["RECEIVABLE": "0.00", "BANK": "300.00"])
        let payment = try #require(paid.payments.first?.id)
        await #expect(throws: ToolFailure.self) { _ = try await tools.call(DeleteEntry(transactionId: payment)) }
        await #expect(throws: ToolFailure.self) { _ = try await tools.call(VoidEntry(transactionId: payment, reason: "x")) }
        await #expect(throws: ToolFailure.self) {
            _ = try await tools.call(ChangeEntry(transactionId: payment, date: try #require(Day("2028-01-02")), description: "x"))
        }

        await model.takeBack(payment: payment)
        await review.loadAgain()
        #expect(model.problem == nil && model.document(paid.id)?.posted == nil)
        #expect(review.rows.map(\.title).sorted() == ["DEPOSIT", "RENT", "ZELLE FROM MARTHA QUINN"])
        #expect(try await sums(tools)["BANK"] == "0.00")
    }

    @Test("two customers owe the same and the bank names neither: the person chooses")
    func unclear() async throws {
        let (tools, _, model, review) = try await review(
            [("2027-06-02", "MOBILE DEPOSIT", "300.00"), ("2027-06-02", "MOBILE DEPOSIT 2", "100.00")],
            invoices: [("1001", "Martha Quinn", "300"), ("1002", "Paul Reyes", "300")])
        #expect(review.rows.allSatisfy { $0.choice == .undecided })
        let whole = try #require(review.rows.first { $0.amount.contains("300") }), part = try #require(review.rows.first { $0.amount.contains("100") })
        let list = review.choices(for: whole, search: "")
        #expect(list.sections.first?.title == "Open invoices" && list.sections.first?.rows.count == 2)
        #expect(review.choices(for: whole, search: "reyes").sections.first?.rows.map(\.name) == ["1002  Paul Reyes"])
        let second = try #require(model.documents.first { $0.number == "1002" }?.id)
        review.choose(second, for: part.id)
        #expect(review.rows.first { $0.id == part.id }?.choice == .payment("Pays invoice 1002, Paul Reyes"))
        await review.pay(part.id)
        // Still one invoice to the person, with what is left of it.
        let left = try #require(model.document(second))
        #expect(model.documents.count == 2 && left.open.rawValue == "200.00" && left.total?.rawValue == "300.00")
        #expect(left.lines.count == 1 && left.payments.map(\.amount.rawValue) == ["100.00"])
        #expect(model.summary == "$500.00 to come in, $500.00 due within a week")
        // Now only one can be it.
        #expect(review.rows.first?.choice == .payment("Pays invoice 1001, Martha Quinn"))

        // What was paid stays paid when the invoice is changed.
        let form = DocumentFormModel(model, editing: left)
        form.lines[0].price = "100"
        await form.save()
        #expect(form.problem == "The total must be more than what was paid already.")
        form.lines[0].price = "350"
        form.number = "2002"
        await form.save()
        #expect(form.isSaved && model.document(second)?.open.rawValue == "250.00" && model.documents.count == 2)
        await model.delete(second)
        #expect(model.problem == "It has payments. Take those back first.")
        await model.takeBack(payment: try #require(left.payments.first?.id))
        #expect(model.document(second)?.open.rawValue == "350.00" && model.document(second)?.payments.isEmpty == true)
        #expect(try await sums(tools)["BANK"] == "0.00")
    }

    @Test("one deposit is offered the two invoices that it can only be, and the person can tick others")
    func several() async throws {
        let (tools, _, model, review) = try await review(
            [("2027-06-02", "ZELLE FROM MARTHA QUINN", "375.00"), ("2027-06-03", "MOBILE DEPOSIT", "450.00")],
            invoices: [("1001", "Martha Quinn", "300"), ("1002", "Paul Reyes", "400"), ("1003", "Martha Quinn", "75"), ("1004", "Martha Quinn", "20")])
        let zelle = try #require(review.rows.first { $0.title.hasPrefix("ZELLE") }), deposit = try #require(review.rows.first { $0.title == "MOBILE DEPOSIT" })
        #expect(zelle.choice == .payment("Pays invoices 1001, 1003, Martha Quinn") && deposit.choice == .undecided)
        let list = try #require(review.several(for: deposit))
        #expect(list.rows.map(\.title) == ["1001  Martha Quinn", "1002  Paul Reyes", "1003  Martha Quinn", "1004  Martha Quinn"])
        #expect(!list.canFinish)
        func tick(_ numbers: String...) { for row in list.rows where numbers.contains(String(row.title.prefix(4))) { list.toggle(row.id) } }
        tick("1002")
        #expect(list.status.hasPrefix("$50.00") && !list.canFinish)
        tick("1001")
        #expect(list.status == "$250.00 of the last one stays open." && list.canFinish)
        tick("1003")
        #expect(list.status == "Take one away. The others use up the money." && !list.canFinish)
        tick("1001")
        #expect(list.status == "$25.00 of the last one stays open.")
        list.finish()
        #expect(review.rows.first { $0.id == deposit.id }?.choice == .payment("Pays invoices 1002, 1003, Paul Reyes, Martha Quinn"))
        await review.pay(deposit.id)
        #expect(review.problem == nil && review.rows.map(\.title) == ["ZELLE FROM MARTHA QUINN"])
        func open(_ number: String) -> String? { model.documents.first { $0.number == number }?.open.rawValue }
        #expect(open("1002") == "0.00" && open("1003") == "25.00" && open("1001") == "300.00")
        // 375 is no longer what any of hers come to.
        #expect(review.rows.first?.choice == .undecided)
        #expect(try await sums(tools) == ["RECEIVABLE": "0.00", "BANK": "450.00"])
        let payment = try #require(model.documents.first { $0.number == "1002" }?.payments.first?.id)
        #expect(model.documents.first { $0.number == "1003" }?.payments.map(\.id) == [payment])
        await model.takeBack(payment: payment)
        await review.loadAgain()
        #expect(open("1002") == "400.00" && open("1003") == "75.00" && review.rows.count == 2)
    }

    @Test("what is due, by how late it is and by who owes it", arguments: [true, false])
    func aging(isCash: Bool) async throws {
        let (tools, overview, model) = try await desk()
        await model.setCash(isCash)
        #expect(model.due == nil && model.ages.isEmpty)
        let fees = try income(overview)
        // Today is June 16.
        for (number, name, price, opened, due) in [
            ("1001", "Quinn", "100", "2027-01-05", "2027-01-20"), ("1002", "Quinn", "30", "2027-05-20", "2027-06-16"),
            ("1003", "Reyes", "70", "2027-05-01", "2027-06-15"), ("1004", "Ortiz", "500", "2027-06-10", ""),
        ] {
            let id = phone.ids.guid(), day = try #require(Day(opened)), last = Day(due)
            _ = try await tools.call(SaveDocument(
                kind: .invoice, id: id, partner: .new(.init(name: name), number: ""), number: number, opened: day, due: last, reference: "",
                notes: "", lines: [.init(date: day, text: "Work", quantity: "1", price: price, accountId: fees)]))
            if !isCash { _ = try await tools.call(MoveDocument(id: id, step: .post(on: day, due: last ?? #require(Day("2027-07-10"))))) }
        }
        await model.load()
        #expect(model.summary == "$700.00 to come in, $170.00 overdue")
        #expect(model.due?.total == "$700.00 to come in" && model.due?.late == "$170.00 overdue")
        #expect(model.ages.map { "\($0.title) \($0.amount)" } == [
            "Not due yet $530.00", "1 to 30 days late $70.00", "More than 90 days late $100.00",
        ])
        #expect(model.debtors.map(\.title) == ["Quinn", "Reyes", "Ortiz"])
        #expect(model.debtors.first?.subtitle == "1001, 1002, $100.00 overdue" && model.debtors.first?.amount == "$130.00")
        #expect(model.documents.first { $0.number == "1004" }?.due == Day("2027-07-10"))
    }

    @Test("a payment that was entered as income before is found, and then counted once")
    func found() async throws {
        let (tools, overview, model) = try await desk()
        await model.setCash(true)
        let fees = try income(overview), day = try #require(Day("2027-05-20")), later = try #require(Day("2027-06-01")), id = phone.ids.guid()
        let bank = try #require(overview.overview?.accounts.first { $0.type == "BANK" && !$0.placeholder }?.id), sale = phone.ids.guid()
        _ = try await tools.call(CreateEntry(
            id: sale, date: later, description: "Quinn, invoice 1001",
            sides: [.init(accountId: bank, amount: try #require(Amount("300.00"))), .init(accountId: fees, amount: try #require(Amount("-300.00")))]))
        _ = try await tools.call(SaveDocument(
            kind: .invoice, id: id, partner: .new(.init(name: "Martha Quinn"), number: ""), number: "1001", opened: day, reference: "", notes: "",
            lines: [.init(date: day, text: "Tax return", quantity: "1", price: "300", accountId: fees)]))
        await model.load()
        let form = PaymentFormModel(try #require(model.document(id)), model)
        await form.load()
        #expect(form.known.map(\.id) == [sale])
        form.existing = sale
        await form.save()
        #expect(form.isSaved && model.document(id)?.open.rawValue == "0.00")
        func earned() async throws -> String? {
            try await tools.call(GetStatement(from: Day("2027-01-01"), to: try #require(Day("2027-12-31")))).net.rawValue
        }
        #expect(try await sums(tools)["BANK"] == "300.00")
        #expect(try await earned() == "300.00")
        await model.takeBack(payment: sale)
        #expect(try await sums(tools)["BANK"] == "300.00")
        #expect(try await earned() == "300.00")
        #expect(model.document(id)?.open.rawValue == "300.00")
    }

    @Test("the book for the App Store pictures is healthy, and shows each kind of thing in Review", arguments: ["2027-01-02", "2027-06-16", "2028-02-29"])
    func showcase(today: String) async throws {
        let made = try await phone.books.makeShowcase(today: today, ids: phone.ids)
        _ = try await phone.books.add(made.book, named: "Juniper Lane Studio.gnucash", clock: phone.clock, ids: phone.ids)
        let tools = phone.tools
        let overview = OverviewModel(
            tools: tools, cache: SecureCache(files: FakeCacheFiles(), cryptography: FakeCryptography(), clock: phone.clock, key: Data(repeating: 1, count: 32)),
            clock: phone.clock, when: phone.when)
        await overview.refresh()
        let model = BusinessModel(tools: tools, overview: overview, clock: phone.clock, ids: phone.ids, when: phone.when)
        await model.load()
        #expect(model.sections.map(\.title) == ["Not paid", "Paid"] && model.due?.total == "$5,450.00 to come in")
        // The phone's clock stands on this day.
        if today == "2027-06-16" { #expect(model.summary == "$5,450.00 to come in, $400.00 overdue, $742.50 to pay") }
        let accounts = try #require(overview.overview?.accounts)
        // Nobody would run a studio like that otherwise.
        #expect(accounts.filter { $0.type == "BANK" }.allSatisfy { !$0.balance.rawValue.hasPrefix("-") })
        #expect(accounts.allSatisfy { !$0.name.hasPrefix("Imbalance") })
        let bank = try #require(accounts.first { $0.name == "Business Checking" }?.id)
        let importing = ImportModel(to: bank, tools: tools, overview: overview, clock: phone.clock, when: phone.when)
        await importing.read([("Checking.csv", made.bank)])
        await importing.add()
        let review = ReviewModel(tools: tools, overview: overview, clock: phone.clock, when: phone.when)
        review.openDocuments = { model.open($0) }
        await overview.refresh()
        await review.load()
        let choices = Dictionary(uniqueKeysWithValues: review.rows.map { ($0.title, $0.choice) })
        #expect(choices["Marlow Cycles"] == .payment("Pays invoice 1042, Marlow Cycles") && choices["Garden Gate Nursery"] == .undecided)
        #expect(choices["Northwind Bakery, retainer"] == .category("Design Services"))
        #expect(review.matchable == 1 && review.rows.count == 4)
    }
}
