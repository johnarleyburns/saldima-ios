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

    public init() {}
}

/// A line of Schedule C or E that programs have no number for, so that a GnuCash file cannot say it.
public enum TaxExtra: String, Codable, CaseIterable, Identifiable, Sendable {
    case depreciation = "C13", energy = "C27a", home = "C30", rental = "E18"

    public var id: Self { self }
    public var form: String { "Schedule " + rawValue.prefix(1) }
    /// Its number on the form.
    public var line: String { String(rawValue.dropFirst()) }
    /// In English, as on the form.
    public var name: String {
        switch self {
        case .depreciation: "Depreciation and section 179"
        case .energy: "Energy efficient commercial buildings"
        case .home: "Business use of your home"
        case .rental: "Depreciation expense or depletion"
        }
    }
}
