// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// A folder of this app's own, left out of backups and readable only while the
/// phone is unlocked. Whatever goes in is encrypted already.
public protocol CacheFiles: Sendable {
    func read(_ name: String) async throws -> Data?
    /// Replaces the file whole, or not at all.
    func write(_ data: Data, to name: String) async throws
    func erase(_ name: String) async throws
    func eraseAll() async throws
}
