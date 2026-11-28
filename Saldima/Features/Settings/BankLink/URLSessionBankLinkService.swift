// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// `URLSession`-backed `BankLinkService`. The only file in this app that
/// calls SimpleFIN directly. Every call happens inside a user-tapped
/// action -- linking a bank account, or tapping "Sync now" on an existing
/// one -- never scheduled, never backgrounded (no `BGAppRefreshTask`
/// anywhere in this app). JSON decoding and setup-token decoding are pure
/// `SaldimaCore` helpers (`decodeSimplefinSetupToken`,
/// `decodeSimplefinAccountsResponse`); this type is plumbing only.
public struct URLSessionBankLinkService: BankLinkService {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func claimSetupToken(_ setupToken: String) async throws -> URL {
        guard let claimURL = decodeSimplefinSetupToken(setupToken),
              let request = Self.authorizedRequest(for: claimURL, method: "POST")
        else {
            throw BankLinkServiceError.invalidSetupToken
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw BankLinkServiceError.claimFailed(statusCode: status)
        }
        guard let accessURLString = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            let accessURL = URL(string: accessURLString), accessURL.host != nil
        else {
            throw BankLinkServiceError.invalidResponse
        }
        return accessURL
    }

    public func fetchAccounts(accessURL: URL) async throws -> [SimplefinAccount] {
        guard let requestURL = Self.accountsURL(from: accessURL),
              let request = Self.authorizedRequest(for: requestURL, method: "GET")
        else {
            throw BankLinkServiceError.invalidResponse
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw BankLinkServiceError.accountsFetchFailed(statusCode: status)
        }
        return try decodeSimplefinAccountsResponse(data)
    }

    /// `GET {accessURL}/accounts?version=2`, as SimpleFIN's protocol
    /// specifies -- the Access URL's own path is the base, `/accounts` is
    /// appended to it.
    private static func accountsURL(from accessURL: URL) -> URL? {
        guard var components = URLComponents(url: accessURL, resolvingAgainstBaseURL: false) else {
            return nil
        }
        let base = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
        components.path = base + "/accounts"
        components.queryItems = [URLQueryItem(name: "version", value: "2")]
        return components.url
    }

    /// SimpleFIN's Access URL carries HTTP Basic credentials in its own
    /// `user`/`password` userinfo (e.g.
    /// `https://user:pass@bridge.simplefin.org/simplefin`). `URLSession`
    /// does not send those preemptively on its own, so this strips them
    /// out of the URL and sets the `Authorization` header explicitly.
    /// A claim URL has no userinfo, so this is a no-op passthrough there.
    private static func authorizedRequest(for url: URL, method: String) -> URLRequest? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        var request: URLRequest
        if let user = components.user, let password = components.password {
            var stripped = components
            stripped.user = nil
            stripped.password = nil
            guard let strippedURL = stripped.url else { return nil }
            request = URLRequest(url: strippedURL)
            let credentials = "\(user):\(password)"
            guard let credentialsData = credentials.data(using: .utf8) else { return nil }
            request.setValue(
                "Basic \(credentialsData.base64EncodedString())",
                forHTTPHeaderField: "Authorization"
            )
        } else {
            request = URLRequest(url: url)
        }
        request.httpMethod = method
        return request
    }
}
