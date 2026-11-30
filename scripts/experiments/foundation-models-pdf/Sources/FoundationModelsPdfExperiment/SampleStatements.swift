// SPDX-License-Identifier: AGPL-3.0-only
// THROWAWAY EXPERIMENT -- see ../README.md.
import Foundation

/// One transaction line as it should appear in the rendered PDF, and the
/// ground truth we compare the model's extraction against.
///
/// `verbatimFromRealSource` and `sourceNote` exist purely for provenance
/// transparency (per the owner's explicit requirement to know which rows
/// are real vs. synthetic) -- they do not affect rendering or scoring.
struct StatementLine {
    /// The date exactly as it should be printed (deliberately inconsistent
    /// formats across a statement, as real statements are).
    let date: String
    /// One or more lines of description text, as a real multi-line
    /// wrapped merchant/memo field would render.
    let descriptionLines: [String]
    /// Signed amount in cents. Negative = printed with a leading "-" or,
    /// for a few deliberately messy rows, parentheses.
    let amountCents: Int
    /// Render this row's amount in parenthesized-negative style instead of
    /// a leading minus sign (a deliberate messiness quirk from the task).
    let useParensForNegative: Bool
    /// Extra column text (e.g. merchant category on the credit-card
    /// statement). Nil where the statement has no such column.
    let category: String?
    let verbatimFromRealSource: Bool
    let sourceNote: String

    init(
        date: String,
        descriptionLines: [String],
        amountCents: Int,
        useParensForNegative: Bool = false,
        category: String? = nil,
        verbatimFromRealSource: Bool,
        sourceNote: String
    ) {
        self.date = date
        self.descriptionLines = descriptionLines
        self.amountCents = amountCents
        self.useParensForNegative = useParensForNegative
        self.category = category
        self.verbatimFromRealSource = verbatimFromRealSource
        self.sourceNote = sourceNote
    }

    var fullDescription: String { descriptionLines.joined(separator: " ") }

    /// The amount formatted exactly as it will be drawn into the PDF.
    var renderedAmountText: String {
        let magnitude = Double(abs(amountCents)) / 100.0
        let plain = String(format: "%.2f", magnitude)
        if amountCents < 0 {
            return useParensForNegative ? "(\(plain))" : "-\(plain)"
        }
        return plain
    }
}

/// Everything needed to render one synthetic statement and grade the
/// model's extraction of it.
struct SampleStatement {
    let kind: String // "checking" or "credit-card" -- used in report headers
    let title: String
    let headerLines: [String]
    let sections: [(heading: String, lines: [StatementLine])]
    let showsRunningBalance: Bool
    let columnMajorLayout: Bool
    let provenanceSummary: String

    var allLines: [StatementLine] { sections.flatMap { $0.lines } }
}

enum SampleStatements {
    // MARK: - Credit card (Discover-informed)
    //
    // Real, verbatim source: Discover's own published "How to Read a
    // Credit Card Statement" consumer-education page
    // (discover.com/credit-cards/card-smarts/how-to-read-a-credit-card-statement.html),
    // which embeds a full rendered sample statement page ("Page 3 of 8",
    // account "DISCOVER IT CARD ENDING IN 0353") served from Capital One's
    // CMS (Discover merged into Capital One). The header figures and the
    // 7 transaction rows marked `verbatimFromRealSource: true` below are
    // transcribed directly from that real, officially-published image --
    // not a bank-branded file, not redistributed, just the factual
    // transaction data Discover itself used to illustrate its own
    // statement format. Everything else is a clearly-marked synthetic
    // extension in the same style, added to reach a realistic "dozens of
    // transactions" multi-page statement for the stress test.
    static func creditCard() -> SampleStatement {
        var lines: [StatementLine] = [
            StatementLine(
                date: "09/09", descriptionLines: ["INTERNET PAYMENT - THANK YOU"],
                amountCents: -92_500, category: "Payment",
                verbatimFromRealSource: true,
                sourceNote: "Verbatim, Discover sample statement p.3"
            ),
            StatementLine(
                date: "09/09", descriptionLines: ["CASHBACK BONUS REDEMPTION PYMT/STMT CRDT"],
                amountCents: -4_000, category: "Credit",
                verbatimFromRealSource: true,
                sourceNote: "Verbatim, Discover sample statement p.3"
            ),
            StatementLine(
                date: "09/22", descriptionLines: ["AMAZON MKTPLACE PMTS", "AMZN.COM/BILLWA 64DI2WRXUVY"],
                amountCents: -3_257, category: "Credit",
                verbatimFromRealSource: true,
                sourceNote: "Verbatim, Discover sample statement p.3"
            ),
            StatementLine(
                date: "09/05",
                descriptionLines: ["DLR CANDY PALACE ANAHEIM CA", "WALT DISNEY PARKS AND RESORTS", "R1100075"],
                amountCents: 1_668, category: "Merchandise",
                verbatimFromRealSource: true,
                sourceNote: "Verbatim, Discover sample statement p.3"
            ),
            StatementLine(
                date: "09/05",
                descriptionLines: ["DLR CANDY PALACE ANAHEIM CA", "WALT DISNEY PARKS AND RESORTS", "R1100075"],
                amountCents: 2_044, category: "Merchandise",
                verbatimFromRealSource: true,
                sourceNote: "Verbatim, Discover sample statement p.3 (same merchant, two separate same-day charges -- a real near-duplicate-row stress test)"
            ),
            StatementLine(
                date: "09/05",
                descriptionLines: ["DLR THE STAR TRADER ANAHEIM CA", "WALT DISNEY PARKS AND RESORTS", "R1100249"],
                amountCents: 1_040, category: "Merchandise",
                verbatimFromRealSource: true,
                sourceNote: "Verbatim, Discover sample statement p.3"
            ),
            StatementLine(
                date: "09/05",
                descriptionLines: ["DLR CAFE DAISY ANAHEIM CA", "WALT DISNEY PARKS AND RESORTS", "R1100262"],
                amountCents: 4_446, category: "Restaurants",
                verbatimFromRealSource: true,
                sourceNote: "Verbatim, Discover sample statement p.3"
            ),
        ]

        // Synthetic extension -- same real column style (TRANS. DATE /
        // DESCRIPTION / MERCHANT CATEGORY / AMOUNT), new everyday
        // merchants, to reach a realistic multi-page "dozens of
        // transactions" statement. A few rows deliberately use a
        // different date format and parenthesized negative amounts
        // (the task's requested messiness quirks).
        let extension_: [(String, [String], Int, Bool, String)] = [
            ("09/06", ["SHELL OIL 57444201211", "SAN FRANCISCO CA"], 5_212, false, "Gas Stations"),
            ("09/06", ["TRADER JOE'S #210", "SAN FRANCISCO CA"], 8_873, false, "Supermarkets"),
            ("09/07", ["NETFLIX.COM", "NETFLIX.COM CA"], 1_549, false, "Services"),
            ("09/08", ["STARBUCKS STORE #4821", "SAN FRANCISCO CA"], 612, false, "Restaurants"),
            ("Sep 10, 2024", ["BLUE BOTTLE COFFEE", "OAKLAND CA"], 745, false, "Restaurants"),
            ("09/11", ["PG&E ONLINE PAYMENT", "SAN FRANCISCO CA"], 11_204, false, "Utilities"),
            ("09/11", ["REFUND - ZARA USA 00213", "SAN FRANCISCO CA"], -2_899, true, "Merchandise"),
            ("09/12", ["UBER TRIP", "SAN FRANCISCO CA"], 2_318, false, "Transportation"),
            ("09/12", ["UBER EATS", "SAN FRANCISCO CA"], 3_104, false, "Restaurants"),
            ("09/13", ["SAFEWAY STORE 00456", "SAN FRANCISCO CA"], 6_677, false, "Supermarkets"),
            ("09/13", ["CVS/PHARMACY #09821", "SAN FRANCISCO CA"], 2_245, false, "Drug Stores"),
            ("09/14", ["SPOTIFY USA", "NEW YORK NY"], 1_099, false, "Services"),
            ("Sep 15, 2024", ["AMTRAK .COM TICKET", "800-872-7245 DC"], 18_900, false, "Travel"),
            ("09/16", ["WHOLE FOODS MKT #10234", "SAN FRANCISCO CA"], 9_432, false, "Supermarkets"),
            ("09/16", ["EQUINOX SAN FRANCISCO", "SAN FRANCISCO CA"], 24_500, false, "Gyms"),
            ("09/17", ["APPLE.COM/BILL", "866-712-7753 CA"], 299, false, "Merchandise"),
            ("09/18", ["CHEVRON 00392817", "DALY CITY CA"], 4_801, false, "Gas Stations"),
            ("09/18", ["IN-N-OUT BURGER #142", "SAN FRANCISCO CA"], 1_387, false, "Restaurants"),
            ("09/19", ["AUTOPAY CREDIT - THANK YOU", "AUTOMATIC PAYMENT"], -16_224, true, "Payment"),
            ("09/20", ["HOME DEPOT #6621", "SAN FRANCISCO CA"], 7_755, false, "Home Improvement"),
            ("09/20", ["PETCO #2231", "SAN FRANCISCO CA"], 4_210, false, "Pet Supplies"),
            ("09/21", ["REI #042", "BERKELEY CA"], 13_499, false, "Merchandise"),
            ("09/23", ["DOORDASH*TACO BELL", "SAN FRANCISCO CA"], 2_156, false, "Restaurants"),
            ("09/24", ["LYFT RIDE THU 3PM", "SAN FRANCISCO CA"], 1_942, false, "Transportation"),
            ("09/25", ["24 HOUR FITNESS", "SAN FRANCISCO CA"], 4_499, false, "Gyms"),
            ("09/26", ["COSTCO WHSE #0109", "SOUTH SF CA"], 21_603, false, "Supermarkets"),
            ("09/27", ["AT&T*BILL PAYMENT", "800-288-2020 TX"], 9_000, false, "Utilities"),
            ("09/29", ["ADOBE CREATIVE CLOUD", "SAN JOSE CA"], 5_499, false, "Services"),
            ("10/01", ["TARGET 00034821", "SAN FRANCISCO CA"], 6_280, false, "Merchandise"),
            ("10/02", ["PANERA BREAD #601234", "SAN FRANCISCO CA"], 1_576, false, "Restaurants"),
        ]
        for (date, desc, cents, parens, category) in extension_ {
            lines.append(StatementLine(
                date: date, descriptionLines: desc, amountCents: cents,
                useParensForNegative: parens, category: category,
                verbatimFromRealSource: false,
                sourceNote: "Synthetic extension, same real Discover column style"
            ))
        }

        let header = [
            "DISCOVER IT CARD ENDING IN 0353 -- CARDMEMBER SINCE 2015",
            "Account Summary 09/07/2024 - 10/06/2024",
            "Previous Balance $758.05   Payments and Credits -$997.57   Purchases +$1,862.00",
            "Balance Transfers +$0.00   Cash Advances +$0.00   Fees Charged +$0.00   Interest Charged +$0.00",
            "New Balance: $1,622.48",
            "Credit Line $14,500   Credit Line Available $12,877",
            "Payment Information -- New Balance $1,622.48   Minimum Payment $35.00   Payment Due Date 11/05/2024",
        ]

        return SampleStatement(
            kind: "credit-card",
            title: "Discover-it-style credit card statement (synthetic, informed by Discover's own published sample)",
            headerLines: header,
            sections: [
                ("Payments and Credits", Array(lines.prefix(3))),
                ("Purchases", Array(lines.dropFirst(3))),
            ],
            showsRunningBalance: false, // real Discover statements do not show one; preserved faithfully
            columnMajorLayout: false,   // rendered in natural row-major reading order
            provenanceSummary:
                "7 of \(lines.count) rows verbatim-transcribed from Discover's own published " +
                "sample statement (discover.com/credit-cards/card-smarts/how-to-read-a-credit-card-statement.html); " +
                "remaining \(lines.count - 7) rows are a synthetic extension in the same real column style."
        )
    }

    // MARK: - Checking account (PNC-informed)
    //
    // Real, verbatim source: PNC's own published annotated "Bank
    // Statement" diagram (linked from pnc.com's "What Is a Bank Statement
    // and Why Is It Still Important" article), which shows PNC's real
    // field labels, a real account number placeholder, real balance- and
    // interest-summary figures, and the first 3 real "Activity Detail"
    // rows before the diagram is cut off ("Transactions continued on
    // back"). Those are transcribed verbatim and marked below; the
    // statement is then extended with a synthetic multi-page transaction
    // history in the same real column style, with a running-balance
    // column added (checking statements commonly show one; this is the
    // specific stress test called out in the task -- "first amount token
    // wins" heuristics misread a balance figure as the transaction
    // amount) and rendered with each row's text operators emitted in
    // reverse-of-reading-order, to simulate the worst-case PDF
    // text-extraction ordering a real table layout can produce.
    static func checking() -> SampleStatement {
        var running = 295_235 // real beginning balance, verbatim: $2,952.35

        func line(
            _ date: String, _ desc: [String], _ cents: Int, parens: Bool = false,
            verbatim: Bool = false, note: String = "Synthetic extension, same real PNC column style"
        ) -> StatementLine {
            running += cents
            let balanceText = String(format: "%.2f", Double(running) / 100.0)
            return StatementLine(
                date: date, descriptionLines: desc, amountCents: cents,
                useParensForNegative: parens, category: balanceText,
                verbatimFromRealSource: verbatim, sourceNote: note
            )
        }

        var lines: [StatementLine] = [
            line("01/03", ["Direct Deposit - ACH Credit PNC Bank XXXXX2345"], 148_400,
                 verbatim: true, note: "Verbatim, PNC bank-statement diagram"),
            line("01/09", ["Grocery store"], -12_530,
                 verbatim: true, note: "Verbatim, PNC bank-statement diagram (shown with a negative amount even though listed under \"Deposits and Other Additions\" in the real source -- preserved as a genuine real-world messiness quirk)"),
            line("01/15", ["Interest Payment"], 2,
                 verbatim: true, note: "Verbatim, PNC bank-statement diagram"),
        ]

        let extension_: [(String, [String], Int, Bool)] = [
            ("01/16", ["ACH DEBIT  COMCAST CALIFORNI", "180322  1234567  JOHN DOE"], -8_999, false),
            ("01/17", ["CHECK CARD PURCHASE", "TRADER JOE'S #210 SAN FRANCISCO CA"], -6_412, false),
            ("01/18", ["ATM WITHDRAWAL", "PNC BANK ATM #88213 SAN FRANCISCO CA"], -20_000, false),
            ("Jan 19, 2025", ["CHECK CARD PURCHASE", "SHELL OIL SAN FRANCISCO CA"], -4_820, false),
            ("01/20", ["CHECK 1042"], -45_000, false),
            ("01/21", ["CHECK CARD PURCHASE", "AMAZON.COM AMZN.COM/BILL WA"], -3_299, true),
            ("01/22", ["ONLINE TRANSFER FROM SAVINGS XXXXX7788"], 25_000, false),
            ("01/23", ["CHECK CARD PURCHASE", "WHOLE FOODS MARKET SAN FRANCISCO CA"], -9_144, false),
            ("01/23", ["CHECK CARD PURCHASE", "CVS PHARMACY #0992 SAN FRANCISCO CA"], -1_867, false),
            ("01/24", ["ACH DEBIT  CALIFORNIA DMV", "REG RENEWAL 998213"], -2_300, false),
            ("01/24", ["CHECK CARD PURCHASE", "PETCO SAN FRANCISCO CA"], -4_521, false),
            ("01/25", ["MOBILE DEPOSIT - CHECK"], 32_000, false),
            ("01/25", ["CHECK CARD PURCHASE", "IN-N-OUT BURGER SAN FRANCISCO CA"], -1_312, false),
            ("Jan 26, 2025", ["ACH DEBIT  CITY OF SF UTIL BILL", "PYMT 55421"], -7_740, false),
            ("01/26", ["CHECK CARD PURCHASE", "TARGET T-0348 SAN FRANCISCO CA"], -5_280, true),
            ("01/27", ["CHECK CARD PURCHASE", "COSTCO WHSE #0109 SOUTH SF CA"], -18_603, false),
            ("01/27", ["OVERDRAFT PROTECTION TRANSFER"], -5_000, false),
            ("01/27", ["ACH CREDIT  EMPLOYER PAYROLL", "DIRECT DEP XXXXX2345"], 148_400, false),
            ("01/10", ["CHECK CARD PURCHASE", "PEET'S COFFEE SAN FRANCISCO CA"], -612, false),
            ("01/11", ["CHECK CARD PURCHASE", "SAFEWAY STORE 00456 SAN FRANCISCO CA"], -7_288, false),
            ("Jan 12, 2025", ["ACH DEBIT  SPOTIFY USA", "SUBSCRIPTION 88213"], -1_099, false),
            ("01/13", ["CHECK CARD PURCHASE", "CHEVRON 00392817 DALY CITY CA"], -5_104, false),
            ("01/13", ["CHECK CARD PURCHASE", "REI #042 BERKELEY CA"], -13_499, true),
            ("01/14", ["CHECK 1041"], -22_000, false),
            ("01/14", ["ACH DEBIT  PG&E ONLINE PAYMENT", "UTILITY BILL 44120"], -11_204, false),
            ("01/16", ["CHECK CARD PURCHASE", "APPLE.COM/BILL 866-712-7753 CA"], -299, false),
        ]
        for (date, desc, cents, parens) in extension_ {
            lines.append(line(date, desc, cents, parens: parens))
        }

        let header = [
            "PNC Bank Statement -- Account Number 13-8484-0261",
            "Statement Period 12/29/2024 to 01/27/2025",
            "Overdraft Coverage: your account is currently opted-out",
            "Balance Summary -- Beginning balance 2,952.35",
            "Interest Summary -- Annual Percentage Yield Earned (APYE) 0.01%, Interest Paid this period 0.02",
        ]

        return SampleStatement(
            kind: "checking",
            title: "PNC-style checking account statement (synthetic, informed by PNC's own published diagram)",
            headerLines: header,
            sections: [("Activity Detail", lines)],
            showsRunningBalance: true, // the task's key stress test; see note above
            columnMajorLayout: true,   // deliberately worst-case extraction order
            provenanceSummary:
                "3 of \(lines.count) rows verbatim-transcribed from PNC's own published bank-statement " +
                "diagram (linked from pnc.com/insights/personal-finance/spend/what-is-a-bank-statement-why-it-is-still-important.html); " +
                "remaining \(lines.count - 3) rows are a synthetic extension in the same real column style, " +
                "with a running-balance column added as the task's specific stress test."
        )
    }
}
