// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Prices of shares and other currencies from the internet. Off until the person connects a key, and then only when asked.
@MainActor
@Observable
public final class QuotesModel {
    /// What the card on the front page says.
    public struct Offer: Equatable, Sendable {
        public let title: String
        public let text: String
        /// It is connected, so one tap gets the prices.
        public let canGet: Bool
    }

    public private(set) var isWorking = false
    public private(set) var problem: String?
    /// "3 prices are new."
    public private(set) var news: String?
    public private(set) var isConnected = false
    private var reply: ListQuotes.Reply?
    private var isDismissed = false
    @ObservationIgnored private var key: String?
    private let tools: any ToolCaller
    private let transport: any HTTPTransport
    private let secret: any AssistantSecret
    private let books: PhoneBooks
    private let clock: any Clock
    private let when: WhenText
    private let pause: @Sendable () async -> Void
    private let changed: @MainActor () async -> Void

    init(
        tools: any ToolCaller, transport: any HTTPTransport, secret: any AssistantSecret, books: PhoneBooks, clock: any Clock, when: WhenText,
        pause: @escaping @Sendable () async -> Void, changed: @escaping @MainActor () async -> Void
    ) {
        (self.tools, self.transport, self.secret, self.books, self.clock, self.when, self.pause, self.changed) = (tools, transport, secret, books, clock, when, pause, changed)
    }

    public var serviceName: String { QuoteService.name }
    public var keyPage: URL { QuoteService.keyPage }
    public var shares: [ListQuotes.Unit] { reply?.units.filter { !$0.unit.isCurrency } ?? [] }
    /// Everything that is asked for in one go.
    public var hasChosen: Bool { reply?.units.contains(where: \.isOn) ?? false }
    /// The book has something that has a price.
    public var isUsed: Bool { reply?.units.isEmpty == false }

    public func load() async {
        if key == nil { key = try? await secret.text() }
        isConnected = key != nil
        reply = try? await tools.call(ListQuotes())
        isDismissed = books.open.map { Self.dismissed(in: books).contains($0.id) } ?? true
    }

    // MARK: The card

    /// Only when the book holds shares whose newest price is more than a week old, or that have none.
    public var offer: Offer? {
        guard !isDismissed, !isWorking, reply != nil else { return nil }
        let chosen = isConnected ? shares.filter(\.isOn) : [], held = (chosen.isEmpty ? shares : chosen).filter(\.isHeld), canGet = !chosen.isEmpty
        guard !held.isEmpty else { return nil }
        let action = canGet ? say("Get the latest prices with one tap.") : say("Saldima can look them up online for you. It is off until you turn it on.")
        if held.contains(where: { $0.latest == nil }) { return Offer(title: say("Some shares have no price"), text: action, canGet: canGet) }
        guard let oldest = held.compactMap(\.latest).min(), let day = when.date(of: oldest), clock.now().timeIntervalSince(day) > 8 * 86_400 else { return nil }
        return Offer(title: say("Share prices are from \(when.fullDay(oldest))"), text: action, canGet: canGet)
    }

    /// It stays under Settings, Prices.
    public func notNow() {
        guard let book = books.open?.id else { return }
        isDismissed = true
        Self.notNow(in: book, of: books)
    }

    static func notNow(in book: String, of books: PhoneBooks) {
        let here = Set(books.all.map(\.id))
        try? books.saveQuoteOffers(JSONEncoder().encode(dismissed(in: books).union([book]).intersection(here).sorted()))
    }

    private static func dismissed(in books: PhoneBooks) -> Set<String> {
        Set(books.quoteOffers.flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? [])
    }

    // MARK: The key

    /// Tries it with one question about two currencies.
    public func connect(_ typed: String) async {
        let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isWorking else { return }
        guard typed.count >= 8, typed.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else {
            return problem = say("That does not look like a key. Copy it once more from \(serviceName).")
        }
        (isWorking, problem, news) = (true, nil, nil)
        defer { isWorking = false }
        do {
            _ = try await QuoteService(key: typed, transport: transport).rate(from: "USD", to: "EUR")
        } catch QuoteService.Trouble.limit {
            // It works, but not any more today.
        } catch {
            return problem = text(error)
        }
        do {
            try await secret.keep(typed)
            (key, isConnected) = (typed, true)
            // Whoever turns this on wants it for what the book holds. GnuCash may have some of them on already.
            if !shares.contains(where: \.isOn) { for unit in shares where unit.isHeld { await set(unit, true) } }
        } catch {
            problem = say("The key could not be kept on this iPhone. It needs a passcode for that.")
        }
    }

    public func disconnect() async {
        do {
            try await secret.forget()
            (key, isConnected, problem, news) = (nil, false, nil, nil)
        } catch {
            problem = say("The key could not be deleted. Please try again.")
        }
    }

    public func set(_ unit: ListQuotes.Unit, _ isOn: Bool) async {
        do {
            _ = try await tools.call(SetQuoted(unit.unit, isOn))
            reply = try await tools.call(ListQuotes())
        } catch {
            problem = say("That was not saved. Please try again.")
        }
    }

    // MARK: The prices

    /// One after the other, and what was found is kept also when the service stops.
    public func get() async {
        guard let key, let reply, !isWorking else { return }
        (isWorking, problem, news) = (true, nil, nil)
        defer { isWorking = false }
        let service = QuoteService(key: key, transport: transport), today = when.dayOf(clock.now())
        var found: [SaveQuotes.Quote] = [], unknown: [String] = [], stopped: String?
        // Shares first, because the free key has only so many questions a day. One that has today's price needs none.
        let wanted = (reply.units.filter { !$0.unit.isCurrency } + reply.units.filter(\.unit.isCurrency)).filter { $0.isOn && $0.latest != today }
        for (index, unit) in wanted.enumerated() {
            if index > 0 { await pause() }
            do {
                let one = try await unit.unit.isCurrency ? service.rate(from: unit.unit.code, to: reply.currency) : service.price(of: unit.unit.code, pause: pause)
                found.append(.init(unit: unit.unit, currency: one.currency, day: one.day, value: one.value))
            } catch QuoteService.Trouble.unknown {
                unknown.append(unit.unit.code)
            } catch {
                stopped = text(error)
                break
            }
        }
        do {
            let count = found.isEmpty ? 0 : try await tools.call(SaveQuotes(found)).count
            news = wanted.isEmpty ? say("Every price is from today already.") : count == 0 ? say("No new prices.") : say("New prices: \(String(count))")
            if count > 0 { await changed() }
        } catch {
            stopped = say("That was not saved. Please try again.")
        }
        let missing = unknown.isEmpty ? nil : say("Not found there: \(unknown.joined(separator: ", ")). Outside the US a symbol needs its market, such as TSCO.LON.")
        problem = [stopped, missing].compactMap(\.self).joined(separator: " ")
        if problem?.isEmpty == true { problem = nil }
        self.reply = try? await tools.call(ListQuotes())
    }

    /// "Today" or a day, or that there is none.
    public func detail(of unit: ListQuotes.Unit) -> String { unit.latest.map { say("Price from \(when.fullDay($0))") } ?? say("No price") }

    private func text(_ error: any Error) -> String {
        switch error {
        case QuoteService.Trouble.badKey: say("\(serviceName) does not take this key.")
        case QuoteService.Trouble.limit: say("\(serviceName) answers no more today. A free key has about 25 questions a day.")
        default: say("\(serviceName) did not answer. Please try again later.")
        }
    }
}
