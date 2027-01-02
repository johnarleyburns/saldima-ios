// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaBook
import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

@MainActor
@Suite("The German advance return on the phone")
struct GermanVatModelTests {
    private let phone = Phone()

    @Test("it is drawn with both columns, and an account can be put on another field")
    func report() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/germany-desktop.gnucash")
        _ = try await phone.books.add(Data(contentsOf: url), named: "Laden.gnucash", clock: phone.clock, ids: phone.ids)
        let tools = phone.tools, report = ReportModel(.germanVat, tools: tools, clock: phone.clock, when: phone.when)
        #expect(report.period == .lastMonth && report.title == "Umsatzsteuer-Voranmeldung (DE)")
        report.choose(.custom)
        (report.pickedFrom, report.pickedTo) = (try #require(phone.when.date(of: Day("2026-01-01")!)), try #require(phone.when.date(of: Day("2026-01-31")!)))
        await report.load()
        #expect(report.columns == ["Bemessungsgrundlage", "Steuer"] && report.vatFile?.contains("<AnmeldeZeitraum>1<") == true)
        let sales = try #require(report.rows.first { $0.title.hasPrefix("81") })
        #expect(sales.amounts == ["\u{20AC}1,041.00", "\u{20AC}197.79"] && report.rows.last?.amounts.last == "\u{20AC}195.40", "\(report.rows.map(\.amounts))")
        #expect(report.csv.contains("83,Verbleibende Vorauszahlung oder Überschuss,,,195.40") && report.html(isRightToLeft: false).contains("Bemessungsgrundlage"))

        let places = VatPlacesModel(tools: tools) {}
        await places.load()
        let rest = try #require(places.accounts.first { $0.name == "Umsatz Rest" })
        #expect(places.number(of: rest) == "81" && !places.hasChanges && places.fields(for: rest).contains { $0.number == "86" } && !places.fields(for: rest).contains { $0.number == "66" })
        places.choose("86", for: rest)
        #expect(places.hasChanges)
        #expect(await places.save() && !places.hasChanges)
        await report.load()
        #expect(report.rows.first { $0.title.hasPrefix("86") }?.amounts.first == "\u{20AC}151.00")
        // Without a mark, the name can say it.
        let tax = try #require(places.accounts.first { $0.name == "Vorsteuer 19" })
        places.choose("", for: tax)
        #expect(await places.save() && places.canSuggest)
        places.suggest()
        #expect(places.number(of: tax) == "66")
    }
}
