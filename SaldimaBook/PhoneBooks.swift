// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// One book on this phone.
public struct PhoneBook: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let addedAt: Date
}

/// The books kept on this phone: a folder each, holding the GnuCash file and
/// its receipts under the very paths that the file names them by.
public struct PhoneBooks: Sendable {
    public enum Failure: Error, Equatable, Sendable {
        case badName
        /// The file is not a GnuCash book, or is damaged.
        case notABook
    }

    private static let bookName = "book.gnucash"
    private static let noteName = "about.json"
    private static let bankName = "bank.json"
    /// How its invoices look on paper.
    private static let pageName = "page.json"
    private static let reportsName = "reports.json"
    private static let checksName = "checks.json"
    private static let reportFilesName = "report-files.json"
    private static let taxName = "tax.json"
    private static let fineName = "fine.json"
    private let root: URL

    public init(root: URL) {
        self.root = root
    }

    /// Oldest first.
    public var all: [PhoneBook] {
        let found = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return found.filter(Self.isID).compactMap { id in
            (try? Data(contentsOf: folder(id).appendingPathComponent(Self.noteName)))
                .flatMap { try? JSONDecoder().decode(PhoneBook.self, from: $0) }
        }
        .sorted { ($0.addedAt, $0.id) < ($1.addedAt, $1.id) }
    }

    /// The one that was open last, or the first.
    public var open: PhoneBook? {
        let all = all
        let last = (try? Data(contentsOf: root.appendingPathComponent("open"))).map { String(decoding: $0, as: UTF8.self) }
        return all.first { $0.id == last } ?? all.first
    }

    public func setOpen(_ id: String) throws {
        try write(Data(id.utf8), to: root.appendingPathComponent("open"))
    }

    /// Takes in a GnuCash file, byte for byte, or a copy that `archive` made, with
    /// all that is in it. The book is read through once first, so a file that is no
    /// book, or only half of one, never becomes a book here.
    public func add(
        _ file: Data, named fileName: String, clock: any Clock, ids: any IDGenerator
    ) async throws -> PhoneBook {
        let copy = ZipArchiveReader.isArchive(file) ? try Self.unpack(file) : nil
        let id = ids.guid().rawValue
        let incoming = root.appendingPathComponent("Incoming", isDirectory: true)
        try? FileManager.default.removeItem(at: incoming)
        defer { try? FileManager.default.removeItem(at: incoming) }
        let url = incoming.appendingPathComponent(Self.bookName)
        try write(copy?.book ?? file, to: url)
        _ = try await Self.digests(at: url)
        let book = PhoneBook(id: id, name: copy?.name ?? Self.name(from: fileName), addedAt: clock.now())
        for entry in copy?.rest ?? [] { try write(entry.data, to: incoming.appendingPathComponent(entry.name)) }
        try write(JSONEncoder().encode(book), to: incoming.appendingPathComponent(Self.noteName))
        try FileManager.default.moveItem(at: incoming, to: folder(id))
        try setOpen(id)
        return book
    }

    /// A book beside another one, with the same receipts and statements. It gets no
    /// bank list: one bank must not send to two books.
    public func addCopy(
        _ file: Data, named name: String, attachmentsOf other: String?, clock: any Clock, ids: any IDGenerator
    ) async throws -> PhoneBook {
        let book = try await add(file, named: name, clock: clock, ids: ids)
        guard let other else { return book }
        if let page = page(of: other) { try savePage(page, of: book.id) }
        if let reports = reports(of: other) { try saveReports(reports, of: book.id) }
        if let checks = checks(of: other) { try saveChecks(checks, of: book.id) }
        if let files = reportFiles(of: other) { try saveReportFiles(files, of: book.id) }
        if let tax = tax(of: other) { try saveTax(tax, of: book.id) }
        if let fine = fine(of: other) { try saveFine(fine, of: book.id) }
        for kind in Self.attachments {
            let from = folder(other).appendingPathComponent(kind, isDirectory: true)
            guard FileManager.default.fileExists(atPath: from.path) else { continue }
            try FileManager.default.copyItem(at: from, to: folder(book.id).appendingPathComponent(kind, isDirectory: true))
        }
        return book
    }

    /// Puts another file in the place of a book. The one before is kept as a version.
    /// The file has to have been looked through with `digests` first.
    public func replace(_ id: String, with file: Data) throws {
        try BookVersions(of: self.file(of: id)).save(file, keepingOld: true)
    }

    /// A short digest of every account and transaction by GUID, to tell what changed
    /// between two files of one book. Throws `notABook` for anything else.
    public func digests(of file: Data) async throws -> [String: String] {
        let folder = root.appendingPathComponent("Comparing-\(SystemIDGenerator().guid())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(Self.bookName)
        try write(file, to: url)
        return try await Self.digests(at: url)
    }

    @concurrent private static func digests(at url: URL) async throws -> [String: String] {
        do {
            let store = try BookStore(url: url)
            let accounts = try await store.accounts()
            guard !accounts.isEmpty else { throw Failure.notABook }
            var found: [String: String] = [:]
            func add(_ accounts: [Account]) {
                for account in accounts {
                    found[account.guid.rawValue] = digest([
                        account.name, account.accountType, account.parentGuid?.rawValue ?? "", account.code,
                        account.description, "\(account.hidden) \(account.placeholder)",
                    ])
                    add(account.children)
                }
            }
            add(accounts)
            for transaction in try await store.transactions() {
                var parts = [
                    String(transaction.date.prefix(10)), transaction.description, transaction.docLink ?? "",
                    transaction.simplefinId ?? "", "\(transaction.voided)",
                ]
                for split in transaction.splits {
                    let value = split.value.normalized()
                    parts += [
                        split.guid?.rawValue ?? "", split.accountGuid.rawValue, "\(value.num)/\(value.denom)", split.memo,
                        split.reconcileState,
                    ]
                }
                found[transaction.guid.rawValue] = digest(parts)
            }
            await store.close()
            return found
        } catch {
            throw Failure.notABook
        }
    }

    /// 64-bit FNV-1a, with an end after each part.
    private static func digest(_ parts: [String]) -> String {
        var value: UInt64 = 0xCBF2_9CE4_8422_2325
        for part in parts {
            for byte in part.utf8 { value = (value ^ UInt64(byte)) &* 0x100_0000_01B3 }
            value = (value ^ 0xFF) &* 0x100_0000_01B3
        }
        return String(value, radix: 36)
    }

    /// The same file without compression.
    public func plain(_ file: Data) throws -> Data {
        file.starts(with: [0x1F, 0x8B]) ? try Gzip.inflate(file) : file
    }

    /// Which books are kept in step with which files.
    public var linkPlan: Data? { try? Data(contentsOf: root.appendingPathComponent("links.json")) }

    public func saveLinkPlan(_ data: Data) throws {
        try write(data, to: root.appendingPathComponent("links.json"))
    }

    /// What a copy holds. It may have been packed again by another program, inside a
    /// folder and with files of its own, which are left out.
    private static func unpack(
        _ archive: Data
    ) throws -> (book: Data, name: String?, rest: [ZipArchiveWriter.Entry]) {
        guard let entries = try? ZipArchiveReader.read(archive),
              let book = entries.first(where: { $0.name == bookName || $0.name.hasSuffix("/\(bookName)") })
        else { throw Failure.notABook }
        let folder = book.name.dropLast(bookName.count)
        var name: String?, rest: [ZipArchiveWriter.Entry] = []
        for entry in entries where entry.name.hasPrefix(folder) {
            let path = String(entry.name.dropFirst(folder.count))
            if path == noteName {
                name = (try? JSONDecoder().decode(PhoneBook.self, from: entry.data))?.name
            } else if path == bankName || path == pageName || path == reportsName || path == checksName || path == reportFilesName || path == taxName || path == fineName || isAttachmentPath(path) {
                rest.append(.init(name: path, data: entry.data))
            }
        }
        return (book.data, name, rest)
    }

    /// Only a file right inside one of our own folders.
    private static func isAttachmentPath(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, attachments.contains(String(parts[0])) else { return false }
        return !parts[1].isEmpty && !parts[1].hasPrefix(".") && parts[1].utf8.count <= 255 && !parts[1].contains("\0")
    }

    /// A new book with the accounts of a template, as a file to `add`.
    public func make(
        from template: BookTemplate, currency: String, ids: any IDGenerator
    ) throws -> Data {
        let url = try blank(template, currency, ids)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        return try Data(contentsOf: url)
    }

    private func blank(_ template: BookTemplate, _ currency: String, _ ids: any IDGenerator) throws -> URL {
        let folder = root.appendingPathComponent("Making", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(Self.bookName)
        try BookWriter.create(
            at: url, template: template, currency: .init(code: currency, fullName: currency, fraction: Money.coins(of: currency)), ids: ids)
        return url
    }

    /// A made-up book to look around in. `today` is "2026-12-24".
    public func makeDemo(today: String, ids: any IDGenerator) async throws -> Data {
        let url = try blank(BookTemplates.smallBusiness, "USD", ids)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = try BookStore(url: url)
        try await DemoBook.fill(store, today: today, ids: ids)
        await store.close()
        return try Data(contentsOf: url)
    }

    /// The book for the pictures in the App Store, and the file that its bank sends.
    public func makeShowcase(today: String, ids: any IDGenerator) async throws -> (book: Data, bank: Data) {
        let url = try blank(ShowcaseBook.template, "USD", ids)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = try BookStore(url: url)
        try await ShowcaseBook.fill(store, today: today, ids: ids)
        await store.close()
        return (try Data(contentsOf: url), Data(ShowcaseBook.bankCsv(today: today).utf8))
    }

    /// Deletes the book from this phone, with its receipts and earlier versions.
    public func remove(_ id: String) throws {
        guard Self.isID(id) else { throw Failure.badName }
        try FileManager.default.removeItem(at: folder(id))
    }

    public func file(of id: String) throws -> URL {
        guard Self.isID(id) else { throw Failure.badName }
        return folder(id).appendingPathComponent(Self.bookName)
    }

    public func receipt(_ path: String, of id: String) -> Data? {
        guard Self.isID(id), Self.isReceiptPath(path) else { return nil }
        return try? Data(contentsOf: folder(id).appendingPathComponent(path))
    }

    public func saveReceipt(_ photo: Data, at path: String, of id: String) throws {
        guard Self.isID(id), Self.isReceiptPath(path) else { throw Failure.badName }
        try write(photo, to: folder(id).appendingPathComponent(path))
    }

    /// Keeps a bank's file as it came. The same one is kept once.
    public func saveStatement(_ file: Data, named name: String, of id: String) throws {
        let folder = try self.file(of: id).deletingLastPathComponent().appendingPathComponent("statements", isDirectory: true)
        let plain = String(name.map { "/:\\".contains($0) || $0.isNewline || $0 == "\0" ? " " : $0 }.drop { $0 == "." || $0 == " " })
        let dot = plain.lastIndex(of: ".") ?? plain.endIndex
        let (stem, ending) = (String(plain[..<dot].prefix(80)), String(plain[dot...].prefix(8)))
        for number in 1...999 {
            let place = folder.appendingPathComponent((stem.isEmpty ? say("Statement") : stem) + (number == 1 ? "" : " \(number)") + ending)
            if let there = try? Data(contentsOf: place) {
                if there == file { return }
                continue
            }
            return try write(file, to: place)
        }
    }

    /// Everything that belongs to a book beside its file. A new kind of
    /// attachment goes in here, or it would be missing from every copy.
    private static let attachments = ["receipts", "statements"]

    /// The linked banks and what they sent, without any key to them.
    public func bank(of id: String) throws -> Data? {
        let file = try file(of: id).deletingLastPathComponent().appendingPathComponent(Self.bankName)
        return FileManager.default.fileExists(atPath: file.path) ? try Data(contentsOf: file) : nil
    }

    public func saveBank(_ data: Data, of id: String) throws {
        try write(data, to: file(of: id).deletingLastPathComponent().appendingPathComponent(Self.bankName))
    }

    /// How its invoices look on paper. Nil until somebody chose.
    public func page(of id: String) -> Data? {
        (try? file(of: id)).flatMap { try? Data(contentsOf: $0.deletingLastPathComponent().appendingPathComponent(Self.pageName)) }
    }

    public func savePage(_ data: Data, of id: String) throws {
        try write(data, to: file(of: id).deletingLastPathComponent().appendingPathComponent(Self.pageName))
    }

    /// Reports with settings that somebody keeps.
    public func reports(of id: String) -> Data? {
        (try? file(of: id)).flatMap { try? Data(contentsOf: $0.deletingLastPathComponent().appendingPathComponent(Self.reportsName)) }
    }

    public func saveReports(_ data: Data, of id: String) throws {
        try write(data, to: file(of: id).deletingLastPathComponent().appendingPathComponent(Self.reportsName))
    }

    /// How its checks are printed. Nil until somebody chose.
    public func checks(of id: String) -> Data? {
        (try? file(of: id)).flatMap { try? Data(contentsOf: $0.deletingLastPathComponent().appendingPathComponent(Self.checksName)) }
    }

    public func saveChecks(_ data: Data, of id: String) throws {
        try write(data, to: file(of: id).deletingLastPathComponent().appendingPathComponent(Self.checksName))
    }

    /// The reports in Scheme that somebody added to it.
    public func reportFiles(of id: String) -> Data? {
        (try? file(of: id)).flatMap { try? Data(contentsOf: $0.deletingLastPathComponent().appendingPathComponent(Self.reportFilesName)) }
    }

    public func saveReportFiles(_ data: Data, of id: String) throws {
        try write(data, to: file(of: id).deletingLastPathComponent().appendingPathComponent(Self.reportFilesName))
    }

    /// What an audit found and somebody said is right.
    public func fine(of id: String) -> Data? {
        (try? file(of: id)).flatMap { try? Data(contentsOf: $0.deletingLastPathComponent().appendingPathComponent(Self.fineName)) }
    }

    public func saveFine(_ data: Data, of id: String) throws {
        try write(data, to: file(of: id).deletingLastPathComponent().appendingPathComponent(Self.fineName))
    }

    /// What it is for on the American tax return. Nil until somebody chose.
    public func tax(of id: String) -> Data? {
        (try? file(of: id)).flatMap { try? Data(contentsOf: $0.deletingLastPathComponent().appendingPathComponent(Self.taxName)) }
    }

    public func saveTax(_ data: Data, of id: String) throws {
        try write(data, to: file(of: id).deletingLastPathComponent().appendingPathComponent(Self.taxName))
    }

    /// What an assistant read in a PDF, so that it is not sent and paid for twice. In no
    /// copy or backup.
    public func reading(_ name: String, of id: String) -> Data? {
        guard name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }), let file = try? file(of: id) else { return nil }
        return try? Data(contentsOf: file.deletingLastPathComponent().appendingPathComponent("readings/\(name).json"))
    }

    public func saveReading(_ data: Data, as name: String, of id: String) throws {
        guard name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { throw Failure.badName }
        try write(data, to: file(of: id).deletingLastPathComponent().appendingPathComponent("readings/\(name).json"))
    }

    // MARK: Before many changes

    /// Keeps the book and its bank list as they are now, to go back to. Only the last
    /// time counts, and it is in no copy or backup.
    public func setAside(_ id: String) throws {
        let folder = try file(of: id).deletingLastPathComponent().appendingPathComponent("aside", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        // The book last: without it there is nothing to go back to.
        if let bank = try bank(of: id) { try write(bank, to: folder.appendingPathComponent(Self.bankName)) }
        try write(Data(contentsOf: file(of: id)), to: folder.appendingPathComponent(Self.bookName))
    }

    public func setAsideAt(_ id: String) -> Date? {
        (try? file(of: id)).flatMap {
            let place = $0.deletingLastPathComponent().appendingPathComponent("aside/\(Self.bookName)")
            return try? FileManager.default.attributesOfItem(atPath: place.path)[.modificationDate] as? Date
        }
    }

    public func aside(_ id: String) throws -> (file: Data, bank: Data?)? {
        let folder = try file(of: id).deletingLastPathComponent().appendingPathComponent("aside", isDirectory: true)
        guard let file = try? Data(contentsOf: folder.appendingPathComponent(Self.bookName)) else { return nil }
        return (file, try? Data(contentsOf: folder.appendingPathComponent(Self.bankName)))
    }

    public func dropAside(_ id: String) {
        guard let file = try? file(of: id) else { return }
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent().appendingPathComponent("aside", isDirectory: true))
    }

    /// In which books it was asked whether to link a bank.
    public var bankOffers: Data? { try? Data(contentsOf: root.appendingPathComponent("bank-offers.json")) }

    public func saveBankOffers(_ data: Data) throws {
        try write(data, to: root.appendingPathComponent("bank-offers.json"))
    }

    /// Which books do not want to be told about online prices.
    public var quoteOffers: Data? { try? Data(contentsOf: root.appendingPathComponent("quote-offers.json")) }

    public func saveQuoteOffers(_ data: Data) throws {
        try write(data, to: root.appendingPathComponent("quote-offers.json"))
    }

    /// Where backups go, and which there are.
    public var backupPlan: Data? { try? Data(contentsOf: root.appendingPathComponent("backup.json")) }

    public func saveBackupPlan(_ data: Data) throws {
        try write(data, to: root.appendingPathComponent("backup.json"))
    }

    /// When the book was last written.
    public func changedAt(_ id: String) -> Date? {
        (try? file(of: id)).flatMap {
            try? FileManager.default.attributesOfItem(atPath: $0.path)[.modificationDate] as? Date
        }
    }

    /// The book, its receipts, its statements and its bank list in one file, to keep
    /// somewhere else.
    public func archive(_ id: String, clock: any Clock) throws -> Data {
        let folder = folder(id)
        var entries = [ZipArchiveWriter.Entry(name: Self.bookName, data: try Data(contentsOf: file(of: id)))]
        let note = folder.appendingPathComponent(Self.noteName)
        if let about = try? Data(contentsOf: note) { entries.append(.init(name: Self.noteName, data: about)) }
        if let bank = try bank(of: id) { entries.append(.init(name: Self.bankName, data: bank)) }
        if let page = page(of: id) { entries.append(.init(name: Self.pageName, data: page)) }
        if let reports = reports(of: id) { entries.append(.init(name: Self.reportsName, data: reports)) }
        if let checks = checks(of: id) { entries.append(.init(name: Self.checksName, data: checks)) }
        if let files = reportFiles(of: id) { entries.append(.init(name: Self.reportFilesName, data: files)) }
        if let tax = tax(of: id) { entries.append(.init(name: Self.taxName, data: tax)) }
        if let fine = fine(of: id) { entries.append(.init(name: Self.fineName, data: fine)) }
        for kind in Self.attachments {
            let files = folder.appendingPathComponent(kind, isDirectory: true)
            for name in ((try? FileManager.default.contentsOfDirectory(atPath: files.path)) ?? []).sorted() {
                let file = try Data(contentsOf: files.appendingPathComponent(name))
                entries.append(.init(name: "\(kind)/\(name)", data: file))
            }
        }
        return ZipArchiveWriter().build(entries, clock: clock)
    }

    /// GnuCash lets a linked file be any path or address. Only a name that
    /// Saldima made may be read or written here.
    public static func isReceiptPath(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0] == "receipts" else { return false }
        let name = parts[1].split(separator: ".", omittingEmptySubsequences: false)
        return name.count == 2 && name[0].utf8.count == 36 && (1...5).contains(name[1].utf8.count)
            && name[0].utf8.allSatisfy { isLowercaseHex($0) || $0 == 45 }
            && name[1].utf8.allSatisfy { (48...57).contains($0) || (97...122).contains($0) }
    }

    /// "Alder Lane.gnucash" and "Alder Lane.gnucash.gz" are both "Alder Lane".
    static func name(from fileName: String) -> String {
        var name = fileName
        for ending in [".age", ".zip", ".gz", ".gnucash", ".xml", ".xac"] where name.lowercased().hasSuffix(ending) {
            name.removeLast(ending.count)
        }
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? say("My book") : String(name.prefix(100))
    }

    private static func isLowercaseHex(_ byte: UInt8) -> Bool {
        (48...57).contains(byte) || (97...102).contains(byte)
    }

    private static func isID(_ id: String) -> Bool { Guid(id) != nil }

    private func folder(_ id: String) -> URL { root.appendingPathComponent(id, isDirectory: true) }

    private func write(_ data: Data, to url: URL) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        SaldimaFileProtection.protect(folder)
        try data.write(to: url, options: SaldimaFileProtection.completeAtomicWrite)
    }
}

/// The XML inside a GnuCash file, compressed or not.
public enum BookText {
    public static func xml(of file: Data) -> String? {
        let plain = file.starts(with: [0x1F, 0x8B]) ? try? Gzip.inflate(file) : file
        return plain.map { String(decoding: $0, as: UTF8.self) }
    }
}
