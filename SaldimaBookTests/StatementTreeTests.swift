// SPDX-License-Identifier: AGPL-3.0-only
import Testing

@testable import SaldimaBook
import SaldimaCore

/// `StatementTree` builds the indented, hierarchical lines a printed
/// financial statement needs (GnuCash's own Income Statement HTML
/// report groups "Auto" with its "Gas"/"Insurance" children under a
/// subtotal, rather than dumping every account flat at one indent level
/// -- the gap the redesign audit found in `ReportsView`'s old
/// `sectionLines` helper, which listed every Expense-typed account
/// (including placeholder category accounts) flat and alphabetically).
@Suite("Statement tree")
struct StatementTreeTests {
    private func guid(_ byte: String) -> Guid {
        Guid(String(repeating: byte, count: 32))!
    }

    private func money(_ text: String) -> Money {
        try! Money.parseHalfUp(text, fraction: 100)
    }

    private func account(_ id: String, name: String, type: String, children: [Account] = []) -> Account {
        Account(
            guid: guid(id),
            name: name,
            accountType: type,
            parentGuid: nil,
            hidden: false,
            placeholder: !children.isEmpty,
            children: children
        )
    }

    @Test("a leaf with no children becomes one plain, unindented line")
    func leafBecomesOneLine() throws {
        let dining = account("1", name: "Dining", type: "EXPENSE")
        let lines = try StatementTree.lines([dining], balances: [guid("1"): money("143.80")], negate: false)
        #expect(lines.count == 1)
        #expect(lines[0].name == "Dining")
        #expect(lines[0].amount == money("143.80"))
        #expect(lines[0].depth == 0)
        #expect(!lines[0].isGroup)
    }

    @Test("a parent with children emits a group subtotal line, then its children indented one level deeper")
    func parentEmitsGroupThenIndentedChildren() throws {
        let gas = account("2", name: "Gas", type: "EXPENSE")
        let insurance = account("3", name: "Insurance", type: "EXPENSE")
        let auto = account("4", name: "Auto", type: "EXPENSE", children: [gas, insurance])
        let balances: [Guid: Money] = [
            guid("2"): money("109.35"),
            guid("3"): money("182.63"),
        ]
        let lines = try StatementTree.lines([auto], balances: balances, negate: false)
        #expect(lines.map(\.name) == ["Auto", "Gas", "Insurance"])
        #expect(lines[0].isGroup)
        #expect(lines[0].depth == 0)
        #expect(lines[0].amount == (try Money.add(money("109.35"), money("182.63"))))
        #expect(lines[1].depth == 1)
        #expect(lines[2].depth == 1)
        #expect(!lines[1].isGroup)
    }

    @Test("negate flips every line's sign, for a credit-normal group like Income")
    func negateFlipsSign() throws {
        let salary = account("5", name: "Salary", type: "INCOME")
        let lines = try StatementTree.lines([salary], balances: [guid("5"): money("-3000.00")], negate: true)
        #expect(lines[0].amount == money("3000.00"))
    }

    @Test("a deeper tree indents grandchildren two levels")
    func grandchildrenIndentTwoLevels() throws {
        let electric = account("6", name: "Electric", type: "EXPENSE")
        let internetBill = account("7", name: "Internet", type: "EXPENSE")
        let utilities = account("8", name: "Utilities", type: "EXPENSE", children: [electric, internetBill])
        let expenses = account("9", name: "Expenses", type: "EXPENSE", children: [utilities])
        let balances: [Guid: Money] = [
            guid("6"): money("112.37"),
            guid("7"): money("79.99"),
        ]
        let lines = try StatementTree.lines([expenses], balances: balances, negate: false)
        #expect(lines.map(\.depth) == [0, 1, 2, 2])
        #expect(lines.map(\.name) == ["Expenses", "Utilities", "Electric", "Internet"])
    }

    @Test("an account with a zero balance and no children is omitted")
    func zeroBalanceLeafOmitted() throws {
        let unused = account("a", name: "Unused", type: "EXPENSE")
        let lines = try StatementTree.lines([unused], balances: [:], negate: false)
        #expect(lines.isEmpty)
    }

    @Test("a group whose children are all zero is itself omitted")
    func allZeroGroupOmitted() throws {
        let gas = account("b", name: "Gas", type: "EXPENSE")
        let auto = account("c", name: "Auto", type: "EXPENSE", children: [gas])
        let lines = try StatementTree.lines([auto], balances: [:], negate: false)
        #expect(lines.isEmpty)
    }

    @Test("For Period Covering header formats both bounds as MM/DD/YYYY")
    func periodCoveringHeaderFormatsBounds() {
        let line = StatementTree.periodCoveringLine(from: "2026-11-01", to: "2026-11-30")
        #expect(line == "For Period Covering 11/01/2026 to 11/30/2026")
    }
}
