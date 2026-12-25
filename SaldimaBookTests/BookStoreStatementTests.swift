// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore
@testable import SaldimaTestKit

private func statementBook() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("statement-\(UUID().uuidString).gnucash")
    try BookWriter.create(at: url, template: BookTemplates.personal, ids: SeededIDGenerator())
    return url
}

/// `BookStore`-level validation for Saldima statements: the fields
/// `ImportStatementView`'s review screen collects (beginning/ending
/// balance and statement date) persisted against the account being
/// reconciled, so a later reconciliation pass can run against them --
/// see `StatementRow`'s own doc comment for why this isn't a real
/// GnuCash object. `XMLBookDocumentStatementTests` already locks in the
/// on-disk slot shape and the create/serialize/reparse/read-back round
/// trip; this suite covers the validation `BookStore.createStatement`
/// adds on top (unknown account, invalid dates, a period end before its
/// own start).
@Suite("Statements (BookStore)")
struct StatementBookStoreTests {
    private func openBook() async throws -> BookStore {
        try BookStore(url: try statementBook())
    }

    private func checkingAccountGuid(_ store: BookStore) async throws -> Guid {
        let accounts = try await store.accounts()
        func find(_ accounts: [Account]) -> Guid? {
            for account in accounts {
                if account.name == "Checking" { return account.guid }
                if let found = find(account.children) { return found }
            }
            return nil
        }
        return try #require(find(accounts))
    }

    private func draft(accountGuid: Guid, source: String = "local-ai-import") -> StatementDraft {
        StatementDraft(
            accountGuid: accountGuid,
            periodStart: "2026-01-01",
            periodEnd: "2026-01-31",
            beginningBalance: try! Money(num: 100_000, denom: 100),
            endingBalance: try! Money(num: 150_000, denom: 100),
            source: source,
            createdAt: "2026-02-01T12:00:00Z"
        )
    }

    @Test("creates a statement against a real account and reads it back")
    func createsAndReads() async throws {
        let store = try await openBook()
        let checking = try await checkingAccountGuid(store)
        let ids = SeededIDGenerator(start: 900)

        let guid = try await store.createStatement(draft(accountGuid: checking), ids: ids)

        let all = try await store.statements()
        #expect(all.count == 1)
        #expect(all.first?.guid == guid)
        #expect(all.first?.accountGuid == checking)
        #expect(all.first?.source == "local-ai-import")
        #expect(all.first?.beginningBalance == (try Money(num: 100_000, denom: 100)))
        #expect(all.first?.endingBalance == (try Money(num: 150_000, denom: 100)))

        let one = try await store.statement(guid)
        #expect(one?.periodStart == "2026-01-01")
        #expect(one?.periodEnd == "2026-01-31")

        #expect(try await store.statements(accountGuid: checking).map(\.guid) == [guid])
    }

    @Test("throws creating a statement against an unknown account")
    func throwsOnUnknownAccount() async throws {
        let store = try await openBook()
        let unknownAccount = try #require(Guid(String(repeating: "9", count: 32)))
        await #expect(throws: StatementError.unknownAccount(unknownAccount)) {
            try await store.createStatement(draft(accountGuid: unknownAccount), ids: SeededIDGenerator())
        }
        #expect(try await store.statements().isEmpty)
    }

    @Test("throws when the period end is before the period start")
    func throwsOnPeriodEndBeforeStart() async throws {
        let store = try await openBook()
        let checking = try await checkingAccountGuid(store)
        var invalid = draft(accountGuid: checking)
        invalid.periodStart = "2026-02-01"
        invalid.periodEnd = "2026-01-01"
        await #expect(throws: StatementError.periodEndBeforeStart) {
            try await store.createStatement(invalid, ids: SeededIDGenerator())
        }
    }

    @Test("throws on an invalid date string")
    func throwsOnInvalidDate() async throws {
        let store = try await openBook()
        let checking = try await checkingAccountGuid(store)
        var invalid = draft(accountGuid: checking)
        invalid.periodStart = "not-a-date"
        await #expect(throws: StatementError.invalidDate) {
            try await store.createStatement(invalid, ids: SeededIDGenerator())
        }
    }
}
