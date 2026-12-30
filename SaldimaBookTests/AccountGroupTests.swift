// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore
import SaldimaTestKit

/// What GnuCash 5.16 did with the same book.
@Suite("Accounts inside another")
struct AccountGroupTests {
    private let store: BookStore
    private let url: URL

    init() throws {
        let book = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/reports-desktop.gnucash")
        url = FileManager.default.temporaryDirectory.appendingPathComponent("inside-\(UUID().uuidString).gnucash")
        try FileManager.default.copyItem(at: book, to: url)
        store = try BookStore(url: url)
    }

    private func all() async throws -> [String: Account] {
        func flat(_ accounts: [Account]) -> [Account] { accounts.flatMap { [$0] + flat($0.children) } }
        return Dictionary(flat(try await store.accounts()).map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
    }

    @Test("numbers go by number, kind and name, and stay out of what is further down")
    func numbers() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        var accounts = try await all()
        let assets = try #require(accounts["Assets"]?.guid), equity = try #require(accounts["Equity"]?.guid)
        try await store.numberAccounts(inside: assets, prefix: "1", interval: 10, digits: 3)
        try await store.numberAccounts(inside: equity, prefix: "", interval: 10, digits: 1)
        accounts = try await all()
        #expect(["Current", "Empty", "Bank", "Assets"].map { accounts[$0]?.code } == ["1-010", "1-020", "", ""])
        #expect(["Drawings", "Opening", "Retained"].map { accounts[$0]?.code } == ["10", "20", "30"])

        for (name, code) in [("Opening", "9"), ("Retained", "10"), ("Drawings", "a")] {
            let one = try #require(accounts[name])
            _ = try await store.saveAccount(
                one.guid, as: AccountDraft(name: name, type: .equity, parentGuid: equity, code: code), unit: nil, notes: "", ids: SeededIDGenerator(start: 1))
        }
        try await store.numberAccounts(inside: equity, prefix: "", interval: 10, digits: 3)
        accounts = try await all()
        #expect(["Retained", "Opening", "Drawings"].map { accounts[$0]?.code } == ["010", "020", "030"])
    }

    @Test("colors and switches go all the way down")
    func passesOn() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        var accounts = try await all()
        let current = try #require(accounts["Current"]?.guid), expenses = try #require(accounts["Expenses"]?.guid), gas = try #require(accounts["Gas"]?.guid)
        try await store.passOn(.init(isGroup: true, isHidden: true), from: current)
        accounts = try await all()
        #expect(["Current", "Bank", "Savings", "Deep", "Cash"].allSatisfy { accounts[$0]?.hidden == true && accounts[$0]?.placeholder == true })
        #expect(accounts["Empty"]?.hidden == false && accounts["Empty"]?.placeholder == false)

        let red = AccountColor(red: 224, green: 27, blue: 36), blue = AccountColor(red: 53, green: 132, blue: 228)
        try await store.passOn(.init(color: .given(red)), from: gas)
        try await store.passOn(.init(color: .given(blue)), from: expenses)
        var colors = try await store.accountColors()
        #expect(colors[gas] == red && colors[expenses] == blue && colors.count == 5)
        try await store.passOn(.init(color: .removed), from: expenses)
        #expect(try await store.accountColors() == colors)
        await store.close()
        let again = try BookStore(url: url)
        colors = try await again.accountColors()
        #expect(colors.count == 5)
        #expect(try String(decoding: Data(contentsOf: url), as: UTF8.self).contains("<slot:value type=\"string\">rgb(224,27,36)</slot:value>") || Data(contentsOf: url).prefix(2) == Data([0x1f, 0x8b]))
        try await again.passOn(.init(color: .removed, replacesColors: true, isGroup: false), from: expenses)
        #expect(try await again.accountColors().isEmpty)
        #expect(try await again.details(ofAccount: expenses).account.placeholder == false)
        await again.close()
    }

    @Test("colors are read as GnuCash has written them over the years")
    func colors() {
        let red = AccountColor(red: 237, green: 54, blue: 54)
        #expect(["rgb(237,54,54)", "rgba(237, 54, 54, 0.5)", "#ed3636", "#eded36363636"].map(AccountColor.init) == [red, red, red, red])
        #expect(AccountColor("#f00") == AccountColor(red: 255, green: 0, blue: 0))
        #expect(["Not Set", "", "#12345", "rgb(1,2)", "rgb(1,2,300)", "#zzzzzz"].allSatisfy { AccountColor($0) == nil })
        #expect(AccountColor(redPart: 1.2, greenPart: 0.5, bluePart: -1) == AccountColor(red: 255, green: 128, blue: 0))
        #expect(red.text == "rgb(237,54,54)")
    }

    @Test("a number is never too narrow for the last one")
    func widths() {
        #expect(AccountNumbering(prefix: "", interval: 10, digits: 1, count: 100).number(0) == "0010")
        #expect(AccountNumbering(prefix: "4", interval: 0, digits: 40, count: 1).number(0) == "4-000000001")
    }
}
