// SPDX-License-Identifier: AGPL-3.0-only

import SaldimaCore

/// One `(connection, simplefinAccountId) -> target_account_guid` pairing --
/// a Saldima BANK-type account only this round (no credit-card linking).
/// `connectionId` groups every `BankLink` that shares one claimed SimpleFIN
/// Access URL: a user pastes a Setup Token once per bank login, then picks
/// one Saldima account per real SimpleFIN account under that connection.
/// The Access URL itself is never stored here -- only in `KeychainStore`,
/// keyed by `connectionId`.
public struct BankLink: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let connectionId: String
    public let simplefinAccountId: String
    public let label: String
    public let targetAccountGuid: Guid
    public let lastSyncedAt: String?

    public init(
        id: String,
        connectionId: String,
        simplefinAccountId: String,
        label: String,
        targetAccountGuid: Guid,
        lastSyncedAt: String? = nil
    ) {
        self.id = id
        self.connectionId = connectionId
        self.simplefinAccountId = simplefinAccountId
        self.label = label
        self.targetAccountGuid = targetAccountGuid
        self.lastSyncedAt = lastSyncedAt
    }
}

/// Removes one `BankLink` by id and reports whether its connection is now
/// orphaned (no other link still references it) -- mirroring the web
/// track's own "delete the connection row too if it has no other links
/// left." Pure: the caller is responsible for actually deleting the
/// Keychain entry for an orphaned connection id.
public func removeBankLink(
    _ linkId: String,
    from links: [BankLink]
) -> (remaining: [BankLink], orphanedConnectionId: String?) {
    guard let removed = links.first(where: { $0.id == linkId }) else {
        return (links, nil)
    }
    let remaining = links.filter { $0.id != linkId }
    let connectionStillLinked = remaining.contains { $0.connectionId == removed.connectionId }
    return (remaining, connectionStillLinked ? nil : removed.connectionId)
}
