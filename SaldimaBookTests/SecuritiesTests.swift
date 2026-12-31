// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore

/// GnuCash 5.16 did the same with this book, which has trading accounts too.
@Suite("Shares and funds")
struct SecuritiesTests {
    private let store: BookStore
    private let url: URL
    private let alder = CommodityRef(space: "INVENTED", id: "ALDR")

    init() throws {
        let book = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/trading-assistant-desktop.gnucash")
        url = FileManager.default.temporaryDirectory.appendingPathComponent("shares-\(UUID().uuidString).gnucash")
        try FileManager.default.copyItem(at: book, to: url)
        store = try BookStore(url: url)
    }

    @Test("a new symbol goes through the whole book, and a trading account keeps its name")
    func changes() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let before = try await store.securities(), old = try #require(before.first { $0.security.ref == alder })
        #expect(before.map(\.security.ref.id) == ["ALDR", "BRCH", "CEDR", "ELMX", "NUTM", "OAKS"] && old.accounts == 1 && old.security.parts == 10_000)
        let new = ListedSecurity(ref: .init(space: "MARKET", id: "NEWM"), name: "New Mills", isin: "US0001", parts: 1000)
        let worth = try await store.reportBook().transactions.count
        try await store.saveSecurity(alder, as: new)
        await store.close()

        let again = try BookStore(url: url)
        let after = try await again.securities(), changed = try #require(after.first { $0.security.ref == new.ref })
        #expect(changed.security == new && changed.accounts == old.accounts && changed.prices == old.prices && after.count == before.count)
        #expect(!after.contains { $0.security.ref == alder })
        #expect(try await again.reportBook().transactions.count == worth)
        #expect(try await again.prices().allSatisfy { $0.commodity != alder })
        await again.close()
        let file = try Data(contentsOf: url), text = String(decoding: file.starts(with: [0x1f, 0x8b]) ? try Gzip.inflate(file) : file, as: UTF8.self)
        #expect(text.contains("<act:name>ALDR</act:name>") && !text.contains("<cmdty:id>ALDR</cmdty:id>"))
        #expect(text.components(separatedBy: "<cmdty:id>NEWM</cmdty:id>").count == 4 + old.prices)
    }

    @Test("the symbol that a computer shows is kept where GnuCash has it, and can go again")
    func symbol() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        func text() throws -> String {
            let file = try Data(contentsOf: url)
            return String(decoding: file.starts(with: [0x1f, 0x8b]) ? try Gzip.inflate(file) : file, as: UTF8.self)
        }
        let old = try #require(try await store.securities().first { $0.security.ref == alder }).security
        try await store.saveSecurity(alder, as: .init(ref: alder, name: old.name, isin: old.isin, parts: old.parts, symbol: "Al$"))
        #expect(try await store.securities().first { $0.security.ref == alder }?.security.symbol == "Al$")
        #expect(try text().contains("<slot:key>user_symbol</slot:key>"))
        try await store.saveSecurity(alder, as: old)
        #expect(try !text().contains("user_symbol"))
    }

    @Test("what GnuCash refuses is refused, and one that nobody has can go")
    func refuses() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        await #expect(throws: SecurityError.taken) { try await store.saveSecurity(alder, as: .init(ref: .init(space: "INVENTED", id: "BRCH"), name: "Alder")) }
        await #expect(throws: SecurityError.inUse) { try await store.removeSecurity(alder) }
        await #expect(throws: SecurityError.reservedMarket) { try await store.saveSecurity(nil, as: .init(ref: .init(space: "currency", id: "XYZ"), name: "Money")) }
        await #expect(throws: SecurityError.incomplete) { try await store.saveSecurity(alder, as: .init(ref: alder, name: "")) }
        await #expect(throws: SecurityError.unknown) { try await store.removeSecurity(.init(space: "INVENTED", id: "NONE")) }
        let new = ListedSecurity(ref: .init(space: "OTHER", id: "PINE"), name: "Pine & Co", isin: "DE000", parts: 1)
        try await store.saveSecurity(nil, as: new)
        #expect(try await store.securities().contains { $0.security == new && $0.accounts == 0 })
        try await store.removeSecurity(new.ref)
        #expect(try await store.securities().count == 6)
    }
}
