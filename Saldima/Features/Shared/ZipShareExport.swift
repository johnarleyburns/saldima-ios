// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import UIKit

import SaldimaCore

/// Wraps a plain `URL` as `Identifiable` for `.sheet(item:)` -- a bulk
/// ZIP's share sheet is only ever presented for one finished export at a
/// time, so the URL's own path is a perfectly good, stable id.
struct ShareURL: Identifiable {
    let url: URL
    var id: String { url.path }
}

/// Presents the real system Share Sheet (`UIActivityViewController`) for a
/// finished export file -- Mail/Messages/AirDrop/Save to Files, the same
/// choices a single-item `ShareLink` already offers. Owner's real-device
/// report: Audits' "Export all/selected as ZIP" used `.fileExporter`
/// instead, which is iOS's Files-only save dialog, not a share sheet --
/// this is the real fix, reused by every bulk-ZIP export in the app
/// (Audits, Receipts) instead of each screen hand-rolling its own
/// `UIActivityViewController` wrapper.
struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

/// Builds a ZIP from in-memory entries (`ZipArchiveWriter`, `SaldimaCore`)
/// and writes it to a fresh temp file, ready to hand to `ActivityShareSheet`
/// or a `ShareLink`. Shared by Audits' and Receipts' "export all/selected
/// as ZIP" actions so neither screen duplicates `ZipArchiveWriter` call
/// sites or temp-file bookkeeping -- `AuditsView`'s own version of this
/// used to be a private, un-reusable method on that view.
enum ZipShareExport {
    /// `nil` for an empty `entries` (nothing to export) or a write
    /// failure; callers surface that as "Nothing to export"/a build error
    /// rather than presenting an empty or missing share sheet.
    static func writeTempZip(entries: [ZipArchiveWriter.Entry], filename: String) -> URL? {
        guard !entries.isEmpty else { return nil }
        let data = ZipArchiveWriter().build(entries)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("SaldimaZipExport", isDirectory: true)
        guard (try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)) != nil else {
            return nil
        }
        let url = directory.appendingPathComponent(filename)
        guard (try? data.write(to: url, options: .atomic)) != nil else { return nil }
        return url
    }

    /// Matches `AuditsView`'s own existing `isoDateStamp()` -- a plain
    /// `yyyy-MM-dd` stamp for a bulk export's filename.
    static func isoDateStamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }
}
