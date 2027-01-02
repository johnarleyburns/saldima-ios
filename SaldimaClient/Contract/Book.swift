// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// The whole book at a glance.
public struct GetOverview: ToolCall, Equatable {
    public static let name = "get_overview"
    public typealias Reply = Overview

    public init() {}
}

public struct Overview: Codable, Equatable, Sendable {
    public let contractVersion: Int
    public let book: Book
    public let asOf: Day
    public let generatedAt: Instant
    public let totals: Totals
    public let summary: Summary
    /// Every parent comes before its children.
    public let accounts: [Account]
    public let bank: Bank
    /// Over all accounts: the newest of each, but the longest wait.
    public let freshness: Freshness

    public init(
        contractVersion: Int,
        book: Book,
        asOf: Day,
        generatedAt: Instant,
        totals: Totals,
        summary: Summary,
        accounts: [Account],
        bank: Bank,
        freshness: Freshness
    ) {
        self.contractVersion = contractVersion
        self.book = book
        self.asOf = asOf
        self.generatedAt = generatedAt
        self.totals = totals
        self.summary = summary
        self.accounts = accounts
        self.bank = bank
        self.freshness = freshness
    }

    /// Where a bank account's data last came from.
    public enum BankSource: String, OpenWord {
        case simplefin
        case statement
        case unknown
    }

    public struct Freshness: Codable, Equatable, Sendable {
        /// When the bank last answered, or a statement was last imported.
        public let bankUpdatedAt: Instant?
        public let bankUpdatedBy: BankSource?
        public let reconciledOn: Day?
        /// Never later than today.
        public let latestTransactionOn: Day?
        /// The oldest bank transaction nobody has reviewed yet.
        public let waitingSince: Day?
        public let changedAt: Instant?
        public let closedThrough: Day?

        public init(
            bankUpdatedAt: Instant? = nil, bankUpdatedBy: BankSource? = nil, reconciledOn: Day? = nil,
            latestTransactionOn: Day? = nil, waitingSince: Day? = nil, changedAt: Instant? = nil,
            closedThrough: Day? = nil
        ) {
            self.bankUpdatedAt = bankUpdatedAt
            self.bankUpdatedBy = bankUpdatedBy
            self.reconciledOn = reconciledOn
            self.latestTransactionOn = latestTransactionOn
            self.waitingSince = waitingSince
            self.changedAt = changedAt
            self.closedThrough = closedThrough
        }
    }

    public struct Book: Codable, Equatable, Sendable {
        public let id: String
        public let name: String
        public let currency: String

        public init(id: String, name: String, currency: String) {
            self.id = id
            self.name = name
            self.currency = currency
        }
    }

    public struct Totals: Codable, Equatable, Sendable {
        public let assets: Amount
        /// What is owed, as a positive number.
        public let liabilities: Amount
        public let netWorth: Amount
        /// False when a foreign balance had no price and was left out.
        public let complete: Bool

        public init(assets: Amount, liabilities: Amount, netWorth: Amount, complete: Bool) {
            self.assets = assets
            self.liabilities = liabilities
            self.netWorth = netWorth
            self.complete = complete
        }
    }

    /// The book's main groups, already the way people read them. Income, expenses
    /// and net profit cover this year so far; the rest are balances.
    public struct Summary: Codable, Equatable, Sendable {
        public let assets: Amount
        public let liabilities: Amount
        public let equity: Amount
        public let income: Amount
        public let expenses: Amount
        public let netProfit: Amount
        /// Money nobody has placed. Anything but zero needs fixing.
        public let imbalance: Amount
        public let incomeFrom: Day

        public init(
            assets: Amount, liabilities: Amount, equity: Amount, income: Amount,
            expenses: Amount, netProfit: Amount, imbalance: Amount,
            incomeFrom: Day
        ) {
            self.assets = assets
            self.liabilities = liabilities
            self.equity = equity
            self.income = income
            self.expenses = expenses
            self.netProfit = netProfit
            self.imbalance = imbalance
            self.incomeFrom = incomeFrom
        }
    }

    public struct Account: Codable, Equatable, Identifiable, Sendable {
        public let id: Guid
        public let parentId: Guid?
        public let name: String
        public let path: String
        public let type: String
        public let currency: String
        public let balance: Amount
        /// The balance including everything below it.
        public let total: Amount
        /// True when the sign has to be turned round to read naturally.
        public let creditNormal: Bool
        public let placeholder: Bool
        public let hidden: Bool
        public let bankLinked: Bool
        public let bankUpdatedAt: Instant?
        public let bankUpdatedBy: BankSource?
        public let reconciledOn: Day?
        public let latestTransactionOn: Day?
        public let waitingSince: Day?
        /// Kept in shares and not in money.
        public let isShares: Bool?
        public let color: AccountColor?
        /// Today it has more or less than it should.
        public let limit: LimitPlace?

        public enum LimitPlace: String, Codable, Sendable { case above, below }

        public init(
            id: Guid,
            parentId: Guid? = nil,
            name: String,
            path: String,
            type: String,
            currency: String,
            balance: Amount,
            total: Amount,
            creditNormal: Bool,
            placeholder: Bool,
            hidden: Bool,
            bankLinked: Bool,
            bankUpdatedAt: Instant? = nil,
            bankUpdatedBy: BankSource? = nil,
            reconciledOn: Day? = nil,
            latestTransactionOn: Day? = nil,
            waitingSince: Day? = nil,
            isShares: Bool? = nil,
            color: AccountColor? = nil,
            limit: LimitPlace? = nil
        ) {
            (self.isShares, self.color, self.limit) = (isShares, color, limit)
            self.id = id
            self.parentId = parentId
            self.name = name
            self.path = path
            self.type = type
            self.currency = currency
            self.balance = balance
            self.total = total
            self.creditNormal = creditNormal
            self.placeholder = placeholder
            self.hidden = hidden
            self.bankLinked = bankLinked
            self.bankUpdatedAt = bankUpdatedAt
            self.bankUpdatedBy = bankUpdatedBy
            self.reconciledOn = reconciledOn
            self.latestTransactionOn = latestTransactionOn
            self.waitingSince = waitingSince
        }
    }

    public struct Bank: Codable, Equatable, Sendable {
        public let links: Int
        public let pending: Int
        public let lastSyncedAt: Instant?

        public init(links: Int, pending: Int, lastSyncedAt: Instant? = nil) {
            self.links = links
            self.pending = pending
            self.lastSyncedAt = lastSyncedAt
        }
    }

    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        contractVersion = try fields.decode(Int.self, forKey: .contractVersion)
        book = try fields.decode(Book.self, forKey: .book)
        asOf = try fields.decode(Day.self, forKey: .asOf)
        generatedAt = try fields.decode(Instant.self, forKey: .generatedAt)
        totals = try fields.decode(Totals.self, forKey: .totals)
        summary = try fields.decode(Summary.self, forKey: .summary)
        accounts = try fields.decode([Account].self, forKey: .accounts)
        bank = try fields.decode(Bank.self, forKey: .bank)
        freshness = try fields.decode(Freshness.self, forKey: .freshness)
    }
}

/// One account, newest first.
public struct GetAccountActivity: ToolCall, Equatable {
    public static let name = "get_account_activity"

    public let accountId: Guid
    public let limit: Int?
    public let cursor: String?
    public var choices: Choices?

    /// Which entries, and in which order. Each keeps the balance that the account had after it.
    public struct Choices: Codable, Hashable, Sendable {
        public enum Order: String, Codable, CaseIterable, Sendable { case newest, oldest, largest, description }

        public var order = Order.newest
        /// With those of the accounts inside.
        public var inside = false
        public var words = ""
        public var from: Day?
        public var to: Day?
        public var least: Amount?
        public var most: Amount?
        public var state: String?

        public init() {}
    }

    public init(accountId: Guid, limit: Int? = nil, cursor: String? = nil, choices: Choices? = nil) {
        self.choices = choices
        self.accountId = accountId
        self.limit = limit
        self.cursor = cursor
    }

    public typealias Reply = AccountActivity
}

public struct AccountActivity: Codable, Equatable, Sendable {
    public let accountId: Guid
    public let currency: String
    public let balance: Amount
    public let creditNormal: Bool
    public let entries: [Entry]
    public let nextCursor: String?
    public let balances: Balances?

    /// What desktop GnuCash shows below a register.
    public struct Balances: Codable, Equatable, Sendable {
        public let today: Amount
        /// With all that is entered for later days.
        public let later: Amount
        /// What the bank has seen, reconciled or not.
        public let cleared: Amount
        public let reconciled: Amount
        /// The least that there will be from today on.
        public let lowest: Amount

        public init(today: Amount, later: Amount, cleared: Amount, reconciled: Amount, lowest: Amount) {
            (self.today, self.later, self.cleared, self.reconciled, self.lowest) = (today, later, cleared, reconciled, lowest)
        }
    }

    public init(
        accountId: Guid,
        currency: String,
        balance: Amount,
        creditNormal: Bool,
        entries: [Entry],
        nextCursor: String? = nil,
        balances: Balances? = nil
    ) {
        self.balances = balances
        self.accountId = accountId
        self.currency = currency
        self.balance = balance
        self.creditNormal = creditNormal
        self.entries = entries
        self.nextCursor = nextCursor
    }

    public enum ReconcileState: String, OpenWord {
        case new = "n"
        case cleared = "c"
        case reconciled = "y"
        case frozen = "f"
        case voided = "v"
        case unknown
    }

    public struct CounterAccount: Codable, Equatable, Sendable {
        public let id: Guid
        public let name: String

        public init(id: Guid, name: String) {
            self.id = id
            self.name = name
        }
    }

    public struct Entry: Codable, Equatable, Sendable, Identifiable {
        public let transactionId: Guid
        public let splitId: Guid
        public let date: Day
        public let description: String
        public let amount: Amount
        public let runningBalance: Amount
        public let reconcileState: ReconcileState
        /// Nil when the transaction has more than two splits.
        public let counterAccount: CounterAccount?
        public let hasReceipt: Bool
        public let voided: Bool
        /// The account inside that it is in. Nil in the account itself.
        public var inside: String?

        public init(
            transactionId: Guid,
            splitId: Guid,
            date: Day,
            description: String,
            amount: Amount,
            runningBalance: Amount,
            reconcileState: ReconcileState,
            counterAccount: CounterAccount? = nil,
            hasReceipt: Bool,
            voided: Bool
        ) {
            self.transactionId = transactionId
            self.splitId = splitId
            self.date = date
            self.description = description
            self.amount = amount
            self.runningBalance = runningBalance
            self.reconcileState = reconcileState
            self.counterAccount = counterAccount
            self.hasReceipt = hasReceipt
            self.voided = voided
        }

        public var id: Guid { splitId }
    }
}

/// One transaction, whole.
public struct GetTransaction: ToolCall, Equatable {
    public static let name = "get_transaction"

    public let transactionId: Guid

    public init(transactionId: Guid) {
        self.transactionId = transactionId
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let transaction: BookTransaction

        public init(transaction: BookTransaction) {
            self.transaction = transaction
        }
    }
}

public struct BookTransaction: Codable, Equatable, Sendable {
    public let guid: Guid
    public let date: Day
    public let description: String
    public let num: String
    public let notes: String
    public let currency: String?
    public let docLink: String?
    public let simplefinId: String?
    public let voided: Bool
    /// GnuCash does not let it be changed.
    public let isLocked: Bool?
    public let splits: [Split]
    /// The entry that takes this one back.
    public let reversal: Reversal?
    /// The invoice, bill or voucher that it posts or pays.
    public let paper: Paper?

    public struct Reversal: Codable, Equatable, Sendable {
        public let id: Guid
        public let date: Day

        public init(id: Guid, date: Day) { (self.id, self.date) = (id, date) }
    }

    public struct Paper: Codable, Equatable, Sendable {
        public let id: Guid
        public let kind: BusinessKind
        public let number: String
        public let isCreditNote: Bool

        public init(id: Guid, kind: BusinessKind, number: String, isCreditNote: Bool) { (self.id, self.kind, self.number, self.isCreditNote) = (id, kind, number, isCreditNote) }
    }

    public init(
        guid: Guid,
        date: Day,
        description: String,
        num: String,
        notes: String,
        currency: String? = nil,
        docLink: String? = nil,
        simplefinId: String? = nil,
        voided: Bool,
        isLocked: Bool? = nil,
        splits: [Split],
        reversal: Reversal? = nil,
        paper: Paper? = nil
    ) {
        (self.reversal, self.paper) = (reversal, paper)
        self.guid = guid
        self.date = date
        self.description = description
        self.num = num
        self.notes = notes
        self.currency = currency
        self.docLink = docLink
        self.simplefinId = simplefinId
        self.voided = voided
        self.isLocked = isLocked
        self.splits = splits
    }

    public struct Split: Codable, Equatable, Sendable, Identifiable {
        public let splitId: Guid
        public let accountGuid: Guid
        public let accountPath: String
        public let memo: String
        /// In the currency of the transaction.
        public let amount: Amount
        /// In the account's own unit, where that is another one, with its name.
        public let quantity: Amount?
        public let unit: String?
        public let reconcileState: AccountActivity.ReconcileState

        public init(
            splitId: Guid,
            accountGuid: Guid,
            accountPath: String,
            memo: String,
            amount: Amount,
            quantity: Amount? = nil,
            unit: String? = nil,
            reconcileState: AccountActivity.ReconcileState
        ) {
            (self.quantity, self.unit) = (quantity, unit)
            self.splitId = splitId
            self.accountGuid = accountGuid
            self.accountPath = accountPath
            self.memo = memo
            self.amount = amount
            self.reconcileState = reconcileState
        }

        public var id: Guid { splitId }
    }
}

/// Posted transactions, newest first. The app uses it to find receipts.
public struct SearchTransactions: ToolCall, Equatable {
    public static let name = "search_transactions"

    public let query: String?
    public let accountId: Guid?
    public let includeSubaccounts: Bool?
    public let from: Day?
    public let to: Day?
    public let minAmount: Amount?
    public let maxAmount: Amount?
    public let reconcileState: String?
    /// Receipts are linked files, but so are files linked on a computer.
    public let hasDocLink: Bool?
    public let limit: Int?

    public init(
        query: String? = nil, accountId: Guid? = nil, includeSubaccounts: Bool? = nil,
        from: Day? = nil, to: Day? = nil, minAmount: Amount? = nil, maxAmount: Amount? = nil,
        reconcileState: String? = nil, hasDocLink: Bool? = nil, limit: Int? = nil
    ) {
        self.query = query
        self.accountId = accountId
        self.includeSubaccounts = includeSubaccounts
        self.from = from
        self.to = to
        self.minAmount = minAmount
        self.maxAmount = maxAmount
        self.reconcileState = reconcileState
        self.hasDocLink = hasDocLink
        self.limit = limit
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let transactions: [Found]

        public init(transactions: [Found]) {
            self.transactions = transactions
        }
    }

    public struct Found: Codable, Equatable, Identifiable, Sendable {
        public let guid: Guid
        public let date: Day
        public let description: String
        public let num: String
        public let notes: String
        public let currency: String?
        public let docLink: String?
        public let voided: Bool
        public let splits: [Split]

        public init(
            guid: Guid, date: Day, description: String, num: String, notes: String,
            currency: String? = nil, docLink: String? = nil, voided: Bool, splits: [Split]
        ) {
            self.guid = guid
            self.date = date
            self.description = description
            self.num = num
            self.notes = notes
            self.currency = currency
            self.docLink = docLink
            self.voided = voided
            self.splits = splits
        }

        public var id: Guid { guid }
    }

    public struct Split: Codable, Equatable, Sendable {
        public let accountGuid: Guid
        public let accountPath: String
        public let memo: String
        public let amount: Amount
        public let reconcileState: AccountActivity.ReconcileState
        public let splitId: Guid?

        public init(
            accountGuid: Guid, accountPath: String, memo: String, amount: Amount,
            reconcileState: AccountActivity.ReconcileState, splitId: Guid? = nil
        ) {
            self.splitId = splitId
            self.accountGuid = accountGuid
            self.accountPath = accountPath
            self.memo = memo
            self.amount = amount
            self.reconcileState = reconcileState
        }
    }
}
