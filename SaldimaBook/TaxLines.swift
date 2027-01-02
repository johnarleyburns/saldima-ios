// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// A line of the American tax return, as programs name it to each other in a TXF file.
public struct TaxLine: Equatable, Sendable, Identifiable {
    /// What the file says about it.
    public enum Record: Equatable, Sendable {
        case amount
        /// With the name of who paid or got it, each for itself.
        case named
        /// A sale of securities, with what they had cost.
        case sale
        /// A payment for estimated taxes, with its day.
        case payment
    }

    public let code: Int
    /// In the words of the format, which are English like the return.
    public let name: String
    public let form: String
    /// There can be several of the form, such as one for each business.
    public let hasCopies: Bool
    /// Whether income goes there, or expenses. A few lines take both.
    public let takesIncome: Bool, takesExpenses: Bool
    public let record: Record
    /// Who files the form, as a book says it.
    public var filer = TaxFiler.person
    /// What stands there is the balance of accounts at the end of the year, and not what came and went.
    public var holds: Holds?

    public enum Holds: Equatable, Sendable { case assets, debts }

    public var id: Int { code }
    /// The account's name is told as that of who paid.
    public var takesPayer: Bool { record == .named || code == 522 }

    /// On no form, but wanted in the report.
    public static let reportOnly = 0

    /// In the order of the format, form by form.
    public static let all: [TaxLine] = {
        var lines: [TaxLine] = [], form = "", hasCopies = false
        for row in table.split(separator: "\n") {
            let words = row.split(separator: " ", maxSplits: 2).map(String.init)
            if words[0] == "=" {
                hasCopies = row.hasSuffix(" *")
                form = String(row.dropFirst(2).dropLast(hasCopies ? 2 : 0))
                continue
            }
            guard words.count == 3, let code = Int(words[0]) else { continue }
            let record: Record = words[1].contains("3") ? .named : words[1].contains("4") ? .sale : words[1].contains("6") ? .payment : .amount
            let (income, expenses) = (!words[1].hasPrefix("E"), !words[1].hasPrefix("I"))
            lines.append(TaxLine(code: code, name: words[2], form: form, hasCopies: hasCopies, takesIncome: income, takesExpenses: expenses, record: record))
        }
        return lines
    }()

    /// All that somebody can choose from who files this form.
    public static func lines(for filer: String) -> [TaxLine] { companies[filer] ?? all }

    private static let every = all + companies.keys.sorted().flatMap { companies[$0] ?? [] }
    private static let known = Dictionary(every.map { ($0.code, $0) }, uniquingKeysWith: { one, _ in one })
    static let places = Dictionary(every.enumerated().map { ($0.element.code, $0.offset) }, uniquingKeysWith: { one, _ in one })

    public static func of(_ code: Int) -> TaxLine? { known[code] }

    /// Nil for a line of a form that somebody else files.
    public static func of(_ code: Int, for filer: String) -> TaxLine? {
        known[code].flatMap { $0.filer == (companies[filer] == nil ? TaxFiler.person : filer) ? $0 : nil }
    }

    /// Whether an account of this kind can go there.
    public func takes(_ part: ReportPart) -> Bool {
        switch part {
        case .income: takesIncome
        case .expenses: takesExpenses
        case .assets: holds == .assets
        case .liabilities, .equity: holds == .debts
        }
    }

    /// From the public description of the Tax Exchange Format, version 042 of 2011, which its makers offer to every
    /// accounting program. Its lines that hold no amount are left out. A form stands before its lines, with a star when there
    /// can be several of it. Then the code, whether it is income (I), an expense (E) or both (B), the kind of record, and the name.
    private static let table = """
        = Form 1040
        257 I1 Other income-misc.
        258 I1 Sick pay or disab. pay
        259 I1 Prizes, awards
        261 I1 Alimony received
        262 E1 IRA contribution self
        481 E1 IRA contribution spouse
        607 E1 Med savings contrib, self
        608 E1 Med savings contrib, spouse
        609 E1 SIMPLE contrib, self
        610 E1 SIMPLE contrib, spouse
        263 E1 Keogh deduction
        516 E1 Keogh deduction, spouse
        517 E1 SEP deduction
        518 E1 SEP deduction, spouse
        264 E1 Alimony paid
        265 E1 Early withd penalty
        266 I1 Soc. Sec. income
        611 E1 Fed tax w/h, Soc. Sec. inc.
        483 I1 Soc. Sec. income, spouse
        612 E1 Fed tax w/h,Soc. Sec.,spouse
        519 I1 RR retirement income
        613 E1 Fed tax w/h, RR retire inc.
        520 I1 RR retirement inc, spouse
        614 E1 Fed tax w/h,RR retire,spouse
        268 E1 Fed. estimated tax
        521 E6 Fed est. tax, qrtrly
        269 I1 Taxable fringe benefits
        636 E1 Student loan interest
        680 E1 Educator expenses,self
        681 E1 Educator expenses,spouse
        = Schedule A
        271 E1 Subscriptions
        272 E1 Gambling losses
        273 E1 Medicine and drugs
        274 E1 Med. transport/lodging
        484 E1 Doctors, dentists, hosp.
        275 E1 State taxes
        544 E1 Local taxes
        522 E6 State est. tax, qrtrly
        276 E1 Real estate tax
        535 E1 Personal property taxes
        277 E3 Other taxes
        280 E1 Cash charity contributions
        485 E1 Non-cash charity contrib
        281 E1 Tax preparation fees
        282 E1 Investment man. fees
        283 E1 Home mortgage int. (1098)
        545 E1 Home mortgage int. (no 1098)
        284 E1 Points paid
        486 E1 Misc. (subject to 2%)
        523 E1 Misc. (not subject to 2%)
        = Schedule B
        286 I3 Total dividend income
        683 I3 Qualified dividend
        487 I3 Div inc., non-taxable
        488 I3 Div inc., capital gain dist
        615 E3 Fed tax w/h, dividend income
        287 I3 Interest income
        288 I3 US govt. interest
        289 I3 State and mun. bond int.
        290 I3 TE priv. act. bond int
        489 I3 Interest inc., non-taxable
        490 I3 Int inc., fed-tax, state-non
        491 I3 Int inc., fed-non, state-tax
        492 I3 Int inc., orig issue disc
        616 E3 Fed tax w/h, interest income
        524 I3 Seller financed mtge int.
        = Schedule C *
        293 I1 Gross receipts
        294 E1 Meals and entertainment
        493 E1 Purchases, cost of goods
        494 E1 Labor, cost of goods sold
        495 E1 Materials, cost of goods
        496 E1 Other costs, cost of goods
        296 E1 Returns and allowances
        297 E1 Wages paid
        298 E1 Legal and professional
        299 E1 Rent on vehicles, mach, eq
        300 E1 Rent on other bus prop
        301 E1 Supplies
        302 E3 Other business expense
        303 I1 Other business income
        304 E1 Advertising
        305 E1 Bad debts
        306 E1 Car and truck expenses
        307 E1 Commissions and fees
        685 E1 Contract labor
        308 E1 Employee benefits progs.
        309 E1 Depletion
        310 E1 Insurance (not health)
        311 E1 Interest expense, mortgage
        312 E1 Interest expense, other
        313 E1 Office expense
        314 E1 Pension and profit shrg
        315 E1 Repairs and maintenance
        316 E1 Taxes and licenses
        317 E1 Travel
        318 E1 Utilities
        = Schedule C-EZ *
        499 I1 Gross receipts
        500 E1 Total expenses
        = Schedule D *
        321 I4 ST gain/loss 8949 Copy A
        711 I4 ST gain/loss 8949 Copy B
        712 I4 ST gain/loss 8949 copy C
        323 I4 LT gain/loss 8949 Copy A
        713 I4 LT gain/loss 8949 Copy B
        714 I4 LT gain/loss 8949 Copy C
        673 I4 Short/Long 8949 Copy A
        715 I4 Short/Long 8949 Copy B
        716 I4 Short/Long 8949 Copy C
        682 I4 Wash Sale - 8949 Copy A
        718 I4 Wash Sale - 8949 Copy B
        644 I3 28% cap gain
        645 I3 Unrec sec 1250
        646 I3 Sec 1202 gain
        = Schedule E *
        326 I1 Rents received
        327 I1 Royalties received
        328 E1 Advertising
        329 E1 Auto and travel
        330 E1 Cleaning and maintenance
        331 E1 Commissions
        332 E1 Insurance
        333 E1 Legal and professional
        502 E1 Management fees
        334 E1 Mortgage interest exp
        335 E1 Other interest expense
        336 E1 Repairs
        337 E1 Supplies
        338 E1 Taxes
        339 E1 Utilities
        341 E3 Other expenses
        = Schedule F *
        543 E1 Car and truck expense
        344 E1 Labor hired
        345 E1 Repairs and maintenance
        346 E1 Interest expense-mort
        347 E1 Interest expense-other
        348 E1 Rent-land, animals
        349 E1 Rent-veh., mach., equip.
        350 E1 Feed purchased
        351 E1 Seed and plants purchased
        352 E1 Fertilizers and lime
        353 E1 Supplies purchased
        355 E1 Vet, breeding and medicine
        356 E1 Gasoline, fuel, oil
        357 E1 Storage and warehousing
        358 E1 Taxes
        359 E1 Insurance (not health)
        360 E1 Utilities
        361 E1 Freight and trucking
        362 E1 Conservation expense
        363 E1 Pension and profit shrg
        364 E1 Employee benefit prog.
        365 E3 Other farm expenses
        366 E1 Chemicals
        367 E1 Custom hire (mach. work)
        368 I1 Sales livestock/crops raised
        369 I1 Resales of livestock
        370 I1 Custom hire (machine work)
        371 I1 Coop. distributions
        372 I1 Agric. pgm payments
        373 I1 CCC loans-election
        374 I1 CCC loans-forfeited
        375 I1 Crop ins. proceeds-recd
        376 I1 Crop ins. proceeds-defd
        377 I1 Other farm income
        378 E1 Cost livestock for resale
        = Schedule H *
        567 E1 Cash wages paid
        568 E1 Federal tax withheld
        = Form 2106 *
        381 E1 Education expense
        382 E1 Automobile exp.
        383 E1 Travel
        384 E1 Local transportation
        385 E1 Other bus. exp.
        386 E1 Meal and entertain. exp
        387 I1 Emp. expense reimb.
        388 I1 Emp. meal exp reimb
        389 E1 Job seeking exp
        390 E1 Special clothing exp
        391 E1 Emp home office exp
        = Home Sale Worksheets *
        393 I1 Selling price of old home
        394 E1 Expense of sale
        395 E1 Basis of home sold
        = Form 2441
        401 E1 Child care - day care
        402 E1 Child care - household
        = Form 3903 *
        406 E1 Trans./store hshld goods
        407 E1 Travel and lodging
        = Form 4137 *
        505 I1 Cash/charge tips received
        = Form 4684 *
        413 E1 Basis of casualty prop
        414 I1 Insurance/reimb
        415 I1 FMV before casualty
        416 I1 FMV after casualty
        = Form 4797
        419 E4 LT dep. loss - business
        420 I4 LT dep. gain - business
        421 B4 ST dep. prop. - business
        422 E4 LT dep. loss - res. rent.
        423 I4 LT dep. gain - res. rent.
        424 B4 ST dep. prop. - res. rent.
        = Form 4835 *
        571 I1 Sale of livestock/produce
        572 I1 Total co-op distributions
        573 I1 Agricultural program paymnts
        574 I1 CCC loans reported/election
        575 I1 CCC loans forfeited/repaid
        576 I1 Crop ins. proceeds rec'd
        577 I1 Crop ins. proceeds deferred
        578 I1 Other income
        579 E1 Car and truck expenses
        580 E1 Chemicals
        581 E1 Conservation expenses
        582 E1 Custom hire (machine work)
        583 E1 Employee benefit programs
        584 E1 Feed purchased
        585 E1 Fertilizers and lime
        586 E1 Freight and trucking
        587 E1 Gasoline, fuel, and oil
        588 E1 Insurance(other than health)
        589 E1 Interest expense, mortgage
        590 E1 Interest expense, other
        591 E1 Labor hired
        592 E1 Pension/profit-sharing plans
        593 E1 Rent/lease vehicles, equip.
        594 E1 Rent/lease land, animals
        595 E1 Repairs and maintenance
        596 E1 Seeds and plants purchased
        597 E1 Storage and warehousing
        598 E1 Supplies purchased
        599 E1 Taxes
        600 E1 Utilities
        601 E1 Vet, breeding, medicine
        602 E3 Other expenses
        = Form 4952
        426 E1 Investment interest expense
        = Form 6252 *
        428 I1 Selling price
        429 I1 Debt assumed by buyer
        430 E1 Basis of property sold
        431 I1 Depreciation allowed
        432 E1 Expenses of sale
        433 I1 Gross profit percentage
        434 I1 Payments recd this year
        435 I1 Payments recd prior years
        = Form 8606 *
        438 E1 IRAs value at end of year
        439 E1 IRA contribs-nondeductible
        440 E1 IRA basis at beg of year
        = Form 8815
        442 E1 Qual. higher ed. expenses
        443 I1 Nontaxable ed. benefits
        444 I1 EE US svgs bonds proceeds
        445 I1 Post-89 EE bond face value
        = Form 8829 *
        537 E1 Deductible mortgage interest
        538 E1 Real estate taxes
        539 E1 Insurance
        540 E1 Repairs and maintenance
        541 E1 Utilities
        542 E1 Other expenses
        = Form 8839
        618 E1 Adoption fees
        619 E1 Court costs
        620 E1 Attorney fees
        621 E1 Traveling expenses
        622 E1 Other expenses
        = Form 8863
        637 E1 Hope cr. qual. expenses
        638 E1 Lifetime cr. qual. expenses
        = Schedule K-1 Worksheet *
        448 B1 Ordinary income/loss
        449 B1 Rental real est. inc/loss
        450 B1 Other rental income/loss
        451 I1 Interest income
        452 I1 Dividends
        527 I1 Royalties
        453 B1 Net ST capital gain/loss
        454 B1 Net LT capital gain/loss
        674 B1 28% rate gain(loss)
        455 I1 Guaranteed payments
        456 B1 Net sec 1231 gain/loss
        676 B1 Other Income (loss)
        528 I1 Tax-exempt interest
        679 E1 Total Foreign Taxes
        = W-2 *
        460 I1 Salary
        461 E1 Federal withholding
        462 E1 Soc Sec tax withholding
        463 E1 Local withholding
        480 E1 Medicare tax withholding
        464 E1 State withholding
        465 I1 Dependent care benefits
        267 I1 Moving exp. reimb.
        506 I1 Salary, spouse
        507 E1 Federal withholding,spouse
        508 E1 Soc Sec tax withhld, spouse
        509 E1 Local withholding, spouse
        510 E1 Medicare tax withhld, spouse
        511 E1 State withholding, spouse
        512 I1 Dependent care ben., spouse
        546 I1 Moving exp. reimb., spouse
        = W-2G *
        549 I1 Gross winnings
        550 E1 Federal tax withheld
        551 E1 State tax withheld
        = 1099-MISC *
        555 I1 Rents
        556 I1 Royalties
        557 I1 Other income
        558 E1 Federal tax withheld
        559 I1 Fishing boat proceeds
        560 I1 Medical/health payments
        561 I1 Nonemployee compensation
        562 I1 Crop insurance proceeds
        563 E1 State tax withheld
        675 I1 Gross proceeds to atty
        = 1099R *
        475 I1 Pension total dist - gross
        476 I1 Pension total dist - taxable
        529 E1 Pension federal withholding
        530 E1 Pension state withholding
        531 E1 Pension local withholding
        477 I1 IRA total dist - gross
        478 I1 IRA total dist - taxable
        532 E1 IRA federal withholding
        533 E1 IRA state withholding
        534 E1 IRA local withholding
        623 I1 SIMPLE total distrib-gross
        624 I1 SIMPLE total distrib-taxable
        625 E1 SIMPLE federal withholding
        626 E1 SIMPLE state withholding
        627 E1 SIMPLE local withholding
        = 1099-SA *
        631 I1 gross distribution
        632 I1 earnings-excess contrib
        = 1099-G *
        479 I1 Unemployment comp
        605 E1 Unemployment comp repaid
        260 I1 State and local refunds
        606 E1 Fed tax w/h,unemploymt comp
        = 1099 INT
        641 E3 Foreign tax, int
        653 E3 Investment expense, int
        = 1099 Div
        647 I3 NonTaxable distributions
        648 E3 Investment Expense, div
        649 E3 Foreign tax, div
        651 I3 Cash liquidation
        652 I3 Non-cash liquidation
        = 1099 OID
        658 I3 Other periodic int,OID
        659 E3 Early wdrawal pen, OID
        660 E3 Fed tax wheld, OID
        662 I3 OID, US treas obligl
        663 E3 Investment Expense, OID
        = 1099 Q
        672 I1 Gross distribution
        """
}
