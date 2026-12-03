// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import UIKit
import UniformTypeIdentifiers

import SaldimaCore

/// Every persisted receipt photo and imported-statement image, in one
/// place, for audit/backup -- a new, Saldima-only screen with no desktop
/// GnuCash precedent and no prior mockup coverage. Share one item at a
/// time, multi-select and export a bulk ZIP, or jump to the same whole-
/// book "Export as GnuCash XML" action `SettingsView` already offers
/// (reused here, not duplicated).
///
/// The merge/sort of receipts and statements into one list
/// (`SaldimaCore.auditEntries`) is pure logic with its own unit tests;
/// this view is a thin SwiftUI wrapper around it, plus the export
/// plumbing (`ShareLink` for one item, `.fileExporter` + `ZipArchiveWriter`
/// for a bulk ZIP, and `SettingsView`'s own `XMLExportDocument` for the
/// book file) that can't be exercised without a simulator -- see the
/// PR description for the manual device-verification steps this covers
/// instead, per `CLAUDE.md`'s own allowance for UI behavior that can't
/// be automated.
struct AuditsView: View {
    let session: BookSession

    @State private var isSelecting = false
    @State private var selectedIDs: Set<String> = []
    /// Populated by `prepareExportURLs()`: a temp-file copy of each
    /// entry's bytes, keyed by `AuditEntry.id`, so each row's `ShareLink`
    /// can share a real `URL` (which carries its own file-type metadata
    /// for free) instead of hand-rolling a custom `Transferable`.
    @State private var exportURLs: [String: URL] = [:]

    @State private var zipDocument: AuditZipDocument?
    @State private var zipFilename = "Saldima-audit.zip"
    @State private var exportingZip = false

    @State private var bookExportDocument: XMLExportDocument?
    @State private var bookExportFilename = "Saldima-xml.gnucash"
    @State private var exportingBook = false

    @State private var buildError: String?

    private var accountNames: [Guid: String] {
        Dictionary(uniqueKeysWithValues: session.accountOptions().map { ($0.guid, $0.name) })
    }

    private var entries: [AuditEntry] {
        auditEntries(
            transactions: session.transactions,
            statementFiles: session.statementFiles(),
            statements: session.statements
        )
    }

    private var selectedEntries: [AuditEntry] {
        entries.filter { selectedIDs.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if entries.isEmpty {
                    ContentUnavailableView {
                        Label("No receipts or statements yet", systemImage: "archivebox")
                    } description: {
                        Text("Receipt photos and imported statement images you keep show up here for audit and backup.")
                    }
                } else {
                    List {
                        Section {
                            ForEach(entries) { entry in
                                row(for: entry)
                            }
                        } header: {
                            HStack {
                                Text("Receipts & statements")
                                Spacer()
                                Text("\(entries.count)")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Audits")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if isSelecting {
                        Button("Done") { stopSelecting() }
                            .accessibilityIdentifier("audits.doneSelecting")
                    }
                }
                ToolbarItemGroup(placement: .confirmationAction) {
                    if isSelecting {
                        Menu {
                            Button("Export selected as ZIP\u{2026}") { buildZip(entries: selectedEntries) }
                                .disabled(selectedIDs.isEmpty)
                                .accessibilityIdentifier("audits.exportSelectedZip")
                            Button("Select all") { selectedIDs = Set(entries.map(\.id)) }
                            Button("Deselect all") { selectedIDs.removeAll() }
                                .disabled(selectedIDs.isEmpty)
                        } label: {
                            Text(selectedIDs.isEmpty ? "Select items" : "\(selectedIDs.count) selected")
                        }
                        .accessibilityIdentifier("audits.selectionMenu")
                    } else {
                        Menu {
                            Button {
                                startSelecting()
                            } label: {
                                Label("Select\u{2026}", systemImage: "checkmark.circle")
                            }
                            .accessibilityIdentifier("audits.select")
                            .disabled(entries.isEmpty)
                            Button {
                                buildZip(entries: entries)
                            } label: {
                                Label("Export all as ZIP\u{2026}", systemImage: "square.and.arrow.up.on.square")
                            }
                            .accessibilityIdentifier("audits.exportAllZip")
                            .disabled(entries.isEmpty)
                            Divider()
                            Button {
                                exportBook()
                            } label: {
                                Label("Export book file\u{2026}", systemImage: "doc.badge.arrow.up")
                            }
                            .accessibilityIdentifier("audits.exportBook")
                            .disabled(!session.isOpen)
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .accessibilityLabel("More options")
                        .accessibilityIdentifier("audits.more")
                    }
                }
            }
            .task(id: entries.map(\.id)) {
                prepareExportURLs()
            }
            .fileExporter(
                isPresented: $exportingZip,
                document: zipDocument,
                contentType: UTType(filenameExtension: "zip") ?? .data,
                defaultFilename: zipFilename
            ) { _ in
                zipDocument = nil
            }
            .fileExporter(
                isPresented: $exportingBook,
                document: bookExportDocument,
                contentType: XMLExportDocument.contentType,
                defaultFilename: bookExportFilename
            ) { _ in
                bookExportDocument = nil
            }
            .alert(
                "Couldn't build export",
                isPresented: Binding(
                    get: { buildError != nil },
                    set: { isPresented in if !isPresented { buildError = nil } }
                )
            ) {
                Button("OK", role: .cancel) { buildError = nil }
            } message: {
                Text(buildError ?? "")
            }
        }
    }

    /// Deliberately never nests a `ShareLink` inside the row's own
    /// selection `Button` (or vice versa): the `ShareLink` only appears
    /// at all while `isSelecting` is false, and the whole row is a plain,
    /// non-interactive `HStack` (not a `Button`) in that same state --
    /// two interactive controls never coexist in one row, avoiding
    /// ambiguous tap routing between them.
    @ViewBuilder
    private func row(for entry: AuditEntry) -> some View {
        let selected = selectedIDs.contains(entry.id)
        let content = HStack(spacing: 12) {
            if isSelecting {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Color.accentColor : .secondary)
            }
            thumbnail(for: entry)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title(for: entry))
                    Text(kindLabel(for: entry))
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.secondary.opacity(0.15), in: Capsule())
                }
                Text(subtitle(for: entry))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !isSelecting, let url = exportURLs[entry.id] {
                ShareLink(item: url) {
                    Image(systemName: "square.and.arrow.up")
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("audits.share.\(entry.id)")
            }
        }
        .padding(.vertical, 2)

        if isSelecting {
            Button {
                if selected {
                    selectedIDs.remove(entry.id)
                } else {
                    selectedIDs.insert(entry.id)
                }
            } label: {
                content
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary)
            .accessibilityIdentifier("audits.row.\(entry.id)")
        } else {
            content
                .accessibilityIdentifier("audits.row.\(entry.id)")
        }
    }

    // MARK: - Entry presentation

    private func thumbnail(for entry: AuditEntry) -> Image {
        switch entry {
        case .receipt(let transaction):
            guard let docLink = transaction.docLink,
                  let data = session.receiptImageData(docLink),
                  let uiImage = UIImage(data: data)
            else {
                return Image(systemName: "doc.viewfinder")
            }
            return Image(uiImage: uiImage)
        case .statement:
            return Image(systemName: "doc.richtext")
        }
    }

    private func title(for entry: AuditEntry) -> String {
        switch entry {
        case .receipt(let transaction):
            return transaction.description
        case .statement(_, let record):
            if let record, let name = accountNames[record.accountGuid] {
                return "Statement \u{2022} \(name)"
            }
            return "Statement"
        }
    }

    private func subtitle(for entry: AuditEntry) -> String {
        switch entry {
        case .receipt(let transaction):
            return String(transaction.date.prefix(10))
        case .statement(_, let record):
            return record?.periodEnd ?? "Unknown date"
        }
    }

    private func kindLabel(for entry: AuditEntry) -> String {
        switch entry {
        case .receipt: "Receipt"
        case .statement: "Statement"
        }
    }

    private func data(for entry: AuditEntry) -> Data? {
        switch entry {
        case .receipt(let transaction):
            guard let docLink = transaction.docLink else { return nil }
            return session.receiptImageData(docLink)
        case .statement(let file, _):
            return session.statementData(file)
        }
    }

    private func fileExtension(for entry: AuditEntry) -> String {
        switch entry {
        case .receipt: "jpg"
        case .statement: "pdf"
        }
    }

    private func sanitizedFilename(for entry: AuditEntry) -> String {
        let base: String
        switch entry {
        case .receipt(let transaction):
            base = "\(transaction.description)-\(String(transaction.date.prefix(10)))"
        case .statement(let file, let record):
            if let record, let name = accountNames[record.accountGuid] {
                base = "statement-\(name)-\(record.periodEnd)"
            } else {
                base = "statement-\(file.id.prefix(8))"
            }
        }
        let cleaned = base
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        return cleaned.isEmpty ? "export" : String(cleaned.prefix(80))
    }

    // MARK: - Selection

    private func startSelecting() {
        isSelecting = true
        selectedIDs = []
    }

    private func stopSelecting() {
        isSelecting = false
        selectedIDs = []
    }

    // MARK: - Export

    /// Writes each entry's bytes to a per-launch temp directory once, so
    /// every row's `ShareLink(item: URL)` has a real file to hand the
    /// share sheet -- `ShareLink` needs the item ready at render time,
    /// and a `URL` gets correct file-type metadata for free, unlike a
    /// hand-rolled `Transferable`.
    private func prepareExportURLs() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("AuditsExport", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for entry in entries where exportURLs[entry.id] == nil {
            guard let bytes = data(for: entry) else { continue }
            let url = directory.appendingPathComponent("\(sanitizedFilename(for: entry)).\(fileExtension(for: entry))")
            guard (try? bytes.write(to: url, options: .atomic)) != nil else { continue }
            exportURLs[entry.id] = url
        }
    }

    /// Builds a real ZIP (see `ZipArchiveWriter`, `SaldimaCore`) from
    /// `entries`' own bytes and hands it to the system's own file
    /// exporter -- the share sheet, Save to Files, AirDrop, etc. all
    /// follow from that one `.fileExporter`, the same mechanism
    /// `SettingsView`'s "Export as GnuCash XML" and `AccountsView`'s
    /// QIF/CSV export already use.
    private func buildZip(entries: [AuditEntry]) {
        var zipEntries: [ZipArchiveWriter.Entry] = []
        for entry in entries {
            guard let bytes = data(for: entry) else { continue }
            let folder = kindLabel(for: entry) + "s" // "Receipts" / "Statements"
            let name = "\(folder)/\(sanitizedFilename(for: entry)).\(fileExtension(for: entry))"
            zipEntries.append(ZipArchiveWriter.Entry(name: name, data: bytes))
        }
        guard !zipEntries.isEmpty else {
            buildError = "Nothing to export."
            return
        }
        zipDocument = AuditZipDocument(data: ZipArchiveWriter().build(zipEntries))
        zipFilename = "Saldima-audit-\(Self.isoDateStamp()).zip"
        exportingZip = true
    }

    private func exportBook() {
        Task {
            guard let result = await session.exportXML() else { return }
            bookExportDocument = XMLExportDocument(data: result.data)
            bookExportFilename = result.filename
            exportingBook = true
        }
    }

    private static func isoDateStamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }
}

/// Carries a finished audit ZIP to the system document picker/share
/// sheet -- same `FileDocument` pattern `SettingsView.XMLExportDocument`
/// and `AccountsView`'s `RegisterExportDocument` already use.
private struct AuditZipDocument: FileDocument {
    static var readableContentTypes: [UTType] { [UTType(filenameExtension: "zip") ?? .data] }

    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

#Preview {
    AuditsView(session: BookSession())
}
