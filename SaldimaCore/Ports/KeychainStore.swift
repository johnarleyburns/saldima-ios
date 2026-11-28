// SPDX-License-Identifier: AGPL-3.0-only

/// The only place product code stores or reads a secret at rest (first
/// consumer: the SimpleFIN Access URL -- see `BankLinkService.swift`).
/// Tests inject `SaldimaTestKit`'s `FakeKeychainStore`; the real
/// `Security`-framework-backed implementation lives in the app target,
/// since `SaldimaCore` also builds on Linux, where `Security` doesn't
/// exist. The OS keychain's own encryption at rest is sufficient here --
/// unlike the web track, which has no OS keychain equivalent and so needs
/// its own application-level crypto layer, this app never adds a second
/// one on top.
public protocol KeychainStore: Sendable {
    func save(_ value: String, for key: String) throws
    func load(for key: String) throws -> String?
    func delete(for key: String) throws
}

public enum KeychainStoreError: Error, Equatable, Sendable {
    case encodingFailed
    case unexpectedStatus(Int32)
}
