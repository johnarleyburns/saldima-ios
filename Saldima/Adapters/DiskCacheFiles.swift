// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

actor DiskCacheFiles: CacheFiles {
    private let folder = URL.applicationSupportDirectory.appending(path: "Kept", directoryHint: .isDirectory)

    func read(_ name: String) throws -> Data? {
        do {
            return try Data(contentsOf: folder.appending(path: name))
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    func write(_ data: Data, to name: String) throws {
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var folder = folder
        try folder.setResourceValues(values)
        try data.write(to: folder.appending(path: name), options: [.atomic, .completeFileProtection])
    }

    func erase(_ name: String) throws {
        do {
            try FileManager.default.removeItem(at: folder.appending(path: name))
        } catch CocoaError.fileNoSuchFile {}
    }

    func eraseAll() throws {
        do {
            try FileManager.default.removeItem(at: folder)
        } catch CocoaError.fileNoSuchFile {}
    }
}
