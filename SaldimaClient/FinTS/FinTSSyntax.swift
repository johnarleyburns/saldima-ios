// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// One segment of a FinTS 3.0 message, such as "HKIDN:3:2+280:12345678+user+0+1'".
/// Written from the public specification of the Deutsche Kreditwirtschaft (fints.org, "Formals").
package struct FinTSSegment: Equatable, Sendable {
    /// Text in ISO 8859-1, or bytes that were counted.
    package struct Element: Equatable, Sendable, ExpressibleByStringLiteral {
        package let bytes: Data
        package let isBinary: Bool

        package init(_ text: String) { (bytes, isBinary) = (text.data(using: .isoLatin1, allowLossyConversion: true) ?? Data(), false) }
        package init(stringLiteral text: String) { self.init(text) }
        package init(binary bytes: Data) { (self.bytes, isBinary) = (bytes, true) }

        package var text: String { String(data: bytes, encoding: .isoLatin1) ?? "" }
    }

    package let type: String
    package var number: Int
    package let version: Int
    /// The segment of ours that this answers.
    package var reference: Int?
    package var groups: [[Element]]

    package init(_ type: String, _ version: Int, _ groups: [[Element]] = [], number: Int = 0, reference: Int? = nil) {
        (self.type, self.version, self.groups, self.number, self.reference) = (type, version, groups, number, reference)
    }

    /// Empty when there is none.
    package func text(_ group: Int, _ element: Int = 0) -> String { self[group, element]?.text ?? "" }

    package subscript(group: Int, element: Int) -> Element? {
        groups.indices.contains(group) && groups[group].indices.contains(element) ? groups[group][element] : nil
    }

    // MARK: Writing

    private static let special = Set("?+:'@".utf8)

    package var data: Data {
        var out = Data("\(type):\(number):\(version)".utf8)
        if let reference { out += Data(":\(reference)".utf8) }
        for group in Self.trimmed(groups) {
            out.append(UInt8(ascii: "+"))
            for (index, element) in Self.trimmed(group).enumerated() {
                if index > 0 { out.append(UInt8(ascii: ":")) }
                if element.isBinary {
                    out += Data("@\(element.bytes.count)@".utf8) + element.bytes
                } else {
                    for byte in element.bytes {
                        if Self.special.contains(byte) { out.append(UInt8(ascii: "?")) }
                        out.append(byte)
                    }
                }
            }
        }
        out.append(UInt8(ascii: "'"))
        return out
    }

    /// Nothing at the end is left out, separators and all.
    private static func trimmed(_ group: [Element]) -> ArraySlice<Element> {
        group[..<(group.lastIndex { $0.isBinary || !$0.bytes.isEmpty }.map { $0 + 1 } ?? 0)]
    }

    private static func trimmed(_ groups: [[Element]]) -> ArraySlice<[Element]> {
        groups[..<(groups.lastIndex { !trimmed($0).isEmpty }.map { $0 + 1 } ?? 0)]
    }

    // MARK: Reading

    package struct Broken: Error, Equatable {}

    /// All segments of a message, one after the other.
    package static func read(_ data: Data) throws -> [FinTSSegment] {
        let bytes = [UInt8](data)
        var segments: [FinTSSegment] = [], groups: [[Element]] = [], group: [Element] = [], text = Data(), binary: Data?, at = 0
        func close() {
            group.append(binary.map(Element.init(binary:)) ?? Element(String(data: text, encoding: .isoLatin1) ?? ""))
            (text, binary) = (Data(), nil)
        }
        while at < bytes.count {
            let byte = bytes[at]
            at += 1
            switch byte {
            case UInt8(ascii: "?"):
                guard at < bytes.count else { throw Broken() }
                text.append(bytes[at])
                at += 1
            case UInt8(ascii: "@") where text.isEmpty && binary == nil:
                guard let end = bytes[at...].firstIndex(of: UInt8(ascii: "@")), let count = Int(String(decoding: bytes[at..<end], as: UTF8.self)),
                      count >= 0, count <= bytes.count - end - 1 else { throw Broken() }
                binary = Data(bytes[(end + 1)..<(end + 1 + count)])
                at = end + 1 + count
            case UInt8(ascii: ":"): close()
            case UInt8(ascii: "+"):
                close()
                groups.append(group)
                group = []
            case UInt8(ascii: "'"):
                close()
                groups.append(group)
                let head = groups.removeFirst().map(\.text)
                guard head.count >= 3, let number = Int(head[1]), let version = Int(head[2]) else { throw Broken() }
                segments.append(FinTSSegment(head[0], version, groups, number: number, reference: head.count > 3 ? Int(head[3]) : nil))
                (groups, group) = ([], [])
            // Some servers put a line between two segments.
            case 13, 10: if !(groups.isEmpty && group.isEmpty && text.isEmpty) { text.append(byte) }
            default: text.append(byte)
            }
        }
        guard groups.isEmpty, group.isEmpty, text.isEmpty, binary == nil else { throw Broken() }
        return segments
    }
}
