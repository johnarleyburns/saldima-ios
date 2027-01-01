// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import StoreKit

import SaldimaPresentation

/// Apple takes the money and knows who gave it. The app only remembers that there was something to say thanks for.
struct AppStoreTips: TipStore {
    private static let key = "hasGivenTip"

    /// What was allowed later, or while the app was closed. Lives as long as the app.
    static func listen() {
        Task.detached {
            for await result in Transaction.updates { await take(result) }
        }
    }

    @discardableResult
    private static func take(_ result: VerificationResult<Transaction>) async -> Bool {
        guard case .verified(let transaction) = result, Tip.products.contains(transaction.productID) else { return false }
        if transaction.revocationDate == nil { UserDefaults.standard.set(true, forKey: key) }
        await transaction.finish()
        return transaction.revocationDate == nil
    }

    func tips() async throws -> [Tip] {
        try await Product.products(for: Tip.products).sorted { $0.price < $1.price }.map { Tip(id: $0.id, name: $0.displayName, price: $0.displayPrice) }
    }

    func give(_ id: String) async throws -> TipResult {
        guard let product = try await Product.products(for: [id]).first else { throw StoreKitError.notAvailableInStorefront }
        switch try await product.purchase() {
        case .success(let result):
            guard await Self.take(result) else { throw StoreKitError.unknown }
            return .given
        case .userCancelled: return .cancelled
        case .pending: return .waiting
        @unknown default: return .cancelled
        }
    }

    var hasGiven: Bool { UserDefaults.standard.bool(forKey: Self.key) }
}
