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

    private func model(_ report: ReportName, of book: String = "portfolio", _ change: (ReportModel) -> Void = { _ in }) async throws -> ReportModel {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/\(book)-desktop.gnucash")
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

    @Test("the lots that GnuCash made")
    func lots() async throws {
        let model = try await model(.shareLots, of: "lots") { $0.pickedFrom = $0.when.date(of: Day("2025-01-01")!)! }
        #expect(!model.isOfOneDay && model.isSideBySide && model.columns.count == 11 && !model.isChanged && model.nothingToDraw == nil)
        #expect(model.rows.map(\.title) == [
            "Alder Mills", "Alder 1", "Alder 2", "Total Alder Mills", "Birch Rail", "Birch 1", "Cedar Tools", "Cedar 1", "Elm Export", "Elm 1", "Hazel Foods", "Hazel 1", "Total",
        ])
        #expect(model.rows[1].detail == "Feb 1, 2023 to Mar 3, 2025" && model.rows[2].detail == "Since Nov 1, 2024 \u{B7} 5 ALDR" && model.rows[7].detail.hasSuffix("20 CEDR \u{B7} Bought more than once"))
        #expect(model.rows[1].amounts.prefix(5) == ["", "$1,600.00", "$1,000.00", "", "$600.00"] && model.rows[1].amounts.suffix(5) == ["", "", "", "", ""])
        #expect(model.rows[2].amounts.prefix(5) == ["", "$800.00", "$750.00", "$50.00", ""] && model.rows[2].amounts.suffix(5) == ["$750.00", "$850.00", "", "$100.00", "11.4%"])
        #expect(model.rows.last?.amounts == ["$300.00", "$4,375.40", "$3,318.00", "$50.00", "$1,007.40", "", "$2,852.00", "$3,568.30", "\u{2212}$30.00", "$746.30", ""])
        #expect(model.caveat == "Purchases and sales that are in no lot are not counted: 1." && model.canMakeLots)
        #expect(model.csv.contains("Alder Mills,ALDR,Alder 1,2023-02-01,2025-03-03,0,0.00,1600.00,1000.00,0.00,600.00,") && model.csv.hasSuffix("Total,,,,,,300.00,4375.40,3318.00,50.00,1007.40,,2852.00,3568.30,-30.00,746.30,\n"))
        model.lots.showsClosed = false
        await model.load()
        #expect(model.isChanged && model.rows.map(\.title).prefix(3) == ["Alder Mills", "Alder 2", "Birch Rail"])
        model.lots.accounts = Set([model.rows[0].account].compactMap(\.self))
        await model.load()
        #expect(model.rows.count == 3 && model.caveat == nil)
        model.resetOptions()
        #expect(!model.isChanged)
        model.pickedFrom = try #require(model.when.date(of: Day("2022-01-01")!))
        model.pickedTo = try #require(model.when.date(of: Day("2022-12-31")!))
        await model.load()
        #expect(model.rows.isEmpty && model.nothingToDraw?.hasPrefix("No shares are in lots") == true)
    }

    @Test("shares that are in no lot are put into some")
    func makeLots() async throws {
        let model = try await model(.shareLots) { $0.pickedFrom = $0.when.date(of: Day("2025-01-01")!)! }
        #expect(model.rows.isEmpty && model.nothingToDraw == "No shares are in lots in this time." && model.canMakeLots)
        #expect(await model.makeLots() == nil)
        #expect(!model.canMakeLots && model.caveat?.contains("in no lot") != true && model.rows.first?.title == "Alder Mills" && model.rows[1].title == "Lot 1")
        #expect(await model.makeLots() == nil)
    }

    @Test("all that happened to one kind of shares")
    func average() async throws {
        let model = try await model(.averageCost, of: "average") { $0.pickedFrom = $0.when.date(of: Day("2024-01-01")!)! }
        #expect(model.isSideBySide && model.isOfOneAccount && model.columns.count == 12 && !model.isChanged && model.nothingToDraw == nil && model.account != nil)
        #expect(model.rows.count == 13 && model.rows[0].title == "Alder Mills" && model.rows[0].isHeading && model.rows[0].account == model.account)
        #expect(model.rows[3].title == "Alder sold" && model.rows[3].detail == "Jun 3, 2024 \u{B7} Sold \u{B7} -50 ALDR \u{B7} Now 150 ALDR" && model.rows[3].transaction != nil)
        #expect(model.rows[3].amounts == ["", "", "$900.00", "$7.00", "$628.75", "$271.25", "$264.25", "$271.25", "$1,886.25", "$12.58", "$264.25", "$264.25"])
        #expect(model.rows.last?.amounts == ["$3,155.00", "$75.00", "$2,900.00", "$34.00", "$2,470.00", "$430.00", "$411.00", "$430.00", "$700.00", "$20.00", "$411.00", "$486.00"])
        #expect(model.csv.contains("2024-06-03,Alder sold,Sold,-50,150,0.00,0.00,900.00,7.00,628.75,271.25,264.25,271.25,1886.25,12.58,264.25,264.25\n"))
        model.capitalizes = false
        await model.load()
        #expect(model.isChanged && model.rows[1].amounts[6] == "\u{2212}$10.00" && model.rows[1].amounts[8] == "$1,000.00")
        let account = model.account
        model.account = account
        model.resetOptions()
        #expect(!model.isChanged && model.account == account)
        model.pickedFrom = try #require(model.when.date(of: Day("2023-01-01")!))
        model.pickedTo = try #require(model.when.date(of: Day("2023-12-31")!))
        await model.load()
        #expect(model.rows.isEmpty && model.nothingToDraw == "Nothing happened in this time.")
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
