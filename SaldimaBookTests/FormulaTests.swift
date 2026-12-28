// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore

/// What GnuCash 5.16 made of formulas, and of the plans in `formula-desktop.gnucash`, from scripts/formula-answers.py.
@Suite("Formulas in scheduled transactions")
struct FormulaTests {
    private struct Answers: Decodable {
        struct One: Decodable {
            let text: String
            let `is`: [Int64]?
        }

        struct Asked: Decodable {
            let plan: String
            let day: String
            let count: Int
            let asks: [String]
            let isPostponed: Bool
        }

        struct Entered: Decodable {
            struct Side: Decodable, Equatable, Comparable {
                let account: String
                let num, denom: Int64

                init(account: String, num: Int64, denom: Int64) { (self.account, self.num, self.denom) = (account, num, denom) }

                init(from decoder: any Decoder) throws {
                    var values = try decoder.unkeyedContainer()
                    (account, num, denom) = (try values.decode(String.self), try values.decode(Int64.self), try values.decode(Int64.self))
                }

                static func < (one: Side, other: Side) -> Bool { (one.account, one.num) < (other.account, other.num) }
            }

            let plan: String
            let day: String
            let sides: [Side]
        }

        let letters: [String: [Int64]]
        let formulas: [One]
        let values: [String: [Int64]]
        let asked: [Asked]
        let entered: [Entered]
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    private func answers() throws -> Answers {
        try JSONDecoder().decode(Answers.self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/formulas.json")))
    }

    @Test("each formula comes to what GnuCash says")
    func values() throws {
        let answers = try answers()
        #expect(answers.formulas.count > 800)
        let letters = answers.letters.mapValues { ReportBook.Ratio(num: Int128($0[0]), denom: Int128($0[1])) }
        for one in answers.formulas {
            let mine: ReportBook.Ratio?
            do {
                mine = try Formula(one.text).value(letters)
            } catch FormulaError.unknown {
                // GnuCash takes zero here, and asks before it comes to this.
                #expect(one.is == [0, 1] || one.text == "a+A", "\(one.text)")
                continue
            } catch {
                mine = nil
            }
            // GnuCash forgets half of it when a bracket is missing.
            let isOpen = one.text.count { $0 == "(" } != one.text.count { $0 == ")" }
            let right = isOpen ? nil : one.is.map { ReportBook.Ratio(num: Int128($0[0]), denom: Int128($0[1])) }
            #expect(mine == right, "\(one.text)")
        }
    }

    @Test("a comma may stand before the cents")
    func commas() throws {
        func cents(_ text: String, _ hasDecimalComma: Bool) throws -> String { try Formula(text, hasDecimalComma: hasDecimalComma).value([:]).money(cents: 100).formatted(fraction: 100) }
        for (text, american, german) in [
            ("1,234.50", "1234.50", "1234.50"), ("1.234,50", "1234.50", "1234.50"), ("1,234", "1234.00", "1.23"), ("1.234", "1.23", "1234.00"),
            ("25,50 * 2", "51.00", "51.00"), ("25.50 * 2", "51.00", "51.00"), ("1.234.567", "1234567.00", "1234567.00"), ("1,234,567", "1234567.00", "1234567.00"),
        ] {
            #expect(try cents(text, false) == american, "\(text)")
            #expect(try cents(text, true) == german, "\(text)")
        }
    }
}
