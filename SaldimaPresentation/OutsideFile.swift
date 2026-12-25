// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// A book file that belongs to the person: in iCloud Drive, say, where desktop
/// GnuCash opens it too. `mark` finds it again, and may be renewed by any call.
public protocol OutsideFile: Sendable {
    func remember(_ file: URL) async throws -> (mark: Data, name: String)
    func read(_ mark: Data) async throws -> (file: Data, mark: Data)
    /// Replaces it in one step, if what is there still passes `isExpected`. Nobody
    /// else gets a turn between the look and the write. False when it did not pass.
    func replace(_ mark: Data, with file: Data, if isExpected: @escaping @Sendable (Data) -> Bool) async throws -> Bool
}
