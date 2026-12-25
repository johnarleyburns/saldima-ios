// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Synchronization
import Testing

import SaldimaClient
import SaldimaPresentation
import SaldimaTestKit

private let me = UUID(uuidString: "6F1C2F0E-6A53-4F55-9A39-0D5B0A6F1C11")!
private let someoneElse = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
private let monthly = StoreProduct(id: "monthly", price: "$4.99", period: .month)
private let yearly = StoreProduct(id: "yearly", price: "$49.99", period: .year)

private func account(_ access: Bool, _ source: Subscription.Source = .none) -> Subscription {
    Subscription(
        access: access, source: source, status: access ? "active" : "pending", appAccountToken: me,
        productIds: ["monthly", "yearly"])
}

@MainActor
@Suite("Subscribing")
struct PurchaseModelTests {
    @MainActor private final class Seen { var access = 0, signedOut = 0 }
    private let seen = Seen()
    private let store = FakeStore([monthly, yearly])
    private let pauses = Counter()
    private let tools = FakeTools { call in
        call is RedeemAppStorePurchase ? account(true, .apple) : account(false)
    }

    private final class Counter: Sendable {
        private let count = Mutex(0)
        var value: Int { count.withLock { $0 } }
        func add() { count.withLock { $0 += 1 } }
    }

    private func launch() -> PurchaseModel {
        PurchaseModel(
            tools: tools, store: store, pause: { [pauses] _ in pauses.add() },
            onAccess: { [seen] in seen.access += 1 }, onSignedOut: { [seen] in seen.signedOut += 1 })
    }

    private var redeemed: [String] {
        tools.calls.compactMap { ($0 as? RedeemAppStorePurchase)?.transactionId }
    }

    private func purchase(_ id: String, for account: UUID? = me) -> StorePurchase {
        StorePurchase(transactionId: id, account: account)
    }

    /// The server, once it has something to say about a purchase.
    private func server(redeem: @escaping @Sendable () throws -> Subscription) {
        tools.answer { call in call is RedeemAppStorePurchase ? try redeem() : account(false) }
    }

    @Test("pays, waits for the server, and only then tells Apple that it is done")
    func buys() async {
        let model = launch()
        await model.load()
        #expect(model.products == [yearly, monthly])
        #expect(model.canBuy)
        store.willAnswer(.bought(purchase("1")))
        await model.buy(yearly)
        #expect(redeemed == ["1"])
        #expect(store.finished == [purchase("1")])
        #expect(model.subscription?.access == true)
        #expect(model.step == .idle)
        #expect(model.problem == nil)
        #expect(!model.canBuy)
        #expect(seen.access == 1)
    }

    @Test("closing Apple's sheet is no error, and waiting for a parent is said")
    func notNow() async {
        let model = launch()
        await model.load()
        await model.buy(yearly)
        #expect(model.step == .idle)
        #expect(model.problem == nil)
        store.willAnswer(.pending)
        await model.buy(yearly)
        #expect(model.step == .pending)
        #expect(redeemed.isEmpty)
        store.willFail()
        await model.buy(yearly)
        #expect(model.step == .idle)
        #expect(model.problem?.contains("not charged") == true)
    }

    @Test("an account that is paid for, or that needs no paying, is never offered anything", arguments: [
        account(true, .stripe), account(true, .apple), account(true, .ungated), account(false, .ungated),
    ])
    func paidAlready(subscription: Subscription) async {
        tools.answer { _ in subscription }
        let model = launch()
        await model.load()
        #expect(!model.canBuy)
        await model.buy(yearly)
        #expect(store.bought.isEmpty)
    }

    @Test("while paying through Apple is switched off, there is nothing to see")
    func switchedOff() async {
        tools.answer { _ in throw ClientError.notOffered }
        let model = launch()
        await model.load()
        #expect(!model.canBuy)
        #expect(model.problem == nil)
    }

    @Test("asks a few times when Apple does not know the purchase yet")
    func slowApple() async {
        let asked = Counter()
        server {
            asked.add()
            guard asked.value == 3 else {
                throw ToolFailure(code: .purchaseNotFound, message: "Not yet.", retryable: true)
            }
            return account(true, .apple)
        }
        let model = launch()
        await model.load()
        store.willAnswer(.bought(purchase("1")))
        await model.buy(yearly)
        #expect(model.subscription?.access == true)
        #expect(pauses.value == 2)
        #expect(store.finished.count == 1)
    }

    @Test("a payment that could not be confirmed is kept, and never made twice")
    func unconfirmed() async {
        server { throw ClientError.unreachable }
        let model = launch()
        await model.load()
        store.willAnswer(.bought(purchase("1")))
        await model.buy(yearly)
        #expect(model.step == .unconfirmed)
        #expect(model.problem?.contains("not be charged again") == true)
        #expect(store.finished.isEmpty)
        await model.buy(yearly)
        #expect(store.bought.count == 1)

        server { account(true, .apple) }
        await model.tryAgain()
        #expect(model.step == .idle)
        #expect(model.problem == nil)
        #expect(store.finished == [purchase("1")])
        #expect(seen.access == 1)
    }

    @Test("paid, and the app closed before the server knew: the next launch sorts it out")
    func nextLaunch() async {
        store.leaveUnfinished(purchase("1"))
        store.endUpdates()
        let model = launch()
        await model.watch()
        #expect(store.finished == [purchase("1")])
        #expect(model.subscription?.access == true)
        #expect(seen.access == 1)
    }

    @Test("what was paid for another account is left for that account")
    func another() async {
        store.leaveUnfinished(purchase("1", for: someoneElse))
        store.endUpdates()
        let model = launch()
        await model.watch()
        #expect(redeemed.isEmpty)
        #expect(store.finished.isEmpty)
        #expect(model.problem == nil)
    }

    @Test("a renewal is passed on without a word, even when it fails")
    func renewal() async {
        tools.answer { _ in account(true, .apple) }
        let model = launch()
        await model.load()
        store.announce(purchase("2"))
        store.endUpdates()
        await model.watch()
        #expect(redeemed == ["2"])
        #expect(seen.access == 0)

        let other = FakeStore([])
        other.leaveUnfinished(purchase("3"))
        other.endUpdates()
        tools.answer { call in
            if call is RedeemAppStorePurchase { throw ClientError.unreachable }
            return account(true, .apple)
        }
        let later = PurchaseModel(tools: tools, store: other, pause: { _ in }, onAccess: {}, onSignedOut: {})
        await later.watch()
        #expect(later.step == .idle)
        #expect(later.problem == nil)
        #expect(other.finished.isEmpty)
    }

    @Test("restoring finds what this Apple Account has, or says that there is none")
    func restores() async {
        let model = launch()
        await model.load()
        await model.restore()
        #expect(model.problem == "There is no Saldima subscription on this Apple Account.")
        store.willOwn([purchase("7", for: someoneElse)])
        await model.restore()
        // The server decides whose it is.
        #expect(redeemed == ["7"])
        #expect(model.subscription?.access == true)
        #expect(model.problem == nil)
    }

    @Test("a subscription that belongs to another account explains itself")
    func elsewhere() async {
        server {
            throw ToolFailure(
                code: .purchaseBelongsElsewhere, message: "That subscription belongs to another Saldima account.",
                retryable: false)
        }
        let model = launch()
        await model.load()
        store.willOwn([purchase("7")])
        await model.restore()
        #expect(model.problem == "That subscription belongs to another Saldima account.")
        #expect(model.step == .idle)
        #expect(store.finished.isEmpty)
        #expect(pauses.value == 0)
    }

    @Test("the same purchase from two sides is asked about once")
    func twoSides() async {
        let model = launch()
        await model.load()
        store.willAnswer(.bought(purchase("1")))
        store.announce(purchase("1"))
        store.endUpdates()
        async let bought: Void = model.buy(yearly)
        async let watched: Void = model.watch()
        _ = await (bought, watched)
        #expect(model.subscription?.access == true)
        #expect(Set(store.finished) == [purchase("1")])
        #expect(seen.access == 1)
    }

    @Test("an ended sign-in is passed on")
    func signedOut() async {
        tools.answer { _ in throw ClientError.signedOut }
        await launch().load()
        #expect(seen.signedOut == 1)
    }
}
