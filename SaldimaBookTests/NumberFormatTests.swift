// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore
import SaldimaTestKit

/// What GnuCash 5.16 makes of each one after the number 41, asked of its own library.
@Suite("How numbers are written")
struct NumberFormatTests {
    @Test("as GnuCash writes them", arguments: [
        ("INV-%05li", "INV-00042"), ("%li", "42"), ("%lli", "42"), ("%.6li", "000042"), ("%5li", "   42"), ("%-5li", "42   "), ("%+li", "+42"), ("% li", " 42"),
        ("%% %li", "% 42"), ("%I64i", "42"), ("A%0li", "A42"), ("%0.3li", "042"), ("%#li", "42"), ("%'li", "42"), ("%.li", "42"), ("%0-5li", "42   "), ("%05li/27", "00042/27"),
    ])
    func written(format: String, expected: String) throws {
        let known = try #require(NumberFormat(format))
        #expect(known.text(42) == expected)
        #expect(NumberFormat(known.written.isEmpty ? "%.6li" : known.written)?.text(42) == expected)
        #expect(format.contains("+") || format.contains("% ") || known.number(expected) == 42)
    }

    @Test("what GnuCash refuses is refused", arguments: ["%d", "%i", "INV", "%li %li", "%lu", "%ld", "%05i", "%lld", "%LI", "100% %li", "%s", "%qi", ""])
    func refused(format: String) { #expect(NumberFormat(format) == nil) }

    private func open() throws -> (store: BookStore, url: URL) {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gnucash")
        try FileManager.default.copyItem(at: root.appendingPathComponent("Fixtures/books/properties-desktop.gnucash"), to: url)
        return (try BookStore(url: url), url)
    }

    @Test("what was set in desktop GnuCash is known, and what is set here is read again")
    func rules() async throws {
        let (store, url) = try open()
        defer { try? FileManager.default.removeItem(at: url) }
        var rules = try await store.businessRules()
        let tax = try #require(rules.customerTax)
        #expect(rules.vendorTax == tax && rules.dates?.name == "ce" && rules.dates?.pattern == "%d %B %Y")
        #expect(rules.counters[.invoice]?.format == NumberFormat(before: "INV-", digits: 5, after: ""))
        #expect(rules.counters[.invoice]?.next == 42)
        let rate = try Money(num: 171, denom: 2)
        #expect(try await store.jobs().first { $0.number == "J2" }?.rate == rate)
        let flo = try #require(try await store.partners(.voucher).first)
        let perHour = try Money(num: 85, denom: 2), hours = try Money(num: 15, denom: 2)
        #expect(flo.fields.rate == perHour && flo.fields.hours == hours)

        rules.vendorTax = nil
        rules.dates = ("iso", "%Y-%m-%d")
        rules.counters[.customer] = .init(next: 7, format: .init(before: "50%-", digits: 3, after: ""))
        try await store.setBusinessRules(rules)
        #expect(try await BookStore(url: url).businessRules() == rules)
        let ids = SeededIDGenerator()
        let new = try await store.addPartner(.invoice, .init(name: "New"), ids: ids)
        #expect(try await store.partners(.invoice).first { $0.id == new }?.number == "50%-007")
        #expect(try await store.businessRules().counters[.customer]?.next == 8)
    }
}
