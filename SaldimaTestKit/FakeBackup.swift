// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaPresentation

/// A folder in memory. It gives a new mark with every write, and the old one no
/// longer works, as it can be when a folder was moved.
public actor FakeBackupFolder: BackupFolder {
    public struct Gone: Error {}

    public private(set) var files: [String: Data] = [:]
    public private(set) var writes = 0
    private var isGone = false

    public init() {}

    public func setGone(_ gone: Bool) { isGone = gone }

    private var mark: Data { Data("mark \(writes)".utf8) }

    public func remember(_ folder: URL) throws -> (mark: Data, name: String) {
        if isGone { throw Gone() }
        return (mark, folder.lastPathComponent)
    }

    public func write(_ file: Data, named name: String, in mark: Data) throws -> Data {
        guard !isGone, mark == self.mark else { throw Gone() }
        files[name] = file
        writes += 1
        return self.mark
    }

    public func remove(_ name: String, in _: Data) { files[name] = nil }
}

public actor FakeBackupPassword: BackupPassword {
    public private(set) var kept: String?

    public init() {}

    public func keep(_ password: String) { kept = password }
    public func password() -> String? { kept }
    public func forget() { kept = nil }
}
