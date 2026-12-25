// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore
import SaldimaTestKit

private func fixture(_ name: String) -> URL {
    URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent("Fixtures/books/\(name)")
}

private func loadFixtureData(_ name: String) throws -> Data {
    let raw = try Data(contentsOf: fixture(name))
    return raw.starts(with: [0x1f, 0x8b]) ? try Gzip.inflate(raw) : raw
}

/// `GncBillTerm` round-tripped through `XMLBookDocument`, confirmed
/// against the real XML backend (`gnc-bill-term-xml-v2.cpp`), the same way
/// `XMLBookDocumentBudgetTests`/`XMLBookDocumentPriceTests` confirm their
/// own business objects' real on-disk shape.
@Suite("XMLBookDocument bill terms")
struct XMLBookDocumentBillTermTests {
    private func openFixture() throws -> XMLBookDocument {
        try XMLBookDocument.parse(data: loadFixtureData("oracle-mini.gnucash"))
    }

    private func billTermGuid(_ character: Character) throws -> Guid {
        try #require(Guid(String(repeating: character, count: 32)))
    }

    @Test("creates a days-type term matching real GnuCash's on-disk shape, and reads it back")
    func createsDaysTypeTermMatchingOnDiskShape() throws {
        let document = try openFixture()
        let guid = try billTermGuid("1")
        let created = document.createBillTerm(
            guid: guid,
            name: "Net 30",
            description: "Due in 30 days",
            type: .days,
            dueDays: 30,
            discountDays: 10,
            discount: try Money(num: 2, denom: 100),
            cutoffDay: nil
        )

        #expect(created.guid == guid)
        #expect(created.name == "Net 30")
        #expect(created.description == "Due in 30 days")
        #expect(created.type == .days)
        #expect(created.dueDays == 30)
        #expect(created.discountDays == 10)
        #expect(created.discount == (try Money(num: 2, denom: 100)))
        #expect(created.cutoffDay == nil)
        #expect(created.invisible == false)

        let xml = String(decoding: document.serialize(), as: UTF8.self)
        #expect(xml.contains("<gnc:GncBillTerm version=\"2.0.0\">"))
        #expect(xml.contains("<billterm:guid type=\"guid\">\(guid.rawValue)</billterm:guid>"))
        #expect(xml.contains("<billterm:name>Net 30</billterm:name>"))
        #expect(xml.contains("<billterm:desc>Due in 30 days</billterm:desc>"))
        #expect(xml.contains("<billterm:refcount>0</billterm:refcount>"))
        #expect(xml.contains("<billterm:invisible>0</billterm:invisible>"))
        #expect(xml.contains("<billterm:days>"))
        #expect(xml.contains("<bt-days:due-days>30</bt-days:due-days>"))
        #expect(xml.contains("<bt-days:disc-days>10</bt-days:disc-days>"))
        #expect(xml.contains("<bt-days:discount>2/100</bt-days:discount>"))
        #expect(!xml.contains("<billterm:proximo>"))

        let reparsed = try XMLBookDocument.parse(data: document.serialize())
        #expect(reparsed.billTerm(guid) == created)
    }

    @Test("creates a proximo-type term matching real GnuCash's on-disk shape, and reads it back")
    func createsProximoTypeTermMatchingOnDiskShape() throws {
        let document = try openFixture()
        let guid = try billTermGuid("2")
        let created = document.createBillTerm(
            guid: guid,
            name: "Due 20th, cutoff 19",
            description: "",
            type: .proximo,
            dueDays: 20,
            discountDays: 10,
            discount: try Money(num: 1, denom: 100),
            cutoffDay: 19
        )

        #expect(created.type == .proximo)
        #expect(created.dueDays == 20)
        #expect(created.discountDays == 10)
        #expect(created.cutoffDay == 19)

        let xml = String(decoding: document.serialize(), as: UTF8.self)
        #expect(xml.contains("<billterm:proximo>"))
        #expect(xml.contains("<bt-prox:due-day>20</bt-prox:due-day>"))
        #expect(xml.contains("<bt-prox:disc-day>10</bt-prox:disc-day>"))
        #expect(xml.contains("<bt-prox:discount>1/100</bt-prox:discount>"))
        #expect(xml.contains("<bt-prox:cutoff-day>19</bt-prox:cutoff-day>"))
        #expect(!xml.contains("<billterm:days>"))

        let reparsed = try XMLBookDocument.parse(data: document.serialize())
        #expect(reparsed.billTerm(guid) == created)
    }

    @Test("lists multiple bill terms")
    func listsMultipleBillTerms() throws {
        let document = try openFixture()
        _ = document.createBillTerm(
            guid: try billTermGuid("1"),
            name: "Net 30",
            description: "",
            type: .days,
            dueDays: 30,
            discountDays: 0,
            discount: .zero,
            cutoffDay: nil
        )
        _ = document.createBillTerm(
            guid: try billTermGuid("2"),
            name: "Proximo 20",
            description: "",
            type: .proximo,
            dueDays: 20,
            discountDays: 0,
            discount: .zero,
            cutoffDay: 19
        )
        #expect(document.billTerms().map(\.name).sorted() == ["Net 30", "Proximo 20"])
    }

    @Test("updates fields, including switching from days to proximo")
    func updatesFieldsAndSwitchesType() throws {
        let document = try openFixture()
        let guid = try billTermGuid("1")
        _ = document.createBillTerm(
            guid: guid,
            name: "Net 30",
            description: "",
            type: .days,
            dueDays: 30,
            discountDays: 0,
            discount: .zero,
            cutoffDay: nil
        )

        document.updateBillTerm(
            guid,
            name: "Proximo 15",
            description: "Switched to proximo",
            type: .proximo,
            dueDays: 15,
            discountDays: 5,
            discount: try Money(num: 3, denom: 100),
            cutoffDay: 10,
            invisible: true
        )

        let updated = try #require(document.billTerm(guid))
        #expect(updated.name == "Proximo 15")
        #expect(updated.description == "Switched to proximo")
        #expect(updated.type == .proximo)
        #expect(updated.dueDays == 15)
        #expect(updated.discountDays == 5)
        #expect(updated.cutoffDay == 10)
        #expect(updated.invisible == true)

        let xml = String(decoding: document.serialize(), as: UTF8.self)
        #expect(!xml.contains("<billterm:days>"))
        #expect(xml.contains("<billterm:proximo>"))
    }

    @Test("deletes a bill term")
    func deletesBillTerm() throws {
        let document = try openFixture()
        let guid = try billTermGuid("1")
        _ = document.createBillTerm(
            guid: guid,
            name: "Net 30",
            description: "",
            type: .days,
            dueDays: 30,
            discountDays: 0,
            discount: .zero,
            cutoffDay: nil
        )
        #expect(document.billTerm(guid) != nil)
        document.deleteBillTerm(guid)
        #expect(document.billTerm(guid) == nil)
    }

    @Test("an invoice's real invoice:terms reference round-trips, and is absent when unset")
    func invoiceTermsReferenceRoundTrips() throws {
        let document = try openFixture()
        let customer = document.createCustomer(
            guid: try billTermGuid("3"),
            name: "Acme",
            customerNumber: "",
            addressName: "",
            addressLine1: "",
            addressLine2: "",
            phone: "",
            email: "",
            notes: "",
            currencyCode: "USD"
        )
        let term = document.createBillTerm(
            guid: try billTermGuid("1"),
            name: "Net 30",
            description: "",
            type: .days,
            dueDays: 30,
            discountDays: 0,
            discount: .zero,
            cutoffDay: nil
        )

        let withTerms = document.createInvoice(
            guid: try billTermGuid("4"),
            invoiceNumber: "INV-1",
            customerGuid: customer.guid,
            dateOpened: "2026-03-01",
            notes: "",
            currencyCode: "USD",
            termsGuid: term.guid
        )
        #expect(withTerms.termsGuid == term.guid)

        let withoutTerms = document.createInvoice(
            guid: try billTermGuid("5"),
            invoiceNumber: "INV-2",
            customerGuid: customer.guid,
            dateOpened: "2026-03-01",
            notes: "",
            currencyCode: "USD"
        )
        #expect(withoutTerms.termsGuid == nil)

        let xml = String(decoding: document.serialize(), as: UTF8.self)
        #expect(xml.contains("<invoice:terms type=\"guid\">\(term.guid.rawValue)</invoice:terms>"))

        let reparsed = try XMLBookDocument.parse(data: document.serialize())
        #expect(reparsed.invoice(withTerms.guid)?.termsGuid == term.guid)
        #expect(reparsed.invoice(withoutTerms.guid)?.termsGuid == nil)
    }
}
