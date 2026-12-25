// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaTestKit
@testable import SaldimaBook
import SaldimaCore

@Suite("SimpleFIN setup token decoding")
struct SimplefinSetupTokenTests {
    @Test("decodes a base64 claim URL")
    func decodesClaimURL() {
        let claimURL = "https://bridge.simplefin.org/simplefin/claim/abc123"
        let token = Data(claimURL.utf8).base64EncodedString()
        #expect(decodeSimplefinSetupToken(token) == URL(string: claimURL))
    }

    @Test("rejects invalid base64")
    func rejectsInvalidBase64() {
        #expect(decodeSimplefinSetupToken("not-base64!!") == nil)
    }

    @Test("rejects a decoded value that isn't a URL")
    func rejectsNonURL() {
        let token = Data("\u{0}\u{1}\u{2} not a url".utf8).base64EncodedString()
        #expect(decodeSimplefinSetupToken(token) == nil)
    }

    @Test("rejects blank input")
    func rejectsBlank() {
        #expect(decodeSimplefinSetupToken("   ") == nil)
    }
}

@Suite("SimpleFIN accounts response decoding")
struct SimplefinAccountsResponseTests {
    @Test("decodes accounts with posted and pending transactions")
    func decodesAccounts() throws {
        let json = """
        {
          "accounts": [
            {
              "id": "ACT-1",
              "name": "Checking",
              "balance": "1234.56",
              "transactions": [
                { "id": "TXN-1", "description": "Coffee Shop", "amount": "-4.50", "posted": 1700000000 },
                { "id": "TXN-2", "description": "Pending charge", "amount": "-10.00", "posted": 0 }
              ]
            }
          ]
        }
        """
        let accounts = try decodeSimplefinAccountsResponse(Data(json.utf8))
        #expect(accounts.count == 1)
        let account = accounts[0]
        #expect(account.id == "ACT-1")
        #expect(account.name == "Checking")
        #expect(account.balance == "1234.56")
        #expect(account.transactions.count == 2)
        #expect(account.transactions[0].amount == "-4.50")
        #expect(account.transactions[0].posted == 1_700_000_000)
        #expect(account.transactions[1].posted == 0)
    }

    @Test("throws on malformed JSON instead of crashing")
    func throwsOnMalformed() {
        #expect(throws: BankLinkServiceError.invalidResponse) {
            try decodeSimplefinAccountsResponse(Data("not json".utf8))
        }
    }
}

@Suite("BankLinkService fake")
struct BankLinkServiceFakeTests {
    @Test("records claimed setup tokens and returns the configured access URL")
    func claim() async throws {
        let fake = FakeBankLinkService()
        let accessURL = URL(string: "https://user:pass@bridge.simplefin.org/simplefin")!
        fake.setClaimResult(accessURL: accessURL)
        let claimed = try await fake.claimSetupToken("some-token")
        #expect(claimed == accessURL)
        #expect(fake.claimedSetupTokens == ["some-token"])
    }

    @Test("throws the configured claim error")
    func claimError() async {
        let fake = FakeBankLinkService()
        fake.setClaimError(.claimFailed(statusCode: 410))
        await #expect(throws: BankLinkServiceError.claimFailed(statusCode: 410)) {
            try await fake.claimSetupToken("expired-token")
        }
    }

    @Test("returns configured accounts and records the fetched access URL")
    func fetchAccounts() async throws {
        let fake = FakeBankLinkService()
        let accessURL = URL(string: "https://user:pass@bridge.simplefin.org/simplefin")!
        let account = SimplefinAccount(id: "ACT-1", name: "Checking", balance: "10.00", transactions: [])
        fake.setAccounts([account])
        let accounts = try await fake.fetchAccounts(accessURL: accessURL)
        #expect(accounts == [account])
        #expect(fake.fetchedAccessURLs == [accessURL])
    }

    @Test("throws the configured accounts error")
    func fetchAccountsError() async {
        let fake = FakeBankLinkService()
        fake.setAccountsError(.accountsFetchFailed(statusCode: 429))
        let accessURL = URL(string: "https://user:pass@bridge.simplefin.org/simplefin")!
        await #expect(throws: BankLinkServiceError.accountsFetchFailed(statusCode: 429)) {
            try await fake.fetchAccounts(accessURL: accessURL)
        }
    }
}
