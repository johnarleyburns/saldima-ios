// SPDX-License-Identifier: AGPL-3.0-only
import Testing

import SaldimaCore

@Suite("Scheme files")
struct SchemeTests {
    @Test("what is written there is read, and written as it was", arguments: [
        "(a \"b \\\"c\\\"\" #t -1.5 1/3)", "'(relative . today)", "'all", "(let ((x '())) x)", "(a b . c)", "\"Grüße\"", "...", "1+",
    ])
    func same(_ text: String) throws {
        let found = try SchemeValue.read(text)
        #expect(found.count == 1)
        let again = try SchemeValue.read(found[0].written)
        #expect(again == found)
    }

    @Test("comments, forms of quoting, and lists with a point")
    func forms() throws {
        #expect(try SchemeValue.read("; no\n#| nor #| this |# |# (a ; b\n c)") == [.list([.symbol("a"), .symbol("c")])])
        #expect(try SchemeValue.read("(a . (b c))") == [.list([.symbol("a"), .symbol("b"), .symbol("c")])])
        #expect(try SchemeValue.read("(a . 5)") == [.pair(.symbol("a"), .number("5"))])
        #expect(try SchemeValue.read("'x")[0].plain == .symbol("x") && SchemeValue.read("").isEmpty)
        #expect(try SchemeValue.read("#true #false - -a") == [.bool(true), .bool(false), .symbol("-"), .symbol("-a")])
    }

    @Test("a broken file is refused", arguments: ["(a", ")", "\"a", "(a . )", "(a . b c)", "#| a", "'", String(repeating: "(", count: 5000)])
    func broken(_ text: String) { #expect(throws: SchemeValue.Trouble.self) { try SchemeValue.read(text) } }
}
