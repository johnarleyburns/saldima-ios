// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// A bank's own file, read as a whole: what a single line cannot tell, like whether
/// 03/04 is in March or in April, is decided for all of its lines together.
public struct StatementFile: Codable, Equatable, Sendable {
    public struct Row: Codable, Equatable, Sendable {
        public let date: String
        /// What the account gets. A payment is negative.
        public let amount: Money
        public let text: String

        public init(date: String, amount: Money, text: String) {
            self.date = date
            self.amount = amount
            self.text = text
        }
    }

    public let rows: [Row]
    /// What the bank says was in the account, and on which day.
    public let balance: Balance?
    /// What was in it before the first line, and the first day.
    public let opening: Balance?
    /// Lines that were left out, and why.
    public let warnings: [String]
    /// Every date could be read either way, so the person has to say.
    public let hasUnclearDates: Bool

    public struct Balance: Codable, Equatable, Sendable {
        public let date: String
        public let amount: Money

        public init(date: String, amount: Money) {
            self.date = date
            self.amount = amount
        }
    }

    /// What was read in another way.
    public init(rows: [Row], opening: Balance?, balance: Balance?) {
        self.rows = rows
        self.opening = opening
        self.balance = balance
        warnings = []
        hasUnclearDates = false
    }

    /// `dayFirst` is used only when the file itself does not tell, and `coins` is what the currency of the account has.
    /// `columns` are those that somebody chose, in a file whose own are not understood.
    public init(_ data: Data, named name: String, dayFirst: Bool, coins: Int64 = 100, columns: CsvColumnMap? = nil) throws {
        let text = Self.text(of: data)
        guard !text.contains("%PDF-") else {
            throw ImportFormatError(say("A PDF cannot be read here yet. Most banks also offer the same as CSV, OFX or QFX."))
        }
        guard EntryFile.need(data, named: name) != .must else {
            throw ImportFormatError(say("This file holds shares, several accounts or whole entries. Take it in with Import entries, so that nothing gets lost."))
        }
        let result: ImportResult
        var isUnclear = false, balance: Balance?, opening: Balance?
        func order(_ dates: [String]) throws -> Bool {
            let found = try Self.dayFirst(dates)
            isUnclear = found == nil && dates.contains { Self.numbers($0) != nil }
            return found ?? dayFirst
        }
        let source = detectImportSource(fileName: name, text: text)
        switch source {
        case .mt940, .camt:
            let found = source == .camt ? try BankStatements.camt(text, coins: coins) : try BankStatements.mt940(text, coins: coins)
            result = ImportResult(source: source, rows: found.rows, warnings: found.warnings)
            (opening, balance) = (found.opening, found.closing)
        case .ofx:
            guard Self.count(of: "<STMTRS>", in: text) + Self.count(of: "<CCSTMTRS>", in: text) <= 1 else {
                throw ImportFormatError(say("This file holds several accounts. Download one account at a time."))
            }
            result = try parseOfx(text, coins: coins)
            balance = ofxBalance(text, coins: coins)
        case .qif:
            let dates = text.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("D") }.map { String($0.dropFirst()) }
            let isDayFirst = try order(dates)
            result = try parseQif(text, coins: coins) { Self.date($0, dayFirst: isDayFirst) }
        default:
            let (table, map) = try columns.map { (Self.everyLine(text), $0) } ?? Self.table(text)
            let isDayFirst = try order(table.rows.map { $0.indices.contains(map.dateIndex) ? $0[map.dateIndex] : "" })
            result = try parseCsv(table, map: map, coins: coins) { Self.date($0, dayFirst: isDayFirst) }
            balance = Self.balance(in: table, map, coins) { Self.date($0, dayFirst: isDayFirst) }
        }
        rows = result.rows.map { Row(date: $0.date, amount: $0.amount, text: Self.words($0)) }
        self.balance = balance
        self.opening = opening
        warnings = result.warnings
        hasUnclearDates = isUnclear
    }

    /// Banks put one file for each day into an archive. All others are read as they are.
    public static func files(in data: Data, named name: String) -> [(name: String, data: Data)] {
        guard ZipArchiveReader.isArchive(data), let entries = try? ZipArchiveReader.read(data) else { return [(name, data)] }
        let found = entries.filter { !$0.name.hasSuffix("/") && !$0.name.hasPrefix("__MACOSX") && !$0.data.isEmpty }.sorted { $0.name < $1.name }
        return found.isEmpty || found.count > 400 ? [(name, data)] : found.map { ($0.name.split(separator: "/").last.map(String.init) ?? $0.name, $0.data) }
    }

    // MARK: Text

    static func text(of data: Data) -> String {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            return String(data: data, encoding: .utf16) ?? ""
        }
        // Older banks still write the Windows alphabet.
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252)
            ?? String(decoding: data, as: UTF8.self)
    }

    private static func count(of tag: String, in text: String) -> Int {
        text.uppercased().components(separatedBy: tag).count - 1
    }

    /// The name is cut off in many files, and the memo begins with it again.
    private static func words(_ row: ImportRow) -> String {
        func tidy(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        let (payee, memo) = (tidy(row.payee), tidy(row.memo))
        if payee.isEmpty || memo.lowercased().hasPrefix(payee.lowercased()) { return memo }
        return memo.isEmpty || payee.lowercased().contains(memo.lowercased()) ? payee : "\(payee) \(memo)"
    }

    // MARK: Dates

    /// The three numbers of 3/4/26, 03.04.2026 or Quicken's 3/ 4'26. Nil for others.
    static func numbers(_ text: String) -> (Int, Int, String)? {
        let parts = text.filter { !$0.isWhitespace && $0 != "\"" }
            .split(whereSeparator: { "/.-'".contains($0) }).map(String.init)
        // The year first, and then mostly the month, but not in every program.
        if parts.count == 3, parts[0].count == 4, let first = Int(parts[1]), let second = Int(parts[2]), Int(parts[0]) != nil { return (first, second, parts[0]) }
        guard parts.count == 3, parts[0].count <= 2, let first = Int(parts[0]), let second = Int(parts[1]), Int(parts[2]) != nil
        else { return nil }
        return (first, second, parts[2])
    }

    /// Nil while every date could be either.
    static func dayFirst(_ dates: [String]) throws -> Bool? {
        let numbers = dates.compactMap(numbers)
        let isDay = numbers.contains { $0.0 > 12 }, isMonth = numbers.contains { $0.1 > 12 }
        guard !(isDay && isMonth) else {
            throw ImportFormatError(say("Some dates in this file begin with the day and others with the month, so none can be trusted."))
        }
        // Where the year comes first and nothing tells, the month is next.
        let isYearFirst = dates.contains { $0.split(whereSeparator: { "/.-".contains($0) }).first.map { $0.filter { !$0.isWhitespace && $0 != "\"" }.count } == 4 }
        return isDay ? true : isMonth || isYearFirst ? false : nil
    }

    static func date(_ text: String, dayFirst: Bool) -> String? {
        guard let (first, second, year) = numbers(text) else { return parseImportDate(text) }
        return parseImportDate(dayFirst ? "\(second)/\(first)/\(year)" : "\(first)/\(second)/\(year)")
    }

    // MARK: Tables

    /// With the first line among the others.
    static func everyLine(_ text: String) -> CsvTable {
        let whole = parseCsvTable(text)
        return CsvTable(header: [], rows: [whole.header] + whole.rows, delimiter: whole.delimiter)
    }

    /// The columns of a table to choose from, by what stands in them. Nil for a file that is none.
    public static func columns(of data: Data, named name: String) -> [String]? {
        let text = text(of: data)
        guard !text.contains("%PDF-"), detectImportSource(fileName: name, text: text) == .csv else { return nil }
        let rows = everyLine(text).rows, width = rows.prefix(50).map(\.count).max() ?? 0
        guard width >= 2 else { return nil }
        // The heading, and the first entry below it.
        let first = rows.first { $0.count == width } ?? [], second = rows.drop { $0 != first }.dropFirst().first ?? []
        return (0..<width).map { column in
            [first, second].compactMap { $0.indices.contains(column) ? $0[column].trimmingCharacters(in: .whitespaces) : nil }.filter { !$0.isEmpty }.map { String($0.prefix(24)) }.joined(separator: ": ")
        }.enumerated().map { $0.element.isEmpty ? "\($0.offset + 1)" : $0.element }
    }

    /// Many banks put a few lines about the account first, and some no headings at all.
    private static func table(_ text: String) throws -> (CsvTable, CsvColumnMap) {
        let whole = parseCsvTable(text)
        let all = [whole.header] + whole.rows
        for (index, row) in all.prefix(30).enumerated() {
            guard row.count(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) >= 2,
                  !row.contains(where: { parseImportDate($0) != nil || numbers($0) != nil }),
                  let map = try? detectCsvMap(row)
            else { continue }
            return (CsvTable(header: row, rows: Array(all.dropFirst(index + 1)), delimiter: whole.delimiter), map)
        }
        if let map = guess(all) { return (CsvTable(header: [], rows: all, delimiter: whole.delimiter), map) }
        // Says which columns there are.
        return (whole, try detectCsvMap(whole.header))
    }

    /// By what the columns hold.
    private static func guess(_ rows: [[String]]) -> CsvColumnMap? {
        let sample = rows.prefix(50)
        guard let width = sample.map(\.count).max(), width >= 3 else { return nil }
        func cells(_ column: Int) -> [String] {
            sample.map { $0.indices.contains(column) ? $0[column].trimmingCharacters(in: .whitespaces) : "" }
        }
        func share(_ column: Int, _ fits: (String) -> Bool) -> Double {
            let filled = cells(column).filter { !$0.isEmpty }
            return filled.isEmpty ? 0 : Double(filled.count(where: fits)) / Double(filled.count)
        }
        func isDate(_ cell: String) -> Bool { numbers(cell) != nil || parseImportDate(cell) != nil }
        func isMoney(_ cell: String) -> Bool {
            !isDate(cell) && cell.contains(where: { ".,".contains($0) }) && !cell.contains(where: \.isLetter)
                && parseImportAmount(cell) != nil
        }
        guard let date = (0..<width).first(where: { share($0, isDate) > 0.9 }) else { return nil }
        let money = (0..<width).filter { $0 != date && share($0, isMoney) > 0.9 }
        guard let first = money.first else { return nil }
        let letters = (0..<width).filter { $0 != date && !money.contains($0) }.max { one, two in
            func size(_ column: Int) -> Int { cells(column).reduce(0) { $0 + $1.count(where: \.isLetter) } }
            return size(one) < size(two)
        }
        guard let letters else { return nil }
        // Never both filled: money out, and money in.
        let isPair = money.count >= 2 && zip(cells(money[0]), cells(money[1])).allSatisfy { $0.isEmpty != $1.isEmpty }
        return CsvColumnMap(
            dateIndex: date, descriptionIndex: letters, valueIndex: isPair ? nil : first,
            outflowIndex: isPair ? money[0] : nil, inflowIndex: isPair ? money[1] : nil, categoryIndex: nil,
            referenceIndex: nil)
    }

    /// The balance after the newest line, at whichever end of the file that is.
    private static func balance(in table: CsvTable, _ map: CsvColumnMap, _ coins: Int64, _ date: (String) -> String?) -> Balance? {
        let claimed = [map.valueIndex, map.outflowIndex, map.inflowIndex]
        guard let column = table.header.firstIndex(where: { $0.lowercased().contains("balance") || $0.lowercased().contains("saldo") }),
              !claimed.contains(column)
        else { return nil }
        let days = table.rows.compactMap { row -> Balance? in
            guard row.indices.contains(column), row.indices.contains(map.dateIndex), let day = date(row[map.dateIndex]),
                  let amount = parseImportAmount(row[column], coins: coins)
            else { return nil }
            return Balance(date: day, amount: amount)
        }
        guard let first = days.first, let last = days.last else { return nil }
        return first.date > last.date ? first : last
    }
}
