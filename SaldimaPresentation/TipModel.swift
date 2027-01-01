// SPDX-License-Identifier: AGPL-3.0-only
import Observation

import SaldimaCore

/// Something a person can give, as the App Store offers it.
public struct Tip: Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    /// With its currency: "$9.99".
    public let price: String

    /// It can be given again and again, and nothing in the app asks for it.
    public static let products = ["guru.parso.saldima.support.dev"]

    public init(id: String, name: String, price: String) { (self.id, self.name, self.price) = (id, name, price) }
}

public enum TipResult: Equatable, Sendable {
    case given
    case cancelled
    /// Somebody else has to allow it first, a parent say.
    case waiting
}

public protocol TipStore: Sendable {
    func tips() async throws -> [Tip]
    func give(_ id: String) async throws -> TipResult
    /// Somebody has given something on this iPhone, now or earlier.
    var hasGiven: Bool { get }
}

/// Where nothing can be given.
public struct NoTips: TipStore {
    public init() {}
    public func tips() async throws -> [Tip] { [] }
    public func give(_ id: String) async throws -> TipResult { .cancelled }
    public var hasGiven: Bool { false }
}

/// Everything in the app is free. Whoever likes it can give something, and gets nothing for it but thanks.
@MainActor
@Observable
public final class TipModel {
    /// Nil until the App Store has answered.
    public private(set) var tips: [Tip]?
    public private(set) var isWorking = false
    /// What came of the last try, when it was no gift.
    public private(set) var notice: String?
    public private(set) var hasGiven: Bool
    private let store: any TipStore

    init(_ store: any TipStore) { (self.store, hasGiven) = (store, store.hasGiven) }

    public func load() async {
        tips = (try? await store.tips()) ?? []
        hasGiven = store.hasGiven
    }

    public func give(_ tip: Tip) async {
        guard !isWorking else { return }
        (isWorking, notice) = (true, nil)
        defer { isWorking = false }
        do {
            switch try await store.give(tip.id) {
            case .given: hasGiven = true
            case .cancelled: break
            case .waiting: notice = say("Your tip waits until it is approved.")
            }
        } catch {
            notice = say("That did not work. Please try again later.")
        }
    }
}
