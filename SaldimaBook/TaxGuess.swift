// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// Which line of the American return an account belongs on, by its name. Somebody looks at it before it counts.
public struct TaxGuess: Equatable, Sendable {
    /// The number of a line, one of `TaxExtra`, "000" for the report alone, or nil for an account that is not on the return.
    public let code: String?
    /// The name says it clearly.
    public let isSure: Bool

    /// The names from the top down, in English.
    public static func guess(_ path: [String], isIncome: Bool, for use: TaxUse) -> TaxGuess {
        let names = path.map(words), own = names.last ?? " ", around = names.dropLast().joined()
        let isBusiness = use.isBusiness || use == .everything && has(around, ["business", "schedule c", "self employ", "freelance", "consulting"])
        if use == .rental || use == .everything && has(around, ["rental", "airbnb", "vrbo", "schedule e"]) {
            if let found = first(in: isIncome ? rents : upkeep, own) ?? first(in: isIncome ? rents : upkeep, around, isSure: false) { return found }
            return .init(code: isIncome ? "326" : "341", isSure: false)
        }
        let table = isBusiness ? (isIncome ? sales : costs) : (isIncome ? earnings : spending)
        if !isIncome {
            // "Repairs" in "Car" is about the car, and "Gas" in "Utilities" about heat.
            for (parents, code, except) in isBusiness ? businessGroups : [] where has(around, parents) && !has(own, except) { return .init(code: code, isSure: true) }
            if !isBusiness, has(around + own, ["tax", "withh", "payroll", "paycheck"]), let tax = first(in: taxes, own) { return spouse(tax, own + around) }
        }
        if let found = first(in: table, own) ?? first(in: table, around, isSure: false) { return isBusiness ? found : spouse(found, own + around) }
        switch (isBusiness, isIncome) {
        case (true, true): return .init(code: "293", isSure: false)
        case (true, false): return .init(code: "302", isSure: false)
        case (false, true): return .init(code: nil, isSure: false)
        case (false, false): return .init(code: nil, isSure: true)
        }
    }

    // MARK: Words

    /// " car truck " of "Car & Truck".
    private static func words(_ name: String) -> String {
        " " + name.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " "
    }

    /// One of them is the start of a word there. With a space at its end it is the whole word.
    private static func has(_ text: String, _ starts: [String]) -> Bool { starts.contains { text.contains(" " + $0) } }

    private struct Rule {
        let starts: [String]
        let code: String?
        let isSure: Bool
    }

    /// A line for each: the code, or "-" for none, with "!" when the name says it clearly. Then the starts of words, or whole words before "$".
    private static func rules(_ table: String) -> [Rule] {
        table.split(separator: "\n").compactMap { row in
            let parts = row.split(separator: " ", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return nil }
            let code = parts[0].replacing("!", with: "")
            return Rule(starts: parts[1].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).replacing("$", with: " ") }, code: code == "-" ? nil : code, isSure: parts[0].hasSuffix("!"))
        }
    }

    private static func first(in table: [Rule], _ text: String, isSure: Bool = true) -> TaxGuess? {
        table.first { has(text, $0.starts) }.map { .init(code: $0.code, isSure: $0.isSure && isSure) }
    }

    /// The other one of a couple has lines of their own for wages.
    private static func spouse(_ guess: TaxGuess, _ text: String) -> TaxGuess {
        let others = ["460": "506", "461": "507", "462": "508", "480": "510", "463": "509", "464": "511", "262": "481", "607": "608"]
        guard has(text, ["spouse", "wife", "husband"]), let code = guess.code, let other = others[code] else { return guess }
        return .init(code: other, isSure: guess.isSure)
    }

    // MARK: A business

    private static let businessGroups: [(parents: [String], code: String, except: [String])] = [
        (["auto ", "automobile", "car ", "truck", "vehicle"], "306", ["insur", "interest", "loan", "rent", "lease", "depreciation"]),
        (["utilit"], "318", []),
        (["cost of goods", "cogs"], "496", ["purchase", "material", "labor", "labour", "inventor", "merchandise"]),
    ]

    private static let sales = rules("""
        287 interest
        286 dividend
        - gift, transfer, reimburs, capital gain
        293 refund, discount, return, allowance
        303! other income, misc, recover, rebate, cash back
        293! sale, revenue, fee, service, commission, income, receipt, consult, project, contract, royalt, tip
        """)

    private static let costs = rules("""
        302! payroll service, payroll process
        316! payroll tax, fica, futa, suta, unemployment, employer tax, social security, medicare
        522 state income tax, state estimated
        521 federal income tax, federal tax, income tax, estimated tax, self employment tax, irs$
        314! pension, profit sharing, 401, sep$, retirement
        308! employee health, employee benefit, employee insurance, benefit
        000 health insur, medical insur, dental
        294! meal, dining, restaurant, lunch
        - entertainment, penalt, fine$, fines$, personal, owner, draw, political, life insur
        280 charit, donation
        296! sales return, customer refund, refund, returns, allowance
        494! cost of labor, direct labor, production labor
        493! purchase, cost of goods, cogs, inventor, merchandise, product cost
        495! material, raw$
        496! freight in, import dut
        685! contract labor, contractor, subcontract, freelanc, 1099, outside service, virtual assistant
        307! commission, referral, platform fee, host fee, airbnb, marketplace fee
        304! advertis, marketing, promotion, google ads, facebook ads, ads$
        C30! home office, business use of home, office in home
        C13! depreciation, section 179
        309! depletion
        299! vehicle lease, car lease, auto lease, truck lease, equipment rent, equipment lease, machine rent
        306! mileage, car$, auto$, automobile, truck, vehicle, fuel, gasoline, gas$, parking, toll
        311! mortgage
        312! interest, finance charge
        310! insurance, workers comp
        298! legal, attorney, lawyer, account, bookkeep, tax prep, professional fee, professional service, cpa$
        300! rent, lease, office rent
        313! office, postage, printing, stationery, shipping
        315! repair, maintenance, cleaning
        301! suppl, small tool
        316! licens, permit, tax, registration
        297! payroll, wage, salar
        317! travel, airfare, hotel, lodging, flight
        318! utilit, electric, water, phone, telephone, internet, mobile, cell, trash, sewer
        305! bad debt, uncollect
        302! bank, service charge, merchant, processing, credit card fee, software, subscription, dues, membership, education, training
        302! professional development, book, continuing, website, hosting, domain, web$, platform, uniform, laundry, security, hoa$
        302! management fee, amortiz, conference, research
        """)

    // MARK: Houses that are rented out

    private static let rents = rules("""
        287 interest
        286 dividend
        - gift, transfer, reimburs, capital gain, deposit
        327! royalt
        326! rent, guest, airbnb, vrbo, booking, clean, fee, income, late
        """)

    private static let upkeep = rules("""
        521 federal income tax, federal tax, income tax, estimated tax, irs$
        - principal, personal, owner, draw, penalt, fine$, fines$, improvement
        E18! depreciation, section 179
        328! advertis, marketing, listing
        331! commission, platform fee, host fee, airbnb, vrbo, booking, referral
        329! mileage, car$, auto$, automobile, truck, vehicle, fuel, gasoline, gas$, parking, toll, travel, airfare, hotel
        330! clean, laundry, maintenance, landscap, lawn, garden, pool, pest, snow
        332! insurance
        333! legal, attorney, lawyer, account, bookkeep, tax prep, professional, cpa$
        502! management, manager
        334! mortgage
        335! interest, finance charge
        336! repair
        337! suppl, linen, amenit, small tool
        338! tax, licens, permit, registration
        339! utilit, electric, water, phone, telephone, internet, cable, trash, sewer, heat
        341! hoa$, association, condo, bank, software, subscription, dues
        """)

    // MARK: A household

    private static let earnings = rules("""
        -! match, employer, gift, reimburs, cash back, rebate, transfer, opening
        479! unemployment
        266! social security
        460! salar, wage, paycheck, payroll, w 2, w2, bonus, overtime, job$
        287! interest
        286! dividend
        260 state refund, state tax refund, tax refund
        326 rent
        259 prize, award
        261 alimony
        257 other income, misc
        """)

    private static let taxes = rules("""
        522! state estimated, state est$
        521! estimated
        276! property, real estate
        -! sales tax, tax prep
        461! federal, fed$, irs$
        462! social sec, fica, oasdi
        480! medicare
        464! state
        463! local, city, county
        """)

    private static let spending = rules("""
        276! property tax, real estate tax
        535 vehicle registration, car registration
        636! student loan
        283! mortgage interest
        283 mortgage
        484 health insur, medical insur, dental insur, vision insur
        273! prescription, medicine, pharmac, drugs
        484! medical, doctor, dentist, dental, hospital, vision, optometr, health$
        485! goodwill, noncash, non cash
        -! roth
        607! hsa, health savings
        280! charit, donation, church, tithe
        262! ira$, traditional ira
        401! child care, childcare, day care, daycare
        680! educator, classroom
        """)
}
