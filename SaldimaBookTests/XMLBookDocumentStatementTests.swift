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

/// Mirrors the web engine's own locked `describe("statements", ...)` suite
/// in `packages/gnucash/src/xml-document.test.ts` (`johnarleyburns/saldima`)
/// in spirit: a `Statement` is a Saldima-specific KVP slot frame on the
/// owning account (`saldima/statement/<guid>`, the exact same namespace
/// string both engines use), never a real GnuCash object -- matching the
/// same "create, serialize, reparse, read back" pattern this repo's own
/// `XMLBookDocumentBudgetTests` already uses for its own frame-slot
/// feature (per-account budgeted amounts).
@Suite("XMLBookDocument statements")
struct XMLBookDocumentStatementTests {
    private func openFixture() throws -> (document: XMLBookDocument, bank: Guid, salary: Guid) {
        let document = try XMLBookDocument.parse(data: loadFixtureData("oracle-mini.gnucash"))
        let bank = try #require(document.accounts().first { $0.name == "Bank" }?.guid)
        let salary = try #require(document.accounts().first { $0.name == "Salary" }?.guid)
        return (document, bank, salary)
    }

    private func statementGuid(_ character: Character) throws -> Guid {
        try #require(Guid(String(repeating: character, count: 32)))
    }

    @discardableResult
    private func createJanuaryStatement(_ document: XMLBookDocument, guid: Guid, accountGuid: Guid) throws -> StatementRow {
        try #require(document.createStatement(
            guid: guid,
            accountGuid: accountGuid,
            periodStart: "2026-01-01",
            periodEnd: "2026-01-31",
            beginningBalance: try Money(num: 100_000, denom: 100),
            endingBalance: try Money(num: 150_000, denom: 100),
            source: "local-ai-import",
            createdAt: "2026-02-01T12:00:00Z"
        ))
    }

    @Test("creates a statement matching the web engine's on-disk slot shape, and reads it back")
    func createsStatementMatchingOnDiskShape() throws {
        let (document, bank, _) = try openFixture()
        let guid = try statementGuid("1")
        let statement = try createJanuaryStatement(document, guid: guid, accountGuid: bank)

        #expect(statement.guid == guid)
        #expect(statement.accountGuid == bank)
        #expect(statement.periodStart == "2026-01-01")
        #expect(statement.periodEnd == "2026-01-31")
        #expect(statement.beginningBalance == (try Money(num: 100_000, denom: 100)))
        #expect(statement.endingBalance == (try Money(num: 150_000, denom: 100)))
        #expect(statement.source == "local-ai-import")
        #expect(statement.createdAt == "2026-02-01T12:00:00Z")
        #expect(statement.reconciledAt == nil)

        let xml = String(decoding: document.serialize(), as: UTF8.self)
        #expect(xml.contains("<slot:key>saldima/statement/\(guid.rawValue)</slot:key>"))
        #expect(xml.contains("<slot:value type=\"frame\">"))
        #expect(xml.contains("<slot:key>periodStart</slot:key><slot:value type=\"string\">2026-01-01</slot:value>"))
        #expect(xml.contains("<slot:key>beginningBalance</slot:key><slot:value type=\"numeric\">100000/100</slot:value>"))
        #expect(xml.contains("<slot:key>source</slot:key><slot:value type=\"string\">local-ai-import</slot:value>"))
        // Never a real GnuCash object -- no dedicated element of its own.
        #expect(!xml.contains("<gnc:statement"))

        let reparsed = try XMLBookDocument.parse(data: document.serialize())
        #expect(reparsed.statement(guid) == statement)
    }

    @Test("lists every statement in the book, or only one account's, matching the web engine's statements(accountGuid?) API")
    func listsStatementsPerAccountOrWholeBook() throws {
        let (document, bank, salary) = try openFixture()
        let bankStatement = try createJanuaryStatement(document, guid: try statementGuid("1"), accountGuid: bank)
        let salaryStatement = try #require(document.createStatement(
            guid: try statementGuid("2"),
            accountGuid: salary,
            periodStart: "2026-01-01",
            periodEnd: "2026-01-31",
            beginningBalance: .zero,
            endingBalance: try Money(num: -250_000, denom: 100),
            source: "ofx-import",
            createdAt: "2026-02-01T12:00:00Z"
        ))

        #expect(Set(document.statements().map(\.guid)) == [bankStatement.guid, salaryStatement.guid])
        #expect(document.statements(accountGuid: bank) == [bankStatement])
        #expect(document.statements(accountGuid: salary) == [salaryStatement])
    }

    @Test("supports multiple statements on the same account independently")
    func supportsMultipleStatementsOnTheSameAccount() throws {
        let (document, bank, _) = try openFixture()
        let first = try createJanuaryStatement(document, guid: try statementGuid("1"), accountGuid: bank)
        let second = try #require(document.createStatement(
            guid: try statementGuid("2"),
            accountGuid: bank,
            periodStart: "2026-02-01",
            periodEnd: "2026-02-28",
            beginningBalance: first.endingBalance,
            endingBalance: try Money(num: 175_000, denom: 100),
            source: "local-ai-import",
            createdAt: "2026-03-01T12:00:00Z"
        ))

        #expect(document.statement(first.guid) == first)
        #expect(document.statement(second.guid) == second)
        #expect(document.statements(accountGuid: bank).count == 2)
    }

    @Test("an unknown statement guid reads back nil")
    func unknownStatementReadsNil() throws {
        let (document, _, _) = try openFixture()
        #expect(document.statement(try statementGuid("f")) == nil)
    }

    @Test("creating a statement on an unknown account returns nil without mutating the book")
    func creatingOnUnknownAccountReturnsNil() throws {
        let (document, _, _) = try openFixture()
        let unknownAccount = try statementGuid("9")
        let result = document.createStatement(
            guid: try statementGuid("1"),
            accountGuid: unknownAccount,
            periodStart: "2026-01-01",
            periodEnd: "2026-01-31",
            beginningBalance: .zero,
            endingBalance: .zero,
            source: "qif-import",
            createdAt: "2026-02-01T12:00:00Z"
        )
        #expect(result == nil)
        #expect(document.statements().isEmpty)
    }
}
