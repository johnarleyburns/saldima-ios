// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import SaldimaCore

/// The accounts of a file as starting accounts: those that come with GnuCash for many countries, what it writes with "Export Accounts", or a whole
/// book. Nothing that happened in them comes along.
extension BookTemplate {
    public init(file: Data, named fileName: String) throws {
        let isPacked = file.starts(with: [0x1f, 0x8b])
        guard let text = file.starts(with: Data("SQLite format 3".utf8)) ? try? Self.tables(file) : isPacked ? try? Gzip.inflate(file) : file, let document = try? XMLBookDocument.parse(data: Self.unicode(text)) else { throw ImportFormatError(say("There are no accounts in this file.")) }
        let marks = document.taxMarks(), root = document.accounts().first { $0.type == "ROOT" }?.guid
        var inside: [Guid?: [XMLBookDocument.AccountRow]] = [:]
        for account in document.accounts() where account.type != "ROOT" { inside[account.parentGuid == root ? nil : account.parentGuid, default: []].append(account) }
        var seen: Set<Guid> = []
        func below(_ parent: Guid?) -> [TemplateAccount] {
            (inside[parent] ?? []).compactMap { account -> TemplateAccount? in
                // Shares need a name on the stock exchange, which only a person knows.
                guard let type = AccountType(rawValue: account.type), seen.insert(account.guid).inserted else { return nil }
                return .init(
                    name: account.name, type: type, children: below(account.guid), placeholder: account.placeholder, code: account.code,
                    details: account.description == account.name ? "" : account.description, tax: marks[account.guid])
            }
        }
        let roots = below(nil)
        guard !roots.isEmpty else { throw ImportFormatError(say("There are no accounts in this file.")) }
        let title = document.accountsTitle ?? (fileName as NSString).deletingPathExtension
        self.init(id: "file:" + title, name: title, description: document.accountsAbout ?? "", roots: roots, isFromFile: true)
    }

    /// Some of the lists that come with GnuCash are in the letters of their time. They say which.
    private static func unicode(_ text: Data) -> Data {
        let start = String(decoding: text.prefix(100), as: UTF8.self).lowercased()
        let encodings: [(String, String.Encoding)] = [("iso-8859-1\"", .isoLatin1), ("iso-8859-2\"", .isoLatin2), ("iso-8859-9\"", .windowsCP1254), ("iso-8859-15\"", .isoLatin1)]
        guard let found = encodings.first(where: { start.contains($0.0) })?.1, let words = String(data: text, encoding: found) else { return text }
        return Data(words.utf8)
    }

    /// SQLite reads only files.
    private static func tables(_ file: Data) throws -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(SystemIDGenerator().guid().rawValue)
        defer { try? FileManager.default.removeItem(at: url) }
        try file.write(to: url, options: SaldimaFileProtection.completeAtomicWrite)
        return try SQLiteBook.xml(at: url)
    }
}
