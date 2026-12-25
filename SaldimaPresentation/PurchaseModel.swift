// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Observation

import SaldimaClient

/// Subscribing through Apple.
///
/// Apple takes the money and the server opens the book. Between the two anything
/// can go wrong, so a purchase stays unfinished with Apple until the server has
/// said yes. Whatever happens in between, the next launch finds it again.
@MainActor
@Observable
public final class PurchaseModel {
    public enum Step: Equatable, Sendable {
        case idle
        case buying
        /// Paid. The server has not confirmed it yet.
        case confirming
        /// Paid, and the server could not confirm it for now. It is not lost.
        case unconfirmed
        /// Apple waits for someone else to approve it.
        case pending
    }

    public private(set) var subscription: Subscription?
    /// The yearly one first.
    public private(set) var products: [StoreProduct] = []
    public private(set) var step = Step.idle
    public private(set) var problem: String?

    private let tools: any ToolCaller
    private let store: any Store
    /// Waits before the given try. The app counts seconds; a test does not.
    private let pause: @Sendable (Int) async -> Void
    private let onAccess: @MainActor () async -> Void
    private let onSignedOut: @MainActor () -> Void
    /// The same purchase can arrive from the sheet and from Apple's updates at once.
    private var redeeming: [StorePurchase: Task<Verdict, Never>] = [:]

    /// The book was opened by a purchase, and that was told.
    private var hasOpened = false

    /// How often to ask before leaving it for later. Apple can need a moment to
    /// know its own purchase.
    private static let tries = 4

    private enum Verdict: Equatable, Sendable {
        case accepted
        case refused(String)
        case unknown
        case signedOut
    }

    public init(
        tools: any ToolCaller, store: any Store, pause: @escaping @Sendable (Int) async -> Void,
        onAccess: @escaping @MainActor () async -> Void, onSignedOut: @escaping @MainActor () -> Void
    ) {
        self.tools = tools
        self.store = store
        self.pause = pause
        self.onAccess = onAccess
        self.onSignedOut = onSignedOut
    }

    /// Only for an account that has to pay and has not. One that is paid for by
    /// card, or that needs no subscription, must never be charged again.
    public var canBuy: Bool {
        guard let subscription, !subscription.access, subscription.source != .ungated else { return false }
        return !products.isEmpty && (step == .idle || step == .pending)
    }

    public var canRestore: Bool { step == .idle || step == .pending }

    /// When the Subscribe screen appears.
    public func load() async {
        problem = nil
        do {
            let found = try await tools.call(GetSubscription())
            subscription = found
            guard !found.access else { return }
            // Something may have been paid for before the app closed.
            await recover()
            guard subscription?.access == false else { return }
            let offered = try await store.products(found.productIds)
            products = offered.sorted { $0.period == .year && $1.period == .month }
            if products.isEmpty { problem = "The App Store has nothing to offer right now. Please try again later." }
        } catch ClientError.signedOut {
            onSignedOut()
        } catch ClientError.notOffered {
            // Paying through Apple is switched off.
        } catch {
            problem = Self.explanation(of: error)
        }
    }

    public func buy(_ product: StoreProduct) async {
        guard canBuy, let account = subscription?.appAccountToken else { return }
        step = .buying
        problem = nil
        // Paid already, and only the confirmation is missing? Then not twice.
        await recover()
        if subscription?.access == true { return step = .idle }
        if step == .unconfirmed { return }
        do {
            switch try await store.buy(product.id, for: account) {
            case .bought(let purchase): await settle(purchase)
            case .pending: step = .pending
            case .cancelled: step = .idle
            }
        } catch {
            step = .idle
            problem = "The App Store could not finish that. You were not charged."
        }
    }

    /// For a new phone, or after deleting the app.
    public func restore() async {
        guard canRestore else { return }
        step = .confirming
        problem = nil
        do {
            let owned = try await store.owned()
            guard !owned.isEmpty else {
                step = .idle
                problem = "There is no Saldima subscription on this Apple Account."
                return
            }
            for purchase in owned where subscription?.access != true { await settle(purchase) }
        } catch {
            step = .idle
            problem = "The App Store did not answer. Please try again."
        }
    }

    /// After `unconfirmed`.
    public func tryAgain() async {
        guard step == .unconfirmed else { return }
        problem = nil
        await recover()
        if step != .unconfirmed { step = .idle }
    }

    /// Runs for as long as the book is open. Call once.
    public func watch() async {
        await recover()
        for await purchase in store.updates() where isOurs(purchase) { await settle(purchase, isQuiet: true) }
    }

    /// What was paid for and never confirmed. Another account's is left for when
    /// that one is signed in.
    private func recover() async {
        if subscription == nil { subscription = try? await tools.call(GetSubscription()) }
        guard subscription != nil else { return }
        for purchase in await store.unfinished() where isOurs(purchase) { await settle(purchase, isQuiet: true) }
    }

    private func isOurs(_ purchase: StorePurchase) -> Bool {
        purchase.account == nil || purchase.account == subscription?.appAccountToken
    }

    /// Quiet when nobody asked just now: then a refusal is not news.
    private func settle(_ purchase: StorePurchase, isQuiet: Bool = false) async {
        let hadAccess = subscription?.access == true
        if !hadAccess { step = .confirming }
        let verdict = await redeem(purchase)
        switch verdict {
        case .accepted:
            step = .idle
            problem = nil
            if !hadAccess, !hasOpened, subscription?.access == true {
                hasOpened = true
                await onAccess()
            }
        case .refused(let reason):
            step = .idle
            if !isQuiet { problem = reason }
        case .unknown:
            // A renewal that is not confirmed yet closes nothing.
            step = hadAccess ? .idle : .unconfirmed
            if !hadAccess {
                problem = "Apple has your payment, but Saldima could not confirm it yet. You will not be charged again. Try again in a moment."
            }
        case .signedOut:
            step = .idle
            onSignedOut()
        }
    }

    private func redeem(_ purchase: StorePurchase) async -> Verdict {
        if let running = redeeming[purchase] { return await running.value }
        let task = Task { await ask(purchase) }
        redeeming[purchase] = task
        let verdict = await task.value
        redeeming[purchase] = nil
        return verdict
    }

    private func ask(_ purchase: StorePurchase) async -> Verdict {
        for attempt in 1...Self.tries {
            if attempt > 1 { await pause(attempt) }
            do {
                subscription = try await tools.call(RedeemAppStorePurchase(transactionId: purchase.transactionId))
                // Only now: finished means that Apple stops reminding us of it.
                await store.finish(purchase)
                return .accepted
            } catch ClientError.signedOut {
                return .signedOut
            } catch let failure as ToolFailure
                where ![.purchaseNotFound, .appleUnreachable, .internal, .rateLimited].contains(failure.code) {
                return .refused(failure.message)
            } catch {
                // No answer, or not yet. Asking again is safe.
            }
        }
        return .unknown
    }

    private static func explanation(of error: any Error) -> String {
        switch LoadTrouble(error) {
        case .offline: "No connection. Try again when you are online."
        case .refused(let message): message
        default: "That did not work. Please try again."
        }
    }
}
