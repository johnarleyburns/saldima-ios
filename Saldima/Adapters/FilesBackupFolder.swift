// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaPresentation

/// A folder from the Files app. iOS lets the app back in only through a bookmark.
struct FilesBackupFolder: BackupFolder {
    private struct Failure: Error {}

    @concurrent func remember(_ folder: URL) async throws -> (mark: Data, name: String) {
        try Self.inside(folder) { (try folder.bookmarkData(), folder.lastPathComponent) }
    }

    @concurrent func write(_ file: Data, named name: String, in mark: Data) async throws -> Data {
        let (folder, isStale) = try Self.folder(mark)
        return try Self.inside(folder) {
            try Self.coordinate(folder.appending(path: name), .forReplacing) {
                try file.write(to: $0, options: .atomic)
            }
            return isStale ? try folder.bookmarkData() : mark
        }
    }

    @concurrent func remove(_ name: String, in mark: Data) async throws {
        let folder = try Self.folder(mark).url
        try Self.inside(folder) {
            try Self.coordinate(folder.appending(path: name), .forDeleting) { try FileManager.default.removeItem(at: $0) }
        }
    }

    private static func folder(_ mark: Data) throws -> (url: URL, isStale: Bool) {
        var isStale = false
        let url = try URL(resolvingBookmarkData: mark, bookmarkDataIsStale: &isStale)
        return (url, isStale)
    }

    private static func inside<Value>(_ folder: URL, _ work: () throws -> Value) throws -> Value {
        guard folder.startAccessingSecurityScopedResource() else { throw Failure() }
        defer { folder.stopAccessingSecurityScopedResource() }
        return try work()
    }

    /// Takes turns with iCloud and with other apps.
    private static func coordinate(
        _ url: URL, _ options: NSFileCoordinator.WritingOptions, _ work: (URL) throws -> Void
    ) throws {
        var refusal: NSError?
        var result: Result<Void, any Error> = .failure(Failure())
        NSFileCoordinator().coordinate(writingItemAt: url, options: options, error: &refusal) { url in
            result = Result { try work(url) }
        }
        if let refusal { throw refusal }
        try result.get()
    }
}
