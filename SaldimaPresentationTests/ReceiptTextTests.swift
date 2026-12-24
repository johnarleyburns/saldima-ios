// SPDX-License-Identifier: AGPL-3.0-only
import Testing

import SaldimaClient
import SaldimaPresentation

struct ReceiptSample: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let lines: [String]
    let total: String?
    let date: String?
    let shop: String?

    init(_ name: String, _ text: String, total: String?, date: String?, shop: String?) {
        testDescription = name
        lines = text.split(separator: "\n").map(String.init)
        self.total = total
        self.date = date
        self.shop = shop
    }
}

/// All invented.
let receiptSamples = [
    ReceiptSample("plain", "HARBOR OFFICE SUPPLY\n12/22/2026\nLabels 28.71\nTax 2.37\nTOTAL 31.08",
           total: "31.08", date: "2026-12-22", shop: "Harbor Office Supply"),
    ReceiptSample("subtotal, tax and total", "Cedar Hardware\nSubtotal $40.00\nTax $3.30\nTotal $43.30\n12/01/26 14:05",
           total: "43.30", date: "2026-12-01", shop: "Cedar Hardware"),
    ReceiptSample("sub total in two words", "Pine Deli\nSUB TOTAL 10.00\nTOTAL 10.83",
           total: "10.83", date: nil, shop: "Pine Deli"),
    ReceiptSample("the amount on the next line", "Birch Books\nTOTAL\n$ 18.40\nDec 9, 2026",
           total: "18.40", date: "2026-12-09", shop: "Birch Books"),
    ReceiptSample("thousands", "Alder Electric\nTOTAL $1,234.56\n2026-11-30",
           total: "1234.56", date: "2026-11-30", shop: "Alder Electric"),
    ReceiptSample("the same total twice", "Maple Mart\nTotal 22.10\nVisa 22.10\nTotal 22.10",
           total: "22.10", date: nil, shop: "Maple Mart"),
    ReceiptSample("two different totals", "Maple Mart\nTotal 22.10\nTotal 25.00",
           total: nil, date: nil, shop: "Maple Mart"),
    ReceiptSample("nothing left to pay", "Oak Clinic\nTotal 60.00\nBalance due 0.00",
           total: "60.00", date: nil, shop: "Oak Clinic"),
    ReceiptSample("part of it paid before", "Oak Clinic\nTotal 60.00\nBalance due 20.00",
           total: nil, date: nil, shop: "Oak Clinic"),
    ReceiptSample("with a tip", "Cedar Lunch Room\nTotal 32.60\nTip 6.00\nTotal 38.60\n12/09/2026 12:41 PM",
           total: "38.60", date: "2026-12-09", shop: "Cedar Lunch Room"),
    ReceiptSample("a tip line still empty", "Cedar Lunch Room\nTotal 32.60\nTip ______\nTotal ______",
           total: nil, date: nil, shop: "Cedar Lunch Room"),
    ReceiptSample("a tip and no new total", "Cedar Lunch Room\nTotal 32.60\nGratuity 6.00",
           total: nil, date: nil, shop: "Cedar Lunch Room"),
    ReceiptSample("suggested tips", "Cedar Lunch Room\nTotal 40.00\nTip 18% 7.20\nTip 20% 8.00\nSuggested tip 9.00",
           total: "40.00", date: nil, shop: "Cedar Lunch Room"),
    ReceiptSample("a refund", "Harbor Office Supply\nREFUND\nTOTAL -31.08\n12/22/2026",
           total: nil, date: "2026-12-22", shop: "Harbor Office Supply"),
    ReceiptSample("a refund, the other ways", "Harbor Office Supply\nTOTAL (31.08)\nTOTAL 31.08-",
           total: nil, date: nil, shop: "Harbor Office Supply"),
    ReceiptSample("no total", "QUICK STOP FUEL\nPump 4\nGallons 12.345\nPrice 3.199\n46.20",
           total: nil, date: nil, shop: "Quick Stop Fuel"),
    ReceiptSample("fuel", "QUICK STOP FUEL #0231\nPump 4\nFUEL TOTAL $46.20\n12/22/26 08:14",
           total: "46.20", date: "2026-12-22", shop: "Quick Stop Fuel"),
    ReceiptSample("a day to return it by", "Birch Books\n12/20/2026\nTotal 18.40\nReturn by 12/23/2026",
           total: "18.40", date: "2026-12-20", shop: "Birch Books"),
    ReceiptSample("two days, one with the time", "Birch Books\nOrdered 12/18/2026\n12/20/2026 16:02\nTotal 18.40",
           total: "18.40", date: "2026-12-20", shop: "Birch Books"),
    ReceiptSample("two days and no way to tell", "Birch Books\n12/18/2026\n12/20/2026\nTotal 18.40",
           total: "18.40", date: nil, shop: "Birch Books"),
    ReceiptSample("a day still to come", "Birch Books\n12/28/2026\nTotal 18.40",
           total: "18.40", date: nil, shop: "Birch Books"),
    ReceiptSample("a day long ago", "Birch Books\n12/20/2016\nTotal 18.40",
           total: "18.40", date: nil, shop: "Birch Books"),
    ReceiptSample("a day that does not exist", "Birch Books\n02/30/2026\nTotal 18.40",
           total: "18.40", date: nil, shop: "Birch Books"),
    ReceiptSample("the day first, when it can only be that", "Birch Books\n22/12/2026\nTotal 18.40",
           total: "18.40", date: "2026-12-22", shop: "Birch Books"),
    ReceiptSample("the month in words", "Birch Books\n9 December 2026\nTotal 18.40",
           total: "18.40", date: "2026-12-09", shop: "Birch Books"),
    ReceiptSample("a greeting, an address and a phone number",
           "WELCOME TO\nCedar Hardware\n120 Harbor St\n555-123-4567\nTotal 5.00",
           total: "5.00", date: nil, shop: "Cedar Hardware"),
    ReceiptSample("the address first", "120 Harbor St\n(555) 123-4567\nCEDAR HARDWARE\nTotal 5.00",
           total: "5.00", date: nil, shop: "Cedar Hardware"),
    ReceiptSample("savings and items are no totals",
           "Maple Mart\nTotal savings 4.00\nTotal items 3\nTotal tax 1.10\nTotal 22.10",
           total: "22.10", date: nil, shop: "Maple Mart"),
    ReceiptSample("cash and change", "Maple Mart\nTotal 22.10\nCash 30.00\nChange 7.90",
           total: "22.10", date: nil, shop: "Maple Mart"),
    ReceiptSample("only what was paid", "Maple Mart\nAmount paid 22.10",
           total: "22.10", date: nil, shop: "Maple Mart"),
    ReceiptSample("a comma for the cents", "Maple Mart\nTotal 1.022,10\n",
           total: "1022.10", date: nil, shop: "Maple Mart"),
    ReceiptSample("nothing to read", "", total: nil, date: nil, shop: nil),
]

@Suite("Reading a receipt")
struct ReceiptTextTests {
    private let today = Day("2026-12-24")!

    @Test("finds the total, the day and the shop, or leaves them out", arguments: receiptSamples)
    func reads(sample: ReceiptSample) {
        let text = ReceiptText(lines: sample.lines, today: today)
        #expect(text.total?.rawValue == sample.total)
        #expect(text.date?.rawValue == sample.date)
        #expect(text.shop == sample.shop)
    }

    @Test("reads 03/04 the way it is written where the person lives")
    func order() {
        let lines = ["Birch Books", "03/04/2026"]
        #expect(ReceiptText(lines: lines, today: today).date == Day("2026-03-04"))
        #expect(ReceiptText(lines: lines, today: today, monthFirst: false).date == Day("2026-04-03"))
    }

    @Test("puts what stands side by side on one line")
    func lines() {
        let pieces = [
            TextPiece("31.08", left: 0.8, middle: 0.502, height: 0.02),
            TextPiece("Tax", left: 0.1, middle: 0.46, height: 0.02),
            TextPiece("TOTAL", left: 0.1, middle: 0.5, height: 0.02),
            TextPiece("2.37", left: 0.8, middle: 0.461, height: 0.02),
            TextPiece("HARBOR OFFICE SUPPLY", left: 0.2, middle: 0.1, height: 0.04),
        ]
        #expect(ReceiptText.lines(from: pieces) == ["HARBOR OFFICE SUPPLY", "Tax 2.37", "TOTAL 31.08"])
    }
}
