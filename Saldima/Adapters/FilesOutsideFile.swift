// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaPresentation

/// One file from the Files app, through a bookmark. Every look and every write
/// takes turns with iCloud and with other apps.
struct FilesOutsideFile: OutsideFile {
    private struct Failure: Error {}

    @concurrent func remember(_ file: URL) async throws -> (mark: Data, name: String) {
        try Self.inside(file) { (try file.bookmarkData(), file.lastPathComponent) }
    }

    @concurrent func read(_ mark: Data) async throws -> (file: Data, mark: Data) {
        var isStale = false
        let url = try URL(resolvingBookmarkData: mark, bookmarkDataIsStale: &isStale)
        return try Self.inside(url) {
            var refusal: NSError?
            var result: Result<Data, any Error> = .failure(Failure())
            // Waits for a file that is still on its way from iCloud.
            NSFileCoordinator().coordinate(readingItemAt: url, error: &refusal) { url in
                result = Result { try Data(contentsOf: url) }
            }
            if let refusal { throw refusal }
            return (try result.get(), isStale ? try url.bookmarkData() : mark)
        }
    }

    @concurrent func replace(
        _ mark: Data, with file: Data, if isExpected: @escaping @Sendable (Data) -> Bool
    ) async throws -> Bool {
        var isStale = false
        let url = try URL(resolvingBookmarkData: mark, bookmarkDataIsStale: &isStale)
        return try Self.inside(url) {
            var refusal: NSError?
            var result: Result<Bool, any Error> = .failure(Failure())
            NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &refusal) { url in
                result = Result {
                    guard try isExpected(Data(contentsOf: url)) else { return false }
                    try file.write(to: url, options: .atomic)
                    return true
                }
            }
            if let refusal { throw refusal }
            return try result.get()
        }
    }

    private static func inside<Value>(_ file: URL, _ work: () throws -> Value) throws -> Value {
        // False for a file of the app's own, which needs no permission.
        let isScoped = file.startAccessingSecurityScopedResource()
        defer { if isScoped { file.stopAccessingSecurityScopedResource() } }
        return try work()
    }
}
