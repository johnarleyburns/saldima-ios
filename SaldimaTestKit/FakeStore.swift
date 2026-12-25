// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Synchronization

import SaldimaClient

/// An App Store that keeps a purchase until it is finished, as Apple's does.
public final class FakeStore: Store {
    public struct Down: Error {
        public init() {}
    }

    private struct State {
        var products: [StoreProduct]
        var outcome: Result<StoreOutcome, Down> = .success(.cancelled)
        var unfinished: [StorePurchase] = []
        var owned: Result<[StorePurchase], Down> = .success([])
        var finished: [StorePurchase] = []
        var bought: [String] = []
    }

    private let state: Mutex<State>
    private let stream: AsyncStream<StorePurchase>
    private let feed: AsyncStream<StorePurchase>.Continuation

    public init(_ products: [StoreProduct]) {
        state = Mutex(State(products: products))
        (stream, feed) = AsyncStream.makeStream()
    }

    public var finished: [StorePurchase] { state.withLock { $0.finished } }
    /// What the sheet was shown for.
    public var bought: [String] { state.withLock { $0.bought } }

    public func willAnswer(_ outcome: StoreOutcome) { state.withLock { $0.outcome = .success(outcome) } }
    public func willFail() { state.withLock { $0.outcome = .failure(Down()); $0.owned = .failure(Down()) } }
    public func leaveUnfinished(_ purchase: StorePurchase) { state.withLock { $0.unfinished.append(purchase) } }
    public func willOwn(_ purchases: [StorePurchase]) { state.withLock { $0.owned = .success(purchases) } }
    public func announce(_ purchase: StorePurchase) { feed.yield(purchase) }
    public func endUpdates() { feed.finish() }

    public func products(_ ids: [String]) async throws -> [StoreProduct] {
        state.withLock { $0.products.filter { ids.contains($0.id) } }
    }

    public func buy(_ productId: String, for _: UUID) async throws -> StoreOutcome {
        try state.withLock { state in
            state.bought.append(productId)
            let outcome = try state.outcome.get()
            if case .bought(let purchase) = outcome { state.unfinished.append(purchase) }
            return outcome
        }
    }

    public func unfinished() async -> [StorePurchase] { state.withLock { $0.unfinished } }
    public func owned() async throws -> [StorePurchase] { try state.withLock { try $0.owned.get() } }
    public func updates() -> AsyncStream<StorePurchase> { stream }

    public func finish(_ purchase: StorePurchase) async {
        state.withLock { state in
            state.unfinished.removeAll { $0 == purchase }
            state.finished.append(purchase)
        }
    }
}
