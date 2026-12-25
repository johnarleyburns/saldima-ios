// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore
import SaldimaTestKit

/// A private temp book per test: these tests mutate (create accounts,
/// customers, invoices, post transactions), so they must never open a
/// shared fixture -- that would corrupt a committed file and race with
/// parallel tests.
private func invoicingBook() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("invoicing-\(UUID().uuidString).gnucash")
    try BookWriter.create(at: url, template: BookTemplates.personal, ids: SeededIDGenerator())
    return url
}

private func account(named name: String, in nodes: [Account]) -> Account? {
    for node in nodes {
        if node.name == name { return node }
        if let match = account(named: name, in: node.children) { return match }
    }
    return nil
}

@Suite("BookStore customers and invoices")
struct InvoicingTests {
    @Test("creates a customer, drafts an invoice with lines, and posts it")
    func createDraftAndPost() async throws {
        let url = try invoicingBook()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try BookStore(url: url)
        let ids = SeededIDGenerator(start: 3000)
        let roots = try await store.accounts()
        let bank = try #require(account(named: "Checking", in: roots))
        let salary = try #require(account(named: "Salary", in: roots))

        let customerGuid = try await store.createCustomer(
            CustomerDraft(name: "Acme Holdings", email: "billing@acme.test"),
            ids: ids
        )
        let customers = try await store.customers()
        #expect(customers.map(\.name) == ["Acme Holdings"])

        let invoiceGuid = try await store.createInvoiceDraft(
            customerGuid: customerGuid,
            invoiceNumber: "INV-1001",
            dateOpened: "2026-03-01",
            ids: ids
        )
        try await store.addInvoiceLine(
            invoiceGuid,
            date: "2026-03-01",
            description: "Monthly premium",
            quantity: try Money(num: 1, denom: 1),
            unitPrice: try Money(num: 25000, denom: 100),
            incomeAccountGuid: salary.guid,
            ids: ids
        )
        let draft = try #require(await store.invoice(invoiceGuid))
        #expect(draft.isPosted == false)
        #expect(draft.lines.count == 1)
        #expect(try Money.subtract(draft.total, Money(num: 25000, denom: 100)) == .zero)

        let txGuid = try await store.postInvoice(
            invoiceGuid,
            receivableAccountGuid: bank.guid,
            postedDate: "2026-03-01",
            ids: ids
        )
        let posted = try #require(await store.invoice(invoiceGuid))
        #expect(posted.isPosted)

        let transactions = try await store.transactions()
        let transaction = try #require(transactions.first { $0.guid == txGuid })
        #expect(transaction.splits.count == 2)
        let total = try transaction.splits.reduce(Money.zero) { try Money.add($0, $1.value) }
        #expect(total == .zero)

        await store.close()
    }

    @Test("refuses to post a draft with no lines, or to edit/delete a posted invoice")
    func guards() async throws {
        let url = try invoicingBook()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try BookStore(url: url)
        let ids = SeededIDGenerator(start: 4000)
        let roots = try await store.accounts()
        let bank = try #require(account(named: "Checking", in: roots))
        let salary = try #require(account(named: "Salary", in: roots))

        let customerGuid = try await store.createCustomer(CustomerDraft(name: "Acme"), ids: ids)
        let emptyInvoiceGuid = try await store.createInvoiceDraft(
            customerGuid: customerGuid,
            invoiceNumber: "INV-1",
            dateOpened: "2026-03-01",
            ids: ids
        )
        await #expect(throws: InvoiceEditError.noLines) {
            _ = try await store.postInvoice(
                emptyInvoiceGuid,
                receivableAccountGuid: bank.guid,
                postedDate: "2026-03-01",
                ids: ids
            )
        }

        let invoiceGuid = try await store.createInvoiceDraft(
            customerGuid: customerGuid,
            invoiceNumber: "INV-2",
            dateOpened: "2026-03-01",
            ids: ids
        )
        try await store.addInvoiceLine(
            invoiceGuid,
            date: "2026-03-01",
            description: "Premium",
            quantity: try Money(num: 1, denom: 1),
            unitPrice: try Money(num: 10000, denom: 100),
            incomeAccountGuid: salary.guid,
            ids: ids
        )
        _ = try await store.postInvoice(
            invoiceGuid,
            receivableAccountGuid: bank.guid,
            postedDate: "2026-03-01",
            ids: ids
        )

        await #expect(throws: InvoiceEditError.alreadyPosted(invoiceGuid)) {
            try await store.addInvoiceLine(
                invoiceGuid,
                date: "2026-03-02",
                description: "Extra",
                quantity: try Money(num: 1, denom: 1),
                unitPrice: try Money(num: 100, denom: 100),
                incomeAccountGuid: salary.guid,
                ids: ids
            )
        }
        await #expect(throws: InvoiceEditError.alreadyPosted(invoiceGuid)) {
            try await store.deleteInvoiceDraft(invoiceGuid)
        }

        await store.close()
    }

    @Test("posting with a due date stores it as the transaction's real date-due slot, and it survives a close/reopen round trip")
    func postWithDueDate() async throws {
        let url = try invoicingBook()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try BookStore(url: url)
        let ids = SeededIDGenerator(start: 6000)
        let roots = try await store.accounts()
        let bank = try #require(account(named: "Checking", in: roots))
        let salary = try #require(account(named: "Salary", in: roots))

        let customerGuid = try await store.createCustomer(CustomerDraft(name: "Acme"), ids: ids)
        let invoiceGuid = try await store.createInvoiceDraft(
            customerGuid: customerGuid,
            invoiceNumber: "INV-3001",
            dateOpened: "2026-03-01",
            ids: ids
        )
        try await store.addInvoiceLine(
            invoiceGuid,
            date: "2026-03-01",
            description: "Premium",
            quantity: try Money(num: 1, denom: 1),
            unitPrice: try Money(num: 10000, denom: 100),
            incomeAccountGuid: salary.guid,
            ids: ids
        )

        // A draft has no due date -- GnuCash's own due date doesn't exist
        // until posting computes it.
        let draft = try #require(await store.invoice(invoiceGuid))
        #expect(draft.dueDate == nil)

        _ = try await store.postInvoice(
            invoiceGuid,
            receivableAccountGuid: bank.guid,
            postedDate: "2026-03-01",
            dueDate: "2026-03-31",
            ids: ids
        )
        let posted = try #require(await store.invoice(invoiceGuid))
        #expect(posted.dueDate == "2026-03-31")

        // Real engine-level persistence, not just an in-memory echo: close
        // and reopen the book, and the due date must still be there, read
        // back from the real "date-due" slot on the posted transaction
        // (`XMLBookDocument.setTransactionDateDue`/`transactionDateDue`).
        await store.close()
        let reopened = try BookStore(url: url)
        let reread = try #require(await reopened.invoice(invoiceGuid))
        #expect(reread.dueDate == "2026-03-31")
        await reopened.close()
    }

    @Test("refuses to post with a malformed due date")
    func postRefusesMalformedDueDate() async throws {
        let url = try invoicingBook()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try BookStore(url: url)
        let ids = SeededIDGenerator(start: 6500)
        let roots = try await store.accounts()
        let bank = try #require(account(named: "Checking", in: roots))
        let salary = try #require(account(named: "Salary", in: roots))

        let customerGuid = try await store.createCustomer(CustomerDraft(name: "Acme"), ids: ids)
        let invoiceGuid = try await store.createInvoiceDraft(
            customerGuid: customerGuid,
            invoiceNumber: "INV-3002",
            dateOpened: "2026-03-01",
            ids: ids
        )
        try await store.addInvoiceLine(
            invoiceGuid,
            date: "2026-03-01",
            description: "Premium",
            quantity: try Money(num: 1, denom: 1),
            unitPrice: try Money(num: 10000, denom: 100),
            incomeAccountGuid: salary.guid,
            ids: ids
        )

        await #expect(throws: JournalError.invalidDate) {
            _ = try await store.postInvoice(
                invoiceGuid,
                receivableAccountGuid: bank.guid,
                postedDate: "2026-03-01",
                dueDate: "not-a-date",
                ids: ids
            )
        }

        await store.close()
    }

    @Test("postInvoice auto-derives the due date from a days-type bill term when one is set on the invoice")
    func postInvoiceAutoDerivesDueDateFromDaysTerm() async throws {
        let url = try invoicingBook()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try BookStore(url: url)
        let ids = SeededIDGenerator(start: 7000)
        let roots = try await store.accounts()
        let bank = try #require(account(named: "Checking", in: roots))
        let salary = try #require(account(named: "Salary", in: roots))

        let termGuid = try await store.createBillTerm(
            BillTermDraft(name: "Net 30", type: .days, dueDays: 30),
            ids: ids
        )
        let customerGuid = try await store.createCustomer(CustomerDraft(name: "Acme"), ids: ids)
        let invoiceGuid = try await store.createInvoiceDraft(
            customerGuid: customerGuid,
            invoiceNumber: "INV-7001",
            dateOpened: "2026-03-01",
            termsGuid: termGuid,
            ids: ids
        )
        let draft = try #require(await store.invoice(invoiceGuid))
        #expect(draft.termsGuid == termGuid)

        try await store.addInvoiceLine(
            invoiceGuid,
            date: "2026-03-01",
            description: "Premium",
            quantity: try Money(num: 1, denom: 1),
            unitPrice: try Money(num: 10000, denom: 100),
            incomeAccountGuid: salary.guid,
            ids: ids
        )

        // No manual dueDate passed -- the terms reference drives it.
        _ = try await store.postInvoice(
            invoiceGuid,
            receivableAccountGuid: bank.guid,
            postedDate: "2026-03-01",
            ids: ids
        )
        let posted = try #require(await store.invoice(invoiceGuid))
        #expect(posted.dueDate == "2026-03-31")

        await store.close()
    }

    @Test("postInvoice auto-derives the due date from a proximo-type bill term, ignoring any manual dueDate")
    func postInvoiceAutoDerivesDueDateFromProximoTermIgnoringManual() async throws {
        let url = try invoicingBook()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try BookStore(url: url)
        let ids = SeededIDGenerator(start: 7100)
        let roots = try await store.accounts()
        let bank = try #require(account(named: "Checking", in: roots))
        let salary = try #require(account(named: "Salary", in: roots))

        let termGuid = try await store.createBillTerm(
            BillTermDraft(name: "Proximo 20/19", type: .proximo, dueDays: 20, cutoffDay: 19),
            ids: ids
        )
        let customerGuid = try await store.createCustomer(CustomerDraft(name: "Acme"), ids: ids)
        let invoiceGuid = try await store.createInvoiceDraft(
            customerGuid: customerGuid,
            invoiceNumber: "INV-7101",
            dateOpened: "2026-06-14",
            termsGuid: termGuid,
            ids: ids
        )
        try await store.addInvoiceLine(
            invoiceGuid,
            date: "2026-06-14",
            description: "Premium",
            quantity: try Money(num: 1, denom: 1),
            unitPrice: try Money(num: 10000, denom: 100),
            incomeAccountGuid: salary.guid,
            ids: ids
        )

        // Posting day 14 is at or before the cutoff of 19, so the
        // terms-derived due date is 2026-07-20 -- a manual dueDate is
        // passed too, to confirm it's ignored once terms are set.
        _ = try await store.postInvoice(
            invoiceGuid,
            receivableAccountGuid: bank.guid,
            postedDate: "2026-06-14",
            dueDate: "2099-01-01",
            ids: ids
        )
        let posted = try #require(await store.invoice(invoiceGuid))
        #expect(posted.dueDate == "2026-07-20")

        await store.close()
    }

    @Test("createInvoiceDraft refuses an unknown terms guid")
    func createInvoiceDraftRefusesUnknownTerms() async throws {
        let url = try invoicingBook()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try BookStore(url: url)
        let ids = SeededIDGenerator(start: 7200)
        let customerGuid = try await store.createCustomer(CustomerDraft(name: "Acme"), ids: ids)
        let unknownTerm = try #require(Guid(String(repeating: "9", count: 32)))

        await #expect(throws: InvoiceEditError.unknownBillTerm(unknownTerm)) {
            _ = try await store.createInvoiceDraft(
                customerGuid: customerGuid,
                invoiceNumber: "INV-1",
                dateOpened: "2026-03-01",
                termsGuid: unknownTerm,
                ids: ids
            )
        }

        await store.close()
    }

    @Test("creates, lists, updates and deletes bill terms, refusing deletion while in use")
    func billTermCRUD() async throws {
        let url = try invoicingBook()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try BookStore(url: url)
        let ids = SeededIDGenerator(start: 7300)

        let guid = try await store.createBillTerm(
            BillTermDraft(name: "Net 30", description: "Standard", type: .days, dueDays: 30),
            ids: ids
        )
        let terms = try await store.billTerms()
        #expect(terms.map(\.name) == ["Net 30"])

        try await store.updateBillTerm(
            guid,
            with: BillTermDraft(name: "Net 45", description: "Revised", type: .days, dueDays: 45)
        )
        let updated = try #require(await store.billTerm(guid))
        #expect(updated.name == "Net 45")
        #expect(updated.dueDays == 45)

        let customerGuid = try await store.createCustomer(CustomerDraft(name: "Acme"), ids: ids)
        let invoiceGuid = try await store.createInvoiceDraft(
            customerGuid: customerGuid,
            invoiceNumber: "INV-1",
            dateOpened: "2026-03-01",
            termsGuid: guid,
            ids: ids
        )

        await #expect(throws: BillTermEditError.billTermInUse) {
            try await store.deleteBillTerm(guid)
        }

        try await store.deleteInvoiceDraft(invoiceGuid)
        try await store.deleteBillTerm(guid)
        #expect(try await store.billTerm(guid) == nil)

        await store.close()
    }

    @Test("refuses a proximo bill term with no cutoff day")
    func billTermRefusesProximoWithoutCutoff() async throws {
        let url = try invoicingBook()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try BookStore(url: url)
        let ids = SeededIDGenerator(start: 7400)

        await #expect(throws: BillTermEditError.missingCutoffDay) {
            _ = try await store.createBillTerm(
                BillTermDraft(name: "Broken Proximo", type: .proximo, dueDays: 20),
                ids: ids
            )
        }

        await store.close()
    }

    @Test("refuses to delete a customer with invoices, but allows it once they're gone")
    func customerInUse() async throws {
        let url = try invoicingBook()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try BookStore(url: url)
        let ids = SeededIDGenerator(start: 5000)
        let customerGuid = try await store.createCustomer(CustomerDraft(name: "Acme"), ids: ids)
        let invoiceGuid = try await store.createInvoiceDraft(
            customerGuid: customerGuid,
            invoiceNumber: "INV-1",
            dateOpened: "2026-03-01",
            ids: ids
        )

        await #expect(throws: CustomerEditError.customerInUse) {
            try await store.deleteCustomer(customerGuid)
        }

        try await store.deleteInvoiceDraft(invoiceGuid)
        try await store.deleteCustomer(customerGuid)
        #expect(try await store.customer(customerGuid) == nil)

        await store.close()
    }
}
