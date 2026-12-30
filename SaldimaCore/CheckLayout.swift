// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Where everything goes on printed checks. Measured in points from the top left of the paper, as in GnuCash's check formats, whose
/// files (`.chk`) it reads and writes by their description in GnuCash's guide.
public struct CheckLayout: Codable, Equatable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case payee = "PAYEE", date = "DATE", notes = "NOTES", number = "CHECK_NUMBER", memo = "MEMO", action = "ACTION", words = "AMOUNT_WORDS", amount = "AMOUNT_NUMBER"
        case address = "ADDRESS", splitAccounts = "SPLITS_ACCOUNT", splitAmounts = "SPLITS_AMOUNT", splitMemos = "SPLITS_MEMO", text = "TEXT"
    }

    public enum Alignment: String, Codable, Sendable { case left, center, right }

    public struct Item: Codable, Equatable, Hashable, Sendable {
        public var kind: Kind
        /// Its lower left corner.
        public var x: Double
        public var y: Double
        public var width: Double?
        public var height: Double?
        public var alignment: Alignment
        /// Nil for the one of the layout.
        public var size: Double?
        /// Of a fixed text.
        public var text: String
        /// Stars around it, so that nobody can add to it.
        public var hasStars: Bool?
        /// "MM/DD/YYYY" in small letters below a date.
        public var tellsFormat: Bool?

        public init(
            _ kind: Kind, _ x: Double, _ y: Double, width: Double? = nil, height: Double? = nil, alignment: Alignment = .left, size: Double? = nil, text: String = "",
            hasStars: Bool? = nil, tellsFormat: Bool? = nil
        ) {
            (self.kind, self.x, self.y, self.width, self.height, self.alignment) = (kind, x, y, width, height, alignment)
            (self.size, self.text, self.hasStars, self.tellsFormat) = (size, text, hasStars, tellsFormat)
        }
    }

    public var id: String
    public var title: String
    public var size: Double
    /// In degrees, clockwise, before everything is moved.
    public var rotation: Double
    public var moveX: Double
    public var moveY: Double
    /// How high one check is, where a sheet has several.
    public var height: Double?
    /// "Top", "Middle", "Bottom".
    public var places: [String]
    public var hasStars: Bool
    public var tellsFormat: Bool
    public var items: [Item]

    public init(
        id: String, title: String, size: Double = 12, rotation: Double = 0, moveX: Double = 0, moveY: Double = 0, height: Double? = nil, places: [String] = [],
        hasStars: Bool = false, tellsFormat: Bool = false, items: [Item]
    ) {
        (self.id, self.title, self.size, self.rotation, self.moveX, self.moveY) = (id, title, size, rotation, moveX, moveY)
        (self.height, self.places, self.hasStars, self.tellsFormat, self.items) = (height, places, hasStars, tellsFormat, items)
    }

    /// How many checks are on a sheet.
    public var perSheet: Int { height == nil ? 1 : max(places.count, 1) }
    public var hasAddress: Bool { items.contains { $0.kind == .address } }

    // MARK: GnuCash's files

    public struct NotALayout: Error {}

    /// Items that this app cannot print, a picture say, are left out.
    public static func read(_ text: String) throws -> CheckLayout {
        var groups: [String: [String: String]] = [:], group = ""
        for line in text.split(whereSeparator: \.isNewline) {
            let line = line.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            if line.hasPrefix("["), line.hasSuffix("]") {
                group = String(line.dropFirst().dropLast())
            } else if let sign = line.firstIndex(of: "=") {
                let key = line[..<sign].trimmingCharacters(in: .whitespaces), value = line[line.index(after: sign)...].trimmingCharacters(in: .whitespaces)
                groups[group, default: [:]][key] = value
            }
        }
        guard let top = groups["Top"], let id = top["Guid"].map(plain), !id.isEmpty, let title = top["Title"].map(plain), let entries = groups["Check Items"] else { throw NotALayout() }
        var layout = CheckLayout(id: id, title: title, items: [])
        layout.size = top["Font"].flatMap { size(of: $0) } ?? 12
        layout.rotation = top["Rotation"].flatMap(Double.init) ?? 0
        let move = numbers(top["Translation"])
        if move.count >= 2 { (layout.moveX, layout.moveY) = (move[0], move[1]) }
        (layout.hasStars, layout.tellsFormat) = (top["Blocking_Chars"] == "true", top["DateFormat"] == "true")
        if let places = groups["Check Positions"], let height = places["Height"].flatMap(Double.init), height > 0 {
            layout.height = height
            layout.places = list(places["Names"] ?? "")
        }
        var number = 1
        // The first gap ends the list.
        while let type = entries["Type_\(number)"].map(plain), number <= 500 {
            defer { number += 1 }
            let place = numbers(entries["Coords_\(number)"])
            guard let kind = Kind(rawValue: type), place.count >= 2, place.allSatisfy(\.isFinite) else { continue }
            layout.items.append(
                .init(
                    kind, place[0], place[1], width: place.count >= 4 ? place[2] : nil, height: place.count >= 4 ? place[3] : nil,
                    alignment: entries["Align_\(number)"].flatMap { Alignment(rawValue: $0.lowercased()) } ?? .left, size: entries["Font_\(number)"].flatMap { size(of: $0) },
                    text: entries["Text_\(number)"].map(plain) ?? "", hasStars: entries["Blocking_Chars_\(number)"].map { $0 == "true" },
                    tellsFormat: entries["DateFormat_\(number)"].map { $0 == "true" }))
        }
        guard !layout.items.isEmpty else { throw NotALayout() }
        return layout
    }

    public var file: String {
        var lines = ["[Top]", "Guid = \(id)", "Title = \(Self.escaped(title))", "Font = sans \(Self.text(size))", "Rotation = \(Self.text(rotation))", "Translation = \(Self.text(moveX));\(Self.text(moveY))"]
        if hasStars { lines.append("Blocking_Chars = true") }
        if tellsFormat { lines.append("DateFormat = true") }
        if let height { lines += ["", "[Check Positions]", "Height = \(Self.text(height))", "Names = " + places.map { Self.escaped($0) + ";" }.joined()] }
        lines += ["", "[Check Items]"]
        for (index, item) in items.enumerated() {
            let number = index + 1
            lines += ["Type_\(number) = \(item.kind.rawValue)", "Coords_\(number) = " + [item.x, item.y, item.width, item.height].compactMap(\.self).map(Self.text).joined(separator: ";")]
            if item.alignment != .left { lines.append("Align_\(number) = \(item.alignment.rawValue)") }
            if let size = item.size { lines.append("Font_\(number) = sans \(Self.text(size))") }
            if item.kind == .text { lines.append("Text_\(number) = \(Self.escaped(item.text))") }
            if let hasStars = item.hasStars { lines.append("Blocking_Chars_\(number) = \(hasStars)") }
            if let tellsFormat = item.tellsFormat { lines.append("DateFormat_\(number) = \(tellsFormat)") }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func text(_ number: Double) -> String {
        let rounded = (number * 1000).rounded() / 1000
        return rounded == rounded.rounded() && abs(rounded) < 1e9 ? String(Int(rounded)) : String(rounded)
    }

    /// "sans bold 12" is 12 points high.
    private static func size(of font: String) -> Double? { font.split(separator: " ").last.flatMap { Double($0) }.flatMap { (1...200).contains($0) ? $0 : nil } }
    private static func numbers(_ text: String?) -> [Double] { (text ?? "").split(separator: ";").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) } }

    /// "\;" is no end of an entry.
    private static func list(_ text: String) -> [String] {
        var found: [String] = [], now = "", isEscaped = false
        for sign in text {
            if isEscaped { now += sign == ";" ? ";" : "\\" + String(sign) } else if sign == ";" { found.append(plain(now)); now = "" } else if sign != "\\" { now.append(sign) }
            isEscaped = sign == "\\" && !isEscaped
        }
        if !now.isEmpty { found.append(plain(now)) }
        return found
    }

    private static func plain(_ text: String) -> String {
        var found = "", isEscaped = false
        for sign in text {
            if isEscaped {
                found += switch sign { case "s": " "; case "n": "\n"; case "t": "\t"; case "r": "\r"; default: String(sign) }
                isEscaped = false
            } else if sign == "\\" { isEscaped = true } else { found.append(sign) }
        }
        return found
    }

    private static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\n", with: "\\n").replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: ";", with: "\\;")
    }
}

// MARK: Printing

/// What stands on one check, ready to print.
public struct CheckTexts: Equatable, Sendable {
    /// One line, or several for the address and the other sides.
    public var lines: [CheckLayout.Kind: [String]]
    /// "MMDDYYYY"
    public var dateFormat: String

    public init(lines: [CheckLayout.Kind: [String]], dateFormat: String = "") { (self.lines, self.dateFormat) = (lines, dateFormat) }
}

/// A text at its place on a sheet, before the sheet is turned and moved.
public struct CheckText: Equatable, Sendable {
    public let lines: [String]
    /// The lower left corner of all its lines.
    public let x: Double
    public let y: Double
    /// Nothing is printed outside of it.
    public let width: Double?
    public let height: Double?
    public let alignment: CheckLayout.Alignment
    public let size: Double
    /// In small letters under a date, and in the middle of it.
    public let below: String?
}

extension CheckLayout {
    /// The sheets of paper. The first check comes to the place that was chosen, and the ones after it below that.
    public func sheets(_ checks: [CheckTexts], from start: Int = 0) -> [[CheckText]] {
        var sheets: [[CheckText]] = [], place = min(max(start, 0), perSheet - 1)
        for check in checks {
            if sheets.isEmpty || place >= perSheet { sheets.append([]) }
            if place >= perSheet { place = 0 }
            sheets[sheets.count - 1] += texts(check, at: place)
            place += 1
        }
        return sheets
    }

    private func texts(_ check: CheckTexts, at place: Int) -> [CheckText] {
        items.compactMap { item in
            var lines = item.kind == .text ? item.text.components(separatedBy: "\n") : check.lines[item.kind] ?? []
            guard lines.contains(where: { !$0.isEmpty }) else { return nil }
            if item.hasStars ?? hasStars { lines = lines.map { $0.isEmpty ? $0 : "***\($0)***" } }
            let below = item.kind == .date && (item.tellsFormat ?? tellsFormat) && !check.dateFormat.isEmpty ? check.dateFormat : nil
            return CheckText(
                lines: lines, x: item.x, y: item.y + Double(place) * (height ?? 0), width: item.width, height: item.height, alignment: item.alignment, size: item.size ?? size, below: below)
        }
    }

    // MARK: The usual checks

    /// Where GnuCash 5.16 prints on the checks that are sold in the USA, measured on what it printed (`Fixtures/answers/checks.json`).
    public static let usual: [CheckLayout] = [letter, letterWithStubs, voucher, wallet, check21, deluxe, liberty]

    private static let three = ["Top", "Middle", "Bottom"]

    private static let letterItems: [Item] = [
        .init(.payee, 90, 106), .init(.date, 500, 71), .init(.words, 90, 136), .init(.amount, 500, 106, hasStars: true), .init(.address, 90, 196), .init(.notes, 50, 216),
    ]
    private static let letter = CheckLayout(id: "letter", title: "Quicken, QuickBooks (Letter)", size: 10, height: 252, places: three, items: letterItems)
    private static let letterWithStubs = CheckLayout(
        id: "letter-stubs", title: "Quicken, QuickBooks (Letter, 3 parts)", size: 10, height: 252, places: three,
        items: letterItems.map { $0.kind == .amount ? .init(.amount, 500, 106) : $0 } + [0, 250].flatMap { (down: Double) -> [Item] in
            [
                .init(.date, 50, 277 + down), .init(.payee, 124, 277 + down), .init(.splitAccounts, 229, 431 + down), .init(.splitAmounts, 489.4, 431 + down, width: 100, height: 154, alignment: .right),
                .init(.notes, 50, 454 + down), .init(.amount, 489.4, 454 + down, width: 100, height: 20, alignment: .right),
            ]
        })
    private static let voucher = CheckLayout(
        id: "voucher", title: "Voucher (Letter, 3 parts)", size: 10,
        items: [
            .init(.payee, 90, 107), .init(.date, 480, 67), .init(.words, 70, 132, hasStars: true), .init(.amount, 510, 107, hasStars: true), .init(.address, 70, 192, size: 9), .init(.notes, 60, 220, size: 8),
        ] + [0, 250].flatMap { (down: Double) -> [Item] in
            [.init(.payee, 50, 300 + down), .init(.date, 480, 300 + down), .init(.notes, 50, 330 + down), .init(.memo, 50, 342 + down), .init(.amount, 500, 475 + down)]
        })
    private static let wallet = CheckLayout(
        id: "wallet", title: "Quicken Wallet", size: 10,
        items: [
            .init(.payee, 231, 68), .init(.date, 504, 57), .init(.words, 195, 83), .init(.amount, 518, 71, hasStars: true), .init(.notes, 216, 171),
            .init(.date, 36, 57), .init(.payee, 26, 82), .init(.amount, 50, 118), .init(.notes, 28, 143),
        ])
    private static let check21 = CheckLayout(
        id: "check-21", title: "Quicken Check-21", size: 10,
        items: [
            .init(.payee, 231, 77), .init(.date, 530, 54), .init(.words, 200, 97), .init(.amount, 518, 77, hasStars: true), .init(.notes, 220, 159),
            .init(.date, 36, 57), .init(.payee, 26, 82), .init(.amount, 50, 118), .init(.notes, 28, 143),
        ])
    /// These go into the printer sideways.
    private static let deluxe = CheckLayout(
        id: "deluxe", title: "Deluxe Personal", size: 10, rotation: 270, moveY: 432,
        items: [.init(.payee, 66, 89), .init(.date, 283, 58), .init(.words, 30, 111), .init(.amount, 335, 89), .init(.notes, 40, 163)])
    private static let liberty = CheckLayout(
        id: "liberty", title: "Liberty Personal", size: 10, rotation: 270, moveY: 432,
        items: [.init(.payee, 58, 78), .init(.date, 263, 47), .init(.words, 30, 100), .init(.amount, 355, 78), .init(.notes, 30, 159)])
}
