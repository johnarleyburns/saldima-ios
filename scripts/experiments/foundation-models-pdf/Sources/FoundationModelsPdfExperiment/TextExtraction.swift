// SPDX-License-Identifier: AGPL-3.0-only
// THROWAWAY EXPERIMENT -- see ../README.md.
import Foundation
import PDFKit

/// Minimal, self-contained PDF text extraction, written inline for this
/// experiment rather than importing the app target's own
/// `extractPdfText(from:)` (Saldima/Features/Reconcile/PDFStatementReader.swift)
/// on purpose: that file lives in the Apple-only `Saldima` app target of
/// the *main* repo, which this throwaway package deliberately does not
/// depend on (and which may or may not still exist there by the time
/// this branch is reviewed, since the owner was removing the old PDF
/// parser on a different branch in parallel). This does the exact same
/// thing PDFKit always did for that feature: page-by-page `PDFPage.string`.
func extractPageTexts(from pdfURL: URL) -> [String] {
    guard let document = PDFDocument(url: pdfURL) else {
        return []
    }
    var pages: [String] = []
    for index in 0..<document.pageCount {
        guard let page = document.page(at: index) else { continue }
        pages.append(page.string ?? "")
    }
    return pages
}
