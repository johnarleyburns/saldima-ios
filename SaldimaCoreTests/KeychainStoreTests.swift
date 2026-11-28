// SPDX-License-Identifier: AGPL-3.0-only
import Testing

import SaldimaTestKit
@testable import SaldimaCore

@Suite("KeychainStore fake")
struct KeychainStoreTests {
    @Test("round-trips a saved value")
    func roundTrip() throws {
        let store = FakeKeychainStore()
        try store.save("https://user:pass@bridge.simplefin.org/simplefin", for: "connection-1")
        #expect(try store.load(for: "connection-1") == "https://user:pass@bridge.simplefin.org/simplefin")
    }

    @Test("a missing key loads nil, not an error")
    func missingKey() throws {
        let store = FakeKeychainStore()
        #expect(try store.load(for: "nope") == nil)
    }

    @Test("save overwrites an existing value for the same key")
    func overwrite() throws {
        let store = FakeKeychainStore()
        try store.save("first", for: "k")
        try store.save("second", for: "k")
        #expect(try store.load(for: "k") == "second")
    }

    @Test("delete removes the value; deleting an absent key doesn't throw")
    func delete() throws {
        let store = FakeKeychainStore()
        try store.save("value", for: "k")
        try store.delete(for: "k")
        #expect(try store.load(for: "k") == nil)
        try store.delete(for: "k")
    }

    @Test("keys are independent")
    func independentKeys() throws {
        let store = FakeKeychainStore()
        try store.save("a", for: "k1")
        try store.save("b", for: "k2")
        #expect(try store.load(for: "k1") == "a")
        #expect(try store.load(for: "k2") == "b")
    }
}
