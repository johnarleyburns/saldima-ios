// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaBook
import SaldimaClient
import SaldimaCore
@testable import SaldimaPresentation
import SaldimaTestKit

/// The right answers for a Gronewald book, worked out by scripts/gold-answers.py,
/// which shares no code with the app. All amounts are whole cents.
private struct Gold: Decodable {
    struct Account: Decodable {
        let name: String, balance: Int64, splits: Int, months: [String: Int64], page: [Row]

        static let none = Account(name: "", balance: 0, splits: 0, months: [:], page: [])

        /// The balance at the end of a month.
        func through(_ month: String) -> Int64 { months.reduce(0) { $1.key <= month ? $0 + $1.value : $0 } }
    }

    struct Row: Decodable, Equatable {
        let split: String, amount: Int64, running: Int64

        init(split: String, amount: Int64, running: Int64) {
            (self.split, self.amount, self.running) = (split, amount, running)
        }

        init(from decoder: any Decoder) throws {
            var row = try decoder.unkeyedContainer()
            split = try row.decode(String.self)
            amount = try row.decode(Int64.self)
            running = try row.decode(Int64.self)
        }
    }

    struct Year: Decodable { let income: Int64, expenses: Int64 }

    let transactions: Int, splits: Int, fingerprint: String, assets: Int64, liabilities: Int64
    let years: [String: Year], wageTax: Int, accounts: [String: Account]

    init(_ book: String) throws {
        self = try JSONDecoder().decode(Self.self, from: Data(contentsOf: fixture("gold/\(book).json")))
    }
}

private func fixture(_ path: String) -> URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/\(path)")
}

private func cents(_ amount: Amount) throws -> Int64 {
    let money = try Money.parseExact(amount.rawValue)
    return money.num * (100 / money.denom)
}

/// Every date, name, account, amount and state of every transaction, in one number.
private func fingerprint(_ transactions: [StoredTransaction]) -> String {
    var value: UInt64 = 0xCBF2_9CE4_8422_2325
    func add(_ text: String) { for byte in text.utf8 { value = (value ^ UInt64(byte)) &* 0x100_0000_01B3 } }
    for transaction in transactions.sorted(by: { $0.guid.rawValue < $1.guid.rawValue }) {
        add("\(transaction.guid)|\(transaction.date.prefix(10))|\(transaction.description)|")
        for split in transaction.splits {
            add("\(split.guid?.rawValue ?? ""),\(split.accountGuid),\(split.value.num)/\(split.value.denom),")
            add("\(split.reconcileState),\(split.memo);")
        }
        add("\n")
    }
    let text = String(value, radix: 16)
    return String(repeating: "0", count: 16 - text.count) + text
}

/// The transactions of a book file, as text, exactly as they are written.
private func blocks(_ file: Data) throws -> Set<Substring> {
    let xml = try #require(BookText.xml(of: file))
    var found: Set<Substring> = []
    var rest = Substring(xml)
    while let start = rest.range(of: "<gnc:transaction "), let end = rest.range(of: "</gnc:transaction>") {
        found.insert(rest[start.lowerBound..<end.upperBound])
        rest = rest[end.upperBound...]
    }
    return found
}

/// Every number a screen shows must be the one in the answer key, to the cent.
@Suite("Gold standard: the Gronewald books")
struct GoldTests {
    private static let months = ["gronewald-gl-2023-01", "gronewald-gl-2023-07", "gronewald-gl-2024-12"]
    private let phone = Phone()

    private func open(_ book: String) async throws -> LocalBook {
        phone.clock.set(try Date("2024-12-31T12:00:00Z", strategy: .iso8601))
        _ = try await phone.books.add(
            Data(contentsOf: fixture("books/\(book).gnucash")), named: book, clock: phone.clock, ids: phone.ids)
        return phone.tools
    }

    private func stored() throws -> BookStore { try BookStore(url: file()) }
    private func file() throws -> URL { try phone.books.file(of: try #require(phone.books.open).id) }

    private func checkOverview(_ tools: LocalBook, _ gold: Gold) async throws {
        for (year, right) in gold.years {
            phone.clock.set(try Date("\(year)-12-31T12:00:00Z", strategy: .iso8601))
            let overview = try await tools.call(GetOverview())
            #expect(try cents(overview.summary.income) == right.income)
            #expect(try cents(overview.summary.expenses) == right.expenses)
            // What was there at the end of that year, not what came later.
            func sum(_ types: Set<String>) -> Int64 {
                overview.accounts.filter { types.contains($0.type) }.reduce(0) { total, account in
                    total + (gold.accounts[account.id.rawValue] ?? .none).through("\(year)-12")
                }
            }
            let (assets, debts) = (sum(["ASSET", "BANK", "CASH", "RECEIVABLE"]), -sum(["LIABILITY", "CREDIT", "PAYABLE"]))
            #expect(try cents(overview.totals.assets) == assets)
            #expect(try cents(overview.totals.liabilities) == debts)
            if year == gold.years.keys.max() { #expect(assets == gold.assets && debts == gold.liabilities) }
            #expect(overview.totals.complete)
            for account in overview.accounts {
                #expect(try cents(account.balance) == gold.accounts[account.id.rawValue]?.balance ?? 0)
            }
            #expect(gold.accounts.keys.allSatisfy { id in overview.accounts.contains { $0.id.rawValue == id } })
        }
    }

    /// Both statements, for the months given, against the months of every account.
    private func checkStatements(_ tools: LocalBook, _ gold: Gold, months: [String]) async throws {
        let creditTypes: Set<String> = ["LIABILITY", "CREDIT", "PAYABLE", "EQUITY", "INCOME"]
        let types = Dictionary(uniqueKeysWithValues: try await tools.call(GetOverview()).accounts.map { ($0.id.rawValue, $0.type) })
        func right(_ id: String, _ cents: Int64) -> Int64 { creditTypes.contains(types[id] ?? "") ? -cents : cents }
        for month in months {
            // Only compared as text, so the 31st will do for every month.
            let last = try #require(Day("\(month)-31")), first = try #require(Day("\(month)-01"))
            let sheet = try await tools.call(GetStatement(to: last))
            let income = try await tools.call(GetStatement(from: first, to: last))
            var seen: Set<String> = []
            for line in sheet.sections.flatMap(\.lines) {
                let id = line.id.rawValue
                seen.insert(id)
                let account = gold.accounts[id] ?? .none
                #expect(try cents(line.balance) == right(id, account.through(month)), "\(month) \(line.name)")
            }
            for line in income.sections.flatMap(\.lines) {
                let id = line.id.rawValue
                seen.insert(id)
                let account = gold.accounts[id] ?? .none
                #expect(try cents(line.balance) == right(id, account.months[month] ?? 0), "\(month) \(line.name)")
            }
            // Whatever is not in there has nothing to say.
            for (id, account) in gold.accounts where !seen.contains(id) {
                let isYearly = ["INCOME", "EXPENSE"].contains(types[id] ?? "")
                let left = isYearly ? account.months[month] ?? 0 : account.through(month)
                #expect(left == 0, "\(month) \(account.name)")
            }
            #expect(sheet.otherSide == sheet.sections.first?.total && sheet.complete)
            let (earned, spent) = (try cents(income.sections[0].total), try cents(income.sections[1].total))
            #expect(try cents(income.net) == earned - spent)
        }
    }

    private func checkNewestEntries(_ tools: LocalBook, _ gold: Gold) async throws {
        for (id, right) in gold.accounts {
            let page = try await tools.call(GetAccountActivity(accountId: try #require(Guid(id)), limit: 50))
            #expect(try cents(page.balance) == right.balance)
            #expect(try page.entries.map {
                Gold.Row(split: $0.splitId.rawValue, amount: try cents($0.amount), running: try cents($0.runningBalance))
            } == right.page)
        }
    }

    @Test("a month of it: every transaction, balance, year, page and month", arguments: months)
    func month(_ book: String) async throws {
        let gold = try Gold(book)
        let tools = try await open(book)
        let transactions = try await stored().transactions()
        #expect(transactions.count == gold.transactions)
        #expect(transactions.reduce(0) { $0 + $1.splits.count } == gold.splits)
        #expect(fingerprint(transactions) == gold.fingerprint)
        try await checkOverview(tools, gold)
        try await checkNewestEntries(tools, gold)
        try await checkStatements(tools, gold, months: Set(gold.accounts.values.flatMap(\.months.keys)).sorted())

        // Going back through every page meets every entry once.
        for (id, right) in gold.accounts {
            var months: [String: Int64] = [:], seen: Set<Guid> = [], cursor: String?
            var expected = right.balance
            repeat {
                let page = try await tools.call(GetAccountActivity(accountId: try #require(Guid(id)), limit: 1000, cursor: cursor))
                for entry in page.entries {
                    #expect(seen.insert(entry.splitId).inserted)
                    #expect(try cents(entry.runningBalance) == expected)
                    expected -= try cents(entry.amount)
                    months[String(entry.date.rawValue.prefix(7)), default: 0] += try cents(entry.amount)
                }
                cursor = page.nextCursor
            } while cursor != nil
            #expect(seen.count == right.splits && expected == 0 && months == right.months)
        }
        let found = try await tools.call(SearchTransactions(query: "wage tax", limit: 10_000))
        #expect(found.transactions.count == gold.wageTax)
    }

    @Test("saving one new entry leaves the text of all others exactly as it was", arguments: months)
    func untouched(_ book: String) async throws {
        _ = try await open(book)
        let before = try blocks(Data(contentsOf: file()))
        let (income, bank) = try await twoAccounts()
        try await phone.post(try stored(), "2024-12-30", "New & <odd> \"name\"", from: income, to: bank, 12_34)
        let after = try blocks(Data(contentsOf: file()))
        #expect(after.count == before.count + 1)
        #expect(before.isSubset(of: after))
        let new = try await stored().transactions().filter { $0.description == "New & <odd> \"name\"" }
        #expect(new.count == 1)
    }

    @Test("a statement of the bank account is found in the book, and reconciles to the cent", arguments: months)
    func statement(_ book: String) async throws {
        let gold = try Gold(book)
        let tools = try await open(book)
        let (_, bank) = try await twoAccounts()
        let right = try #require(gold.accounts[bank.rawValue])
        let own = try await stored().transactions().flatMap { transaction in
            transaction.splits.filter { $0.accountGuid == bank }.map { (transaction, $0.value) }
        }
        let last = try #require(own.map { String($0.0.date.prefix(10)) }.max().flatMap(Day.init))
        let csv = try "Date;Description;Amount\n" + own.map { transaction, value in
            "\(transaction.date.prefix(10));BANK \(transaction.description.replacing(";", with: ",").replacing("\"", with: ""));\(try value.formatted(fraction: 100))\n"
        }.joined()
        let file = try StatementFile(Data(csv.utf8), named: "bank.csv", dayFirst: false)
        #expect(file.rows.count == right.splits && file.warnings.isEmpty)
        let lines = try file.rows.map { row in
            AddStatement.Line(
                date: try #require(Day(row.date)), amount: try #require(Amount(try row.amount.formatted(fraction: 100))), text: row.text)
        }
        let ending = try #require(Amount(try Money(num: right.balance, denom: 100).formatted(fraction: 100)))
        let added = try await tools.call(AddStatement(
            accountId: bank, lines: lines, balance: .init(on: last, amount: ending), file: Data(csv.utf8), fileName: "bank.csv"))
        #expect(added == .init(new: right.splits, known: 0))
        let waiting = try await tools.call(ListPendingBankTransactions(limit: 200))
        #expect(waiting.total == right.splits && waiting.items.allSatisfy { $0.possibleMatch != nil })

        let open = try await tools.call(GetReconciliation(accountId: bank, through: last))
        #expect(open.bankBalance == ending)
        func finish(_ sides: [Guid]) async throws {
            _ = try await tools.call(Reconcile(accountId: bank, through: last, ending: ending, splitIds: sides, finish: true))
        }
        let sides = open.lines.map(\.splitId)
        await #expect(throws: ToolFailure.self) { try await finish(Array(sides.dropLast())) }
        try await finish(sides)
        let after = try await tools.call(GetReconciliation(accountId: bank, through: last))
        #expect(try cents(after.starting) == right.balance && after.lines.isEmpty)
    }

    @Test("the same statement as a PDF is read whole, and never with a wrong number", arguments: months)
    func pdf(_ book: String) async throws {
        let gold = try Gold(book)
        _ = try await open(book)
        let (_, bank) = try await twoAccounts()
        let right = try #require(gold.accounts[bank.rawValue])
        let own = try await stored().transactions().flatMap { transaction in
            transaction.splits.filter { $0.accountGuid == bank }.map { (transaction, $0.value) }
        }.sorted { $0.0.date < $1.0.date }
        let lines = try own.map { transaction, value in
            PretendModel.Line(
                day: String(transaction.date.prefix(10)), text: "BANK \(transaction.description.replacing("|", with: " ").replacing("\n", with: " "))",
                cents: try cents(try #require(Amount(try value.formatted(fraction: 100)))))
        }
        let first = try #require(lines.first?.day), last = try #require(lines.last?.day)
        let file = PretendModel.pdf(from: first, to: last, opening: 0, lines)
        let reader = StatementReader(pages: try FakePages().pages(of: file))
        let read = try await reader.read(by: FakeAssistant { try PretendModel.answer($0) })
        #expect(read.rows.count == right.splits)
        #expect(try read.balance?.amount.normalized() == Money(num: right.balance, denom: 100).normalized())
        #expect(try zip(read.rows, lines).allSatisfy { row, line in
            try row.date == line.day && row.amount.normalized() == Money(num: line.cents, denom: 100).normalized()
        })
        for mistake in PretendModel.Mistake.allCases {
            await #expect(throws: StatementReader.Doubt.self) { try await reader.read(by: FakeAssistant { try PretendModel.answer($0, mistake) }) }
        }
    }

    /// What the owner wants most: twelve statements, none of it in the book yet.
    @Test("twelve statements bring the bank account back, to the cent and to the day", arguments: months)
    @MainActor func twelve(_ book: String) async throws {
        let gold = try Gold(book)
        _ = try await open(book)
        let (_, bank) = try await twoAccounts()
        let right = try #require(gold.accounts[bank.rawValue])
        let original = try stored()
        let own = try await original.transactions().filter { $0.splits.contains { $0.accountGuid == bank } }.sorted { ($0.date, $0.guid.rawValue) < ($1.date, $1.guid.rawValue) }
        let lines = try own.flatMap { transaction in
            try transaction.splits.filter { $0.accountGuid == bank }.map { split in
                PretendModel.Line(
                    day: String(transaction.date.prefix(10)), text: "NO \(transaction.guid.rawValue.prefix(8).map { "abcdefghijklmnop".map(String.init)[Int(String($0), radix: 16) ?? 0] }.joined())",
                    cents: try cents(try #require(Amount(try split.value.formatted(fraction: 100)))))
            }
        }
        #expect(lines.count == right.splits)
        for transaction in own { try await original.deleteTransaction(transaction.guid) }
        await original.close()

        let tools = phone.tools
        #expect(try await tools.call(GetAccountActivity(accountId: bank)).entries.isEmpty)
        let cache = SecureCache(
            files: FakeCacheFiles(), cryptography: FakeCryptography(), clock: phone.clock, key: Data(repeating: 1, count: 32))
        let overview = OverviewModel(tools: tools, cache: cache, clock: phone.clock, when: phone.when)
        await overview.refresh()

        // Whole days, about as many lines on each.
        let days = Set(lines.map(\.day)).sorted(), size = max(1, (days.count + 11) / 12)
        var files: [(name: String, data: Data)] = [], balance: Int64 = 0
        for start in stride(from: 0, to: days.count, by: size) {
            let part = days[start..<min(start + size, days.count)], own = lines.filter { part.contains($0.day) }
            files.append(("\(files.count + 1).pdf", PretendModel.pdf(from: part.first!, to: part.last!, opening: balance, own)))
            balance += own.reduce(0) { $0 + $1.cents }
        }
        #expect(balance == right.balance)
        let model = ImportModel(to: bank, tools: tools, overview: overview, clock: phone.clock, when: phone.when, pages: FakePages())
        await model.read(files.shuffled())
        // Now and then it gets something wrong at first.
        await model.read(with: FakeAssistant { question in
            try PretendModel.answer(question, question.material.contains("what_was_wrong") || question.material.count % 3 > 0 ? nil : .doublesOne)
        })
        #expect(model.unread == 0 && model.problem == nil && model.gaps.isEmpty)
        await model.add()
        let review = ReviewModel(tools: tools, overview: overview, clock: phone.clock, when: phone.when)
        await review.load()
        await review.ask(FakeAssistant { question in
            let count = question.material.components(separatedBy: "\"money\"").count - 1
            return "{\"answers\":[\((1...max(1, count)).map { "{\"id\":\($0),\"category\":\($0 % 2 + 1),\"sure\":true}" }.joined(separator: ","))]}"
        })
        let statements = StatementsModel(tools: tools, review: review, clock: phone.clock, when: phone.when)
        await statements.load()
        await statements.saveReady()
        // What the model put into the bank account itself is nobody's category.
        while statements.reconciled < statements.total, statements.problem == nil, review.undecided > 0 {
            let other = try #require(overview.overview?.accounts.first { ["EXPENSE", "INCOME"].contains($0.type) && !$0.placeholder })
            for row in review.rows where row.choice == .undecided { review.choose(other.id, for: row.id) }
            await statements.saveReady()
        }
        #expect(statements.problem == nil && statements.reconciled == files.count)

        let after = try await tools.call(GetReconciliation(accountId: bank, through: try #require(Day(days.last!))))
        #expect(try cents(after.starting) == right.balance && after.lines.isEmpty)
        let back = try await stored().transactions().flatMap { transaction in
            try transaction.splits.filter { $0.accountGuid == bank }.map { "\(transaction.date.prefix(10)) \(try $0.value.formatted(fraction: 100))" }
        }.sorted()
        #expect(back == lines.map { "\($0.day) \(StatementReader.text($0.cents))" }.sorted())
    }

    private func twoAccounts() async throws -> (income: Guid, bank: Guid) {
        func flat(_ accounts: [Account]) -> [Account] { accounts.flatMap { [$0] + flat($0.children) } }
        let accounts = flat(try await stored().accounts())
        return (
            try #require(accounts.first { $0.accountType == "INCOME" }?.guid),
            try #require(accounts.first { $0.name == "Bank (Postbank)" }?.guid))
    }

    /// 102,429 transactions, 125 MB of XML. Only in the release build, where the
    /// limits mean something: `GOLD=1 swift test -c release --filter Gold`.
    @Test(
        "all of it: right to the cent, and quick enough for a phone",
        .enabled(if: ProcessInfo.processInfo.environment["GOLD"] != nil))
    func everything() async throws {
        let gold = try Gold("gronewald-gl-full")
        var limits: [(what: String, took: Duration, limit: Duration)] = []
        func timed<Value>(_ what: String, _ limit: Duration, _ work: () async throws -> Value) async throws -> Value {
            var result: Value?
            let took = try await ContinuousClock().measure { result = try await work() }
            print("GOLD \(what): \(took.formatted(.units(allowed: [.seconds], fractionalPart: .show(length: 2))))")
            limits.append((what, took, limit))
            return result!
        }

        let tools = try await timed("bring in the file", .seconds(3)) { try await open("gronewald-gl-full") }
        _ = try await timed("open it and show the overview", .seconds(3)) { try await tools.call(GetOverview()) }
        _ = try await timed("show the overview again", .seconds(1)) { try await tools.call(GetOverview()) }
        try await checkOverview(tools, gold)
        let (_, busiest) = try #require(gold.accounts.max { $0.value.splits < $1.value.splits })
        let id = try #require(gold.accounts.first { $0.value.name == busiest.name }.flatMap { Guid($0.key) })
        _ = try await timed("the busiest account", .seconds(1)) { try await tools.call(GetAccountActivity(accountId: id)) }
        try await checkNewestEntries(tools, gold)
        let day = try #require(Day("2024-12-31"))
        let sheet = try await timed("the balance sheet", .seconds(1)) { try await tools.call(GetStatement(to: day)) }
        #expect(try cents(sheet.sections[0].total) == gold.assets)
        #expect(try cents(sheet.sections[1].total) == gold.liabilities)
        let months = Set(gold.accounts.values.flatMap(\.months.keys)).sorted()
        try await checkStatements(tools, gold, months: [months[0], months[months.count / 2], months[months.count - 1]])
        let found = try await timed("search", .seconds(1)) {
            try await tools.call(SearchTransactions(query: "wage tax", limit: 10_000))
        }
        #expect(found.transactions.count == gold.wageTax)

        // The bank sends what is in the book already.
        let (_, bank) = try await twoAccounts()
        let store = try stored()
        let known = try await store.transactions().filter { transaction in
            transaction.date >= "2024-11-15" && transaction.splits.contains { $0.accountGuid == bank }
        }
        await store.close()
        phone.bank.addAccount("chk", named: "Postbank")
        for transaction in known {
            let split = try #require(transaction.splits.first { $0.accountGuid == bank })
            let day = try Date("\(transaction.date.prefix(10))T12:00:00Z", strategy: .iso8601)
            let amount = try split.value.formatted(fraction: 100)
            phone.bank.add(
                transaction.guid.rawValue, to: "chk", at: Int(day.timeIntervalSince1970), amount, transaction.description)
        }
        #expect(known.count > 100)
        phone.clock.set(try Date("2025-01-01T12:00:00Z", strategy: .iso8601))
        let claimed = try await tools.call(ClaimSimplefinToken(setupToken: FakeBank.token))
        _ = try await tools.call(CreateBankLink(
            connectionId: claimed.connectionId, simplefinAccountId: "chk", accountId: bank))
        let synced = try await timed("bank refresh", .seconds(1)) { try await tools.call(SyncBankLinks()) }
        #expect(synced.results.first?.new == known.count)
        let waiting = try await timed("the review list", .seconds(1)) {
            try await tools.call(ListPendingBankTransactions(limit: 200))
        }
        #expect(waiting.total == known.count)
        #expect(waiting.items.allSatisfy { $0.possibleMatch != nil })
        let matches = waiting.items.prefix(1).compactMap { item in
            item.possibleMatch.map { CommitPendingBankTransactions.Item.match(item.id, with: $0.transactionId) }
        }
        _ = try await timed("match one and save", .seconds(3)) {
            try await tools.call(CommitPendingBankTransactions(items: matches))
        }

        // What was written is still the same book, but for one side that the bank has
        // now confirmed.
        let reopened = try stored()
        let matched = try #require(try await reopened.transactions().first { $0.simplefinId != nil })
        let old = try #require(known.first { $0.guid == matched.guid })
        for (was, now) in zip(old.splits, matched.splits) where was.reconcileState != now.reconcileState {
            #expect(now.accountGuid == bank && now.reconcileState == "c")
            try await reopened.setSplitReconcileState(
                transactionGuid: matched.guid, splitGuid: try #require(now.guid), state: was.reconcileState, reconcileDate: nil)
        }
        #expect(fingerprint(try await reopened.transactions()) == gold.fingerprint)
        #expect(try await reopened.transactions().count { $0.simplefinId != nil } == 1)

        let status = (try? String(contentsOfFile: "/proc/self/status", encoding: .utf8)) ?? ""
        if let peak = status.split(separator: "\n").first(where: { $0.hasPrefix("VmHWM") })?
            .split(whereSeparator: { !$0.isNumber }).first.flatMap({ Int($0) }) {
            print("GOLD most memory: \(peak / 1024) MB")
            #expect(peak / 1024 < 800)
        }
        for (what, took, limit) in limits { #expect(took < limit, "\(what)") }
    }
}
