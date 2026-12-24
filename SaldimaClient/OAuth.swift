// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// One attempt to sign in: made before the browser opens, and needed again when
/// it comes back.
public struct SignInAttempt: Equatable, Sendable {
    public enum Start: Sendable {
        case signIn
        case createAccount
    }

    public static let callback = URL(string: "https://saldima.com/ios/callback")!

    let verifier: String
    let state: String
    let challenge: String
    let start: Start

    public init(_ start: Start, cryptography: any Cryptography) {
        self.start = start
        verifier = cryptography.randomBytes(32).base64URL
        state = cryptography.randomBytes(16).base64URL
        challenge = cryptography.sha256(Data(verifier.utf8)).base64URL
    }

    /// The page to open.
    public var url: URL {
        var fields = [
            ("response_type", "code"),
            ("client_id", OAuthClient.clientID),
            ("redirect_uri", Self.callback.absoluteString),
            ("state", state),
            ("code_challenge", challenge),
            ("code_challenge_method", "S256"),
        ]
        if start == .createAccount { fields.append(("screen_hint", "signup")) }
        let page = SaldimaServer.origin.appendingPathComponent("oauth/authorize")
        return URL(string: "\(page.absoluteString)?\(formEncoded(fields))")!
    }

    /// Reads the address the browser came back with.
    public func code(from returned: URL) throws -> String {
        guard let parts = URLComponents(url: returned, resolvingAgainstBaseURL: false),
              parts.scheme == Self.callback.scheme, parts.host == Self.callback.host,
              parts.path == Self.callback.path
        else { throw SignInError.unexpectedReturn }
        func value(_ name: String) -> String? {
            let found = (parts.queryItems ?? []).filter { $0.name == name }
            // Twice is not an answer, it is an attack or a bug.
            return found.count == 1 ? found[0].value : nil
        }
        // Checked before anything else is believed.
        guard value("state") == state else { throw SignInError.unexpectedReturn }
        if let error = value("error") {
            throw error == "access_denied" ? SignInError.cancelled : SignInError.refused
        }
        guard let code = value("code"), !code.isEmpty else { throw SignInError.unexpectedReturn }
        return code
    }
}

public enum SignInError: Error, Equatable, Sendable {
    case cancelled
    case refused
    /// The browser came back with something this app did not ask for.
    case unexpectedReturn
}

/// A signed-in pair, as the server issues it.
public struct TokenPair: Equatable, Sendable {
    public let accessToken: String
    public let refreshToken: String
    public let expiresIn: Double

    public init(accessToken: String, refreshToken: String, expiresIn: Double) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresIn = expiresIn
    }
}

public struct OAuthClient: Sendable {
    public static let clientID = "saldima-ios"

    private let transport: any HTTPTransport

    public init(transport: any HTTPTransport) {
        self.transport = transport
    }

    public func exchange(code: String, for attempt: SignInAttempt) async throws -> TokenPair {
        try await tokens([
            ("grant_type", "authorization_code"),
            ("code", code),
            ("redirect_uri", SignInAttempt.callback.absoluteString),
            ("client_id", Self.clientID),
            ("code_verifier", attempt.verifier),
        ])
    }

    public func refresh(_ refreshToken: String) async throws -> TokenPair {
        try await tokens([
            ("grant_type", "refresh_token"),
            ("refresh_token", refreshToken),
            ("client_id", Self.clientID),
        ])
    }

    /// Ends this phone's sign-in on the server.
    public func revoke(_ refreshToken: String) async throws {
        let response = try await post("oauth/revoke", [
            ("token", refreshToken),
            ("client_id", Self.clientID),
        ])
        guard response.status == 200 else {
            throw ClientError.unavailable(status: response.status)
        }
    }

    private struct Issued: Decodable {
        let accessToken: String
        let refreshToken: String
        let expiresIn: Double
    }

    private struct Refused: Decodable {
        let error: String
    }

    private func tokens(_ fields: [(String, String)]) async throws -> TokenPair {
        let response = try await post("oauth/token", fields)
        let decoder = Contract.decoder()
        if response.status == 200 {
            guard let issued = try? decoder.decode(Issued.self, from: response.body),
                  !issued.accessToken.isEmpty, !issued.refreshToken.isEmpty
            else { throw ClientError.badReply }
            return TokenPair(
                accessToken: issued.accessToken,
                refreshToken: issued.refreshToken,
                expiresIn: issued.expiresIn
            )
        }
        // Only these exact words end a sign-in. Everything else is a bad moment.
        if response.status == 400,
           (try? decoder.decode(Refused.self, from: response.body))?.error == "invalid_grant" {
            throw ClientError.signedOut
        }
        throw ClientError.unavailable(status: response.status)
    }

    private func post(_ path: String, _ fields: [(String, String)]) async throws -> HTTPResponse {
        try await transport.answer(to: HTTPRequest(
            post: SaldimaServer.origin.appendingPathComponent(path),
            headers: [
                "Content-Type": "application/x-www-form-urlencoded",
                "Accept": "application/json",
            ],
            body: Data(formEncoded(fields).utf8)
        ))
    }
}

/// Encodes everything but letters, digits and `-._~`, so that `+`, `&` and `=`
/// in a value can never be read as something else.
private func formEncoded(_ fields: [(String, String)]) -> String {
    let safe = CharacterSet(charactersIn:
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    return fields.map { name, value in
        "\(name)=\(value.addingPercentEncoding(withAllowedCharacters: safe) ?? "")"
    }.joined(separator: "&")
}

extension Data {
    /// Base64 for URLs, without padding (RFC 4648, section 5).
    var base64URL: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
