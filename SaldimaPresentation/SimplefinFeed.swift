// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaBook
import SaldimaClient
import SaldimaCore

/// Talks to SimpleFIN, a paid service of the person's own that reads bank
/// accounts and cannot move money. See simplefin.org/protocol.html.
struct SimplefinFeed: Sendable {
    enum Trouble: Error, Equatable {
        /// No answer that means anything. Trying again may work.
        case unreachable
        /// The token was used before, or never was one.
        case badToken
        /// SimpleFIN does not take this connection any more.
        case refused
        case unpaid
        case unreadable
    }

    struct Reply: Decodable, Sendable {
        let accounts: [Account]
        let notes: [Note]

        private enum Keys: String, CodingKey { case accounts, errlist, errors }

        init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: Keys.self)
            accounts = try fields.decode([Account].self, forKey: .accounts)
            // Only advice. A strange note must not stop a good answer.
            let listed = (try? fields.decode([Note].self, forKey: .errlist)) ?? []
            let old = (try? fields.decode([String].self, forKey: .errors)) ?? []
            notes = listed.isEmpty ? old.map { Note(message: $0, account: nil) } : listed
        }
    }

    struct Note: Decodable, Sendable {
        let message: String
        let account: String?

        private enum CodingKeys: String, CodingKey {
            case message = "msg"
            case account = "account_id"
        }

        /// "limit of 90 days and was capped" gives 90.
        var days: Int? {
            let words = message.lowercased().split { !$0.isLetter && !$0.isNumber }
            for (number, unit) in zip(words, words.dropFirst()) where unit == "day" || unit == "days" {
                if let days = Int(number), days > 0 { return days }
            }
            return nil
        }
    }

    struct Account: Decodable, Sendable {
        let id: String
        let name: String
        /// Banks with nothing to tell leave this out.
        let transactions: [Transaction]?
    }

    struct Transaction: Decodable, Sendable {
        let id: String
        /// Seconds since 1970. Zero while the bank has not posted it.
        let posted: Double
        let amount: String
        let description: String
    }

    let transport: any HTTPTransport

    /// Turns a setup token into an address for good. It works once.
    func claim(_ token: String) async throws -> String {
        guard let data = Data(base64Encoded: token.trimmingCharacters(in: .whitespacesAndNewlines)),
              let url = Self.safe(String(decoding: data, as: UTF8.self))
        else { throw Trouble.badToken }
        let answer = try await ask(HTTPRequest(post: url), refusedAs: .badToken)
        let address = String(decoding: answer, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.request(address, "version=2") != nil else { throw Trouble.badToken }
        return address
    }

    /// Everything from `start` up to, but not on, `end`. Without them, only the
    /// accounts: SimpleFIN sends no transactions unless it is asked for a time.
    func accounts(at address: String, from start: Int? = nil, to end: Int? = nil) async throws -> Reply {
        var query = "version=2"
        if let start { query += "&start-date=\(start)" }
        if let end { query += "&end-date=\(end)" }
        guard let request = Self.request(address, query) else { throw Trouble.refused }
        let answer = try await ask(request, refusedAs: .refused)
        do {
            return try JSONDecoder().decode(Reply.self, from: answer)
        } catch {
            // The details could quote a bank account, so they stop here.
            throw Trouble.unreadable
        }
    }

    private func ask(_ request: HTTPRequest, refusedAs refusal: Trouble) async throws -> Data {
        let response: HTTPResponse
        do {
            response = try await transport.send(request)
        } catch let error as CancellationError {
            throw error
        } catch {
            throw Trouble.unreachable
        }
        switch response.status {
        case 200..<300: return response.body
        case 402: throw Trouble.unpaid
        case 400..<500 where response.status != 408 && response.status != 429: throw refusal
        default: throw Trouble.unreachable
        }
    }

    /// The password is part of the address. It travels in a header instead.
    private static func request(_ address: String, _ query: String) -> HTTPRequest? {
        guard safe(address) != nil, var parts = URLComponents(string: address),
              let user = parts.user, let password = parts.password, !user.isEmpty
        else { return nil }
        parts.user = nil
        parts.password = nil
        parts.path = (parts.path.hasSuffix("/") ? String(parts.path.dropLast()) : parts.path) + "/accounts"
        parts.query = query
        guard let url = parts.url else { return nil }
        let credentials = Data("\(user):\(password)".utf8).base64EncodedString()
        return HTTPRequest(get: url, headers: ["Authorization": "Basic \(credentials)"])
    }

    /// A token can hold any address. Only a real site, over a safe connection.
    private static func safe(_ text: String) -> URL? {
        guard let url = URL(string: text), url.scheme == "https", let host = url.host()?.lowercased(),
              host.contains("."), !host.hasSuffix(".local"), !host.hasSuffix(".localhost"),
              host.contains(where: \.isLetter), !host.contains(":")
        else { return nil }
        return url
    }
}
