// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// A service that reads a person's own bank and hands out a SimpleFIN setup token.
/// SimpleFIN is an open protocol, so one way of connecting serves them all. The
/// person signs up and pays there. None of them has an agreement with Saldima.
public struct BankService: Hashable, Identifiable, Sendable {
    public let name: String
    public let site: URL
    /// Where the token is, once signed in.
    public let hint: String
    /// The end of the addresses its tokens lead to.
    private let host: String
    private let countries: Set<String>

    public var id: String { name }

    private init(_ name: String, _ site: String, host: String, hint: String, _ countries: Set<String>) {
        self.name = name
        self.site = URL(string: site)!
        self.host = host
        self.hint = hint
        self.countries = countries
    }

    // Checked on each service's own pages on 2026-12-25.

    private static let europe: Set<String> = [
        "AT", "BE", "BG", "HR", "CY", "CZ", "DK", "EE", "FI", "FR", "DE", "GR", "HU", "IE", "IT", "LV", "LT", "LU", "MT",
        "NL", "NO", "PL", "PT", "RO", "SK", "SI", "ES", "SE", "GB",
    ]

    static let simplefin = BankService(
        "SimpleFIN", "https://bridge.simplefin.org", host: "simplefin.org",
        hint: say("Connect your bank there, then open My Account, add an app connection and copy its setup token."),
        ["US", "CA"])
    static let synci = BankService(
        "Synci", "https://synci.io/destinations/simplefin", host: "synci.io",
        hint: say("Connect your bank there, then open Destinations, choose SimpleFIN and copy the setup token."),
        europe.union(["IS", "LI", "NZ"]))
    static let redbark = BankService(
        "Redbark", "https://redbark.com/simplefin", host: "redbark.com",
        hint: say("Connect your bank there, then open Settings, choose SimpleFIN and copy the setup token. Pick a plan that includes SimpleFIN."),
        ["AU", "NZ"])
    static let bankSync = BankService(
        "BankSync", "https://banksync.io/integrations/simplefin", host: "banksync.io",
        hint: say("Connect your bank there, then choose SimpleFIN and copy the setup token."),
        europe.union(["US", "CA", "AU"]))
    static let lunchFlow = BankService(
        "Lunch Flow", "https://www.lunchflow.app", host: "lunchflow.app",
        hint: say("Connect your bank there, then add a SimpleFIN destination and copy its setup token."),
        europe.union(["US", "CA", "NZ", "BR", "SG", "HK", "TH", "MY", "PH", "VN", "ID"]))

    /// The one to suggest first comes first.
    static let all = [simplefin, synci, redbark, bankSync, lunchFlow]

    /// For a country such as "US". Empty where none is known.
    public static func serving(_ country: String) -> [BankService] { all.filter { $0.countries.contains(country) } }

    /// Every country that has one.
    public static let countries: Set<String> = all.reduce(into: []) { $0.formUnion($1.countries) }

    /// What to call whoever is behind an address.
    static func name(of address: String) -> String {
        if let german = GermanBank(address) { return german.name }
        guard let host = URL(string: address)?.host()?.lowercased() else { return say("The bank service") }
        return all.first { host == $0.host || host.hasSuffix(".\($0.host)") }?.name ?? say("The bank service")
    }
}
