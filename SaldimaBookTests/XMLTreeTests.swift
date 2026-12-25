// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore

/// A transaction is read in two ways: quickly from its bytes, and from a tree
/// once it was changed. Both must find the same.
@Suite("Reading transactions quickly")
struct XMLTreeTests {
    private static let books = [
        "fa-001-straight-line-equipment-depreciation", "gronewald-gl-2023-01", "gronewald-gl-2024-12", "oracle-mini",
    ]

    private func xml(_ book: String) throws -> Data {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/books/\(book).gnucash")
        let data = try Data(contentsOf: url)
        return data.starts(with: [0x1F, 0x8B]) ? try Gzip.inflate(data) : data
    }

    /// A comment makes the quick way step aside, and changes nothing else.
    private func slowly(_ data: Data) throws -> XMLBookDocument {
        let text = String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: "<trn:splits>", with: "<!-- slow --><trn:splits>")
        return try XMLBookDocument.parse(data: Data(text.utf8))
    }

    @Test("both ways find the same in every book", arguments: books)
    func same(_ book: String) throws {
        let data = try xml(book)
        let quick = try XMLBookDocument.parse(data: data)
        let slow = try slowly(data)
        #expect(quick.transactions() == slow.transactions())
        #expect(!quick.transactions().isEmpty)
        #expect(quick.transactionDecodeCountForTesting == 0)
        #expect(slow.transactionDecodeCountForTesting == slow.transactions().count)
    }

    private let odd = """
        <gnc-v2><gnc:book version="2.0.0">
        <gnc:transaction version="2.0.0">
          <trn:id type="guid"> aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa </trn:id>
          <trn:currency><cmdty:space>CURRENCY</cmdty:space><cmdty:id>USD</cmdty:id></trn:currency>
          <trn:date-posted><ts:date> 2026-01-02 10:59:00 +0000</ts:date></trn:date-posted>
          <trn:description> Müller &amp; Söhne &lt;3 &#8364; </trn:description>
          <trn:slots>
            <slot><slot:key>frame</slot:key><slot:value type="frame">
              <slot><slot:key>void-time</slot:key><slot:value type="string">not this one</slot:value></slot>
            </slot:value></slot>
            <slot><slot:key>assoc_uri</slot:key><slot:value type="string">a&amp;b.pdf</slot:value></slot>
            <slot><slot:key>book_closing</slot:key><slot:value type="integer">1</slot:value></slot>
          </trn:slots>
          <trn:splits>
            <trn:split>
              <split:id type="guid">bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb</split:id>
              <split:memo/>
              <split:reconciled-state>y</split:reconciled-state>
              <split:reconcile-date><ts:date>2026-01-31 00:00:00 +0000</ts:date></split:reconcile-date>
              <split:value>-9223372036854775807/100</split:value>
              <split:quantity>5/1000000</split:quantity>
              <split:account type="guid">cccccccccccccccccccccccccccccccc</split:account>
              <split:slots><slot><slot:key>void-former-value</slot:key><slot:value type="numeric">7/100</slot:value></slot></split:slots>
            </trn:split>
            <trn:split><split:id type="guid">dddddddddddddddddddddddddddddddd</split:id></trn:split>
          </trn:splits>
        </gnc:transaction>
        </gnc:book></gnc-v2>
        """

    @Test("both ways find the same in an odd one, with everything that can be in it")
    func odds() throws {
        let quick = try XMLBookDocument.parse(data: Data(odd.utf8))
        let slow = try slowly(Data(odd.utf8))
        #expect(quick.transactions() == slow.transactions())
        #expect(quick.transactionDecodeCountForTesting == 0)
        let row = try #require(quick.transactions().first)
        #expect(row.description == "Müller & Söhne <3 €")
        #expect(row.date == "2026-01-02" && row.docLink == "a&b.pdf" && row.isClosing && !row.voided)
        #expect(row.splits.count == 1)
        #expect(row.splits.first?.value == (try Money(num: -.max, denom: 100)))
        #expect(row.splits.first?.quantity == (try Money(num: 5, denom: 1_000_000)))
    }

    @Test("an edit keeps what the app knows nothing about")
    func edit() throws {
        let text = odd.replacingOccurrences(of: "<trn:splits>", with: "<trn:new a=\"1 &amp; 2 &gt; 0\">kept</trn:new><trn:gap>  </trn:gap><trn:splits>")
        let document = try XMLBookDocument.parse(data: Data(text.utf8))
        let id = try #require(Guid(String(repeating: "a", count: 32)))
        document.setTransactionSimplefinId(id, simplefinId: "bank-1")
        #expect(document.transactions().first?.simplefinId == "bank-1")
        let again = try XMLBookDocument.parse(data: document.serialize())
        #expect(again.transactions() == document.transactions())
        #expect(String(decoding: document.serialize(), as: UTF8.self)
            .contains("<trn:new a=\"1 &amp; 2 &gt; 0\">kept</trn:new><trn:gap>  </trn:gap>"))
    }

    @Test("a broken one is refused, wherever it breaks", arguments: [
        ("</trn:split>", "</trn:spilt>"), ("</gnc:transaction>", ""), ("<trn:splits>", "<trn:splits"), ("</gnc-v2>", ""),
    ])
    func broken(from: String, to: String) {
        let text = odd.replacingOccurrences(of: from, with: to)
        #expect(throws: BookFormatError.self) { try XMLBookDocument.parse(data: Data(text.utf8)) }
    }

    @Test("text that is not UTF-8 is refused, and long text is checked across its pieces")
    func encoding() {
        #expect(!isUTF8(Data([0x61, 0xFF, 0x62])))
        #expect(!isUTF8(Data([0x61, 0xE2, 0x82])))
        let long = Data(String(repeating: "x€", count: 600_000).utf8)
        #expect(isUTF8(long))
        #expect(!isUTF8(long.dropLast()))
    }

    @Test("a GUID reads and sorts as its text does")
    func guids() throws {
        let texts = ["00000000000000000000000000000001", "0f3b9c00aa11bb22cc33dd44ee55ff66", "f0000000000000000000000000000000"]
        let guids = try texts.map { try #require(Guid($0)) }
        #expect(guids.map(\.rawValue) == texts && guids.reversed().sorted() == guids)
        #expect(Guid("0F3B9C00AA11BB22CC33DD44EE55FF66") == nil && Guid("é3b9c00aa11bb22cc33dd44ee55ff66") == nil)
    }
}
