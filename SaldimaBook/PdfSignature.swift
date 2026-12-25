// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SaldimaCore

/// Whether `data` starts with a PDF file's own magic bytes: the literal
/// ASCII `%PDF-`, which every version of the PDF spec requires at byte
/// offset 0. This checks the actual file content rather than a picked
/// file's name or extension -- a real file provider (the Files app,
/// iCloud Drive, a Mail attachment, etc.) doesn't always hand back a URL
/// whose extension behaves the way a naive `url.pathExtension` check
/// expects. A real Bank of America statement once slipped past exactly
/// that kind of extension check and was fed to the text-based statement
/// importer, which choked on the raw PDF bytes with a confusing "No date
/// column found. Columns: %PDF-1.5" error instead of routing to the PDF
/// viewer.
public func isPdfData(_ data: Data) -> Bool {
    let signature = Array("%PDF-".utf8)
    guard data.count >= signature.count else { return false }
    return data.prefix(signature.count).elementsEqual(signature)
}
