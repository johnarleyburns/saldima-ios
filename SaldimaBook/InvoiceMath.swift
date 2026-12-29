// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// Taken off a line of an invoice.
public struct LineDiscount: Equatable, Hashable, Sendable {
    /// Which comes first, the discount or the sales tax. The words are those in the file.
    public enum Order: String, Codable, CaseIterable, Sendable {
        /// The tax is on what is left after the discount.
        case beforeTax = "PRETAX"
        /// Both are on the full price.
        case together = "SAMETIME"
        /// The discount is on the price with the tax, and the tax on the full price.
        case afterTax = "POSTTAX"
    }

    public var amount: Money
    /// Otherwise it is money.
    public var isPercent: Bool
    public var order: Order

    public init(amount: Money, isPercent: Bool, order: Order = .beforeTax) {
        self.amount = amount
        self.isPercent = isPercent
        self.order = order
    }
}

/// Sales tax on a line.
public struct LineTax: Equatable, Hashable, Sendable {
    public var table: Guid
    /// The price has the tax in it.
    public var isIncluded: Bool

    public init(table: Guid, isIncluded: Bool = false) {
        self.table = table
        self.isIncluded = isIncluded
    }
}

/// What the lines of an invoice come to, to the smallest coin of its currency as GnuCash has it. The answers it
/// gave are in `Fixtures/answers/taxes.json`, `taxes-yen.json` and `taxes-dinar.json`.
public struct WorkedLines: Equatable, Sendable {
    public struct Share: Equatable, Sendable {
        public let account: Guid
        public let amount: Money
    }

    /// Each line after its discount and without its tax, rounded by itself.
    public let nets: [Money]
    /// The tax on each line, rounded by itself. Together they can be a cent off the taxes.
    public let lineTaxes: [Money]
    /// For each tax account, added up exactly and rounded once.
    public let taxes: [Share]
    public let total: Money

    public init(_ lines: [DocumentLine], coins: Int64 = 100, table: (Guid) -> TaxTable?) throws {
        var nets: [Money] = [], lineTaxes: [Money] = [], sums: [(account: Guid, amount: Exact)] = [], total = Money.zero
        for line in lines {
            let (net, taxes) = try Self.work(line, table)
            let rounded = try net.rounded(to: coins)
            nets.append(rounded)
            total = try Money.add(total, rounded)
            lineTaxes.append(try taxes.reduce(Exact.zero) { try $0.plus($1.amount) }.rounded(to: coins))
            for tax in taxes {
                if let index = sums.firstIndex(where: { $0.account == tax.account }) {
                    sums[index].amount = try sums[index].amount.plus(tax.amount)
                } else {
                    sums.append(tax)
                }
            }
        }
        let taxes = try sums.map { Share(account: $0.account, amount: try $0.amount.rounded(to: coins)) }
        self.nets = nets
        self.lineTaxes = lineTaxes
        self.taxes = taxes
        self.total = try taxes.reduce(total) { try Money.add($0, $1.amount) }
    }

    private static func work(_ line: DocumentLine, _ table: (Guid) -> TaxTable?) throws -> (net: Exact, taxes: [(account: Guid, amount: Exact)]) {
        var price = try Exact(line.quantity).times(Exact(line.price)), rates: [TaxTableEntry] = []
        if let tax = line.tax {
            guard let found = table(tax.table) else { throw BusinessError.unknownTax }
            rates = found.entries
            if tax.isIncluded {
                var percents = Exact.zero
                for rate in rates {
                    if rate.type == .percent { percents = try percents.plus(Exact(rate.amount)) } else { price = try price.minus(Exact(rate.amount)) }
                }
                price = try price.dividedBy(Exact.one.plus(percents.hundredth()))
            }
        }
        func taxes(on base: Exact) throws -> [(account: Guid, amount: Exact)] {
            try rates.map { ($0.accountGuid, $0.type == .percent ? try base.times(Exact($0.amount).hundredth()) : Exact($0.amount)) }
        }
        guard let discount = line.discount else { return (price, try taxes(on: price)) }
        func off(_ base: Exact) throws -> Exact {
            discount.isPercent ? try base.times(Exact(discount.amount).hundredth()) : Exact(discount.amount)
        }
        switch discount.order {
        case .beforeTax:
            let net = try price.minus(off(price))
            return (net, try taxes(on: net))
        case .together: return (try price.minus(off(price)), try taxes(on: price))
        case .afterTax:
            let taxes = try taxes(on: price)
            return (try price.minus(off(taxes.reduce(price) { try $0.plus($1.amount) })), taxes)
        }
    }
}

/// A fraction with room for a price, a quantity and several rates. It never rounds.
private struct Exact {
    static let zero = Exact(top: 0, bottom: 1), one = Exact(top: 1, bottom: 1)

    let top: Int128
    let bottom: Int128

    private init(top: Int128, bottom: Int128) { (self.top, self.bottom) = (top, bottom) }

    init(_ money: Money) { self.init(top: Int128(money.num), bottom: Int128(money.denom)) }

    private init(reducing top: (Int128, Bool), _ bottom: (Int128, Bool)) throws {
        guard !top.1, !bottom.1, bottom.0 != 0, top.0 != .min, bottom.0 != .min else { throw MoneyError.overflow }
        var (a, b) = (top.0.magnitude, bottom.0.magnitude)
        while b != 0 { (a, b) = (b, a % b) }
        let common = Int128(a), sign: Int128 = bottom.0 < 0 ? -1 : 1
        self.init(top: top.0 / common * sign, bottom: bottom.0 / common * sign)
    }

    func times(_ other: Exact) throws -> Exact {
        try Exact(reducing: top.multipliedReportingOverflow(by: other.top), bottom.multipliedReportingOverflow(by: other.bottom))
    }

    func dividedBy(_ other: Exact) throws -> Exact {
        try Exact(reducing: top.multipliedReportingOverflow(by: other.bottom), bottom.multipliedReportingOverflow(by: other.top))
    }

    func hundredth() throws -> Exact { try times(Exact(top: 1, bottom: 100)) }

    func plus(_ other: Exact) throws -> Exact {
        let (left, isLeftTooMuch) = top.multipliedReportingOverflow(by: other.bottom)
        let (right, isRightTooMuch) = other.top.multipliedReportingOverflow(by: bottom)
        let (sum, isSumTooMuch) = left.addingReportingOverflow(right)
        return try Exact(reducing: (sum, isLeftTooMuch || isRightTooMuch || isSumTooMuch), bottom.multipliedReportingOverflow(by: other.bottom))
    }

    func minus(_ other: Exact) throws -> Exact { try plus(Exact(top: -other.top, bottom: other.bottom)) }

    /// Half a coin goes away from zero.
    func rounded(to coins: Int64) throws -> Money {
        let (scaled, isTooMuch) = top.magnitude.multipliedReportingOverflow(by: UInt128(coins) * 2)
        guard !isTooMuch, scaled < UInt128.max / 2 else { throw MoneyError.overflow }
        let units = (scaled + bottom.magnitude) / (bottom.magnitude * 2)
        guard let units = Int64(exactly: units) else { throw MoneyError.overflow }
        return try Money(num: top < 0 ? -units : units, denom: coins)
    }
}
