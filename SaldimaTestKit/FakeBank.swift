// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Synchronization

import SaldimaClient

/// A SimpleFIN bridge with accounts that a test fills. One token, good once.
public final class FakeBank: Sendable {
    public struct Lost: Error {}

    public struct Entry: Sendable {
        let id: String, posted: Int, amount: String, description: String
    }

    private struct State {
        var accounts: [String: (name: String, entries: [Entry])] = [:]
        var isClaimed = false
        var isOffline = false
        var status = 200
        /// The most days it answers for.
        var cap: Int?
        var requests: [HTTPRequest] = []
    }

    public static let token = Data("https://bridge.example.com/claim/once".utf8).base64EncodedString()
    public static let address = "https://reader:s%40fe@bridge.example.com/simplefin"

    private let state = Mutex(State())

    public init() {}

    public var requests: [HTTPRequest] { state.withLock { $0.requests } }
    public func setOffline(_ on: Bool) { state.withLock { $0.isOffline = on } }
    public func setStatus(_ status: Int) { state.withLock { $0.status = status } }
    public func setCap(_ days: Int?) { state.withLock { $0.cap = days } }

    public func addAccount(_ id: String, named name: String) {
        state.withLock { $0.accounts[id] = (name, []) }
    }

    /// `at` is in seconds since 1970; zero is one that the bank has not posted.
    public func add(_ id: String, to account: String, at posted: Int, _ amount: String, _ description: String) {
        state.withLock {
            $0.accounts[account]?.entries.append(Entry(id: id, posted: posted, amount: amount, description: description))
        }
    }

    public var transport: FakeTransport { FakeTransport { [self] in try answer($0) } }

    private func answer(_ request: HTTPRequest) throws -> HTTPResponse {
        try state.withLock { state in
            state.requests.append(request)
            if state.isOffline { throw Lost() }
            if state.status != 200 { return HTTPResponse(status: state.status) }
            if request.method == .post {
                guard !state.isClaimed, request.url.absoluteString == "https://bridge.example.com/claim/once" else {
                    return HTTPResponse(status: 403)
                }
                state.isClaimed = true
                return HTTPResponse(status: 200, body: Data("\(Self.address)\n".utf8))
            }
            let password = Data("reader:s@fe".utf8).base64EncodedString()
            guard request.url.path() == "/simplefin/accounts", request.headers["Authorization"] == "Basic \(password)",
                  request.url.user() == nil
            else { return HTTPResponse(status: 403) }
            let query = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func number(_ name: String) -> Int? { query.first { $0.name == name }?.value.flatMap(Int.init) }
            var start = number("start-date") ?? .max
            let end = number("end-date") ?? .max
            var notes: [[String: String]] = []
            if let cap = state.cap, start != .max, end - start > cap * 86_400 {
                start = end - cap * 86_400
                notes = [["code": "gen.api", "msg": "Requested date range exceeds limit of \(cap) days and was capped."]]
            }
            let accounts = state.accounts.sorted { $0.key < $1.key }.map { id, account -> [String: Any] in
                var found: [String: Any] = ["id": id, "name": account.name, "balance": "0.00"]
                let entries = account.entries.filter { ($0.posted == 0 || $0.posted >= start) && $0.posted < end }
                // Left out when empty, as real ones do.
                if !entries.isEmpty, start != .max {
                    found["transactions"] = entries.map {
                        ["id": $0.id, "posted": $0.posted, "amount": $0.amount, "description": $0.description]
                    }
                }
                return found
            }
            return HTTPResponse(
                status: 200, body: try JSONSerialization.data(withJSONObject: ["accounts": accounts, "errlist": notes]))
        }
    }
}
