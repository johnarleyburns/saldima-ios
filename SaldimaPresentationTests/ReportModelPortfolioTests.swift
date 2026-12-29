// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

@Suite("Reports about shares on the phone")
@MainActor
struct ReportModelPortfolioTests {
    private let phone = Phone()

    private func model(_ report: ReportName, _ change: (ReportModel) -> Void = { _ in }) async throws -> ReportModel {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/portfolio-desktop.gnucash")
        _ = try await phone.books.add(Data(contentsOf: url), named: "Shares.gnucash", clock: phone.clock, ids: phone.ids)
        let model = ReportModel(report, tools: phone.tools, clock: phone.clock, when: phone.when)
        model.choose(.custom)
        let day = try #require(Day("2025-12-31"))
        model.pickedTo = try #require(phone.when.date(of: day))
        change(model)
        await model.load()
        return model
    }

    @Test("what they are worth")
    func worth() async throws {
        let model = try await model(.investments)
        #expect(model.isOfOneDay && model.title == "Investments" && model.columns.isEmpty && !model.isSideBySide && model.caveat == nil)
        let alder = try #require(model.rows.first { $0.title == "Alder Mills" })
        #expect(alder.detail == "15 ALDR at $171.25" && alder.amounts == ["$2,568.75"] && alder.account != nil)
        #expect(model.rows.first { $0.title == "Elm Export" }?.detail == "70 ELMX at \u{20AC}31.50")
        #expect(!model.rows.contains { $0.title == "Cedar Tools" } && model.rows.last?.isTotal == true && model.rows.last?.amounts == ["$18,015.20"])
        #expect(model.csv.hasPrefix("Name,Symbol,Shares,Price,Currency,Value\nAlder Mills,ALDR,15,171.25,USD,2568.75\n") && model.csv.hasSuffix("Total,,,,,18015.20\n"))
        #expect(model.html().contains("15 ALDR at $171.25"))
    }

    @Test("what they brought, in every way of counting")
    func gains() async throws {
        let model = try await model(.investmentGains)
        #expect(model.isSideBySide && model.columns.count == 12 && !model.isChanged)
        let alder = try #require(model.rows.first { $0.title == "Alder Mills" })
        #expect(alder.amounts == [
            "$2,568.75", "$1,905.50", "$3,811.00", "$2,393.00", "$487.50", "$663.25", "$1,150.75", "30.20%", "$0.00", "$18.00", "$1,150.75", "30.20%",
        ])
        (model.portfolio.basis, model.portfolio.fees, model.portfolio.showsEmpty) = (.firstIn, .leftOut, true)
        await model.load()
        #expect(model.isChanged && model.columns.count == 11)
        #expect(model.rows.first { $0.title == "Alder Mills" }?.amounts[4] == "$650.00" && model.rows.contains { $0.title == "Cedar Tools" })
        #expect(model.csv.contains("Alder Mills,ALDR,15,171.25,USD,2568.75,2050.00,3800.00,2400.00,650.00,518.75,1168.75,30.76,0.00,1168.75,30.76\n"))
        model.portfolio.accounts = Set([alder.account].compactMap(\.self))
        await model.load()
        #expect(model.rows.count == 2)
        model.resetOptions()
        #expect(!model.isChanged)
    }
}
