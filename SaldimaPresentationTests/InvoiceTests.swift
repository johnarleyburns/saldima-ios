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
        #expect(file.items.map { $0.problem != nil } == [true, true, true, true, false])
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
        #expect(model.problem == "It has payments. Delete those first.")

        await model.deletePayment(try #require(paid.payments.first?.id))
        await model.unpost(draft.id)
        #expect(model.problem == nil && model.document(draft.id)?.posted == nil)
        await model.deletePartner(try #require(model.partners.first?.id))
        #expect(model.problem?.contains("cannot be deleted") == true)
        await model.delete(draft.id)
        await model.deletePartner(try #require(model.partners.first?.id))
        #expect(!model.isUsed && model.partners.isEmpty)
        #expect(try await sums(tools) == ["RECEIVABLE": "0.00", "BANK": "0.00"])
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
}
