// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// What was last shown, so that the next launch shows it at once, connection or
/// not. It is a convenience: every failure here is silent and only costs a wait.
public actor SecureCache {
    public enum Item: Hashable, Sendable {
        case overview
        case activity(account: Guid)
        /// A receipt that was not saved yet, its photo, and what was picked before.
        case receiptDraft
        case receiptPhoto
        case receiptHabits(book: String)

        fileprivate var label: String {
            switch self {
            case .overview: "overview"
            case .activity(let account): "activity/\(account)"
            case .receiptDraft: "receipt/draft"
            case .receiptPhoto: "receipt/photo"
            case .receiptHabits(let book): "receipt/habits/\(book)"
            }
        }
    }

    public struct Kept<Value: Sendable>: Sendable {
        public let value: Value
        public let savedAt: Date
    }

    private struct Entry<Value: Codable>: Codable {
        let format: Int
        let savedAt: Date
        let value: Value
    }

    /// Raise it when a kept type changes shape; older files are then ignored.
    private static let format = 1

    private let files: any CacheFiles
    private let cryptography: any Cryptography
    private let clock: any Clock
    private let key: Data
    private var isOver = false

    public init(files: any CacheFiles, cryptography: any Cryptography, clock: any Clock, key: Data) {
        self.files = files
        self.cryptography = cryptography
        self.clock = clock
        self.key = key
    }

    public func keep<Value: Codable & Sendable>(_ value: Value, as item: Item) async {
        guard !isOver else { return }
        let entry = Entry(format: Self.format, savedAt: clock.now(), value: value)
        guard let plain = try? Contract.encoder().encode(entry),
              let sealed = try? cryptography.seal(plain, key: key, binding: Data(item.label.utf8))
        else { return }
        try? await files.write(sealed, to: name(of: item))
        // Signed out while it was being written.
        if isOver { try? await files.eraseAll() }
    }

    public func kept<Value: Codable & Sendable>(_: Value.Type, as item: Item) async -> Kept<Value>? {
        guard !isOver, let sealed = try? await files.read(name(of: item)) else { return nil }
        guard let plain = try? cryptography.open(sealed, key: key, binding: Data(item.label.utf8)),
              let entry = try? Contract.decoder().decode(Entry<Value>.self, from: plain),
              entry.format == Self.format
        else {
            try? await files.erase(name(of: item))
            return nil
        }
        return Kept(value: entry.value, savedAt: entry.savedAt)
    }

    public func forget(_ item: Item) async {
        try? await files.erase(name(of: item))
    }

    /// For signing out. Nothing can be kept afterwards, not even by a reply that
    /// is still on its way.
    public func erase() async throws {
        isOver = true
        try await files.eraseAll()
    }

    /// The folder must not show which accounts exist.
    private func name(of item: Item) -> String {
        cryptography.sha256(key + Data(item.label.utf8)).map { byte in
            let hex = String(byte, radix: 16)
            return hex.count == 1 ? "0\(hex)" : hex
        }.joined()
    }
}
