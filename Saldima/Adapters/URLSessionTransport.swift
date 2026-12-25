// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaClient

/// Keeps no cookies, no cache and no credentials.
final class URLSessionTransport: NSObject, HTTPTransport, URLSessionTaskDelegate {
    private let session: URLSession

    override init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.tlsMinimumSupportedProtocolVersion = .TLSv12
        // Long enough for a bank to answer.
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 600
        session = URLSession(configuration: configuration)
        super.init()
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        var sent = URLRequest(url: request.url)
        sent.httpMethod = request.method.rawValue
        if let patience = request.patience { sent.timeoutInterval = patience }
        if request.method == .post { sent.httpBody = request.body }
        for (name, value) in request.headers { sent.setValue(value, forHTTPHeaderField: name) }
        do {
            let (body, response) = try await session.data(for: sent, delegate: self)
            guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            return HTTPResponse(status: response.statusCode, body: body)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        }
    }

    /// Only within the same site: a password must never travel to an address that
    /// the person did not connect.
    func urlSession(
        _: URLSession, task: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest: URLRequest
    ) async -> URLRequest? {
        guard let old = task.originalRequest, old.httpMethod == "GET", let host = old.url?.host(),
              newRequest.url?.scheme == "https", newRequest.url?.host() == host, newRequest.url?.port == old.url?.port
        else { return nil }
        var next = newRequest
        next.setValue(old.value(forHTTPHeaderField: "Authorization"), forHTTPHeaderField: "Authorization")
        return next
    }
}
