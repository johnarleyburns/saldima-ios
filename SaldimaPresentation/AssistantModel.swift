// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient
import SaldimaCore

/// Where the person's own key is kept: in the Keychain, on this phone only.
public protocol AssistantSecret: Sendable {
    func keep(_ text: String) async throws
    func text() async throws -> String?
    func forget() async throws
}

/// The assistant a person has connected, if any. Nothing is sent to it before it was
/// said what goes there, and that was allowed.
@MainActor
@Observable
public final class AssistantModel {
    /// What it may be asked to do. Each one is allowed by itself.
    public enum Purpose: String, Codable, Sendable { case categories, statements, questions }

    private struct Connection: Codable, Equatable {
        var service: AssistantService
        var key: String
        var version: AssistantVersion
        var versions: [AssistantVersion]
        var allowed: Set<Purpose> = []
    }

    public private(set) var isWorking = false
    public private(set) var problem: String?

    private var connection: Connection?
    private let transport: any HTTPTransport
    private let secret: any AssistantSecret
    /// Nil where Apple does not offer its model to this app or this phone.
    private let apple: (any Assistant)?

    init(transport: any HTTPTransport, secret: any AssistantSecret, apple: (any Assistant)? = nil) {
        self.apple = apple
        self.transport = transport
        self.secret = secret
    }

    /// What can be connected here.
    public var services: [AssistantService] { AssistantService.allCases.filter { $0 != .apple || apple != nil } }

    public var service: AssistantService? { connection?.service }
    public var versions: [AssistantVersion] { connection?.versions ?? [] }
    public var version: AssistantVersion? { connection?.version }

    public var assistant: (any Assistant)? {
        connection?.service == .apple ? apple : connection.map { KeyedAssistant(service: $0.service, key: $0.key, version: $0.version, transport: transport) }
    }

    /// While the app is open, and not while it is locked.
    func open() async {
        guard connection == nil, let text = try? await secret.text() else { return }
        connection = try? JSONDecoder().decode(Connection.self, from: Data(text.utf8))
    }

    func close() { (connection, problem) = (nil, nil) }

    /// Tries the key by asking for the list of models. Nothing of the book is sent.
    public func connect(_ service: AssistantService, key: String) async {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isWorking else { return }
        guard service.needsKey else {
            guard apple != nil else { return }
            let version = AssistantVersion(id: "apple", name: "Apple", dialect: .chat)
            do {
                try await keep(Connection(service: service, key: "", version: version, versions: [version]))
                problem = nil
            } catch {
                problem = say("That could not be kept on this iPhone. It needs a passcode for that.")
            }
            return
        }
        guard key.count > 10, key.allSatisfy({ $0.isASCII && !$0.isWhitespace }) else {
            return problem = say("That does not look like a key. Copy it once more from \(service.name).")
        }
        (isWorking, problem) = (true, nil)
        defer { isWorking = false }
        do {
            let versions = try await KeyedAssistant(service: service, key: key, transport: transport).versions()
            try await keep(Connection(service: service, key: key, version: versions[0], versions: versions))
        } catch let trouble as AssistantTrouble {
            problem = trouble.text(service.name)
        } catch is CancellationError {
        } catch {
            problem = say("The key could not be kept on this iPhone. It needs a passcode for that.")
        }
    }

    public func choose(_ version: AssistantVersion) async {
        guard var changed = connection, changed.versions.contains(version) else { return }
        changed.version = version
        try? await keep(changed)
    }

    /// Forgets the key. It stays valid until it is deleted at the service.
    public func disconnect() async {
        do {
            try await secret.forget()
            close()
        } catch {
            problem = say("The key could not be deleted. Please try again.")
        }
    }

    public func isAllowed(_ purpose: Purpose) -> Bool { connection?.allowed.contains(purpose) ?? false }

    public func allow(_ purpose: Purpose) async {
        guard var changed = connection else { return }
        changed.allowed.insert(purpose)
        try? await keep(changed)
    }

    private func keep(_ changed: Connection) async throws {
        try await secret.keep(String(decoding: try JSONEncoder().encode(changed), as: UTF8.self))
        connection = changed
    }
}
