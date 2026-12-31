// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

func escapeXml(_ value: String) -> String {
    guard value.utf8.contains(where: { $0 == 38 || $0 == 60 || $0 == 62 || $0 == 34 }) else { return value }
    return value
        .replacingOccurrences(of: "&", with: "&amp;")
        .replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;")
        .replacingOccurrences(of: "\"", with: "&quot;")
}

func decodeXmlEntities(_ raw: String) -> String {
    guard raw.utf8.contains(38) else { return raw }
    var result = ""
    var remaining = Substring(raw)
    while let ampersand = remaining.firstIndex(of: "&") {
        result += remaining[remaining.startIndex..<ampersand]
        let afterAmp = remaining.index(after: ampersand)
        guard let semicolon = remaining[afterAmp...].firstIndex(of: ";") else {
            result += remaining[ampersand...]
            remaining = Substring("")
            break
        }
        let entity = remaining[afterAmp..<semicolon]
        switch entity {
        case "amp": result += "&"
        case "lt": result += "<"
        case "gt": result += ">"
        case "quot": result += "\""
        case "apos": result += "'"
        default:
            if entity.hasPrefix("#x") || entity.hasPrefix("#X"),
               let code = UInt32(entity.dropFirst(2), radix: 16),
               let scalar = Unicode.Scalar(code)
            {
                result += String(Character(scalar))
            } else if entity.hasPrefix("#"), let code = UInt32(entity.dropFirst()), let scalar = Unicode.Scalar(code) {
                result += String(Character(scalar))
            } else {
                result += remaining[ampersand...semicolon]
            }
        }
        remaining = remaining[remaining.index(after: semicolon)...]
    }
    result += remaining
    return result
}

/// An XML element. `text` always holds pre-escaped content (matching what was
/// parsed, or freshly escaped when this engine sets it), so the serializer never
/// needs to -- and never double-escapes -- nodes it is only passing through.
///
/// A transaction starts out folded: only its bytes in the file and what the app
/// shows of it, because a large book has a hundred thousand. Looking inside
/// unfolds it, which is what an edit does. Until then it is written back byte
/// for byte.
final class XNode {
    let name: String
    /// The name without its prefix.
    let local: String
    weak var parent: XNode?
    private(set) var folded: (bytes: Data, row: XMLBookDocument.TransactionRow)?
    private var ownAttributes: [String: String]
    private var ownChildren: [XNode] = []
    private var ownText = ""

    init(name: String, attributes: [String: String] = [:]) {
        self.name = name
        local = name.lastIndex(of: ":").map { String(name[name.index(after: $0)...]) } ?? name
        ownAttributes = attributes
    }

    init(name: String, folded bytes: Data, row: XMLBookDocument.TransactionRow) {
        self.name = name
        local = "transaction"
        ownAttributes = [:]
        folded = (bytes, row)
    }

    var attributes: [String: String] {
        get { unfold(); return ownAttributes }
        set { unfold(); ownAttributes = newValue }
    }

    var children: [XNode] {
        get { unfold(); return ownChildren }
        set { unfold(); ownChildren = newValue }
    }

    var text: String {
        get { unfold(); return ownText }
        set { unfold(); ownText = newValue }
    }

    /// Everything in it once more, on its own.
    func copy() -> XNode {
        let new = XNode(name: name, attributes: attributes)
        new.text = text
        for child in children { new.addChild(child.copy()) }
        return new
    }

    private func unfold() {
        guard let folded else { return }
        self.folded = nil
        // It was read through once, so it is sound.
        guard let whole = try? parseXMLTree(folded.bytes, folding: false).children.first else { return }
        ownAttributes = whole.ownAttributes
        ownText = whole.ownText
        ownChildren = whole.ownChildren
        for child in ownChildren { child.parent = self }
    }

    /// For reading only: leaves a folded one folded.
    var peek: XNode {
        guard let folded else { return self }
        return (try? parseXMLTree(folded.bytes, folding: false).children.first) ?? self
    }

    func addChild(_ child: XNode) {
        unfold()
        child.parent = self
        ownChildren.append(child)
    }

    func insertChild(_ child: XNode, at index: Int) {
        unfold()
        child.parent = self
        ownChildren.insert(child, at: max(0, min(index, ownChildren.count)))
    }

    func addText(_ more: String) {
        unfold()
        ownText += more
    }

    func detach() {
        if let parent, let position = indexInParent { parent.ownChildren.remove(at: position) }
        parent = nil
    }

    var indexInParent: Int? {
        parent?.ownChildren.firstIndex { $0 === self }
    }

    /// Hands over the XML piece by piece, so that a large book is never in memory
    /// a second time.
    func write(to sink: (UnsafeBufferPointer<UInt8>) throws -> Void) rethrows {
        func put(_ text: String) throws {
            var text = text
            try text.withUTF8(sink)
        }
        if let folded {
            try folded.bytes.withUnsafeBytes { try sink($0.bindMemory(to: UInt8.self)) }
            return try put("\n")
        }
        var open = "<\(name)"
        for (key, value) in ownAttributes.sorted(by: { $0.key < $1.key }) {
            open += " \(key)=\"\(escapeXml(value))\""
        }
        if !ownChildren.isEmpty {
            try put(open + ">")
            for child in ownChildren { try child.write(to: sink) }
            try put("</\(name)>")
        } else if ownText.isEmpty {
            try put(open + "/>")
        } else {
            try put("\(open)>\(ownText)</\(name)>")
        }
    }
}

enum XMLTreeParseError: Error {
    case malformed
}

private typealias Bytes = UnsafeBufferPointer<UInt8>

extension Bytes {
    /// The first of these bytes at or after `start`.
    fileprivate func index(of byte: UInt8, from start: Int) -> Int? {
        guard start < count, let base = baseAddress,
              let found = memchr(base + start, Int32(byte), count - start)
        else { return nil }
        return UnsafeRawPointer(found) - UnsafeRawPointer(base)
    }

    fileprivate func starts(with text: StaticString, at index: Int) -> Bool {
        index + text.utf8CodeUnitCount <= count
            && memcmp(baseAddress! + index, text.utf8Start, text.utf8CodeUnitCount) == 0
    }

    fileprivate func end(of text: StaticString, from start: Int) -> Int? {
        var at = start
        while let found = index(of: text.utf8Start.pointee, from: at) {
            if starts(with: text, at: found) { return found + text.utf8CodeUnitCount }
            at = found + 1
        }
        return nil
    }

    fileprivate func string(_ range: Range<Int>) -> String {
        String(decoding: UnsafeBufferPointer(rebasing: self[range]), as: UTF8.self)
    }

    /// The `>` that ends the tag at `open`. One inside quotes is only text.
    fileprivate func tagEnd(from open: Int) -> Int? {
        var at = open
        while at < count {
            switch self[at] {
            case UInt8(ascii: ">"): return at
            case UInt8(ascii: "\""), UInt8(ascii: "'"):
                guard let quote = index(of: self[at], from: at + 1) else { return nil }
                at = quote + 1
            default: at += 1
            }
        }
        return nil
    }
}

private func isSpace(_ byte: UInt8) -> Bool { byte == 32 || (9...13).contains(byte) }

/// Checks in pieces, so that no second copy of the whole text is made.
func isUTF8(_ data: Data) -> Bool {
    data.withUnsafeBytes { raw in
        let bytes = raw.bindMemory(to: UInt8.self)
        var start = 0
        while start < bytes.count {
            // A piece may only end between two characters.
            var end = Swift.min(start + 1 << 20, bytes.count)
            while end < bytes.count, bytes[end] & 0xC0 == 0x80 { end += 1 }
            let piece = UnsafeBufferPointer(rebasing: bytes[start..<end])
            guard String(bytes: piece, encoding: .utf8) != nil else { return false }
            start = end
        }
        return true
    }
}

/// A deliberately small, pure-Swift XML parser (no platform-specific DOM API):
/// elements, attributes, self-closing tags, comments and processing
/// instructions. GnuCash writes no CDATA or DTD in books, but CDATA is still
/// handled for robustness against hand-edited or third-party files.
func parseXMLTree(_ data: Data, folding: Bool) throws -> XNode {
    let first = data.startIndex
    return try data.withUnsafeBytes { raw in
        let bytes = raw.bindMemory(to: UInt8.self)
        let root = XNode(name: "#document")
        var stack = [root]
        var scanner = TransactionScanner()
        var at = 0
        while at < bytes.count {
            let open = bytes.index(of: UInt8(ascii: "<"), from: at) ?? bytes.count
            // Between the parts of a book there is only layout.
            if open > at, stack.last?.local != "book" || bytes[at..<open].contains(where: { !isSpace($0) }) {
                stack[stack.count - 1].addText(bytes.string(at..<open))
            }
            guard open < bytes.count else { break }

            if bytes.starts(with: "<!--", at: open) {
                guard let end = bytes.end(of: "-->", from: open) else { throw XMLTreeParseError.malformed }
                at = end
                continue
            }
            if bytes.starts(with: "<?", at: open) {
                guard let end = bytes.end(of: "?>", from: open) else { throw XMLTreeParseError.malformed }
                at = end
                continue
            }
            if bytes.starts(with: "<![CDATA[", at: open) {
                guard let end = bytes.end(of: "]]>", from: open) else { throw XMLTreeParseError.malformed }
                stack[stack.count - 1].addText(escapeXml(bytes.string(open + 9..<end - 3)))
                at = end
                continue
            }
            if folding, stack.last?.local == "book", bytes.starts(with: "<gnc:transaction", at: open),
               let (row, end) = scanner.scan(bytes, at: open) {
                stack[stack.count - 1].addChild(
                    XNode(name: "gnc:transaction", folded: data[first + open..<first + end], row: row))
                at = end
                continue
            }

            guard let tagEnd = bytes.tagEnd(from: open) else { throw XMLTreeParseError.malformed }
            let body = bytes.string(open + 1..<tagEnd).trimmingCharacters(in: .whitespacesAndNewlines)
            at = tagEnd + 1
            if body.hasPrefix("/") {
                let name = body.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines)
                guard stack.count > 1, let closed = stack.popLast(), closed.name == name else {
                    throw XMLTreeParseError.malformed
                }
                continue
            }
            let isClosed = body.hasSuffix("/")
            let (name, attributes) = parseTag(
                isClosed ? String(body.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines) : body)
            let node = XNode(name: name, attributes: attributes)
            stack[stack.count - 1].addChild(node)
            if !isClosed { stack.append(node) }
        }
        guard stack.count == 1 else { throw XMLTreeParseError.malformed }
        return root
    }
}

private func parseTag(_ content: String) -> (name: String, attributes: [String: String]) {
    guard let space = content.firstIndex(where: { $0.isWhitespace }) else { return (content, [:]) }
    var result: [String: String] = [:]
    var remaining = content[content.index(after: space)...]
    while let equals = remaining.firstIndex(of: "=") {
        let key = remaining[..<equals].trimmingCharacters(in: .whitespacesAndNewlines)
        remaining = remaining[remaining.index(after: equals)...]
        guard let quoteStart = remaining.firstIndex(where: { $0 == "\"" || $0 == "'" }) else { break }
        let valueStart = remaining.index(after: quoteStart)
        guard let quoteEnd = remaining[valueStart...].firstIndex(of: remaining[quoteStart]) else { break }
        if !key.isEmpty { result[key] = decodeXmlEntities(String(remaining[valueStart..<quoteEnd])) }
        remaining = remaining[remaining.index(after: quoteEnd)...]
    }
    return (String(content[..<space]), result)
}

func parseRational(_ text: String) -> Money? {
    let parts = text.split(separator: "/", omittingEmptySubsequences: false)
    guard parts.count == 2, let num = Int64(parts[0]), let denom = Int64(parts[1]) else { return nil }
    return try? Money(num: num, denom: denom)
}

/// Reads one transaction straight from its bytes, without building a tree. It must
/// find exactly what `XMLBookDocument.transactionRow` finds in the tree; anything
/// out of the ordinary is left to that one.
private struct TransactionScanner {
    private enum Place {
        case other
        case transaction, id, currency, number, description, datePosted, date, splits, slots
        case slot, key, value
        case split, splitId, account, splitValue, quantity, lot, memo, state, reconcileDate, reconcileDay, splitSlots
        case splitSlot, splitKey, splitSlotValue
    }

    private struct Open {
        let place: Place
        let name: Range<Int>
        /// Where the text begins.
        let start: Int
        var hasChild = false
    }

    private struct Split {
        var id: Guid?, account: Guid?, value: Money?, quantity: Money?
        var memo: String?, state: String?, reconcileDate: String?, former: Money?, lot: Guid?
        var hasFormer = false, hasSlots = false, hasId = false, hasAccount = false, hasValue = false, hasQuantity = false
        var hasReconcileDate = false
    }

    private var stack: [Open] = []

    /// Nil when it is unusual or broken.
    mutating func scan(_ bytes: Bytes, at start: Int) -> (XMLBookDocument.TransactionRow, end: Int)? {
        stack.removeAll(keepingCapacity: true)
        var guid: Guid?, date: String?, description: String?, number: String?
        var hasCurrency = false, hasDatePosted = false, hasSplits = false, hasSlots = false
        var splits: [XMLBookDocument.SplitRow] = []
        var lots: [Guid: Money] = [:]
        var split = Split()
        var slots: [(key: String, value: String?)] = []
        var key: String?, value: String?
        var at = start

        while let open = bytes.index(of: UInt8(ascii: "<"), from: at), open + 1 < bytes.count {
            if bytes[open + 1] == UInt8(ascii: "/") {
                guard let end = bytes.index(of: UInt8(ascii: ">"), from: open), let node = stack.popLast(),
                      end - open - 2 == node.name.count,
                      memcmp(bytes.baseAddress! + open + 2, bytes.baseAddress! + node.name.lowerBound, node.name.count) == 0
                else { return nil }
                at = end + 1
                let text = node.start..<(node.hasChild ? node.start : open)
                switch node.place {
                case .id: if guid == nil { guid = Self.guid(bytes, text) }
                case .description: if description == nil { description = Self.text(bytes, text) }
                case .number: if number == nil { number = Self.text(bytes, text) }
                case .date: if date == nil { date = Self.day(bytes, text) }
                case .key: if key == nil { key = Self.text(bytes, text) }
                case .value: if value == nil { value = Self.text(bytes, text) }
                case .slot:
                    slots.append((key ?? "", value))
                    (key, value) = (nil, nil)
                case .splitId: if !split.hasId { (split.id, split.hasId) = (Self.guid(bytes, text), true) }
                case .account: if !split.hasAccount { (split.account, split.hasAccount) = (Self.guid(bytes, text), true) }
                case .splitValue: if !split.hasValue { (split.value, split.hasValue) = (Self.money(bytes, text), true) }
                case .quantity: if !split.hasQuantity { (split.quantity, split.hasQuantity) = (Self.money(bytes, text), true) }
                case .lot: if split.lot == nil { split.lot = Self.guid(bytes, text) }
                case .memo: if split.memo == nil { split.memo = Self.text(bytes, text) }
                case .state: if split.state == nil { split.state = Self.text(bytes, text) }
                case .reconcileDay: if split.reconcileDate == nil { split.reconcileDate = Self.text(bytes, text) }
                case .splitKey: if key == nil { key = Self.text(bytes, text) }
                case .splitSlotValue: if value == nil { value = Self.text(bytes, text) }
                case .splitSlot:
                    if key == "void-former-value", !split.hasFormer {
                        (split.former, split.hasFormer) = (value.flatMap(parseRational), true)
                    }
                    (key, value) = (nil, nil)
                case .split:
                    if let account = split.account, let value = split.value {
                        splits.append(.init(
                            accountGuid: account, value: value, guid: split.id, memo: split.memo ?? "",
                            reconcileState: split.state.flatMap { $0.isEmpty ? nil : $0 } ?? "n",
                            reconcileDate: split.reconcileDate, voidFormerValue: split.former, quantity: split.quantity))
                        if let lot = split.lot { lots[lot] = (try? Money.add(lots[lot] ?? .zero, split.quantity ?? value)) ?? split.quantity ?? value }
                    }
                case .transaction:
                    guard let guid, let description, hasCurrency, hasSplits else { return nil }
                    func slot(_ key: String) -> String? { slots.first { $0.key == key }?.value }
                    let closing = slot("book_closing")
                    let row = XMLBookDocument.TransactionRow(
                        guid: guid, date: date ?? "", description: description, splits: splits,
                        docLink: slot("assoc_uri"), voided: slot("void-time") != nil, voidReason: slot("void-reason"),
                        voidTime: slot("void-time"), simplefinId: slot(XMLBookDocument.simplefinIdSlotKey),
                        isClosing: closing != nil && closing != "0" && closing != "false", lots: lots, number: number ?? "",
                        notes: slot("notes") ?? "")
                    return (row, at)
                default: break
                }
                continue
            }

            guard let end = bytes.tagEnd(from: open + 1) else { return nil }
            var nameEnd = open + 1
            while nameEnd < end, !isSpace(bytes[nameEnd]), bytes[nameEnd] != UInt8(ascii: "/") { nameEnd += 1 }
            let name = open + 1..<nameEnd
            // Comments and the like, and names with nothing in them.
            guard !name.isEmpty, bytes[name.lowerBound] != UInt8(ascii: "!"), bytes[name.lowerBound] != UInt8(ascii: "?")
            else { return nil }
            let place = stack.last.map { Self.place(of: bytes, name, in: $0.place) }
                ?? (bytes.starts(with: "gnc:transaction", at: name.lowerBound) && name.count == 15 ? .transaction : nil)
            guard let place else { return nil }
            // The tree looks into the first of these only.
            switch place {
            case .currency: hasCurrency = true
            case .datePosted: if hasDatePosted { return nil } else { hasDatePosted = true }
            case .splits: if hasSplits { return nil } else { hasSplits = true }
            case .slots: if hasSlots { return nil } else { hasSlots = true }
            case .split: split = Split()
            case .splitSlots: if split.hasSlots { return nil } else { split.hasSlots = true }
            case .reconcileDate: if split.hasReconcileDate { return nil } else { split.hasReconcileDate = true }
            default: break
            }
            if !stack.isEmpty { stack[stack.count - 1].hasChild = true }
            at = end + 1
            if bytes[end - 1] == UInt8(ascii: "/") {
                // Empty, so there is only something to note for texts.
                switch place {
                case .description: if description == nil { description = "" }
                case .number: if number == nil { number = "" }
                case .date: if date == nil { date = "" }
                case .key, .splitKey: if key == nil { key = "" }
                case .value, .splitSlotValue: if value == nil { value = "" }
                case .memo: if split.memo == nil { split.memo = "" }
                case .state: if split.state == nil { split.state = "" }
                case .reconcileDay: if split.reconcileDate == nil { split.reconcileDate = "" }
                case .other, .slots, .splitSlots, .datePosted, .reconcileDate, .splits: break
                default: return nil
                }
            } else {
                stack.append(Open(place: place, name: name, start: at))
            }
        }
        return nil
    }

    private static func place(of bytes: Bytes, _ name: Range<Int>, in parent: Place) -> Place {
        var start = name.upperBound
        while start > name.lowerBound, bytes[start - 1] != UInt8(ascii: ":") { start -= 1 }
        let count = name.upperBound - start
        func isNamed(_ text: StaticString) -> Bool {
            text.utf8CodeUnitCount == count && memcmp(bytes.baseAddress! + start, text.utf8Start, count) == 0
        }
        switch parent {
        case .transaction:
            if isNamed("id") { return .id }
            if isNamed("currency") { return .currency }
            if isNamed("description") { return .description }
            if isNamed("num") { return .number }
            if isNamed("date-posted") { return .datePosted }
            if isNamed("splits") { return .splits }
            if isNamed("slots") { return .slots }
        case .datePosted: if isNamed("date") { return .date }
        case .splits: if isNamed("split") { return .split }
        case .slots: if isNamed("slot") { return .slot }
        case .slot:
            if isNamed("key") { return .key }
            if isNamed("value") { return .value }
        case .split:
            if isNamed("id") { return .splitId }
            if isNamed("account") { return .account }
            if isNamed("value") { return .splitValue }
            if isNamed("quantity") { return .quantity }
            if isNamed("reconciled-state") { return .state }
            if isNamed("memo") { return .memo }
            if isNamed("lot") { return .lot }
            if isNamed("reconcile-date") { return .reconcileDate }
            if isNamed("slots") { return .splitSlots }
        case .reconcileDate: if isNamed("date") { return .reconcileDay }
        case .splitSlots: if isNamed("slot") { return .splitSlot }
        case .splitSlot:
            if isNamed("key") { return .splitKey }
            if isNamed("value") { return .splitSlotValue }
        default: break
        }
        return .other
    }

    private static func text(_ bytes: Bytes, _ range: Range<Int>) -> String {
        guard let first = range.first, let last = range.last else { return "" }
        let text = bytes.string(range)
        let isPlain = (33...126).contains(bytes[first]) && (33...126).contains(bytes[last])
            && memchr(bytes.baseAddress! + first, 38, range.count) == nil
        return isPlain ? text : decodeXmlEntities(text).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func day(_ bytes: Bytes, _ range: Range<Int>) -> String {
        if range.count >= 10, (48...57).contains(bytes[range.lowerBound]),
           bytes[range.lowerBound..<range.lowerBound + 10].allSatisfy({ (33...126).contains($0) && $0 != 38 }) {
            return bytes.string(range.lowerBound..<range.lowerBound + 10)
        }
        return String(text(bytes, range).prefix(10))
    }

    private static func guid(_ bytes: Bytes, _ range: Range<Int>) -> Guid? {
        Guid(utf8: UnsafeBufferPointer(rebasing: bytes[range])) ?? Guid(text(bytes, range))
    }

    private static func money(_ bytes: Bytes, _ range: Range<Int>) -> Money? {
        var numbers: (Int64, Int64) = (0, 0)
        var isNegative = false, isBelow = false, digits = 0
        for index in range {
            let byte = bytes[index]
            if (48...57).contains(byte), digits < 18 {
                digits += 1
                if isBelow { numbers.1 = numbers.1 * 10 + Int64(byte - 48) } else { numbers.0 = numbers.0 * 10 + Int64(byte - 48) }
            } else if byte == UInt8(ascii: "-"), index == range.lowerBound {
                isNegative = true
            } else if byte == UInt8(ascii: "/"), digits > 0, !isBelow {
                (isBelow, digits) = (true, 0)
            } else {
                return parseRational(text(bytes, range))
            }
        }
        guard isBelow, digits > 0 else { return parseRational(text(bytes, range)) }
        return try? Money(num: isNegative ? -numbers.0 : numbers.0, denom: numbers.1)
    }
}
