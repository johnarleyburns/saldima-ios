// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaBook
import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

/// On a book with shares and other currencies. It is June 16, 2027. The answers have the form that the service documents.
@MainActor
@Suite("Prices from the internet")
struct QuotesTests {
    private let phone = Phone()
    private let secret = FakeAssistantSecret()
    private let service = FakeTransport { request in
        let asked = Dictionary(
            (URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { one, _ in one })
        let text: String
        switch (asked["function"], asked["symbol"] ?? asked["keywords"] ?? asked["from_currency"]) {
        case ("GLOBAL_QUOTE", "ACME"): text = #"{"Global Quote":{"01. symbol":"ACME","02. open":"1.0","05. price":"140.5500","07. latest trading day":"2027-06-15","08. previous close":"139.0"}}"#
        case ("GLOBAL_QUOTE", "TSCO.LON"): text = #"{"Global Quote":{"05. price":"412.3000","07. latest trading day":"2027-06-15"}}"#
        case ("GLOBAL_QUOTE", _): text = #"{"Global Quote":{}}"#
        case ("SYMBOL_SEARCH", _): text = #"{"bestMatches":[{"1. symbol":"TSCO.LON","2. name":"Tesco PLC","8. currency":"GBX","9. matchScore":"1.0"}]}"#
        case ("CURRENCY_EXCHANGE_RATE", let from?):
            text = #"{"Realtime Currency Exchange Rate":{"1. From_Currency Code":"\#(from)","3. To_Currency Code":"USD","5. Exchange Rate":"1.21000000","6. Last Refreshed":"2027-06-16 09:00:01","8. Bid Price":"1.20"}}"#
        default: text = "{}"
        }
        return HTTPResponse(status: 200, body: Data(text.utf8))
    }

    private func open(_ name: String = "currency-desktop") async throws -> QuotesModel {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/books/\(name).gnucash")
        _ = try await phone.books.add(Data(contentsOf: url), named: "Shares.gnucash", clock: phone.clock, ids: phone.ids)
        return try await model()
    }

    private func model() async throws -> QuotesModel {
        let model = QuotesModel(tools: phone.tools, transport: service, secret: secret, books: phone.books, clock: phone.clock, when: phone.when, pause: {}) {}
        await model.load()
        return model
    }

    private func say(_ text: String) { service.answer { _ in HTTPResponse(status: 200, body: Data(text.utf8)) } }

    private func newest(_ code: String) async throws -> String? {
        try await phone.tools.call(ListPrices()).prices.first { $0.unit.code == code }.map { "\($0.day.rawValue) \($0.value) \($0.currency.code)" }
    }

    @Test("nothing is asked before a key is connected, and old prices of shares bring one card")
    func offer() async throws {
        let model = try await open()
        #expect(model.isUsed && !model.isConnected && model.shares.map(\.unit.code) == ["ACME", "FUND"])
        #expect(model.shares.allSatisfy { !$0.isOn })
        let offer = try #require(model.offer)
        #expect(offer.title.hasPrefix("Share prices are from ") && offer.title.hasSuffix("2026") && !offer.canGet)
        await model.get()
        #expect(service.requests.isEmpty)
        model.notNow()
        #expect(model.offer == nil)
        #expect(try await self.model().offer == nil)
    }

    @Test("a book without shares gets no card")
    func noShares() async throws {
        let model = try await open("reports-desktop")
        #expect(model.offer == nil && !model.isUsed)
    }

    @Test("with a key, one tap gets every chosen price")
    func get() async throws {
        let model = try await open()
        await model.connect(" ABCDEFGH12345678 ")
        #expect(model.isConnected && model.problem == nil)
        #expect(await secret.kept == "ABCDEFGH12345678")
        // Connecting names nothing that is in the book.
        #expect(service.requests.count == 1)
        #expect(service.requests[0].url.absoluteString == "https://www.alphavantage.co/query?from_currency=USD&function=CURRENCY_EXCHANGE_RATE&to_currency=EUR&apikey=ABCDEFGH12345678")
        #expect(model.shares.filter(\.isOn) == model.shares.filter(\.isHeld) && model.shares.contains(where: \.isOn))
        #expect(model.offer?.canGet == true)

        await model.get()
        #expect(try await newest("ACME") == "2027-06-15 140.55 USD")
        #expect(try await newest("EUR") == "2027-06-16 1.21 USD")
        #expect(model.news?.hasPrefix("New prices: ") == true)
        #expect(service.requests.allSatisfy { $0.url.host() == "www.alphavantage.co" && $0.url.scheme == "https" })
        let book = try #require(phone.books.open)
        let file = try Data(contentsOf: phone.books.file(of: book.id))
        let text = try #require(BookText.xml(of: file))
        #expect(text.contains("<price:source>Finance::Quote</price:source>") && text.contains("<cmdty:quote_source>alphavantage</cmdty:quote_source>"))
    }

    @Test("a price that was typed by hand stays")
    func typed() async throws {
        let model = try await open(), acme = try #require(model.shares.first { $0.unit.code == "ACME" })
        let dollar = UnitCard(space: "CURRENCY", code: "USD"), day = try #require(Day("2027-06-15"))
        #expect(try await phone.tools.call(SaveQuotes([.init(unit: acme.unit, currency: "USD", day: day, value: "139")])).count == 1)
        #expect(try await phone.tools.call(SaveQuotes([.init(unit: acme.unit, currency: "USD", day: day, value: "140")])).count == 1)
        #expect(try await phone.tools.call(ListPrices()).prices.count { $0.unit.code == "ACME" && $0.day == day } == 1)
        let units = try await phone.tools.call(ListPrices()).units, unit = try #require(units.first { $0.code == "ACME" })
        _ = try await phone.tools.call(SavePrice(PriceCard(id: phone.ids.guid(), unit: unit, currency: dollar, day: day, value: "150")))
        #expect(try await phone.tools.call(SaveQuotes([.init(unit: acme.unit, currency: "USD", day: day, value: "141")])).count == 0)
        #expect(try await newest("ACME") == "2027-06-15 150.00 USD")
    }

    @Test("a share can be left out, as in GnuCash")
    func leaveOut() async throws {
        let model = try await open()
        await model.connect("ABCDEFGH12345678")
        for share in model.shares where share.isOn { await model.set(share, false) }
        #expect(model.shares.allSatisfy { !$0.isOn })
        await model.get()
        #expect(!service.requests.contains { $0.url.absoluteString.contains("GLOBAL_QUOTE") })
        #expect(try await newest("ACME")?.hasPrefix("2026-11-01") == true)
    }

    @Test("London's pence become pounds, and a currency is never guessed")
    func pence() async throws {
        let asking = QuoteService(key: "K", transport: service)
        let found = try await asking.price(of: "TSCO.LON") {}
        let pounds = try Money(num: 4123, denom: 1000)
        #expect(found.currency == "GBP" && InvoiceNumber.money(found.value)?.normalized() == pounds.normalized())
        say(#"{"Realtime Currency Exchange Rate":{"5. Exchange Rate":"0.00638810","6. Last Refreshed":"2027-06-16 09:00:01"}}"#)
        #expect(try await asking.rate(from: "JPY", to: "USD").value == "0.0063881")
        say(#"{"Global Quote":{},"bestMatches":[]}"#)
        await #expect(throws: QuoteService.Trouble.unknown) { try await asking.price(of: "OTHER.PAR") {} }
        await #expect(throws: QuoteService.Trouble.unknown) { try await asking.price(of: "NOBODY") {} }
    }

    @Test("a bad key, a used-up day and no network are told apart, without the service's own words")
    func trouble() async throws {
        let model = try await open()
        await model.connect("short")
        #expect(model.problem == "That does not look like a key. Copy it once more from Alpha Vantage." && service.requests.isEmpty)
        say(#"{"Error Message":"the parameter apikey is invalid or missing."}"#)
        await model.connect("ABCDEFGH12345678")
        #expect(!model.isConnected && model.problem == "Alpha Vantage does not take this key.")
        service.answer { _ in throw URLError(.notConnectedToInternet) }
        await model.connect("ABCDEFGH12345678")
        #expect(!model.isConnected && model.problem == "Alpha Vantage did not answer. Please try again later.")
        say(#"{"Information":"We have detected your API key as ABCDEFGH12345678 and our standard API rate limit is 25 requests per day."}"#)
        await model.connect("ABCDEFGH12345678")
        #expect(model.isConnected && model.problem == nil)
        await model.get()
        #expect(model.problem == "Alpha Vantage answers no more today. A free key has about 25 questions a day." && model.news == "No new prices.")
        await model.disconnect()
        #expect(!model.isConnected)
        #expect(await secret.kept == nil)
    }
}
