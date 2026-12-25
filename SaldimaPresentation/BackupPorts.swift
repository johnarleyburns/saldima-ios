// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// A folder that the person picked, in iCloud Drive or anywhere else that the Files
/// app reaches. A mark finds it again after the app was closed. A mark can get
/// old: `write` then returns the one to use from now on.
public protocol BackupFolder: Sendable {
    func remember(_ folder: URL) async throws -> (mark: Data, name: String)
    /// Replaces a file of that name in one step.
    func write(_ file: Data, named name: String, in mark: Data) async throws -> Data
    func remove(_ name: String, in mark: Data) async throws
}

/// Keeps the password for backups in the Keychain, on this phone only.
public protocol BackupPassword: Sendable {
    func keep(_ password: String) async throws
    /// Nil when there is none: on a new phone, or after its passcode was removed.
    func password() async throws -> String?
    func forget() async throws
}
