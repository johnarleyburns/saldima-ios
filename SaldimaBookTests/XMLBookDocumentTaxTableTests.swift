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

/// `GncTaxTable`/`GncTaxTableEntry` round-tripped through
/// `XMLBookDocument`, confirmed against the real XML backend
/// (`gnc-tax-table-xml-v2.cpp`). Modeled-and-exposed at the
/// `XMLBookDocument` level only for this task -- not yet wired through
/// `BookStore` or any UI (see `TaxTable`'s own doc comment); tax
/// calculation and invoice/bill line-item wiring are future follow-up
/// work.
@Suite("XMLBookDocument tax tables")
struct XMLBookDocumentTaxTableTests {
    private func openFixture() throws -> (document: XMLBookDocument, salesTax: Guid, incomeTax: Guid) {
        let document = try XMLBookDocument.parse(data: loadFixtureData("oracle-mini.gnucash"))
        let bank = try #require(document.accounts().first { $0.name == "Bank" }?.guid)
        let salary = try #require(document.accounts().first { $0.name == "Salary" }?.guid)
        return (document, bank, salary)
    }

    private func taxTableGuid(_ character: Character) throws -> Guid {
        try #require(Guid(String(repeating: character, count: 32)))
    }

    @Test("creates a tax table with a percent entry matching real GnuCash's on-disk shape, and reads it back")
    func createsPercentEntryMatchingOnDiskShape() throws {
        let (document, account, _) = try openFixture()
        let guid = try taxTableGuid("1")
        let entry = TaxTableEntry(accountGuid: account, type: .percent, amount: try Money(num: 700, denom: 100))
        let created = document.createTaxTable(guid: guid, name: "Sales Tax", entries: [entry])

        #expect(created.guid == guid)
        #expect(created.name == "Sales Tax")
        #expect(created.refcount == 0)
        #expect(created.invisible == false)
        #expect(created.entries == [entry])

        let xml = String(decoding: document.serialize(), as: UTF8.self)
        #expect(xml.contains("<gnc:GncTaxTable version=\"2.0.0\">"))
        #expect(xml.contains("<taxtable:guid type=\"guid\">\(guid.rawValue)</taxtable:guid>"))
        #expect(xml.contains("<taxtable:name>Sales Tax</taxtable:name>"))
        #expect(xml.contains("<taxtable:refcount>0</taxtable:refcount>"))
        #expect(xml.contains("<taxtable:invisible>0</taxtable:invisible>"))
        #expect(xml.contains("<taxtable:entries>"))
        #expect(xml.contains("<gnc:GncTaxTableEntry>"))
        #expect(xml.contains("<tte:acct type=\"guid\">\(account.rawValue)</tte:acct>"))
        #expect(xml.contains("<tte:amount>700/100</tte:amount>"))
        #expect(xml.contains("<tte:type>PERCENT</tte:type>"))

        let reparsed = try XMLBookDocument.parse(data: document.serialize())
        #expect(reparsed.taxTable(guid) == created)
    }

    @Test("round-trips a value entry")
    func roundTripsValueEntry() throws {
        let (document, account, _) = try openFixture()
        let guid = try taxTableGuid("2")
        let entry = TaxTableEntry(accountGuid: account, type: .value, amount: try Money(num: 500, denom: 100))
        let created = document.createTaxTable(guid: guid, name: "Flat Fee Tax", entries: [entry])

        let xml = String(decoding: document.serialize(), as: UTF8.self)
        #expect(xml.contains("<tte:type>VALUE</tte:type>"))
        #expect(xml.contains("<tte:amount>500/100</tte:amount>"))

        let reparsed = try XMLBookDocument.parse(data: document.serialize())
        #expect(reparsed.taxTable(guid) == created)
        #expect(reparsed.taxTable(guid)?.entries.first?.type == .value)
    }

    @Test("round-trips multiple entries of mixed type, in order")
    func roundTripsMultipleMixedEntries() throws {
        let (document, accountA, accountB) = try openFixture()
        let guid = try taxTableGuid("3")
        let percentEntry = TaxTableEntry(accountGuid: accountA, type: .percent, amount: try Money(num: 825, denom: 100))
        let valueEntry = TaxTableEntry(accountGuid: accountB, type: .value, amount: try Money(num: 150, denom: 100))
        let created = document.createTaxTable(guid: guid, name: "Mixed", entries: [percentEntry, valueEntry])
        #expect(created.entries == [percentEntry, valueEntry])

        let reparsed = try XMLBookDocument.parse(data: document.serialize())
        let reread = try #require(reparsed.taxTable(guid))
        #expect(reread.entries == [percentEntry, valueEntry])
    }

    @Test("lists multiple tax tables")
    func listsMultipleTaxTables() throws {
        let (document, account, _) = try openFixture()
        _ = document.createTaxTable(
            guid: try taxTableGuid("1"),
            name: "Sales Tax",
            entries: [TaxTableEntry(accountGuid: account, type: .percent, amount: try Money(num: 700, denom: 100))]
        )
        _ = document.createTaxTable(guid: try taxTableGuid("2"), name: "No Tax", entries: [])
        #expect(document.taxTables().map(\.name).sorted() == ["No Tax", "Sales Tax"])
    }

    @Test("updates name, invisible flag and entries")
    func updatesFieldsAndEntries() throws {
        let (document, account, otherAccount) = try openFixture()
        let guid = try taxTableGuid("1")
        _ = document.createTaxTable(
            guid: guid,
            name: "Sales Tax",
            entries: [TaxTableEntry(accountGuid: account, type: .percent, amount: try Money(num: 700, denom: 100))]
        )

        let newEntry = TaxTableEntry(accountGuid: otherAccount, type: .value, amount: try Money(num: 250, denom: 100))
        document.updateTaxTable(guid, name: "Revised Sales Tax", invisible: true, entries: [newEntry])

        let updated = try #require(document.taxTable(guid))
        #expect(updated.name == "Revised Sales Tax")
        #expect(updated.invisible == true)
        #expect(updated.entries == [newEntry])
    }

    @Test("deletes a tax table")
    func deletesTaxTable() throws {
        let (document, _, _) = try openFixture()
        let guid = try taxTableGuid("1")
        _ = document.createTaxTable(guid: guid, name: "Sales Tax", entries: [])
        #expect(document.taxTable(guid) != nil)
        document.deleteTaxTable(guid)
        #expect(document.taxTable(guid) == nil)
    }

    @Test("a table with no entries round-trips to an empty entries list")
    func emptyEntriesRoundTrip() throws {
        let (document, _, _) = try openFixture()
        let guid = try taxTableGuid("1")
        _ = document.createTaxTable(guid: guid, name: "No Tax", entries: [])

        let reparsed = try XMLBookDocument.parse(data: document.serialize())
        #expect(reparsed.taxTable(guid)?.entries == [])
    }
}
