// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaClient
import SaldimaCore

/// Asks Alpha Vantage, the service whose key GnuCash has in its own settings, with the person's own key.
/// It learns a symbol or two currencies at a time, and nothing else. See alphavantage.co/documentation.
struct QuoteService: Sendable {
    enum Trouble: Error, Equatable {
        case unreachable, badKey
        /// The free key has a number of questions a day.
        case limit
        /// It does not know this one, or not what its price is in.
        case unknown
    }

    static let name = "Alpha Vantage"
    static let keyPage = URL(string: "https://www.alphavantage.co/support/#api-key")!

    let key: String
    let transport: any HTTPTransport

    struct Found: Equatable, Sendable {
        let value: String
        let currency: String
        let day: Day

        /// "1.21000000" is 1.21. Very small rates need all of their places.
        init(_ text: String, in currency: String, on day: Day) throws {
            var text = text.trimmingCharacters(in: .whitespaces)
            if text.contains(".") { text = String(text.reversed().drop { $0 == "0" }.drop { $0 == "." }.reversed()) }
            guard let value = try? Money.parseExact(text), value.num > 0 else { throw Trouble.unknown }
            (self.value, self.currency, self.day) = (text, currency, day)
        }
    }

    /// A symbol with a dot, such as "TSCO.LON", is traded outside the US, and the service has to be asked in which currency.
    func price(of symbol: String, pause: @Sendable () async -> Void) async throws -> Found {
        var currency = "USD"
        if symbol.contains(".") {
            let reply = try await ask(["function": "SYMBOL_SEARCH", "keywords": symbol])
            let matches = reply["bestMatches"] as? [[String: Any]] ?? []
            guard let match = matches.first(where: { Self.field("symbol", in: $0)?.caseInsensitiveCompare(symbol) == .orderedSame }), let code = Self.field("currency", in: match) else { throw Trouble.unknown }
            currency = code
            await pause()
        }
        let reply = try await ask(["function": "GLOBAL_QUOTE", "symbol": symbol])
        guard let quote = reply["Global Quote"] as? [String: Any], let price = Self.field("price", in: quote), let day = Self.field("latest trading day", in: quote).flatMap({ Day($0) }) else {
            throw Trouble.unknown
        }
        // London counts in pence.
        if ["GBX", "GBp"].contains(currency) {
            guard let pence = try? Money.parseExact(price), let pounds = try? Money(num: pence.num, denom: pence.denom * 100).formatted(fraction: 1_000_000) else { throw Trouble.unknown }
            return try Found(pounds, in: "GBP", on: day)
        }
        guard currency.count == 3, currency.allSatisfy({ $0.isASCII && $0.isUppercase }) else { throw Trouble.unknown }
        return try Found(price, in: currency, on: day)
    }

    func rate(from: String, to: String) async throws -> Found {
        let reply = try await ask(["function": "CURRENCY_EXCHANGE_RATE", "from_currency": from, "to_currency": to])
        guard let rate = reply["Realtime Currency Exchange Rate"] as? [String: Any], let value = Self.field("exchange rate", in: rate),
              let day = Self.field("last refreshed", in: rate).flatMap({ Day(String($0.prefix(10))) }) else { throw Trouble.unknown }
        return try Found(value, in: to, on: day)
    }

    /// "05. price" is the price.
    private static func field(_ name: String, in fields: [String: Any]) -> String? {
        fields.first { key, _ in key.lowercased().drop { $0.isNumber || $0 == "." || $0 == " " } == name }.flatMap { $0.value as? String }.flatMap { $0.isEmpty ? nil : $0 }
    }

    private func ask(_ fields: [String: String]) async throws -> [String: Any] {
        var parts = URLComponents(string: "https://www.alphavantage.co/query")!
        parts.queryItems = (fields.sorted { $0.key < $1.key } + [(key: "apikey", value: key)]).map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = parts.url else { throw Trouble.unknown }
        let response: HTTPResponse
        do {
            response = try await transport.send(HTTPRequest(get: url))
        } catch let error as CancellationError {
            throw error
        } catch {
            throw Trouble.unreachable
        }
        guard response.status == 200, let reply = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any] else { throw Trouble.unreachable }
        // It answers everything with 200 and says in words what is wrong. The words can hold the key, so they stop here.
        if let words = reply["Error Message"] as? String { throw words.lowercased().contains("apikey") ? Trouble.badKey : .unknown }
        if reply["Information"] != nil || reply["Note"] != nil { throw Trouble.limit }
        return reply
    }
}
