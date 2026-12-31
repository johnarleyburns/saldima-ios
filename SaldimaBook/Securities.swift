// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

// What GnuCash 5.16 allows in its list of securities, and what it changes in the file, was found by using it.

/// A share or a fund as the book lists it.
public struct ListedSecurity: Equatable, Sendable {
    public let ref: CommodityRef
    public let name: String
    /// An ISIN, or another number that the whole world knows it by.
    public let isin: String
    /// How many parts one can be cut into.
    public let parts: Int64
    /// What desktop GnuCash shows instead of its code. Empty for none.
    public let symbol: String

    public init(ref: CommodityRef, name: String, isin: String = "", parts: Int64 = 10_000, symbol: String = "") {
        (self.ref, self.name, self.isin, self.parts, self.symbol) = (ref, name, isin, parts, symbol)
    }
}

public enum SecurityError: Error, Equatable, Sendable {
    case unknown
    case incomplete
    /// These words mean money or something of GnuCash's own.
    case reservedMarket
    case taken
    /// Accounts are kept in it.
    case inUse
}

extension BookStore {
    /// With the number of accounts that are kept in each one, but not trading accounts, and the number of its prices.
    public func securities() throws -> [(security: ListedSecurity, accounts: Int, prices: Int)] {
        guard let document else { throw BookStoreError.cannotOpen }
        var accounts: [CommodityRef: Int] = [:], prices: [CommodityRef: Int] = [:]
        for ref in document.accountUnits(withTrading: false) { accounts[ref, default: 0] += 1 }
        for price in document.prices() { prices[price.commodity, default: 0] += 1 }
        return document.securities().map { ($0, accounts[$0.ref] ?? 0, prices[$0.ref] ?? 0) }
    }

    /// Changes one everywhere in the book, or lists a new one.
    public func saveSecurity(_ old: CommodityRef?, as new: ListedSecurity) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        guard !new.ref.id.isEmpty, !new.ref.space.isEmpty, !new.name.isEmpty, (1...1_000_000_000).contains(new.parts) else { throw SecurityError.incomplete }
        guard !["CURRENCY", "ISO4217", "TEMPLATE"].contains(new.ref.space.uppercased()) else { throw SecurityError.reservedMarket }
        let known = Set(document.securities().map(\.ref))
        if let old, !known.contains(old) { throw SecurityError.unknown }
        guard old == new.ref || !known.contains(new.ref) else { throw SecurityError.taken }
        document.setSecurity(old, to: new)
        try save()
    }

    /// Takes one out with its prices. Not while an account is kept in it.
    public func removeSecurity(_ ref: CommodityRef) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        guard document.securities().contains(where: { $0.ref == ref }) else { throw SecurityError.unknown }
        guard !document.accountUnits(withTrading: true).contains(ref), !document.isCurrencyOfEntries(ref) else { throw SecurityError.inUse }
        for price in document.prices() where price.commodity == ref || price.currency == ref { document.deletePrice(price.guid) }
        document.removeSecurity(ref)
        try save()
    }
}
