// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore

@Suite("Whose book it is")
struct OwnBusinessTests {
    private func book(_ slots: String) throws -> XMLBookDocument {
        try XMLBookDocument.parse(data: Data("""
            <?xml version="1.0" encoding="utf-8" ?>
            <gnc-v2 xmlns:gnc="http://www.gnucash.org/XML/gnc" xmlns:book="http://www.gnucash.org/XML/book" xmlns:slot="http://www.gnucash.org/XML/slot">
            <gnc:count-data cd:type="book" xmlns:cd="http://www.gnucash.org/XML/cd">1</gnc:count-data>
            <gnc:book version="2.0.0"><book:id type="guid">0123456789abcdef0123456789abcdef</book:id>\(slots)</gnc:book></gnc-v2>
            """.utf8))
    }

    private func slot(_ key: String, _ type: String, _ value: String) -> String {
        "<slot><slot:key>\(key)</slot:key><slot:value type=\"\(type)\">\(value)</slot:value></slot>"
    }

    /// Without what stands between the parts.
    private func written(_ document: XMLBookDocument) -> String {
        String(decoding: document.serialize(), as: UTF8.self).replacing(#/>\s+</#, with: "><")
    }

    /// GnuCash 5.5 printed these from a file that was written just like this.
    @Test("it is written where GnuCash reads it, and read from there")
    func written() throws {
        let document = try book("")
        document.setOwnBusiness([.name: "Juniper & Sons", .address: "5 High St\nSpringfield", .fax: ""])
        let business = slot("Company Name", "string", "Juniper &amp; Sons") + slot("Company Address", "string", "5 High St\nSpringfield")
        let expected = "<book:slots>" + slot("options", "frame", slot("Business", "frame", business)) + "</book:slots>"
        #expect(written(document).contains(expected))
        #expect(try XMLBookDocument.parse(data: document.serialize()).ownBusiness() == [.name: "Juniper & Sons", .address: "5 High St\nSpringfield"])
    }

    @Test("the other settings of the book stay, and nothing empty is left behind")
    func others() throws {
        let other = slot("Accounts", "frame", slot("Use Trading Accounts", "string", "t")), format = slot("Fancy Date Format", "frame", slot("fmt", "string", "iso"))
        let document = try book("<book:slots>" + slot("options", "frame", other + slot("Business", "frame", format + slot("Company Name", "string", "Old"))) + "</book:slots>")
        #expect(document.ownBusiness() == [.name: "Old"])
        document.setOwnBusiness([.name: "New"])
        #expect(document.ownBusiness() == [.name: "New"] && written(document).contains(other) && written(document).contains(format))
        document.setOwnBusiness([:])
        #expect(written(document).contains(other) && written(document).contains(format) && !written(document).contains("Company"))
        let empty = try book("")
        empty.setOwnBusiness([.name: "A"])
        empty.setOwnBusiness([:])
        #expect(!written(empty).contains("options"))
    }
}
