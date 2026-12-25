// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers

import SaldimaPresentation

extension View {
    /// Lets the person pick a GnuCash file, and opens it.
    func picksBook(_ isPicking: Binding<Bool>, for app: AppModel) -> some View {
        // iOS knows no type for .gnucash files, so any file can be picked. What
        // is no book is turned away after a look inside.
        fileImporter(isPresented: isPicking, allowedContentTypes: [.item]) { result in
            guard case .success(let url) = result else { return }
            Task { await app.open(BookFile.contents(of: url), named: url.lastPathComponent, from: url) }
        }
    }
}

enum BookFile {
    /// Empty when it cannot be read, which then counts as no book.
    @concurrent static func contents(of url: URL) async -> Data {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        var contents = Data()
        // Waits for a file that is still on its way from iCloud.
        NSFileCoordinator().coordinate(readingItemAt: url, error: nil) { url in
            contents = (try? Data(contentsOf: url)) ?? Data()
        }
        return contents
    }
}

/// The book and its receipts, on the way to the Files app.
struct BookCopy: FileDocument {
    static let readableContentTypes = [UTType.zip]
    let data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration _: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
