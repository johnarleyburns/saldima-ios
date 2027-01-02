// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaBook
import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

@Suite("The German return for value added tax on the screen")
@MainActor
struct GermanVatModelTests {
    @Test("accounts get their numbers, and the form adds up")
    func form() async throws {
        let phone = Phone(), url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/reports-desktop.gnucash")
        _ = try await phone.books.add(Data(contentsOf: url), named: "Firma.gnucash", clock: phone.clock, ids: phone.ids)
        let tools = phone.tools
        var changes = 0
        let places = GermanVatModel(tools: tools) { changes += 1 }
        await places.load()
        let sales = try #require(places.accounts(on: .income).first), cost = try #require(places.accounts(on: .expenses).first)
        #expect(places.sections(matching: "66").first?.lines.map(\.id) == [66] && places.sections().count == 9)
        await places.place(81, for: sales.id)
        await places.place(66, for: cost.id)
        #expect(places.problem == nil && changes == 2 && places.account(sales.id)?.number == 81)

        let report = ReportModel(.germanVat, tools: tools, clock: phone.clock, when: phone.when)
        report.choose(.custom)
        (report.pickedFrom, report.pickedTo) = (Date(timeIntervalSince1970: 0), Date(timeIntervalSince1970: 4_000_000_000))
        await report.load()
        #expect(report.trouble == nil && report.columns == ["Base amount", "Tax"])
        #expect(report.rows.contains { $0.title.hasPrefix("81  ") } && report.rows.contains { $0.title.hasPrefix("83  ") && $0.isTotal })
        #expect(report.csv.contains("13,81,Steuerpflichtige") && report.caveat?.contains("euros") == true)
        #expect(report.vatFile == nil)
        report.choose(.lastQuarter)
        await report.load()
        #expect(report.vatFile == nil || report.vatFile?.contains("WinstonAusgang") == true)
        await places.place(nil, for: sales.id)
        #expect(places.account(sales.id)?.number == nil)
    }
}
