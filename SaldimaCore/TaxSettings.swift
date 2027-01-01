// SPDX-License-Identifier: AGPL-3.0-only

/// What a book is for on the American return of a person.
public enum TaxUse: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Private and business money together.
    case everything
    /// One business of one person, on one Schedule C.
    case business
    /// A business of a married couple without a partnership. Each of the two has a Schedule C with a share of everything.
    case jointVenture
    /// Houses and apartments that are rented out, on Schedule E.
    case rental
    /// Wages, savings and what can be deducted, but no business.
    case household

    public var id: Self { self }
    public var isBusiness: Bool { self == .business || self == .jointVenture }
}

/// What Saldima wants to know for the return beyond what a GnuCash file says. It stands beside the book.
public struct TaxSettings: Codable, Equatable, Hashable, Sendable {
    public var use = TaxUse.everything
    /// Of a couple. An empty name is one that nobody typed.
    public var first = "", second = ""
    /// What of everything is the first one's, in percent.
    public var share = 50
    /// What of the meals can be deducted, in percent.
    public var meals = 50
    /// By the year. Nil in settings from before there was any.
    public var rentalYears: [String: RentalYear]?
    /// What the first business had in stock, by the year.
    public var stock: [String: Stock]?
    /// Accounts of an IRA or an HSA, by their numbers.
    public var savings: [String: SavingsKind]?

    public init() {}

    /// A year begins with what the last one ended with, unless somebody said something else.
    public func stock(in year: Int) -> Stock {
        var now = stock?[String(year)] ?? Stock()
        if now.start == nil { now.start = stock?[String(year - 1)]?.end }
        return now
    }
}

/// Goods at what they cost, on the first and the last day of a year: lines 35 and 41 of Schedule C.
public struct Stock: Codable, Equatable, Hashable, Sendable {
    public var start: Money?
    public var end: Money?

    public init(start: Money? = nil, end: Money? = nil) { (self.start, self.end) = (start, end) }
}

/// Savings whose payments can be deducted, and who has them.
public enum SavingsKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case ira, spouse, health

    public var id: Self { self }
}

/// A line of Schedule C or E that programs have no number for, so that a GnuCash file cannot say it.
public enum TaxExtra: String, Codable, CaseIterable, Identifiable, Sendable {
    case depreciation = "C13", energy = "C27a", home = "C30", rental = "E18"
    /// Since 2026 this interest has its own line. Before, it is other interest.
    case vehicleLoan = "C16b", rentalVehicleLoan = "E13a"

    public var id: Self { self }
    public var form: String { "Schedule " + rawValue.prefix(1) }
    /// Its number on the form.
    public var line: String { String(rawValue.dropFirst()) }
    public func line(in year: Int) -> String { self == .rentalVehicleLoan && year < 2026 ? "13" : line }
    /// In English, as on the form.
    public var name: String {
        switch self {
        case .depreciation: "Depreciation and section 179"
        case .energy: "Energy efficient commercial buildings"
        case .home: "Business use of your home"
        case .rental: "Depreciation expense or depletion"
        case .vehicleLoan, .rentalVehicleLoan: "Interest on a loan for a vehicle"
        }
    }
}
