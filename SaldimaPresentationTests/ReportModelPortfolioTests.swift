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

    @Test("the assets by currency and share")
    func securities() async throws {
        let model = try await model(.securities)
        #expect(model.isOfOneDay && model.picture?.kind == .ring && model.rows.first?.title == "USD" && model.rows.first?.balance == "63.4%")
        #expect(model.rows.count == 8 && model.rows.last?.title == "Total" && model.rows[1].title == "EUR")
        (model.chart.maximum, model.chart.hasLongNames) = (24, true)
        await model.load()
        #expect(model.isChanged && model.rows.contains { $0.title == "Birch Rail" && $0.amounts == ["$3,640.00"] })
    }

    @Test("prices over time, in every way")
    func prices() async throws {
        let model = try await model(.priceChart) { $0.pickedFrom = $0.when.date(of: Day("2025-01-01")!)! }
        #expect(model.unit?.code == "ALDR" && model.rows.map(\.amounts) == [["$100.00"], ["$150.00"], ["$130.00"], ["$160.00"]] && !model.isChanged)
        let picture = try #require(model.picture)
        #expect(picture.kind == .line && picture.labels.count == 121 && picture.places?.first == 0 && picture.places?.last == 120)
        model.unit = model.units.first { $0.code == "EUR" }
        await model.load()
        #expect(model.picture == nil && model.nothingToDraw == "There are no prices in this time.")
        model.chart.quotes = .list
        await model.load()
        #expect(model.rows.map(\.amounts) == [["$1.10"], ["$1.17"], ["$1.175"]])
        model.chart.isTurned = true
        await model.load()
        #expect(model.rows.first?.amounts == ["\u{20AC}0.90909"])
        model.resetOptions()
        #expect(!model.isChanged && model.unit?.code == "EUR")
    }
}
