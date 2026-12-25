// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaTestKit
@testable import SaldimaBook
import SaldimaCore

@Suite("BankLink model")
struct BankLinkModelTests {
    @Test("round-trips through Codable")
    func codableRoundTrip() throws {
        let link = BankLink(
            id: "link-1",
            connectionId: "conn-1",
            simplefinAccountId: "ACT-1",
            label: "Checking",
            targetAccountGuid: Guid(String(repeating: "1", count: 32))!,
            lastSyncedAt: "2026-11-28"
        )
        let data = try JSONEncoder().encode(link)
        let decoded = try JSONDecoder().decode(BankLink.self, from: data)
        #expect(decoded == link)
    }

    @Test("lastSyncedAt defaults to nil for a freshly created link")
    func freshLinkHasNoSync() {
        let link = BankLink(
            id: "link-1",
            connectionId: "conn-1",
            simplefinAccountId: "ACT-1",
            label: "Checking",
            targetAccountGuid: Guid(String(repeating: "1", count: 32))!
        )
        #expect(link.lastSyncedAt == nil)
    }
}

@Suite("Removing a bank link")
struct RemoveBankLinkTests {
    private let guid = Guid(String(repeating: "1", count: 32))!

    private func link(_ id: String, connection: String) -> BankLink {
        BankLink(
            id: id,
            connectionId: connection,
            simplefinAccountId: "ACT-\(id)",
            label: "Account \(id)",
            targetAccountGuid: guid
        )
    }

    @Test("removes the link and reports the connection orphaned when it was the last one")
    func removesLastLinkOnConnection() {
        let links = [link("a", connection: "conn-1")]
        let result = removeBankLink("a", from: links)
        #expect(result.remaining.isEmpty)
        #expect(result.orphanedConnectionId == "conn-1")
    }

    @Test("keeps the connection when another link still uses it")
    func keepsConnectionWithSiblingLink() {
        let links = [link("a", connection: "conn-1"), link("b", connection: "conn-1")]
        let result = removeBankLink("a", from: links)
        #expect(result.remaining.map(\.id) == ["b"])
        #expect(result.orphanedConnectionId == nil)
    }

    @Test("leaves links from a different connection untouched")
    func leavesOtherConnectionsAlone() {
        let links = [link("a", connection: "conn-1"), link("b", connection: "conn-2")]
        let result = removeBankLink("a", from: links)
        #expect(result.remaining.map(\.id) == ["b"])
        #expect(result.orphanedConnectionId == "conn-1")
    }

    @Test("removing an unknown id is a no-op")
    func removingUnknownIdIsNoOp() {
        let links = [link("a", connection: "conn-1")]
        let result = removeBankLink("missing", from: links)
        #expect(result.remaining == links)
        #expect(result.orphanedConnectionId == nil)
    }
}

@Suite("BankLinkStore fake")
struct BankLinkStoreTests {
    @Test("starts empty and round-trips saved links")
    func roundTrip() throws {
        let store = FakeBankLinkStore()
        #expect(try store.loadLinks() == [])
        let guid = Guid(String(repeating: "2", count: 32))!
        let link = BankLink(
            id: "link-1",
            connectionId: "conn-1",
            simplefinAccountId: "ACT-1",
            label: "Checking",
            targetAccountGuid: guid
        )
        try store.saveLinks([link])
        #expect(try store.loadLinks() == [link])
    }
}
