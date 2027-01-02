// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// How a person gets into a German bank. All of it but the PIN is kept, in the Keychain, on this phone only.
public struct FinTSAccess: Codable, Equatable, Sendable {
    /// The bank's number, eight digits.
    public let bank: String
    public let address: URL
    public let user: String
    /// Most banks have only the user.
    public let customer: String
    /// The bank's own number for this phone. "0" until it gave one.
    public var system = "0"
    public var method: FinTSMethod?
    public var medium: String?

    public init(bank: String, address: URL, user: String, customer: String? = nil) {
        (self.bank, self.address, self.user) = (bank, address, user)
        self.customer = customer.flatMap { $0.isEmpty ? nil : $0 } ?? user
    }
}

/// One of the ways in which a bank lets a person confirm something.
public struct FinTSMethod: Codable, Equatable, Hashable, Identifiable, Sendable {
    /// "Sicherheitsfunktion", such as 912.
    public let id: String
    public let name: String
    /// The version of HKTAN that knows it.
    public let version: Int
    /// It is confirmed in the bank's own app, and nothing has to be typed.
    public let isDecoupled: Bool
    /// It wants to know which phone or card.
    public let needsMedium: Bool
    /// Seconds before it can be asked whether it was confirmed, the first time and after that.
    public let firstWait: Int
    public let nextWait: Int
    /// How often it may be asked. 0 is as often as one likes.
    public let mostQuestions: Int
}

/// What the bank wants the person to do before it goes on.
public struct FinTSChallenge: Equatable, Sendable {
    public let text: String
    /// A picture to photograph or scan with the bank's app or device.
    public let picture: Data?
    public let isDecoupled: Bool
    let reference: String
}

public struct FinTSAccount: Equatable, Sendable {
    public let iban: String
    public let bic: String
    public let number: String
    public let part: String
    public let bank: String
    public let owner: String
    public let name: String
    public let currency: String
    /// What the bank lets this person do with it, such as "HKKAZ".
    let allowed: Set<String>

    public var id: String { iban.isEmpty ? [bank, number, part].joined(separator: "-") : iban }
}

public enum FinTSTrouble: Error, Equatable, Sendable {
    /// This build has no registration of its own.
    case noRegistration
    case unreachable
    /// The answer was none that makes sense.
    case broken
    case wrongPin
    case blocked
    /// The bank does not know the app's number yet. It can take weeks after the registration.
    case unknownProduct
    case wrongTan
    /// It was not confirmed in time.
    case tooLate
    /// The bank may have carried out a transfer, or not. It must not be sent again before somebody has looked.
    case uncertain
    /// In the bank's own words.
    case refused(String)
}

/// A message as the bank writes it: 0 is good, 3 a remark and 9 an error.
struct FinTSCode: Equatable, Sendable {
    let code: String
    let text: String
    let values: [String]
    let segment: Int?
}
