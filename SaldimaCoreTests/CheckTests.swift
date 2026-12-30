// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaCore

@Suite("Printing checks")
struct CheckTests {
    /// As GnuCash 5.16 writes them, but for its "zero", which it does not begin with a capital.
    @Test("amounts in words", arguments: [
        (0, 100, "Zero and 00/100"), (7, 100, "Zero and 07/100"), (100, 100, "One and 00/100"), (123_456, 100, "One Thousand Two Hundred Thirty Four and 56/100"),
        (100_001, 100, "One Thousand and 01/100"), (1_999_999, 100, "Nineteen Thousand Nine Hundred Ninety Nine and 99/100"), (11_000, 100, "One Hundred Ten and 00/100"),
        (1_234_567_890, 100, "Twelve Million Three Hundred Forty Five Thousand Six Hundred Seventy Eight and 90/100"), (-4_550, 100, "Forty Five and 50/100"),
        (1_010_101, 100, "Ten Thousand One Hundred One and 01/100"), (5, 2, "Two and 50/100"),
    ] as [(Int64, Int64, String)])
    func words(_ num: Int64, _ denom: Int64, _ text: String) throws {
        #expect(AmountInWords.text(try Money(num: num, denom: denom)) == text)
    }

    @Test("other currencies and languages")
    func more() throws {
        #expect(AmountInWords.text(try Money(num: 1200, denom: 1), coins: 1) == "One Thousand Two Hundred")
        #expect(AmountInWords.text(try Money(num: 1_250, denom: 1000), coins: 1000) == "One and 250/1000")
        #expect(AmountInWords.text(try Money(num: 2_150, denom: 100), language: "fr") == "Vingt-et-un 50/100")
    }

    private struct Answer: Decodable {
        struct Text: Decodable { let text: String, start: Double, end: Double, bottom: Double }
        let layout: String, place: Int, texts: [Text]
    }

    private static let texts = CheckTexts(lines: [
        .payee: ["Juniper Supply Company"], .date: ["02/03/26"], .amount: ["1,234.56"], .words: ["One Thousand Two Hundred Thirty Four and 56/100"], .notes: ["Their invoice 77"],
        .memo: ["For the office"], .number: ["1042"], .address: ["Juniper Supply Company", "12 Mill Road", "Suite 4", "Austin TX 78701", "USA"],
        .splitAccounts: ["Expenses:Office", "Expenses:Meals"], .splitAmounts: ["$1,200.50", "$34.06"], .splitMemos: ["Paper", "Snacks"],
    ])

    /// Its sheets were measured, so this is where it really prints.
    @Test("everything is where GnuCash prints it")
    func places() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/answers/checks.json")
        let answers = try JSONDecoder().decode([Answer].self, from: Data(contentsOf: url))
        #expect(Set(answers.map(\.layout)) == Set(CheckLayout.usual.map(\.id)))
        for answer in answers {
            let layout = try #require(CheckLayout.usual.first { $0.id == answer.layout }), sheets = layout.sheets([Self.texts], from: answer.place)
            #expect(sheets.count == 1)
            var found: [String] = [], left = answer.texts
            for text in sheets[0] {
                for (index, line) in text.lines.enumerated() {
                    // GnuCash's lines are 1.164 times as high as its letters.
                    let bottom = text.y - Double(text.lines.count - 1 - index) * text.size * 1.164
                    // On a sheet that goes in sideways, to the right is up.
                    let start = layout.rotation == 270 ? text.x - layout.moveY : text.x
                    let place = left.firstIndex {
                        guard $0.text == line, abs($0.bottom - bottom) <= 1 else { return false }
                        return text.alignment == .right ? abs($0.end - (text.x + (text.width ?? 0))) <= 1 : abs($0.start - start) <= 1
                    }
                    // What is below the paper was not measured.
                    if let place { left.remove(at: place) } else if bottom < 842 { found.append("\(line) at \(text.x), \(bottom)") }
                }
            }
            #expect(found.isEmpty && left.isEmpty, "\(answer.layout) \(answer.place): \(found) \(left)")
        }
    }

    @Test("several checks fill a sheet from the chosen place")
    func several() throws {
        let letter = CheckLayout.usual[0], one = Self.texts
        #expect(letter.perSheet == 3 && letter.hasAddress)
        let sheets = letter.sheets([one, one, one], from: 1)
        #expect(sheets.map(\.count) == [12, 6] && sheets[0].first?.y == 106 + 252 && sheets[1].first?.y == 106)
        #expect(letter.sheets([one], from: 9)[0].first?.y == 610)
        let single = try #require(CheckLayout.usual.first { $0.id == "wallet" })
        #expect(single.sheets([one, one], from: 2).count == 2 && letter.sheets([]).isEmpty)
        // What a check does not have is not printed.
        #expect(letter.sheets([CheckTexts(lines: [.payee: ["Acme"], .notes: [""]])])[0].map(\.lines) == [["Acme"]])
    }

    @Test("files of GnuCash are read and written")
    func files() throws {
        let text = """
            # A comment
            [Top]
            Guid = 67b144d1
            Title = Mine\\; and yours
            Font = sans bold 14
            Rotation = 90.0
            Translation = 0.0;4.5
            Show_Grid = false
            Blocking_Chars = true

            [Check Positions]
            Height = 200
            Names = Up;Down\\;low;

            [Check Items]
            Type_1 = PAYEE
            Coords_1 = 100.5;67.0
            Type_2 = PICTURE
            Coords_2 = 1;2
            Type_3 = TEXT
            Coords_3 = 10;20;30;40
            Text_3 = Void\\nafter
            Align_3 = Center
            Font_3 = serif 8
            Blocking_Chars_3 = false
            Type_4 = DATE
            Coords_4 = 5;6
            DateFormat_4 = true
            Type_6 = MEMO
            Coords_6 = 1;1
            """
        let layout = try CheckLayout.read(text)
        #expect(layout.title == "Mine; and yours" && layout.size == 14 && layout.rotation == 90 && layout.moveY == 4.5 && layout.height == 200 && layout.places == ["Up", "Down;low"] && layout.hasStars)
        #expect(layout.items == [
            .init(.payee, 100.5, 67), .init(.text, 10, 20, width: 30, height: 40, alignment: .center, size: 8, text: "Void\nafter", hasStars: false), .init(.date, 5, 6, tellsFormat: true)])
        #expect(try CheckLayout.read(layout.file) == layout)
        for usual in CheckLayout.usual { #expect(try CheckLayout.read(usual.file) == usual) }
        let texts = CheckTexts(lines: [.payee: ["Acme"], .date: ["1/2/26"]], dateFormat: "MDY"), printed = layout.sheets([texts])[0]
        #expect(printed.map(\.lines) == [["***Acme***"], ["Void", "after"], ["***1/2/26***"]] && printed.map(\.below) == [nil, nil, "MDY"])
        for wrong in ["", "Hello", "[Top]\nGuid = 1\nTitle = x\n[Check Items]\n"] { #expect(throws: CheckLayout.NotALayout.self) { try CheckLayout.read(wrong) } }
    }
}
