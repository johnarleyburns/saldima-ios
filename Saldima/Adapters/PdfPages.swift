// SPDX-License-Identifier: AGPL-3.0-only
import PDFKit
import UIKit

import SaldimaBook
import SaldimaCore
import SaldimaPresentation

/// The words of a PDF, line by line. Scanned pages are read on the phone too, so no
/// picture of a statement ever leaves it.
struct PdfPages: StatementPages {
    @concurrent func pages(of pdf: Data) async throws -> [String] {
        var pages: [String] = [], scans: [(index: Int, photo: Data)] = []
        // Let go of before anything is waited for.
        try {
            guard let document = PDFDocument(data: pdf) else { throw ImportFormatError(say("This PDF is damaged.")) }
            guard !document.isLocked else {
                throw ImportFormatError(say("This PDF is locked with a password. Open it, print it to a new PDF, and pick that."))
            }
            for index in 0..<document.pageCount {
                guard let page = document.page(at: index) else { continue }
                let text = Self.text(of: page)
                pages.append(text)
                if text.count(where: \.isNumber) < 10, let photo = Self.photo(of: page) { scans.append((pages.count - 1, photo)) }
            }
        }()
        for scan in scans { pages[scan.index] = await ReceiptPhoto.lines(in: scan.photo).joined(separator: "\n") }
        return pages
    }

    /// A PDF keeps its columns apart. What stands side by side is put on one line again.
    private static func text(of page: PDFPage) -> String {
        let box = page.bounds(for: .mediaBox)
        guard box.height > 0, let all = page.selection(for: box) else { return page.string ?? "" }
        let pieces = all.selectionsByLine().compactMap { line -> TextPiece? in
            guard let text = line.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
            let place = line.bounds(for: page)
            return TextPiece(
                text, left: (place.minX - box.minX) / box.width, middle: (box.maxY - place.midY) / box.height,
                height: place.height / box.height)
        }
        return ReceiptText.lines(from: pieces).joined(separator: "\n")
    }

    private static func photo(of page: PDFPage) -> Data? {
        let box = page.bounds(for: .mediaBox)
        guard box.width > 0, box.height > 0 else { return nil }
        // Small print needs about 200 dots an inch.
        let scale = min(2.8, 3_000 / max(box.width, box.height))
        return page.thumbnail(of: CGSize(width: box.width * scale, height: box.height * scale), for: .mediaBox)
            .jpegData(compressionQuality: 0.8)
    }
}
