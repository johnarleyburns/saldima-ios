// SPDX-License-Identifier: AGPL-3.0-only
import CSQLite
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore

/// GnuCash saved the same books in XML and in SQLite (`scripts/make-sqlite-fixtures.py`).
@Suite("Books in SQLite")
struct SQLiteBookTests {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures")

    private func database(_ name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sqlite-\(UUID().uuidString).gnucash")
        try Gzip.inflate(Data(contentsOf: Self.root.appendingPathComponent("sqlite/\(name).sqlite.gz"))).write(to: url)
        return url
    }

    /// Every element in one line. The order of slots, and of the parts of a book, means nothing.
    private func lines(_ node: XNode, _ path: String = "") -> [String] {
        let here = path + "/" + node.name + (node.attributes["type"].map { "(\($0))" } ?? "")
        let text = decodeXmlEntities(node.text).trimmingCharacters(in: .whitespacesAndNewlines)
        if node.local == "slot", let key = node.children.first(where: { $0.local == "key" }), let value = node.children.first(where: { $0.local == "value" }) {
            return lines(value, path + "/" + decodeXmlEntities(key.text))
        }
        let own = text.isEmpty ? [] : [here + " = " + text]
        return own + (node.children.isEmpty && text.isEmpty ? [here] : node.children.flatMap { lines($0, here) })
    }

    /// Of each account, entry, invoice and so on, by its identity.
    private func parts(_ data: Data) throws -> [String: [String]] {
        let tree = try parseXMLTree(data, folding: false)
        let book = try #require(tree.children.first { $0.name == "gnc-v2" }?.children.first { $0.name == "gnc:book" })
        var found: [String: [String]] = [:]
        func add(_ node: XNode, _ place: String) {
            guard !["count-data", "id"].contains(node.local) else { return }
            if ["template-transactions", "pricedb"].contains(node.local) { return node.children.forEach { add($0, node.local + " ") } }
            let id = node.children.first { ["id", "guid"].contains($0.local) }.map { decodeXmlEntities($0.text) } ?? ""
            // What was put off is not in the database.
            found[place + node.name + " " + id] = lines(node).filter { !$0.contains("/sx:deferredInstance") }.sorted()
        }
        book.children.forEach { add($0, "") }
        return found
    }

    @Test("all of it is there, and as in GnuCash's own XML", arguments: ["everything", "budget", "schedule", "currency-business", "party", "tax", "lots", "close"])
    func whole(_ name: String) throws {
        let file = try Data(contentsOf: Self.root.appendingPathComponent("books/\(name)-desktop.gnucash"))
        let wanted = try parts(file.starts(with: [0x1f, 0x8b]) ? Gzip.inflate(file) : file), found = try parts(SQLiteBook.xml(at: database(name)))
        #expect(Set(found.keys).symmetricDifference(wanted.keys).sorted().prefix(5) == [])
        var wrong: [String] = []
        for (part, lines) in wanted { if let own = found[part], own != lines { wrong += Set(own).symmetricDifference(lines).sorted().map { "\(part): \($0)" } } }
        #expect(wrong.sorted().prefix(12) == [])
    }

    /// Each table as text, without what is made up anew for every file: the identities of units and of frames, and running numbers.
    private func rows(_ url: URL) throws -> [String: [String]] {
        var opened: OpaquePointer?
        defer { sqlite3_close(opened) }
        #expect(sqlite3_open_v2(url.path, &opened, SQLITE_OPEN_READONLY, nil) == SQLITE_OK)
        func select(_ sql: String) -> [[(String, String)]] {
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            guard sqlite3_prepare_v2(opened, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
            var found: [[(String, String)]] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                found.append((0..<sqlite3_column_count(statement)).map { column in
                    (String(cString: sqlite3_column_name(statement, column)), sqlite3_column_text(statement, column).map { String(cString: $0) } ?? "NULL")
                })
            }
            return found
        }
        var names: [String: String] = [:]
        for row in select("SELECT guid, namespace, mnemonic FROM commodities") { names[row[0].1] = row[1].1 + ":" + row[2].1 }
        for row in select("SELECT guid_val, name, obj_guid FROM slots WHERE slot_type IN (8, 9) ORDER BY id") { names[row[0].1] = (names[row[2].1] ?? row[2].1) + "/" + row[1].1 }
        // Every file has a root of its own for schedules, and nothing refers to it where there are none.
        for row in select("SELECT root_template_guid FROM books") { names[row[0].1] = "template root" }
        var all: [String: [String]] = [:]
        for table in select("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite%' AND name != 'versions'").map({ $0[0].1 }) {
            all[table] = select("SELECT * FROM \(table)").map { row in
                let isTemplate = table == "commodities" && row.contains { $0.1 == "template" } || table == "accounts" && row.contains { $0.0 == "name" && $0.1 == "Template Root" }
                return row.filter { column in
                    !(["id"].contains(column.0) && ["slots", "budget_amounts", "recurrences", "taxtable_entries"].contains(table)) && !(table == "commodities" && ["fullname", "cusip", "quote_tz"].contains(column.0))
                        && !(isTemplate && ["fullname", "cusip", "quote_source", "quote_tz", "commodity_guid", "commodity_scu"].contains(column.0))
                }.map { "\($0.0)=\(names[$0.1] ?? $0.1)" }.joined(separator: "|")
            }.sorted()
        }
        return all
    }

    @Test("written as SQLite, every row is the one that GnuCash writes", arguments: ["everything", "budget", "schedule", "currency-business", "party", "tax", "lots", "close"])
    func written(_ name: String) async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("write-\(UUID().uuidString).gnucash"), made = url.appendingPathExtension("sqlite")
        try FileManager.default.copyItem(at: Self.root.appendingPathComponent("books/\(name)-desktop.gnucash"), to: url)
        try await BookStore(url: url).sqlite(ids: SystemIDGenerator()).write(to: made)
        let mine = try rows(made), theirs = try rows(database(name))
        #expect(Set(mine.keys) == Set(theirs.keys))
        var wrong: [String] = []
        for (table, rows) in theirs where mine[table] != rows { wrong += Set(rows).symmetricDifference(mine[table] ?? []).sorted().map { "\(table): \(rows.contains($0) ? "-" : "+")\($0)" } }
        #expect(wrong.sorted().prefix(8) == [])
        // And it is the same book when it is read again.
        #expect(try parts(SQLiteBook.xml(at: made)).keys.count == parts(SQLiteBook.xml(at: database(name))).keys.count)
    }

    /// The sides of an entry stay in their order, and everything else that has one.
    @Test("a store opens it, keeps it as XML, and finds everything")
    func opens() async throws {
        let url = try database("everything"), store = try BookStore(url: url)
        let entry = try #require(try await store.transactions().first { $0.description == "T\u{E9}a & <cake>" })
        #expect(entry.splits.map { Double($0.value.num) / Double($0.value.denom) } == [12.5, -12.5] && entry.docLink == "receipts/7.jpg" && entry.splits[1].reconcileState == "y")
        #expect(try await store.partners(.invoice).map(\.fields.name) == ["Client & Co"])
        #expect(try await store.documents().count == 2)
        #expect(try await store.prices().count == 3)
        try await store.deleteTransaction(entry.guid)
        await store.close()
        #expect(try BookFile.detect(at: url) == .xml)
        let again = try BookStore(url: url)
        #expect(try await again.prices().count == 3)
    }

    @Test("small ones, old ones, and files that are none")
    func others() async throws {
        let small = Self.root.appendingPathComponent("books/oracle-mini.sqlite.gnucash"), store = try BookStore(url: small), xml = try BookStore(url: Self.root.appendingPathComponent("books/oracle-mini.gnucash"))
        let count = try await xml.transactions().count
        #expect(try await store.transactions().count == count)
        #expect(throws: BookFormatError.self) { try SQLiteBook.xml(at: Self.root.appendingPathComponent("books/oracle-mini.gnucash")) }
        #expect(throws: BookStoreError.missingSchema) { try SQLiteBook.xml(at: Self.root.appendingPathComponent("books/no-accounts.sqlite")) }
    }
}
