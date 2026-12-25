// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Writes a book so that a crash at any moment leaves one whole book on disk,
/// and keeps the book as it was before each sitting that changed it.
///
/// The versions lie in `Versions/<file name>/`, numbered from 1, beside the book.
public struct BookVersions: Sendable {
    public static let limit = 20

    private let book: URL
    private let folder: URL

    public init(of book: URL) {
        self.book = book
        folder = book.deletingLastPathComponent()
            .appendingPathComponent("Versions", isDirectory: true)
            .appendingPathComponent(book.lastPathComponent, isDirectory: true)
    }

    /// Newest first.
    public var all: [URL] {
        numbered.sorted { $0.number > $1.number }.map(\.url)
    }

    /// Puts a version back. What it replaces becomes the newest version.
    public func restore(_ version: URL) throws {
        try save(Data(contentsOf: version), keepingOld: true)
    }

    /// An atomic write goes to a file of its own first, and then takes the
    /// book's name in one step: there is never a moment without a book.
    func save(_ data: Data, keepingOld: Bool) throws {
        if keepingOld { keep() }
        try data.write(to: book, options: SaldimaFileProtection.completeAtomicWrite)
        SaldimaFileProtection.protect(book.deletingLastPathComponent())
    }

    /// A version that cannot be kept must not stop today's work from being saved.
    private func keep() {
        let files = FileManager.default
        guard files.fileExists(atPath: book.path) else { return }
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            SaldimaFileProtection.protect(folder)
            let next = (numbered.map(\.number).max() ?? 0) + 1
            let version = folder.appendingPathComponent("\(next).gnucash")
            try files.copyItem(at: book, to: version)
            SaldimaFileProtection.protect(version)
        } catch { return }
        for old in all.dropFirst(Self.limit) { try? files.removeItem(at: old) }
    }

    private var numbered: [(number: Int, url: URL)] {
        let found = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return found.compactMap { url in
            Int(url.deletingPathExtension().lastPathComponent).map { ($0, url) }
        }
    }
}
