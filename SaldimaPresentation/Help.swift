// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// The help of the app, read from one file for each language. The first lines of `Help-en.txt` say how it is written.
public struct HelpBook: Sendable {
    /// A line of text, in parts. The words of a button stand out.
    public struct Line: Hashable, Sendable {
        public struct Part: Hashable, Sendable {
            public let text: String
            public let isButton: Bool
        }

        public let parts: [Part]
        public var text: String { parts.map(\.text).joined() }

        /// `{{Words}}` become those that the button has in the language of the app.
        init(_ written: some StringProtocol) {
            var parts: [Part] = [], rest = written[...]
            while let start = rest.range(of: "{{"), let end = rest.range(of: "}}", range: start.upperBound..<rest.endIndex) {
                if start.lowerBound > rest.startIndex { parts.append(Part(text: String(rest[..<start.lowerBound]), isButton: false)) }
                let button = say(Phrase(stringLiteral: String(rest[start.upperBound..<end.lowerBound])))
                // "Tap Split…." has a dot too many.
                parts.append(Part(text: button.hasSuffix("\u{2026}") ? button.dropLast().trimmingCharacters(in: .whitespaces) : button, isButton: true))
                rest = rest[end.upperBound...]
            }
            if !rest.isEmpty { parts.append(Part(text: String(rest), isButton: false)) }
            self.parts = parts
        }
    }

    public enum Block: Hashable, Sendable {
        case text(Line), steps([Line]), points([Line]), tip(Line)

        var lines: [Line] {
            switch self {
            case .text(let line), .tip(let line): [line]
            case .steps(let lines), .points(let lines): lines
            }
        }
    }

    public struct Page: Identifiable, Hashable, Sendable {
        public let id: String
        public let title: String
        /// What it is about, to open it from here.
        public let feature: Feature?
        public fileprivate(set) var blocks: [Block] = []
        /// Other words that somebody may look for. Never shown.
        fileprivate(set) var otherWords = ""
        fileprivate(set) var related: [String] = []
    }

    public struct Group: Identifiable, Sendable {
        public let title: String
        public fileprivate(set) var pages: [Page] = []

        public var id: String { title }
    }

    public private(set) var groups: [Group] = []
    public var pages: [Page] { groups.flatMap(\.pages) }

    public init() {}

    public init(_ text: String) {
        for line in text.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) where !line.isEmpty && !line.hasPrefix("%") {
            if line.hasPrefix("# ") {
                groups.append(Group(title: String(line.dropFirst(2))))
            } else if line.hasPrefix("## ") {
                let parts = line.dropFirst(3).split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                guard parts.count > 1, !groups.isEmpty else { continue }
                groups[groups.count - 1].pages.append(Page(id: parts[0], title: parts[1], feature: parts.count > 2 ? Feature(rawValue: parts[2]) : nil))
            } else if let group = groups.indices.last, let page = groups[group].pages.indices.last {
                Self.add(line, to: &groups[group].pages[page])
            }
        }
    }

    private static func add(_ line: String, to page: inout Page) {
        if line.hasPrefix("? ") {
            page.otherWords = String(line.dropFirst(2))
        } else if line.hasPrefix("@ ") {
            page.related = line.dropFirst(2).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        } else if line.hasPrefix("> ") {
            page.blocks.append(.tip(Line(line.dropFirst(2))))
        } else if line.hasPrefix("- ") {
            let new = Line(line.dropFirst(2))
            if case .points(let lines) = page.blocks.last { page.blocks[page.blocks.count - 1] = .points(lines + [new]) } else { page.blocks.append(.points([new])) }
        } else if let dot = line.range(of: ". "), !line[..<dot.lowerBound].isEmpty, line[..<dot.lowerBound].allSatisfy(\.isASCII), Int(line[..<dot.lowerBound]) != nil {
            let new = Line(line[dot.upperBound...])
            if case .steps(let lines) = page.blocks.last { page.blocks[page.blocks.count - 1] = .steps(lines + [new]) } else { page.blocks.append(.steps([new])) }
        } else {
            page.blocks.append(.text(Line(line)))
        }
    }

    public func page(_ id: String) -> Page? { pages.first { $0.id == id } }
    public func related(to page: Page) -> [Page] { page.related.compactMap(self.page) }

    // MARK: Looking for something

    /// The pages about it, the best first. Whoever types a whole question gets those that have most of its words.
    public func pages(about typed: String) -> [Page] {
        let words = Set(Self.plain(typed).split { !$0.isLetter && !$0.isNumber }.map(String.init))
        guard !words.isEmpty else { return [] }
        // In "How do I pay a loan?" only two words say anything. That holds only for longer questions.
        let telling = words.count > 2 ? words.filter { $0.count > 3 || !$0.allSatisfy(\.isASCII) } : words
        guard !telling.isEmpty else { return [] }
        let found = pages.enumerated().compactMap { place, page -> (page: Page, words: Int, worth: Int, place: Int)? in
            let title = Self.plain(page.title), other = Self.plain(page.otherWords)
            let body = Self.plain(page.blocks.flatMap(\.lines).map(\.text).joined(separator: " "))
            var (count, worth, isAbout) = (0, 0, false)
            for word in telling {
                let value = (Self.begins(word, in: title) ? 6 : 0) + (Self.begins(word, in: other) ? 4 : 0) + (Self.begins(word, in: body) ? 1 : 0)
                if value > 0 { count += 1 }
                if value > 1 { isAbout = true }
                worth += value
            }
            let isEnough = count == telling.count || telling.count > 2 && isAbout && count * 2 > telling.count
            return isEnough ? (page, count, worth, place) : nil
        }
        return found.sorted { ($1.words, $1.worth, $0.place) < ($0.words, $0.worth, $1.place) }.map(\.page)
    }

    /// "pay" is in "payment" and not in "repay". Languages without spaces have no beginnings of words.
    private static func begins(_ word: String, in text: String) -> Bool {
        guard word.allSatisfy({ $0.unicodeScalars.allSatisfy { $0.value < 0x0E00 } }) else { return text.contains(word) }
        var rest = text[...]
        while let found = rest.range(of: word) {
            if found.lowerBound == text.startIndex { return true }
            let before = text[text.index(before: found.lowerBound)]
            if !before.isLetter && !before.isNumber { return true }
            rest = rest[found.upperBound...]
        }
        return false
    }

    private static func plain(_ text: String) -> String { text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
}
