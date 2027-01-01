// SPDX-License-Identifier: AGPL-3.0-only

/// The kinds of rental property that Schedule E knows, by its own numbers. Royalties (6) are no house.
public enum RentalKind: Int, Codable, CaseIterable, Identifiable, Sendable {
    case family = 1, severalFamilies = 2, shortTerm = 3, commercial = 4, land = 5, ownBusiness = 7, other = 8

    public var id: Self { self }
}

/// How long it was rented out at a fair price in one year, and how long somebody of the family used it.
public struct RentalDays: Codable, Equatable, Hashable, Sendable {
    public var rented: Int
    public var own: Int

    public init(rented: Int = 365, own: Int = 0) { (self.rented, self.own) = (rented, own) }

    /// For the IRS it is then a home as well: used for more than 14 days, and for more than a tenth of the days that it was rented.
    public var isHome: Bool { own > 14 && own * 10 > rented }
    /// Then neither its rent nor its costs go on Schedule E.
    public var isLeftOut: Bool { isHome && rented < 15 }
}

/// How somebody with a house files. It decides how much of a loss counts.
public enum LossFiling: String, Codable, CaseIterable, Identifiable, Sendable {
    /// One person, or a couple on one return.
    case whole
    /// A separate return of somebody who lived apart from the other one all year, or together.
    case apart, separate

    public var id: Self { self }
}

/// What decides in one year how much of the losses of houses counts.
public struct RentalYear: Codable, Equatable, Hashable, Sendable {
    /// The modified adjusted gross income.
    public var income: Money?
    public var filing: LossFiling

    public init(income: Money? = nil, filing: LossFiling = .whole) { (self.income, self.filing) = (income, filing) }
}

/// A house or apartment that is rented out. It stands beside the book, as a GnuCash file has no place for it.
public struct RentalHouse: Codable, Equatable, Hashable, Identifiable, Sendable {
    /// The number that its accounts have on the return: 1 is the first property.
    public var number: Int
    public var address: String
    public var kind: RentalKind
    /// By the year.
    public var days: [String: RentalDays]
    /// By the year: losses of the years before that were not allowed then.
    public var carried: [String: Money]?
    /// The limit for losses does not reach it: its owner works in it, and guests stay for 7 days or less, or the owner's trade is real estate.
    public var isFree: Bool?

    public var id: Int { number }

    public init(number: Int, address: String, kind: RentalKind = .family, days: [String: RentalDays] = [:]) {
        (self.number, self.address, self.kind, self.days) = (number, address, kind, days)
    }

    /// Its column on the form: A, B or C.
    public static func letter(ofPlace place: Int) -> String { ["A", "B", "C"][place % 3] }
}
