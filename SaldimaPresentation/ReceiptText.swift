// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaClient

/// A piece of text found in a photo. Places run from 0 to 1, from the top left.
public struct TextPiece: Equatable, Sendable {
    public let text: String
    public let left: Double
    public let middle: Double
    public let height: Double

    public init(_ text: String, left: Double, middle: Double, height: Double) {
        self.text = text
        self.left = left
        self.middle = middle
        self.height = height
    }
}

/// What a receipt says, as far as it can be told. Anything doubtful is left out:
/// an empty field gets filled in, a wrong one gets saved.
public struct ReceiptText: Equatable, Sendable {
    public let total: Amount?
    public let date: Day?
    public let shop: String?

    /// - Parameters:
    ///   - lines: from top to bottom.
    ///   - today: nothing is bought later than this.
    ///   - monthFirst: how 03/04 reads where the person lives.
    public init(lines: [String], today: Day, monthFirst: Bool = true) {
        let nothing: [String] = []
        total = Self.total(in: nothing)
        date = Self.date(in: nothing, today: today, monthFirst: monthFirst)
        shop = Self.shop(in: nothing)
    }

    /// Text recognition finds "TOTAL" and "31.08" apart. This puts what stands
    /// side by side back on one line.
    public static func lines(from pieces: [TextPiece]) -> [String] {
        var rows: [[TextPiece]] = []
        for piece in pieces.sorted(by: { $0.middle < $1.middle }) {
            if let last = rows.last?.last, abs(piece.middle - last.middle) < 0 * min(piece.height, last.height) / 2 {
                rows[rows.count - 1].append(piece)
            } else {
                rows.append([piece])
            }
        }
        return rows.map { row in
            row.sorted { $0.left < $1.left }.map(\.text).joined(separator: " ")
        }
    }

    // MARK: Total

    private static func total(in lines: [String]) -> Amount? {
        let lines = lines.map { $0.lowercased() }
        var totals: [(line: Int, money: Money)] = []
        var paid: [(line: Int, money: Money)] = []
        var tip: Int?
        for (index, line) in lines.enumerated() {
            // "Suggested tip 18% 7.20" is only advice.
            guard !line.contains("%"), !line.contains("suggest") else { continue }
            if hasWord(line, ["tip", "gratuity"]), !line.contains("total") {
                tip = index
                continue
            }
            let isTotal = line.contains("total") || line.contains("amount due") || line.contains("balance due")
            let isPaid = line.contains("amount paid") || line.contains("amount charged")
            guard isTotal || isPaid, !notTheTotal.contains(where: line.contains) else { continue }
            var found = money(in: line).last
            // The amount may stand on the next line by itself.
            if found == nil, !line.contains(where: \.isNumber), index + 1 < lines.count,
               !lines[index + 1].contains(where: { $0.isLetter }) {
                found = money(in: lines[index + 1]).first
            }
            guard let found, !found.isZero else { continue }
            if isTotal { totals.append((index, found)) } else { paid.append((index, found)) }
        }
        // With a tip, only what comes after it can be the whole of it.
        if let tip {
            totals.removeAll { $0.line < tip }
            paid.removeAll { $0.line < tip }
        }
        let found = totals.isEmpty ? paid : totals
        // Two different totals: a person has to look. A refund is no expense.
        guard let one = found.first?.money, found.allSatisfy({ $0.money == one }), !one.isNegative else { return nil }
        return Amount(one.digits)
    }

    private static let notTheTotal = [
        "subtotal", "sub total", "sub-total", "total tax", "tax total", "saving", "saved", "discount",
        "total before", "points", "total items", "items sold", "total qty", "previous",
    ]

    struct Money: Equatable {
        let digits: String
        let isNegative: Bool

        var isZero: Bool { !digits.contains { ("1"..."9").contains($0) } }
    }

    private static func money(in line: String) -> [Money] {
        line.split(whereSeparator: \.isWhitespace).compactMap { money(String($0)) }
    }

    /// "$1,234.56", "31,08", "(12.00)", "12.00-", "28.71T". Not "7.25%", "1.5" or "12.22.26".
    private static func money(_ word: String) -> Money? {
        let isNegative = word.contains("-") || word.contains("\u{2212}") || word.hasPrefix("(")
        var body = word.drop { !$0.isNumber }
        guard word.prefix(word.count - body.count).allSatisfy({ !$0.isLetter || "usdeurgbpcad".contains($0) })
        else { return nil }
        var tail = 0
        while let last = body.last, !last.isNumber {
            guard last.isLetter || "-\u{2212})*".contains(last) else { return nil }
            body.removeLast()
            tail += 1
        }
        guard tail <= 2, body.allSatisfy({ $0.isASCII && $0.isNumber || $0 == "." || $0 == "," }) else { return nil }
        let parts = body.split(omittingEmptySubsequences: false) { $0 == "." || $0 == "," }
        guard parts.count >= 2, let cents = parts.last, cents.count == 2, let first = parts.first, !first.isEmpty
        else { return nil }
        let groups = parts.dropFirst().dropLast()
        guard groups.allSatisfy({ $0.count == 3 }), groups.isEmpty || first.count <= 3 else { return nil }
        return Money(digits: parts.dropLast().joined() + "." + cents, isNegative: isNegative)
    }

    private static func hasWord(_ line: String, _ words: Set<String>) -> Bool {
        line.split { !$0.isLetter }.contains { words.contains(String($0)) }
    }

    // MARK: Date

    private static func date(in lines: [String], today: Day, monthFirst: Bool) -> Day? {
        var found: [(day: Day, hasTime: Bool)] = []
        for line in lines.map({ $0.lowercased() }) {
            guard !notThePurchase.contains(where: line.contains), !hasWord(line, ["exp", "due", "by"]) else { continue }
            let hasTime = line.firstMatch(of: /\d{1,2}:\d{2}/) != nil
            for day in days(in: line, monthFirst: monthFirst) where day <= today && isRecent(day, today) {
                found.append((day, hasTime))
            }
        }
        // The till prints the time beside the day of the purchase.
        let days = Set(found.map(\.day))
        if days.count == 1 { return days.first }
        let timed = Set(found.filter(\.hasTime).map(\.day))
        return timed.count == 1 ? timed.first : nil
    }

    private static let notThePurchase = [
        "return", "exchange", "expir", "valid", "member", "since", "until", "thru", "through", "offer", "birth",
    ]

    /// Within two years. An older one is likelier to be misread.
    private static func isRecent(_ day: Day, _ today: Day) -> Bool {
        guard let year = Int(day.rawValue.prefix(4)), let now = Int(today.rawValue.prefix(4)) else { return false }
        return Day(String(format: "%04d", year + 2) + day.rawValue.dropFirst(4)).map { $0 >= today } ?? false && year <= now
    }

    private static func days(in line: String, monthFirst: Bool) -> [Day] {
        var days: [Day?] = []
        for match in line.matches(of: /(\d{1,4})[\/.\-](\d{1,2})[\/.\-](\d{1,4})/) {
            // Not a piece of a longer number.
            if match.range.lowerBound > line.startIndex,
               line[line.index(before: match.range.lowerBound)].isNumber { continue }
            if match.range.upperBound < line.endIndex, line[match.range.upperBound].isNumber { continue }
            let (first, second, third) = (match.output.1, match.output.2, match.output.3)
            guard let a = Int(first), let b = Int(second), let c = Int(third) else { continue }
            if first.count == 4 {
                days.append(third.count <= 2 ? day(a, b, c) : nil)
            } else if first.count <= 2, third.count == 4 || third.count == 2 {
                let year = third.count == 2 ? 2000 + c : c
                let isMonthFirst = a > 12 ? false : b > 12 ? true : monthFirst
                days.append(isMonthFirst ? day(year, a, b) : day(year, b, a))
            }
        }
        for match in line.matches(of: /([a-z]{3,9})\.?\s+(\d{1,2})(?:st|nd|rd|th)?,?\s+(\d{4})/) {
            days.append(named(match.output.1, match.output.2, match.output.3))
        }
        for match in line.matches(of: /(\d{1,2})[\s\-]([a-z]{3,9})\.?,?[\s\-](\d{4})/) {
            days.append(named(match.output.2, match.output.1, match.output.3))
        }
        return days.compactMap(\.self)
    }

    private static func named(_ month: Substring, _ number: Substring, _ year: Substring) -> Day? {
        let months = [
            "january", "february", "march", "april", "may", "june", "july", "august", "september",
            "october", "november", "december",
        ]
        guard let index = months.firstIndex(where: { $0.hasPrefix(month) || month == "sept" && $0 == "september" }),
              let year = Int(year), let number = Int(number)
        else { return nil }
        return day(year, index + 1, number)
    }

    /// Nil for a day that does not exist, like February 30.
    private static func day(_ year: Int, _ month: Int, _ day: Int) -> Day? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)),
              calendar.component(.month, from: date) == month, calendar.component(.day, from: date) == day
        else { return nil }
        return Day(String(format: "%04d-%02d-%02d", year, month, day))
    }

    // MARK: Shop

    /// The first line near the top that reads like a name.
    private static func shop(in lines: [String]) -> String? {
        let name = lines.prefix(6).lazy.map { $0.trimmingCharacters(in: .whitespaces) }.first { line in
            let lower = line.lowercased()
            return line.filter(\.isLetter).count >= 3
                && line.filter(\.isLetter).count > line.filter(\.isNumber).count
                // "120 Harbor St" is where it is, not what it is called.
                && line.firstMatch(of: /^\d+\s/) == nil
                && !notAName.contains(where: lower.contains)
                && money(in: lower).isEmpty
        }
        guard let name else { return nil }
        // Not "Harbor Office Supply #0231".
        let short = name.replacing(/\s*(?:[Ss][Tt][Oo][Rr][Ee]\s*)?#\s*\d+.*$/, with: "")
            .trimmingCharacters(in: .whitespaces)
        guard short.filter(\.isLetter).count >= 3 else { return nil }
        guard !short.contains(where: \.isLowercase) else { return short }
        return short.split(separator: " ").map { $0.prefix(1) + $0.dropFirst().lowercased() }.joined(separator: " ")
    }

    private static let notAName = [
        "receipt", "welcome", "thank", "invoice", "order", "www.", ".com", "http", "@", "tel:", "phone",
        "cashier", "server", "table", "date", "customer copy", "merchant copy", "duplicate",
    ]
}
