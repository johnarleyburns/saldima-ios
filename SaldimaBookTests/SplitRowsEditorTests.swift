// SPDX-License-Identifier: AGPL-3.0-only
import Testing

@testable import SaldimaBook
import SaldimaCore
import SaldimaTestKit

/// `NewTransactionSheet`'s dynamic split-row editor: starts at exactly the
/// two rows a simple transaction needs (never the old fixed six), grows
/// with "+ Add split", and never shrinks below two -- the minimum a
/// balanced transaction can have. `validatedSplits` is the same posting
/// validation the old fixed-row-count editor had (an account and a
/// non-zero amount for every row actually used, at least two splits
/// total), just now operating over however many rows exist instead of a
/// hard-coded count.
@Suite("Dynamic split-row editor")
struct SplitRowsEditorTests {
    private func guid(_ byte: String) -> Guid {
        Guid(String(repeating: byte, count: 32))!
    }

    private func makeEditor() -> SplitRowsEditor {
        SplitRowsEditor(ids: SeededIDGenerator())
    }

    @Test("a fresh editor starts with exactly two rows, not the old fixed six")
    func startsWithTwoRows() {
        let editor = makeEditor()
        #expect(editor.rows.count == 2)
    }

    @Test("adding a split appends exactly one more row")
    func addRowAppendsOne() {
        var editor = makeEditor()
        let ids = SeededIDGenerator(start: 100)
        editor.addRow(ids: ids)
        #expect(editor.rows.count == 3)
        editor.addRow(ids: ids)
        #expect(editor.rows.count == 4)
    }

    @Test("removing a row by id removes exactly that row")
    func removeRowRemovesById() {
        var editor = makeEditor()
        editor.addRow(ids: SeededIDGenerator(start: 100))
        let middle = editor.rows[1].id
        editor.removeRow(id: middle)
        #expect(editor.rows.count == 2)
        #expect(!editor.rows.contains { $0.id == middle })
    }

    @Test("removing a row never shrinks the editor below the two-row minimum")
    func removeRowRespectsMinimum() {
        var editor = makeEditor()
        let first = editor.rows[0].id
        editor.removeRow(id: first)
        #expect(editor.rows.count == 2)
        #expect(editor.rows.contains { $0.id == first })
    }

    @Test("a blank, never-touched row is skipped rather than rejected")
    func validatedSplitsSkipsBlankRows() throws {
        var editor = makeEditor()
        editor.addRow(ids: SeededIDGenerator(start: 100))
        editor.rows[0].account = guid("1")
        editor.rows[0].amountText = "10.00"
        editor.rows[1].account = guid("2")
        editor.rows[1].amountText = "-10.00"
        // Row 2 (the newly added third row) is left completely blank.
        let splits = try validatedSplits(rows: editor.rows, fraction: 100)
        #expect(splits.count == 2)
        #expect(splits[0].account == guid("1"))
        #expect(try splits[0].amount.formatted(fraction: 100) == "10.00")
    }

    @Test("a row with only an account chosen, no amount, fails validation rather than being silently skipped")
    func validatedSplitsRejectsHalfFilledRow() {
        var editor = makeEditor()
        editor.rows[0].account = guid("1")
        editor.rows[0].amountText = "10.00"
        editor.rows[1].account = guid("2")
        // amountText left blank, but an account was chosen.
        #expect(throws: SplitRowsValidationError.self) {
            try validatedSplits(rows: editor.rows, fraction: 100)
        }
    }

    @Test("fewer than two usable splits fails validation")
    func validatedSplitsRequiresAtLeastTwo() {
        var editor = makeEditor()
        editor.rows[0].account = guid("1")
        editor.rows[0].amountText = "10.00"
        // Row 1 left entirely blank, so only one usable split remains.
        #expect(throws: SplitRowsValidationError.self) {
            try validatedSplits(rows: editor.rows, fraction: 100)
        }
    }

    @Test("a zero amount on an otherwise-filled row fails validation")
    func validatedSplitsRejectsZeroAmount() {
        var editor = makeEditor()
        editor.rows[0].account = guid("1")
        editor.rows[0].amountText = "0.00"
        editor.rows[1].account = guid("2")
        editor.rows[1].amountText = "0.00"
        #expect(throws: SplitRowsValidationError.self) {
            try validatedSplits(rows: editor.rows, fraction: 100)
        }
    }

    @Test("many added rows all validate together, same underlying logic as two")
    func validatedSplitsHandlesManyRows() throws {
        var editor = makeEditor()
        let ids = SeededIDGenerator(start: 100)
        editor.addRow(ids: ids)
        editor.addRow(ids: ids)
        editor.rows[0].account = guid("1")
        editor.rows[0].amountText = "-20.00"
        editor.rows[1].account = guid("2")
        editor.rows[1].amountText = "14.00"
        editor.rows[2].account = guid("3")
        editor.rows[2].amountText = "6.00"
        // Row 3 left blank.
        let splits = try validatedSplits(rows: editor.rows, fraction: 100)
        #expect(splits.count == 3)
    }
}
