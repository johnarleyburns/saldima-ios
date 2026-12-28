// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaBook
import SaldimaClient
import SaldimaCore
import SaldimaPresentation
import SaldimaTestKit

/// What the app writes must be a book that desktop GnuCash accepts as its own.
/// With DESKTOP set to a folder, the books go there for scripts/desktop-check.py,
/// which opens them in the real engine.
@Suite("Books for desktop GnuCash")
struct DesktopTests {
    private let phone = Phone()

    private func file() throws -> Data { try Data(contentsOf: phone.books.file(of: try #require(phone.books.open).id)) }

    /// `written` names what the app wrote itself, when that is not everything.
    private func handOver(_ name: String, _ file: Data, written: [Guid]? = nil) async throws {
        guard let folder = ProcessInfo.processInfo.environment["DESKTOP"] else { return }
        let url = URL(fileURLWithPath: folder).appendingPathComponent("\(name).gnucash")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try file.write(to: url)
        let store = try BookStore(url: url)
        let transactions = try await store.transactions()
        func flat(_ accounts: [Account]) -> [Account] { accounts.flatMap { [$0] + flat($0.children) } }
        var balances = Dictionary(uniqueKeysWithValues: flat(try await store.accounts()).map { ($0.guid.rawValue, Int64(0)) })
        for split in transactions.flatMap(\.splits) {
            balances[split.accountGuid.rawValue, default: 0] += split.value.num * (100 / split.value.denom)
        }
        struct Right: Encodable {
            let balances: [String: Int64], transactions: Int, days: [String: String]
            /// By number: what it comes to, what is open, and when it is due.
            let documents: [String: Document]
            /// What the plans move in 2027, by the name of the account, without a sign.
            let planned: [String: Int64]
            /// What each budget comes to, by its name: income less expenses in cents.
            let budgets: [String: Int64]
        }
        struct Document: Encodable { let job: String?, kind: String, total: Int64?, open: Int64, due: String?, partner: String, lines: [String] }
        func cents(_ money: Money) -> Int64 { money.num * (100 / money.denom) }
        let partners = Dictionary(
            uniqueKeysWithValues: try await (store.partners(.invoice) + store.partners(.bill) + store.partners(.voucher)).map { ($0.id, $0.fields.name) })
        let jobs = Dictionary(uniqueKeysWithValues: try await store.jobs().map { ($0.id, $0.name) })
        let documents = try await store.documents().map { found in
            ("\(found.kind.rawValue) \(found.number)", Document(
                job: found.job.flatMap { jobs[$0] }, kind: found.kind.rawValue, total: found.total.map { cents($0) * (found.isCreditNote ? -1 : 1) }, open: cents(found.open),
                // GnuCash keeps this one as a moment, and tells another day in another part of the world.
                // For a draft only the app knows it.
                due: found.posted == nil ? nil : written == nil || found.transaction.map { written?.contains($0) == true } == true ? found.due : nil,
                partner: partners[found.partner] ?? "", lines: found.lines.map(\.text)))
        }
        let names = Dictionary(uniqueKeysWithValues: flat(try await store.accounts()).map { ($0.guid, $0.name) })
        let planned = try await store.plannedChanges(from: "2027-01-01", to: "2027-12-31").map { (names[$0.key] ?? "", Int64(cents($0.value).magnitude)) }
        var budgets: [String: Int64] = [:]
        for one in try await store.budgets() {
            let net = try await store.budgetBook(one.guid).incomeStatement().last?.amounts.first ?? nil
            budgets[one.name] = cents(net ?? .zero)
        }
        let days = transactions.filter { written?.contains($0.guid) ?? true }.map { ($0.guid.rawValue, $0.date) }
        try JSONEncoder().encode(Right(
            balances: balances, transactions: transactions.count, days: Dictionary(uniqueKeysWithValues: days),
            documents: Dictionary(uniqueKeysWithValues: documents), planned: Dictionary(uniqueKeysWithValues: planned), budgets: budgets))
            .write(to: url.deletingPathExtension().appendingPathExtension("json"))
    }

    /// Every account but the root, and every transaction, says its currency.
    private func check(_ file: Data, _ currency: String) throws {
        let xml = try #require(BookText.xml(of: file))
        let accounts = xml.components(separatedBy: "<gnc:account ").dropFirst()
        #expect(accounts.count > 5)
        for account in accounts where !account.contains("<act:type>ROOT<") {
            #expect(account.contains("<act:commodity>") && account.contains(">\(currency)</cmdty:id>"))
            #expect(account.contains("<act:commodity-scu>100<"))
        }
        // With two, GnuCash takes the last one, and shows an empty book.
        #expect(accounts.count { $0.contains("<act:type>ROOT<") } == 1)
        for transaction in xml.components(separatedBy: "<gnc:transaction ").dropFirst() {
            #expect(transaction.contains("<trn:currency>") && transaction.contains(">\(currency)</cmdty:id>"))
        }
    }

    @Test("a big book, after an entry, a change, a deletion, a match and a new account")
    func edited() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/books/gronewald-gl-2024-12.gnucash")
        let book = try await phone.books.add(Data(contentsOf: url), named: "Big.gnucash", clock: phone.clock, ids: phone.ids)
        let store = try BookStore(url: phone.books.file(of: book.id))
        let accounts = try await store.accounts()
        let bank = try #require(accounts.first { $0.name == "Bank (Postbank)" }?.guid)
        let new = try await store.createAccount(.init(name: "Coffee & tea", type: .expense), ids: phone.ids)
        try await phone.post(store, "2024-12-30", "Größe <3 & \"mehr\"", from: bank, to: new, 12_34)
        let other = try #require(try await store.transactions().last)
        _ = try await store.record([.match(bankId: "bank-1", transaction: other.guid)], ids: phone.ids)
        let old = try await store.transactions().filter { !$0.description.hasPrefix("Größe") }.prefix(3)
        let changed = try #require(old.first { $0.splits.count == 2 })
        let (one, two) = (changed.splits[0], changed.splits[1])
        let less = try Money(num: one.value.num / 2, denom: one.value.denom)
        try await store.changeTransaction(changed.guid, date: "2024-12-29", description: "Changed & moved", splits: [
            SplitChange(guid: try #require(one.guid), accountGuid: one.accountGuid, value: less),
            SplitChange(guid: try #require(two.guid), accountGuid: new, value: less.negated()),
        ])
        try await store.deleteTransaction(try #require(old.first { $0.guid != changed.guid }).guid)
        try check(file(), "EUR")
        let own = try #require(try await store.transactions().first { $0.description.hasPrefix("Größe") }).guid
        try await handOver("edited", file(), written: [own, changed.guid])
    }

    @Test("a book the app made")
    func made() async throws {
        try await phone.addBook { store, accounts in
            let bank = try need(accounts, "BANK"), income = try need(accounts, "INCOME")
            try await phone.post(store, "2027-01-05", "Sale", from: income, to: bank, 500_00)
            try await phone.post(store, "2027-01-06", "Rent", from: bank, to: try need(accounts, "EXPENSE"), 80_50)
            let expense = try need(accounts, "EXPENSE")
            let split = try await store.post(
                date: "2027-01-07", description: "Split",
                splits: [
                    StoredSplit(accountGuid: expense, value: try Money(num: 7_00, denom: 100), memo: "tea & cake"),
                    StoredSplit(accountGuid: expense, value: try Money(num: 3_00, denom: 100)),
                    StoredSplit(accountGuid: bank, value: try Money(num: -10_00, denom: 100)),
                ],
                number: "17", notes: "for <all>", ids: phone.ids)
            let sides = try #require(try await store.transactions().first { $0.guid == split }).splits.compactMap(\.guid)
            try await store.changeTransaction(
                split, date: "2027-01-08", description: "Split again",
                splits: [SplitChange(guid: sides[2], accountGuid: bank, value: try Money(num: -9_00, denom: 100), memo: "card")],
                removing: [sides[1]],
                adding: [StoredSplit(accountGuid: expense, value: try Money(num: 2_00, denom: 100), guid: phone.ids.guid())],
                number: "18")
            try await phone.post(store, "2027-01-09", "Twice", from: bank, to: expense, 5_00)
            let twice = try #require(try await store.transactions().first { $0.description == "Twice" }).guid
            try await store.voidTransaction(twice, reason: "Paid twice", voidTime: "2027-01-10 09:30:00 +0000")
        }
        try check(file(), "USD")
        try await handOver("made", file())
    }

    @Test("invoices and bills: drafts, posted, taken back, and paid in part and in full")
    func business() async throws {
        try await phone.addBook { store, accounts in
            let bank = try need(accounts, "BANK"), income = try need(accounts, "INCOME"), expense = try need(accounts, "EXPENSE")
            let ids = phone.ids
            let receivable = try await store.createAccount(.init(name: "Owed to us", type: .receivable), ids: ids)
            let payable = try await store.createAccount(.init(name: "Owed by us", type: .payable), ids: ids)
            func money(_ cents: Int64) throws -> Money { try Money(num: cents, denom: 100) }
            let client = try await store.addPartner(
                .invoice, .init(
                    name: "Tom & Ann <LLC>", contact: "Ann", address: ["1 Hill Rd", "", "Austin"], phone: "555", email: "a@example.test",
                    notes: "pays late"), ids: ids)
            let vendor = try await store.addPartner(.bill, .init(name: "Paper House"), ids: ids)
            func save(_ kind: BusinessKind, _ lines: [(String, Int64, Int64)]) async throws -> Guid {
                try await store.saveDraft(
                    kind, .init(
                        partner: kind == .invoice ? client : vendor, opened: "2027-01-05", reference: "PO 7", notes: "Thank you",
                        lines: lines.map { text, quantity, price in
                            .init(
                                day: "2027-01-05", text: text, action: "Hours", quantity: try money(quantity), price: try money(price),
                                account: kind == .invoice ? income : expense)
                        }), as: ids.guid(), ids: ids)
            }
            _ = try await save(.invoice, [("Draft", 100, 5_00)])
            // Credit notes: one used for an invoice and then given back in part, one waiting. And terms that changed.
            let terms = ids.guid()
            try await store.saveBillTerm(terms, .init(name: "Net 10", type: .days, dueDays: 10, discountDays: 5, discount: money(2_00)))
            try await store.changePartner(client, store.partners(.invoice)[0].fields, terms: .some(terms))
            func write(_ number: String, _ cents: Int64, isCredit: Bool) async throws -> Guid {
                let id = try await store.saveDraft(
                    .invoice, .init(
                        partner: client, number: number, opened: "2027-01-05", terms: terms,
                        lines: [.init(day: "2027-01-05", text: number, quantity: money(isCredit ? -1_00 : 1_00), price: money(cents), account: income)],
                        isCreditNote: isCredit), as: ids.guid(), ids: ids)
                try await store.post(document: id, on: "2027-01-06", due: "2027-02-05", account: receivable, ids: ids)
                return id
            }
            let owed = try await write("C1", 60_00, isCredit: false), credit = try await write("C2", 100_00, isCredit: true)
            try await store.use(credit: credit, for: owed, on: "2027-01-08", as: ids.guid(), holder: receivable, ids: ids)
            try await store.settle(
                document: credit, .init(id: ids.guid(), amount: money(15_00), day: "2027-01-09", account: bank), holder: receivable, ids: ids)
            try await store.saveBillTerm(terms, .init(name: "Net 10", type: .proximo, dueDays: 20, cutoffDay: -3))
            _ = try await write("C3", 12_34, isCredit: true)
            _ = try await write("C4", 43_21, isCredit: false)
            // Paid ahead: more than was open, half of it used for the next one, and the same with a bill.
            func pay(_ kind: BusinessKind, _ number: String, _ partner: Guid, _ account: Guid, _ holder: Guid, paid: Int64?) async throws {
                let id = try await store.saveDraft(
                    kind, .init(
                        partner: partner, number: number, opened: "2027-01-10",
                        lines: [.init(day: "2027-01-10", text: number, quantity: money(1_00), price: money(25_00), account: account)]), as: ids.guid(), ids: ids)
                try await store.post(document: id, on: "2027-01-10", due: "2027-02-05", account: holder, ids: ids)
                guard let paid else { return try await store.useAhead(for: id, on: "2027-01-12", ids: ids) }
                try await store.settle(
                    document: id, .init(id: ids.guid(), amount: money(paid), day: "2027-01-11", account: bank, memo: "ahead", keepsRest: true),
                    holder: holder, ids: ids)
            }
            try await pay(.invoice, "A1", client, income, receivable, paid: 75_00)
            try await pay(.invoice, "A2", client, income, receivable, paid: nil)
            try await pay(.bill, "A3", vendor, expense, payable, paid: 40_00)
            try await pay(.bill, "A4", vendor, expense, payable, paid: nil)
            // Sales tax and discounts: a draft, one posted, and one posted after the rate has changed.
            let city = try await store.createAccount(.init(name: "City tax", type: .liability), ids: ids), table = ids.guid()
            for (number, percent) in [("T1", 6_25), ("T2", 7_75), ("T3", 7_75)] as [(String, Int64)] {
                try await store.saveTaxTable(table, name: "Sales tax", [
                    .init(accountGuid: city, type: .percent, amount: money(percent)), .init(accountGuid: city, type: .value, amount: money(1_10)),
                ])
                let lines = try LineDiscount.Order.allCases.enumerated().map { index, order in
                    DocumentLine(
                        day: "2027-01-05", text: "Taxed \(index)", quantity: try money(133), price: try money(49_99 + Int64(index)), account: income,
                        discount: .init(amount: try money(12_50), isPercent: index != 1, order: order), tax: .init(table: table, isIncluded: index == 2))
                }
                let taxed = try await store.saveDraft(
                    .invoice, .init(partner: client, number: number, opened: "2027-01-05", lines: lines), as: ids.guid(), ids: ids)
                if number != "T3" { try await store.post(document: taxed, on: "2027-01-06", due: "2027-02-05", account: receivable, ids: ids) }
            }
            // For jobs: one posted and paid, and one that is a draft.
            for (kind, partner, account, holder) in [(BusinessKind.invoice, client, income, receivable), (.bill, vendor, expense, payable)] {
                let job = ids.guid()
                try await store.saveJob(.init(id: job, kind: kind, partner: partner, name: "Roof \(kind.rawValue)", reference: "PO 77"))
                for number in ["J1", "J2"] {
                    let line = DocumentLine(day: "2027-01-05", text: "Shingles", quantity: try money(100), price: try money(500_00), account: account)
                    let made = try await store.saveDraft(
                        kind, .init(partner: partner, number: number, opened: "2027-01-05", lines: [line], job: .some(job)), as: ids.guid(), ids: ids)
                    guard number == "J1" else { continue }
                    try await store.post(document: made, on: "2027-01-06", due: "2027-02-05", account: holder, ids: ids)
                    try await store.pay(document: made, money(500_00), on: "2027-01-22", account: bank, ids: ids)
                }
            }
            // What an employee paid, partly with the card of the business.
            let card = try await store.createAccount(.init(name: "Company card", type: .credit), ids: ids)
            let employee = try await store.addPartner(.voucher, .init(name: "Pat Example", card: card), ids: ids)
            for number in ["V1", "V2", "V3"] {
                let lines = try [("Taxi", 25_50, false), ("Meal", 24_00, true), ("Hotel", 99_00, true)].filter { number != "V2" || $0.2 }.map { text, price, isByCard in
                    DocumentLine(day: "2027-01-05", text: text, quantity: try money(100), price: try money(Int64(price)), account: expense, isByCard: isByCard)
                }
                let made = try await store.saveDraft(
                    .voucher, .init(partner: employee, number: number, opened: "2027-01-05", lines: lines), as: ids.guid(), ids: ids)
                guard number != "V3" else { continue }
                try await store.post(document: made, on: "2027-01-06", due: "2027-01-06", account: payable, ids: ids)
                if number == "V1" { try await store.pay(document: made, money(25_50), on: "2027-01-23", account: bank, ids: ids) }
            }
            // Bought for a customer: one line is on the invoice too, with another price.
            let source = ids.guid(), charged = ids.guid()
            try await store.saveDraft(
                .bill, .init(
                    partner: vendor, number: "X1", opened: "2027-01-05",
                    lines: ["Theirs", "Waits"].map { .init(day: "2027-01-05", text: $0, quantity: try money(300), price: try money(30_00), account: expense, isCharged: true) },
                    chargeTo: .some(client)), as: source, ids: ids)
            try await store.post(document: source, on: "2027-01-06", due: "2027-02-05", account: payable, ids: ids)
            var cost = try #require(await store.costs().first { $0.line.text == "Theirs" }?.line)
            (cost.price, cost.account) = (try money(45_00), income)
            try await store.saveDraft(.invoice, .init(partner: client, number: "X2", opened: "2027-01-07", lines: [cost]), as: charged, ids: ids)
            try await store.post(document: charged, on: "2027-01-07", due: "2027-02-06", account: receivable, ids: ids)
            let part = try await save(.invoice, [("Zebra first", 150, 33_33), ("Apple second", 125, 80_00)])
            let back = try await save(.invoice, [("Taken back", 100, 7_00)]), full = try await save(.invoice, [("Paid", 100, 9_00)])
            let bill = try await save(.bill, [("Paper", 200, 12_50)])
            for id in [part, back, full] {
                try await store.post(document: id, on: "2027-01-06", due: "2027-02-05", account: receivable, ids: ids)
            }
            try await store.post(document: bill, on: "2027-01-06", due: "2027-02-05", account: payable, ids: ids)
            try await store.unpost(document: back)
            try await store.pay(document: part, money(50_00), on: "2027-01-20", account: bank, number: "77", memo: "first", ids: ids)
            try await store.pay(document: full, money(9_00), on: "2027-01-20", account: bank, ids: ids)
            try await store.pay(document: bill, money(25_00), on: "2027-01-21", account: bank, ids: ids)
        }
        try check(file(), "USD")
        try await handOver("business", file())
        // And one that GnuCash wrote, after a change here.
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/books/business-desktop.gnucash")
        let book = try await phone.books.add(Data(contentsOf: url), named: "Desktop.gnucash", clock: phone.clock, ids: phone.ids)
        let store = try BookStore(url: phone.books.file(of: book.id))
        let all = try await store.documents()
        let draft = try #require(all.first { $0.number == "1003" }), holder = try #require(all.first { $0.number == "1001" }?.account)
        try await store.post(document: draft.id, on: "2027-01-08", due: "2027-02-08", account: holder, ids: phone.ids)
        let written = try #require(try await store.document(draft.id).transaction)
        try await handOver("business-both", Data(contentsOf: phone.books.file(of: book.id)), written: [written])
    }

    @Test("the cash basis: a part paid, the rest paid, an old deposit taken as the payment, and one taken back")
    func cashBasis() async throws {
        try await phone.addBook { store, accounts in
            let bank = try need(accounts, "BANK"), income = try need(accounts, "INCOME"), expense = try need(accounts, "EXPENSE")
            let ids = phone.ids
            let receivable = try await store.createAccount(.init(name: "Owed to us", type: .receivable), ids: ids)
            let payable = try await store.createAccount(.init(name: "Owed by us", type: .payable), ids: ids)
            let other = try await store.createAccount(.init(name: "Copies", type: .income), ids: ids)
            func money(_ cents: Int64) throws -> Money { try Money(num: cents, denom: 100) }
            try await store.setCashBasis(true)
            let client = try await store.addPartner(.invoice, .init(name: "Client"), ids: ids)
            let vendor = try await store.addPartner(.bill, .init(name: "Vendor"), ids: ids)
            func save(_ kind: BusinessKind, _ lines: [(Int64, Guid)]) async throws -> Guid {
                try await store.saveDraft(
                    kind, .init(
                        partner: kind == .invoice ? client : vendor, opened: "2027-01-05",
                        lines: lines.map { .init(day: "2027-01-05", text: "Work", quantity: try money(100), price: try money($0.0), account: $0.1) }),
                    as: ids.guid(), ids: ids)
            }
            @discardableResult
            func settle(_ id: Guid, _ cents: Int64, _ day: String, _ holder: Guid, existing: Guid? = nil) async throws -> Guid {
                try await store.settle(
                    document: id, .init(id: ids.guid(), amount: money(cents), day: day, account: bank, isCleared: true, existing: existing),
                    holder: holder, ids: ids)
            }
            let parts = try await save(.invoice, [(200_00, income), (100_00, other)])
            try await settle(parts, 100_00, "2027-02-01", receivable)
            try await settle(parts, 200_00, "2027-03-01", receivable)
            let waiting = try await save(.invoice, [(80_00, income)])
            try await settle(waiting, 30_00, "2027-02-02", receivable)
            let back = try await save(.invoice, [(9_00, income)])
            try await store.takeBack(payment: settle(back, 9_00, "2027-02-03", receivable), ids: ids)
            let old = ids.guid()
            _ = try await store.post(
                date: "2027-02-04", description: "ZELLE", splits: [
                    StoredSplit(accountGuid: bank, value: try money(55_00)), StoredSplit(accountGuid: income, value: try money(-55_00)),
                ], as: old, ids: ids)
            try await settle(save(.invoice, [(55_00, income)]), 1, "2027-01-01", receivable, existing: old)
            try await settle(save(.bill, [(25_00, expense)]), 25_00, "2027-02-05", payable)
            // One deposit for three, the last in part, and two customers.
            let second = try await store.addPartner(.invoice, .init(name: "Second client"), ids: ids)
            var three = [try await save(.invoice, [(40_00, income)]), try await save(.invoice, [(60_00, other)])]
            three.append(try await store.saveDraft(
                .invoice, .init(
                    partner: second, opened: "2027-01-07", due: "2027-02-20",
                    lines: [.init(day: "2027-01-07", text: "Work", quantity: try money(100), price: try money(70_00), account: income)]),
                as: ids.guid(), ids: ids))
            try await store.settle(
                documents: three, .init(id: ids.guid(), amount: money(150_00), day: "2027-02-06", account: bank, isCleared: true),
                holder: receivable, ids: ids)
        }
        try check(file(), "USD")
        try await handOver("cash-basis", file())
    }

    @Test("the demo book, and one in euros from every template")
    func fromTemplates() async throws {
        let demo = try await phone.books.makeDemo(today: "2027-02-28", ids: phone.ids)
        try check(demo, "USD")
        try await handOver("demo", demo)
        let showcase = try await phone.books.makeShowcase(today: "2027-02-28", ids: phone.ids).book
        try check(showcase, "USD")
        try await handOver("showcase", showcase)
        for template in BookTemplates.all {
            let file = try phone.books.make(from: template, currency: "EUR", ids: phone.ids)
            try check(file, "EUR")
            try await handOver("template-\(template.id)", file)
        }
    }

    @Test("an entry that an earlier version of the app wrote gets its currency and its day")
    func repaired() async throws {
        try await phone.addBook { store, accounts in
            try await phone.post(
                store, "2027-01-05", "Sale", from: try need(accounts, "INCOME"), to: try need(accounts, "BANK"), 500_00)
        }
        let xml = try #require(BookText.xml(of: file()))
            .replacing(/<trn:currency>.*?<\/trn:currency>/, with: "")
            .replacing(/<act:commodity>.*?<\/act:commodity>/, with: "")
            .replacing(/<act:commodity-scu>.*?<\/act:commodity-scu>/, with: "")
            .replacing(" 10:59:00 +0000", with: " 00:00:00 +0000")
            .replacing(/<slot><slot:key>date-posted<\/slot:key>.*?<\/slot>/, with: """
                <slot><slot:key>saldima/simplefin-id</slot:key><slot:value type="string">bank-1</slot:value></slot>
                """)
            .replacing("</gnc:book>", with: """
                <gnc:account version="2.0.0"><act:name>Template Root</act:name>\
                <act:id type="guid">0123456789abcdef0123456789abcdef</act:id><act:type>ROOT</act:type></gnc:account></gnc:book>
                """)
        let old = try await phone.books.add(Data(xml.utf8), named: "Old.gnucash", clock: phone.clock, ids: phone.ids)
        let store = try BookStore(url: phone.books.file(of: old.id))
        let sale = try #require(try await store.transactions().first)
        try await phone.post(store, "2027-01-06", "Next", from: sale.splits[0].accountGuid, to: sale.splits[1].accountGuid, 1_00)
        try check(file(), "USD")
        let after = try #require(BookText.xml(of: file()))
        #expect(after.contains("2027-01-05 10:59:00 +0000") && after.contains("<gdate>2027-01-05</gdate>") && after.contains(">bank-1<"))
        try await handOver("repaired", file())
    }

    @Test("plans that the app wrote are plans that GnuCash carries out")
    func plans() async throws {
        try await phone.addBook { store, ids in
            let bank = try need(ids, "BANK"), food = try need(ids, "EXPENSE")
            func plan(_ name: String, _ cents: Int64, _ recurrence: Recurrence, end: ScheduledEndCondition? = nil) async throws -> Guid {
                try await store.createScheduledTransaction(ScheduledTransactionDraft(
                    name: name, start: recurrence.start, end: end, recurrence: recurrence,
                    templateSplits: [.init(accountGuid: food, value: try Money(num: cents, denom: 100)), .init(accountGuid: bank, value: try Money(num: -cents, denom: 100))]),
                    ids: SystemIDGenerator())
            }
            _ = try await plan("Market", 42_50, Recurrence(periodType: .week, start: "2027-01-02"))
            _ = try await store.createScheduledTransaction(ScheduledTransactionDraft(
                name: "Twice a month", start: "2027-01-15", recurrence: Recurrence(periodType: .month, start: "2027-01-15"),
                also: [Recurrence(periodType: .endOfMonth, start: "2027-01-31")],
                templateSplits: [.init(accountGuid: food, value: try Money(num: 7, denom: 1), memo: "Both"), .init(accountGuid: bank, value: try Money(num: -7, denom: 1))],
                text: "Lunch", number: "3", notes: "For two"), ids: SystemIDGenerator())
            // Written once and then made into something else.
            let changed = try await plan("Changed", 99_00, Recurrence(periodType: .day, start: "2027-01-01"))
            try await store.changeScheduledTransaction(changed, to: ScheduledTransactionDraft(
                name: "Changed", start: "2027-01-12", end: .date("2027-09-30"), recurrence: Recurrence(periodType: .nthWeekday, start: "2027-01-12"),
                templateSplits: [.init(accountGuid: food, value: try Money(num: 3, denom: 1)), .init(accountGuid: bank, value: try Money(num: -3, denom: 1))]), ids: SystemIDGenerator())
            _ = try await plan("On the 31st", 10_00, Recurrence(periodType: .month, start: "2027-01-31", weekendAdjust: .back))
            // GnuCash works these out by itself, and "i" is 0 in what it says beforehand.
            _ = try await store.createScheduledTransaction(ScheduledTransactionDraft(
                name: "Shared", start: "2027-02-03", recurrence: Recurrence(periodType: .month, start: "2027-02-03"),
                templateSplits: [
                    .init(accountGuid: food, value: .zero, formula: .init(debit: "(20 + 5) * 3.10")), .init(accountGuid: bank, value: .zero, formula: .init(credit: "pmt( 1 : 1 : 38.75 : 0 : 0 )")),
                ]), ids: SystemIDGenerator())
            // Entered once by the app, so three are left for GnuCash.
            let few = try await plan("Four times", 5_01, Recurrence(periodType: .month, start: "2027-01-10"), end: .occurrences(4))
            _ = try await store.approveScheduledInstance(few, date: "2027-01-10", ids: SystemIDGenerator())
        }
        let store = try BookStore(url: phone.books.file(of: try #require(phone.books.open).id))
        #expect(try await store.plannedChanges(from: "2027-01-01", to: "2027-12-31").count == 2)
        try await handOver("plans", file())
    }

    @Test("a budget that the app made is one that GnuCash adds up to the same")
    func budgets() async throws {
        try await phone.addBook { store, ids in
            let income = try need(ids, "INCOME"), food = try need(ids, "EXPENSE")
            let budget = try await store.createBudget(BudgetDraft(name: "Next year", periodCount: 4, recurrence: Recurrence(periodType: .month, multiplier: 3, start: "2027-01-01")), ids: SystemIDGenerator())
            try await store.saveBudgetAmounts(budget, edits: try (0..<4).flatMap { period in
                [
                    .init(accountGuid: income, periodIndex: period, amount: try Money(num: -1_000_00, denom: 100)),
                    .init(accountGuid: food, periodIndex: period, amount: try Money(num: Int64(300_25 + period), denom: 100), note: period == 1 ? "Easter & more" : nil),
                ]
            })
        }
        try await handOver("budget", file())
    }

    @Test("a book in euros that also knows the dollar stays in euros")
    func currency() async throws {
        let xml = try #require(BookText.xml(of: Data(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/books/gronewald-gl-2024-12.gnucash"))))
        let dollar = "<gnc:commodity version=\"2.0.0\"><cmdty:space>CURRENCY</cmdty:space><cmdty:id>USD</cmdty:id></gnc:commodity>"
        let both = xml.replacing("<gnc:account ", with: "\(dollar)<gnc:account ", maxReplacements: 1)
        _ = try await phone.books.add(Data(both.utf8), named: "Both.gnucash", clock: phone.clock, ids: phone.ids)
        let overview = try await phone.tools.call(GetOverview())
        #expect(overview.book.currency == "EUR" && overview.totals.complete)
    }
}
