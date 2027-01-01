// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

@testable import SaldimaBook
import SaldimaCore

/// What GnuCash 5.16 drew about each customer, vendor, employee and job of `party-desktop.gnucash`, from
/// scripts/party-answers.py.
@Suite("Reports about customers, vendors, employees and jobs")
struct PartyReportTests {
    struct Case: Decodable {
        let report: String, party: String
        let options: [String: AccountReportTests.Choice]
        let rows: [[String]]

        func text(_ key: String) -> String { if case .text(let text) = options[key] { text } else { "" } }
        func flag(_ key: String, _ usual: Bool) -> Bool { if case .yes(let flag) = options[key] { flag } else { usual } }
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    private func dollars(_ money: Money) throws -> String {
        let text = try money.formatted(fraction: 100), isNegative = text.hasPrefix("-"), parts = (isNegative ? text.dropFirst() : text[...]).split(separator: ".")
        var whole = String(parts[0]), groups: [String] = []
        while whole.count > 3 {
            groups.insert(String(whole.suffix(3)), at: 0)
            whole.removeLast(3)
        }
        return (isNegative ? "-$" : "$") + ([whole] + groups).joined(separator: ",") + "." + parts[1]
    }

    private func short(_ day: String) -> String {
        let parts = day.split(separator: "-")
        return "\(parts[1])/\(parts[2])/\(parts[0].suffix(2))"
    }

    private func open() async throws -> (store: BookStore, cases: [Case]) {
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/parties.json")))
        return (try BookStore(url: Self.root.appendingPathComponent("Fixtures/books/party-desktop.gnucash")), cases)
    }

    /// From the line of titles on, in GnuCash's words.
    private func draw(_ report: PartyReport, from: String, _ kind: BusinessKind) throws -> [[String]] {
        let blanks = { (count: Int) in [String](repeating: "", count: count) }
        var rows = [["Date", "Due Date", "Reference", "Type", "Description", "Sale", "Tax", "Debits", "Credits", "Balance", "Transaction Links"]]
        // A customer owes on the left, and we owe on the right.
        func sides(_ up: String, _ down: String) -> [String] { kind == .invoice ? [up, down] : [down, up] }
        if report.before.num != 0 { rows.append([short(from)] + blanks(8) + [try dollars(report.before), ""]) }
        for line in report.lines {
            let word = line.kind == .payment ? "Payment" : line.kind == .creditNote ? "Credit Note" : [.invoice: "Invoice", .bill: "Bill", .voucher: "Expense"][kind] ?? ""
            var row = [short(line.day), line.due.map(short) ?? "", line.number, word, line.text]
            row += [try line.net.map(dollars) ?? "", try line.tax.map(dollars) ?? ""]
            row += line.amount.num > 0 ? sides(try dollars(line.amount), "") : sides("", try dollars(line.amount.negated()))
            row += [try dollars(line.balance), line.kind == .payment ? line.paid.joined() : line.isSettled ? "Paid" : ""]
            rows.append(row)
        }
        rows.append(["Period Totals"] + blanks(4) + [try dollars(report.net), try dollars(report.tax)] + sides(try dollars(report.raised), try dollars(report.lowered)) + [try dollars(report.balance), ""])
        rows.append([report.balance.num < 0 ? "Total Credit" : "Total Due", try dollars(report.balance)] + blanks(9))
        rows.append(["Pre-Payment"] + blanks(10) + ["Current", "0-30 days", "31-60 days", "61-90 days", "91+ days", "Total"])
        rows.append(try ([report.ages.ahead, report.ages.notDue] + report.ages.late + [report.balance]).map(dollars))
        return rows
    }

    /// From scripts/paid-answers.py, where GnuCash says it in detail.
    @Test("how much of a payment each invoice got")
    func parts() async throws {
        let store = try await open().store
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: Self.root.appendingPathComponent("Fixtures/answers/paid.json")))
        var found: [String: Guid] = [:]
        for kind in BusinessKind.allCases { for one in try await store.partners(kind) { found[one.number] = one.id } }
        for one in try await store.jobs() { found[one.number] = one.id }
        var count = 0
        for one in cases {
            let party = try #require(found[one.party])
            let report = try await store.partyReport(on: party, isJob: one.report == "Job Report", from: "2025-01-01", to: "2026-12-31", isAgedByPosting: false)
            let mine = try report.lines.filter { $0.kind == .payment }.flatMap { line in try line.parts.map { [short(line.day), $0.number, try dollars($0.amount)] } }
            let theirs = one.rows.filter { $0.count == 17 && $0[3] == "Payment" }.map { [$0[0], $0[12], $0[15]] }
            #expect(mine == theirs, "\(one.report) \(one.party)")
            count += theirs.count
        }
        #expect(count == 12)
    }

    @Test("each cell is what GnuCash draws", arguments: ["Customer", "Vendor", "Employee", "Job"])
    func parties(kind: String) async throws {
        let (store, all) = try await open(), cases = all.filter { $0.report == kind + " Report" }
        #expect(cases.count >= 16)
        var found: [String: (id: Guid, kind: BusinessKind)] = [:]
        for kind in BusinessKind.allCases { for one in try await store.partners(kind) { found[one.number] = (one.id, kind) } }
        for one in try await store.jobs() { found[one.number] = (one.id, one.kind) }
        var wrong = 0
        for one in cases {
            let party = try #require(found[one.party]), from = one.text("General/From")
            let report = try await store.partyReport(
                on: party.id, isJob: kind == "Job", from: from, to: one.text("General/To"), isAgedByPosting: one.text("General/Due or Post Date") == "postdate", hasEdgesOfGnuCash: true)
            // The name and the address come first. A memo that both sides of a payment have is written twice there.
            let right = one.rows.dropFirst().map { $0.map { $0 == "Too muchToo much" ? "Too much" : $0 } }
            let mine = report.lines.isEmpty && report.before.num == 0 && right.isEmpty ? [] : try draw(report, from: from, party.kind)
            if mine != right {
                wrong += 1
                let place = zip(mine, right).first { $0 != $1 }
                if wrong <= 5 { Issue.record("\(one.party) \(one.options)\n\(mine.count) of \(right.count)\nmine  \(place?.0 ?? [])\nright \(place?.1 ?? right.last ?? [])") }
            }
        }
        #expect(wrong == 0)
        await store.close()
    }

    @Test("30 days late are 30 days late, and what is due today is not late")
    func edges() async throws {
        let (store, _) = try await open(), job = try #require(try await store.jobs().first { $0.number == "J1" })
        // Due on March 31, and 50.00 of 285.31 were paid.
        let open = try Money(num: 23531, denom: 100)
        for (day, place) in [("2026-03-31", -1), ("2026-04-30", 0), ("2026-05-01", 1), ("2026-05-30", 1), ("2026-05-31", 2), ("2026-06-29", 2), ("2026-06-30", 3)] {
            let ages = try await store.partyReport(on: job.id, isJob: true, from: "2026-01-01", to: day).ages
            let all = [ages.notDue] + ages.late, sum = try day < "2026-04-02" ? Money(num: 28531, denom: 100) : open
            #expect(all.indices.filter { all[$0].num != 0 } == [place + 1] && all[place + 1] == sum, "\(day)")
        }
        await store.close()
    }

    @Test("sales and costs of each customer")
    func summary() async throws {
        let (store, all) = try await open(), cases = all.filter { $0.report == "Customer Summary" }
        #expect(cases.count > 30)
        for one in cases {
            let summary = try await store.customerSummary(
                from: one.text("General/From"), to: one.text("General/To"), showsInactive: one.flag("Display/Show Inactive Customers", false),
                showsUnused: one.flag("Display/Show Lines with All Zeros", false))
            let hasCosts = one.flag("Display/Show Expense Column", true)
            func row(_ row: CustomerSummary.Row, _ name: String) throws -> [String] {
                [name, try dollars(row.profit), "\(row.markup ?? 0)%", try dollars(row.sales)] + (hasCosts ? [try dollars(row.costs)] : [])
            }
            // The order is the reader's choice, and GnuCash has none for those that are the same.
            let mine = try summary.rows.map { try row($0, $0.customer == nil ? "No Customer" : $0.name) } .sorted { $0[0] < $1[0] }
            #expect(mine == one.rows.dropFirst().dropLast().sorted { $0[0] < $1[0] }, "\(one.options)")
            #expect(try row(summary.total, "Total") == one.rows.last, "\(one.options)")
        }
        await store.close()
    }
}
