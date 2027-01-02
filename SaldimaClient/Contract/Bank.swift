// SPDX-License-Identifier: AGPL-3.0-only
import SaldimaCore

/// The bank accounts that are linked.
public struct ListBankLinks: ToolCall, Equatable {
    public static let name = "list_bank_links"

    public init() {}

    public struct Reply: Codable, Equatable, Sendable {
        public let links: [BankLink]

        public init(links: [BankLink]) {
            self.links = links
        }
    }
}

public struct BankLink: Codable, Equatable, Identifiable, Sendable {
    public let id: Guid
    public let bankAccountName: String
    public let accountId: Guid
    public let accountName: String
    public let lastSyncedAt: Instant?
    public let historySince: Instant?
    public let pending: Int

    public init(
        id: Guid,
        bankAccountName: String,
        accountId: Guid,
        accountName: String,
        lastSyncedAt: Instant? = nil,
        historySince: Instant? = nil,
        pending: Int
    ) {
        self.id = id
        self.bankAccountName = bankAccountName
        self.accountId = accountId
        self.accountName = accountName
        self.lastSyncedAt = lastSyncedAt
        self.historySince = historySince
        self.pending = pending
    }
}

/// Asks the banks for anything new. It records nothing.
public struct SyncBankLinks: ToolCall, Equatable {
    public static let name = "sync_bank_links"

    public let linkIds: [Guid]?

    public init(linkIds: [Guid]? = nil) {
        self.linkIds = linkIds
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let results: [Result]
        public let pending: Int

        public init(results: [Result], pending: Int) {
            self.results = results
            self.pending = pending
        }

        public enum Status: String, OpenWord {
            case synced
            case skippedRecent = "skipped_recent"
            case failed
            case unknown
        }

        public struct Result: Codable, Equatable, Sendable {
            public let linkId: Guid
            public let status: Status
            public let new: Int
            public let message: String?

            public init(linkId: Guid, status: Status, new: Int, message: String? = nil) {
                self.linkId = linkId
                self.status = status
                self.new = new
                self.message = message
            }
        }
    }
}

/// Bank transactions waiting for a decision.
public struct ListPendingBankTransactions: ToolCall, Equatable {
    public static let name = "list_pending_bank_transactions"

    public let linkId: Guid?
    public let status: Status?
    public let limit: Int?
    public let cursor: String?

    public init(linkId: Guid? = nil, status: Status? = nil, limit: Int? = nil, cursor: String? = nil) {
        self.linkId = linkId
        self.status = status
        self.limit = limit
        self.cursor = cursor
    }

    public enum Status: String, Codable, Sendable {
        case pending
        case skipped
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let items: [PendingBankTransaction]
        public let total: Int
        public let nextCursor: String?

        public init(items: [PendingBankTransaction], total: Int, nextCursor: String? = nil) {
            self.items = items
            self.total = total
            self.nextCursor = nextCursor
        }
    }
}

public struct PendingBankTransaction: Codable, Equatable, Identifiable, Sendable {
    public let id: Guid
    public let linkId: Guid
    public let accountId: Guid
    public let date: Day
    public let amount: Amount
    public let description: String
    public let memo: String
    public let suggestion: Suggestion?
    /// Something already in the book that may be the same purchase.
    public let possibleMatch: PossibleMatch?
    /// The open invoices or bills that it can only be for.
    public let payment: Payment?

    public struct Payment: Codable, Equatable, Sendable {
        /// The oldest first.
        public let documentIds: [Guid]
        public let kind: BusinessKind
        public let numbers: [String]
        public let partner: String

        public init(documentIds: [Guid], kind: BusinessKind, numbers: [String], partner: String) {
            self.documentIds = documentIds
            self.kind = kind
            self.numbers = numbers
            self.partner = partner
        }
    }

    public init(
        id: Guid,
        linkId: Guid,
        accountId: Guid,
        date: Day,
        amount: Amount,
        description: String,
        memo: String,
        suggestion: Suggestion? = nil,
        possibleMatch: PossibleMatch? = nil,
        payment: Payment? = nil
    ) {
        self.payment = payment
        self.id = id
        self.linkId = linkId
        self.accountId = accountId
        self.date = date
        self.amount = amount
        self.description = description
        self.memo = memo
        self.suggestion = suggestion
        self.possibleMatch = possibleMatch
    }

    public struct Suggestion: Codable, Equatable, Sendable {
        public let accountId: Guid
        public let source: Source

        public init(accountId: Guid, source: Source) {
            self.accountId = accountId
            self.source = source
        }

        public enum Source: String, OpenWord {
            case rule
            case history
            case unknown
        }
    }

    public struct PossibleMatch: Codable, Equatable, Sendable {
        public let transactionId: Guid
        public let date: Day
        public let description: String
        public let hasReceipt: Bool

        public init(transactionId: Guid, date: Day, description: String, hasReceipt: Bool) {
            self.transactionId = transactionId
            self.date = date
            self.description = description
            self.hasReceipt = hasReceipt
        }
    }
}

/// Records decisions. Either all of them happen or none.
public struct CommitPendingBankTransactions: ToolCall, Equatable {
    public static let name = "commit_pending_bank_transactions"

    public let items: [Item]
    public let dryRun: Bool?

    public init(items: [Item], dryRun: Bool? = nil) {
        self.items = items
        self.dryRun = dryRun
    }

    /// Only the four complete decisions can be made: an import always has an
    /// account and a match always has a transaction.
    public struct Item: Encodable, Equatable, Sendable {
        public enum Action: String, Encodable, Sendable {
            case `import`
            case match
            case skip
            case restore
            /// It pays invoices or bills. One transaction at a time.
            case pay
        }

        public let id: Guid
        public let action: Action
        public let accountId: Guid?
        public let transactionId: Guid?
        public let documentIds: [Guid]?
        /// What is more than is open stays with the customer or vendor.
        public let keepsRest: Bool?

        private init(
            _ id: Guid, _ action: Action, accountId: Guid? = nil, transactionId: Guid? = nil, documentIds: [Guid]? = nil, keepsRest: Bool? = nil
        ) {
            self.keepsRest = keepsRest
            self.documentIds = documentIds
            self.id = id
            self.action = action
            self.accountId = accountId
            self.transactionId = transactionId
        }

        public static func `import`(_ id: Guid, to account: Guid) -> Item {
            Item(id, .import, accountId: account)
        }

        public static func match(_ id: Guid, with transaction: Guid) -> Item {
            Item(id, .match, transactionId: transaction)
        }

        public static func pay(_ id: Guid, _ documents: [Guid], keepsRest: Bool = false) -> Item {
            Item(id, .pay, documentIds: documents, keepsRest: keepsRest ? true : nil)
        }
        public static func skip(_ id: Guid) -> Item { Item(id, .skip) }
        public static func restore(_ id: Guid) -> Item { Item(id, .restore) }
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let results: [Result]
        public let pending: Int
        public let dryRun: Bool

        public init(results: [Result], pending: Int, dryRun: Bool) {
            self.results = results
            self.pending = pending
            self.dryRun = dryRun
        }

        public enum Status: String, OpenWord {
            case imported
            case matched
            case skipped
            case restored
            case alreadyDone = "already_done"
            case unknown
        }

        public struct Result: Codable, Equatable, Sendable {
            public let id: Guid
            public let status: Status
            public let transactionId: Guid?

            public init(id: Guid, status: Status, transactionId: Guid? = nil) {
                self.id = id
                self.status = status
                self.transactionId = transactionId
            }
        }
    }
}

/// Uses a one-time setup token. The token is a secret: never keep or log it.
public struct ClaimSimplefinToken: ToolCall, Equatable {
    public static let name = "claim_simplefin_token"

    public let setupToken: String

    public init(setupToken: String) {
        self.setupToken = setupToken
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let connectionId: Guid
        public let bankAccounts: [BankAccount]
        public let eligibleAccounts: [EligibleAccount]

        public init(connectionId: Guid, bankAccounts: [BankAccount], eligibleAccounts: [EligibleAccount]) {
            self.connectionId = connectionId
            self.bankAccounts = bankAccounts
            self.eligibleAccounts = eligibleAccounts
        }

        public struct BankAccount: Codable, Equatable, Sendable, Identifiable {
            public let simplefinAccountId: String
            public let name: String
            public let linked: Bool

            public init(simplefinAccountId: String, name: String, linked: Bool) {
                self.simplefinAccountId = simplefinAccountId
                self.name = name
                self.linked = linked
            }

            public var id: String { simplefinAccountId }
        }

        public struct EligibleAccount: Codable, Equatable, Sendable, Identifiable {
            public let accountId: Guid
            public let path: String

            public init(accountId: Guid, path: String) {
                self.accountId = accountId
                self.path = path
            }

            public var id: Guid { accountId }
        }
    }
}

/// A German bank, asked directly over FinTS with the person's own access to online banking.
public struct ConnectGermanBank: ToolCall, Equatable {
    public static let name = "connect_german_bank"

    /// Eight digits.
    public let bank: String
    public let address: String
    public let user: String
    /// Only where the bank has one besides the user.
    public let customer: String
    public let pin: String
    /// In the Keychain of this phone. Otherwise it is asked for at every refresh.
    public let keepsPin: Bool

    public init(bank: String, address: String, user: String, customer: String, pin: String, keepsPin: Bool) {
        (self.bank, self.address, self.user, self.customer, self.pin, self.keepsPin) = (bank, address, user, customer, pin, keepsPin)
    }

    public typealias Reply = ClaimSimplefinToken.Reply
}

public struct CreateBankLink: ToolCall, Equatable {
    public static let name = "create_bank_link"

    public let connectionId: Guid
    public let simplefinAccountId: String
    public let accountId: Guid

    public init(connectionId: Guid, simplefinAccountId: String, accountId: Guid) {
        self.connectionId = connectionId
        self.simplefinAccountId = simplefinAccountId
        self.accountId = accountId
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let linkId: Guid

        public init(linkId: Guid) {
            self.linkId = linkId
        }
    }
}

public struct DeleteBankLink: ToolCall, Equatable {
    public static let name = "delete_bank_link"

    public let linkId: Guid

    public init(linkId: Guid) {
        self.linkId = linkId
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let deleted: Bool
        public let discardedPending: Int

        public init(deleted: Bool, discardedPending: Int) {
            self.deleted = deleted
            self.discardedPending = discardedPending
        }
    }
}

/// Accounts that can send a transfer, and what was sent before. Only German banks can, over FinTS.
public struct ListTransfers: ToolCall, Equatable {
    public static let name = "list_transfers"

    public init() {}

    public struct Reply: Codable, Equatable, Sendable {
        public let sources: [Source]
        /// The newest first.
        public let sent: [Sent]

        public init(sources: [Source], sent: [Sent]) { (self.sources, self.sent) = (sources, sent) }
    }

    public struct Source: Codable, Equatable, Identifiable, Sendable {
        /// Of the link.
        public let id: Guid
        public let accountId: Guid
        public let accountName: String
        public let bankAccountName: String

        public init(id: Guid, accountId: Guid, accountName: String, bankAccountName: String) {
            (self.id, self.accountId, self.accountName, self.bankAccountName) = (id, accountId, accountName, bankAccountName)
        }
    }

    public struct Sent: Codable, Equatable, Identifiable, Sendable {
        public let id: Guid
        public let accountId: Guid
        public let at: Instant
        public let payee: String
        public let iban: String
        public let amount: Amount
        public let text: String
        public let categoryId: Guid?
        /// Without it, the bank may have it or not.
        public let isCertain: Bool

        public init(id: Guid, accountId: Guid, at: Instant, payee: String, iban: String, amount: Amount, text: String, categoryId: Guid?, isCertain: Bool) {
            (self.id, self.accountId, self.at, self.payee, self.iban, self.amount, self.text, self.categoryId, self.isCertain)
                = (id, accountId, at, payee, iban, amount, text, categoryId, isCertain)
        }
    }
}

/// Sends money in euros. The bank asks the person to confirm it, and nothing here ever sends the same one twice.
public struct SendTransfer: ToolCall, Equatable {
    public static let name = "send_transfer"

    /// A new one for each transfer.
    public let id: Guid
    public let linkId: Guid
    public let payee: String
    public let iban: String
    public let amount: Amount
    public let text: String
    /// With one, it goes into the book as well.
    public let categoryId: Guid?

    public init(id: Guid, linkId: Guid, payee: String, iban: String, amount: Amount, text: String, categoryId: Guid?) {
        (self.id, self.linkId, self.payee, self.iban, self.amount, self.text, self.categoryId) = (id, linkId, payee, iban, amount, text, categoryId)
    }

    public struct Reply: Codable, Equatable, Sendable {
        /// Without it, the bank may have it or not.
        public let isCertain: Bool
        public let transactionId: Guid?

        public init(isCertain: Bool, transactionId: Guid?) { (self.isCertain, self.transactionId) = (isCertain, transactionId) }
    }
}

/// Takes one off the list. It changes nothing at the bank.
public struct ForgetTransfer: ToolCall, Equatable {
    public static let name = "forget_transfer"

    public let id: Guid

    public init(id: Guid) { self.id = id }

    public typealias Reply = ListTransfers.Reply
}
