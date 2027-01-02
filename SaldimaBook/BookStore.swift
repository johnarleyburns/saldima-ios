// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import SaldimaCore

/// A GnuCash account node. `children` is populated by `BookStore.accounts()`.
public struct Account: Hashable, Sendable, Identifiable {
    public let guid: Guid
    public let name: String
    public let accountType: String
    public let parentGuid: Guid?
    public let code: String
    public let description: String
    public let hidden: Bool
    public let placeholder: Bool
    public var children: [Account]

    public var id: Guid { guid }

    public init(
        guid: Guid,
        name: String,
        accountType: String,
        parentGuid: Guid?,
        code: String = "",
        description: String = "",
        hidden: Bool,
        placeholder: Bool,
        children: [Account] = []
    ) {
        self.guid = guid
        self.name = name
        self.accountType = accountType
        self.parentGuid = parentGuid
        self.code = code
        self.description = description
        self.hidden = hidden
        self.placeholder = placeholder
        self.children = children
    }

    /// Whether this account can meaningfully be opened as a register: not
    /// the book's own structural `ROOT` node, and not a placeholder (a
    /// placeholder holds no postings of its own, so there's never
    /// anything to reconcile, or show in a register, for it). Shared by
    /// three call sites that all need exactly this same set of accounts
    /// rather than each re-deriving it inline: `ReconcileTabView`'s
    /// account list, `AccountsView`'s "Reconcile" swipe action, and (the
    /// mockup-fidelity audit's own fix) `AccountsView`'s primary row tap,
    /// which opens `RegisterView` for a reconcilable account and falls
    /// back to the existing expand/collapse behavior otherwise
    /// (`Saldima/Features/Accounts/AccountsView.swift`,
    /// `Saldima/Features/Reconcile/ReconcileTabView.swift`).
    public var isReconcilable: Bool {
        accountType != "ROOT" && !placeholder
    }
}

/// The editable fields of an account. `type` is limited to the ten user-facing
/// GnuCash types the web accepts; `ROOT` is structural and never editable.
public struct AccountDraft: Sendable, Hashable {
    public var name: String
    public var type: AccountType
    public var parentGuid: Guid?
    public var code: String
    public var description: String
    public var hidden: Bool
    public var placeholder: Bool

    public init(
        name: String,
        type: AccountType,
        parentGuid: Guid? = nil,
        code: String = "",
        description: String = "",
        hidden: Bool = false,
        placeholder: Bool = false
    ) {
        self.name = name
        self.type = type
        self.parentGuid = parentGuid
        self.code = code
        self.description = description
        self.hidden = hidden
        self.placeholder = placeholder
    }
}

public struct StoredSplit: Sendable, Hashable, Identifiable {
    public let accountGuid: Guid
    public let value: Money
    public let guid: Guid?
    public let memo: String
    /// `"n"` not reconciled, `"c"` cleared, `"y"` reconciled, `"v"` voided -- GnuCash's own codes.
    public let reconcileState: String
    /// Set only once `reconcileState` is `"y"`; `YYYY-MM-DD HH:MM:SS +ZZZZ`.
    public let reconcileDate: String?
    /// Pre-void value, set only while the parent transaction is voided.
    public let voidFormerValue: Money?
    /// In the account's own unit, when that is not what the transaction is in.
    public let quantity: Money?

    public var id: Guid { guid ?? accountGuid }

    public init(
        accountGuid: Guid,
        value: Money,
        guid: Guid? = nil,
        memo: String = "",
        reconcileState: String = "n",
        reconcileDate: String? = nil,
        voidFormerValue: Money? = nil,
        quantity: Money? = nil
    ) {
        self.accountGuid = accountGuid
        self.value = value
        self.guid = guid
        self.memo = memo
        self.reconcileState = reconcileState
        self.reconcileDate = reconcileDate
        self.voidFormerValue = voidFormerValue
        self.quantity = quantity
    }
}

public struct StoredTransaction: Sendable, Hashable, Identifiable {
    public let guid: Guid
    public let date: String
    public let description: String
    public let splits: [StoredSplit]
    /// A path relative to the book's own directory, to a captured receipt
    /// image -- GnuCash's "Associate File/Location" slot. `nil` if none.
    public let docLink: String?
    /// True once `voidTransaction` has run; every split's value is zeroed.
    public let voided: Bool
    public let voidReason: String?
    /// `YYYY-MM-DD HH:MM:SS +ZZZZ`, set only while voided.
    public let voidTime: String?
    /// The id of the SimpleFIN transaction this was imported from, or `nil`
    /// for anything else (manual entry, QIF/OFX/CSV import, or a SimpleFIN
    /// sync from before this tagging shipped). See
    /// `XMLBookDocument.setTransactionSimplefinId`.
    public let simplefinId: String?
    /// What its sides come to in the invoices and bills they belong to, by the id of
    /// GnuCash's "lot". Hardly any transaction has one.
    public let lots: [Guid: Money]

    public var id: Guid { guid }

    public init(
        guid: Guid,
        date: String,
        description: String,
        splits: [StoredSplit],
        docLink: String? = nil,
        voided: Bool = false,
        voidReason: String? = nil,
        voidTime: String? = nil,
        simplefinId: String? = nil,
        lots: [Guid: Money] = [:]
    ) {
        self.lots = lots
        self.guid = guid
        self.date = date
        self.description = description
        self.splits = splits
        self.docLink = docLink
        self.voided = voided
        self.voidReason = voidReason
        self.voidTime = voidTime
        self.simplefinId = simplefinId
    }
}

public enum JournalError: Error, Equatable, Sendable {
    case invalidDate
    case tooFewSplits
    case unknownAccount(Guid)
    case unknownTransaction(Guid)
    case unbalanced
    case alreadyPosted(Guid)
    case unknownSplit(Guid)
    case missingReconcileDate
    case blankVoidReason
    case alreadyVoided(Guid)
    case notVoided(Guid)
    /// GnuCash marks it as not to be changed.
    case readOnly(Guid)
}

/// What one side of a transaction becomes.
public struct SplitChange: Sendable, Hashable {
    public let guid: Guid
    public let accountGuid: Guid
    public let value: Money
    /// Nil keeps the one there is.
    public let memo: String?
    /// In the account's own unit. Nil when that is the value, or when neither changes.
    public let quantity: Money?

    public init(guid: Guid, accountGuid: Guid, value: Money, memo: String? = nil, quantity: Money? = nil) {
        self.quantity = quantity
        self.guid = guid
        self.accountGuid = accountGuid
        self.value = value
        self.memo = memo
    }
}

public enum AccountEditError: Error, Equatable, Sendable {
    case invalidName
    case invalidType
    case unknownAccount(Guid)
    case moveIntoSubtree
    case accountHasChildren
    case accountInUse
    case protectedAccount
    /// Another one in the same place has that name.
    case nameTaken
}

/// One template split of a scheduled transaction: Milestone-1 scope,
/// mirroring the web's locked design (`johnarleyburns/saldima#98`) -- a
/// real posting account and a fixed, signed numeric amount, or a formula.
public struct ScheduledSplit: Sendable, Hashable {
    public let accountGuid: Guid
    public let value: Money
    public let memo: String
    /// Instead of the value.
    public let formula: ScheduledFormula?
    /// What the account gets, when it is in another currency than the plan.
    public let quantity: Money?

    public init(accountGuid: Guid, value: Money, memo: String = "", formula: ScheduledFormula? = nil, quantity: Money? = nil) {
        self.quantity = quantity
        self.accountGuid = accountGuid
        self.value = value
        self.memo = memo
        self.formula = formula
    }
}

/// A schedule's end condition, mutually exclusive on disk; `nil` means
/// "no end".
public enum ScheduledEndCondition: Sendable, Hashable {
    case occurrences(Int)
    case date(String)
}

/// A scheduled/recurring transaction -- desktop GnuCash's own "Scheduled
/// Transactions" editor. `start`/`recurrence`/`templateSplits` are
/// immutable once created (delete and recreate instead): the web's own
/// `UpdateScheduledTransactionInput` restricts an edit to the same six
/// fields `ScheduledTransactionEditDraft` exposes, and this mirrors that
/// exactly rather than offering more.
public struct ScheduledTransaction: Sendable, Hashable, Identifiable {
    public let guid: Guid
    public let name: String
    public let enabled: Bool
    public let autoCreate: Bool
    public let autoCreateNotify: Bool
    public let advanceCreateDays: Int
    public let advanceRemindDays: Int
    public let instanceCount: Int
    public let start: String
    public let last: String?
    public let end: ScheduledEndCondition?
    /// More than one for the 5th and the 20th of each month, say.
    public let recurrences: [Recurrence]
    /// How often it still happens, when that was limited.
    public let remaining: Int?
    public let templateSplits: [ScheduledSplit]
    /// What each transaction will say.
    public let text: String
    public let number: String
    public let notes: String
    /// Fixed amounts between accounts in the book's currency.
    public let isPlain: Bool
    /// What its amounts are in.
    public var currency = ""
    /// It has fixed amounts or formulas that can be worked out, and no shares.
    public var canEnter = true
    /// The letters in its formulas, which mean something else each time.
    public var asks: [String] = []
    /// Its sides when it is not plain and can be entered.
    public var formulaSplits: [ScheduledSplit] = []

    public var recurrence: Recurrence { recurrences[0] }
    public var id: Guid { guid }

    /// The day of the one that comes after what was entered or skipped. Nil when that was all.
    public func nextDay() throws -> String? {
        guard remaining != 0, let next = try nextInstance(recurrences, after: last ?? addDays(start, -1)) else { return nil }
        if case .date(let day) = end, next > day { return nil }
        return next
    }
}

/// The fields a new schedule is created with. `enabled` defaults to `true`,
/// matching desktop GnuCash's own default for a freshly created schedule.
public struct ScheduledTransactionDraft: Sendable, Hashable {
    public var name: String
    public var enabled: Bool
    public var autoCreate: Bool
    public var autoCreateNotify: Bool
    public var advanceCreateDays: Int
    public var advanceRemindDays: Int
    public var start: String
    public var end: ScheduledEndCondition?
    public var recurrences: [Recurrence]
    public var templateSplits: [ScheduledSplit]
    /// What each transaction will say, when that is not the name.
    public var text: String?
    public var number: String
    public var notes: String
    /// What the amounts are in. Nil for the book's own currency.
    public var currency: String?

    public init(
        name: String,
        enabled: Bool = true,
        autoCreate: Bool = false,
        autoCreateNotify: Bool = false,
        advanceCreateDays: Int = 0,
        advanceRemindDays: Int = 0,
        start: String,
        end: ScheduledEndCondition? = nil,
        recurrence: Recurrence,
        also: [Recurrence] = [],
        templateSplits: [ScheduledSplit],
        text: String? = nil,
        number: String = "",
        notes: String = "",
        currency: String? = nil
    ) {
        self.currency = currency
        (self.text, self.number, self.notes) = (text, number, notes)
        self.name = name
        self.enabled = enabled
        self.autoCreate = autoCreate
        self.autoCreateNotify = autoCreateNotify
        self.advanceCreateDays = advanceCreateDays
        self.advanceRemindDays = advanceRemindDays
        self.start = start
        self.end = end
        recurrences = [recurrence] + also
        self.templateSplits = templateSplits
    }
}

/// The only fields an existing schedule can patch -- matches web exactly;
/// everything else requires delete and recreate.
public struct ScheduledTransactionEditDraft: Sendable, Hashable {
    public var name: String
    public var enabled: Bool
    public var autoCreate: Bool
    public var autoCreateNotify: Bool
    public var advanceCreateDays: Int
    public var advanceRemindDays: Int

    public init(
        name: String,
        enabled: Bool,
        autoCreate: Bool,
        autoCreateNotify: Bool,
        advanceCreateDays: Int,
        advanceRemindDays: Int
    ) {
        self.name = name
        self.enabled = enabled
        self.autoCreate = autoCreate
        self.autoCreateNotify = autoCreateNotify
        self.advanceCreateDays = advanceCreateDays
        self.advanceRemindDays = advanceRemindDays
    }
}

/// How a due instance is handled -- mirrors the web's
/// `dueScheduledInstances` classification exactly. `autoPost` happens
/// silently; `autoPostNotify` also posts but stays in the review list
/// purely for display; `needsApproval`/`reminder` wait for the owner.
public enum ScheduledTransactionAction: String, Sendable, Hashable {
    case autoPost
    case autoPostNotify
    case needsApproval
    case reminder
}

/// One instance of a schedule that is due (or coming up) as of some
/// reference date -- the "check on open" result shown on the register.
public struct DueScheduledInstance: Sendable, Hashable, Identifiable {
    public let scheduledTransactionGuid: Guid
    public let name: String
    public let date: String
    public let action: ScheduledTransactionAction
    /// Which time it is, as GnuCash counts.
    public var count = 0
    /// Put off in desktop GnuCash, which the ones after it do not wait for.
    public var isPostponed = false

    public var id: String { "\(scheduledTransactionGuid.rawValue)-\(date)" }
}

public enum ScheduledTransactionError: Error, Equatable, Sendable {
    case invalidName
    case tooFewSplits
    case unbalanced
    case unknownAccount(Guid)
    case invalidRecurrence
    case unknownScheduledTransaction(Guid)
    /// It has a formula that cannot be read, or shares.
    case notPlain
    /// Nothing says what one of these is worth in the other.
    case noPrice(of: String, in: String)
}

/// Desktop GnuCash's "Budgets": a recurrence plus a count of periods.
/// `recurrence` is immutable once created -- same convention as scheduled
/// transactions (delete and recreate instead) -- mirroring the web
/// engine's locked design (`johnarleyburns/saldima#102`). Per-account-
/// per-period amounts and the live "actual" are read separately
/// (`budgetAmount`/`budgetActual`/`budgetGrid`), never stored on this type.
public struct Budget: Sendable, Hashable, Identifiable {
    public let guid: Guid
    public let name: String
    public let description: String
    public let periodCount: Int
    public let recurrence: Recurrence

    public var id: Guid { guid }
}

/// The fields a new budget is created with.
public struct BudgetDraft: Sendable, Hashable {
    public var name: String
    public var description: String
    public var periodCount: Int
    public var recurrence: Recurrence

    public init(
        name: String,
        description: String = "",
        periodCount: Int,
        recurrence: Recurrence
    ) {
        self.name = name
        self.description = description
        self.periodCount = periodCount
        self.recurrence = recurrence
    }
}

/// The only fields an existing budget can patch -- the recurrence can't be
/// changed here; delete this budget and create a new one instead, matching
/// the web engine's own `UpdateBudgetInput` exactly.
public struct BudgetEditDraft: Sendable, Hashable {
    public var name: String
    public var description: String
    public var periodCount: Int
    /// Nil keeps its days.
    public var recurrence: Recurrence?

    public init(name: String, description: String, periodCount: Int, recurrence: Recurrence? = nil) {
        self.recurrence = recurrence
        self.name = name
        self.description = description
        self.periodCount = periodCount
    }
}

/// One period's `[start, end)` range, from `BookStore.budgetPeriodRange`.
public struct BudgetPeriodRange: Sendable, Hashable {
    public let start: String
    public let end: String
}

/// One account's budgeted-vs-actual row in a budget grid, every period at once.
public struct BudgetGridRow: Sendable, Hashable, Identifiable {
    public let accountGuid: Guid
    public let accountName: String
    /// Indexed by period; `nil` means that period was never set for this account.
    public let budgeted: [Money?]
    /// Indexed by period; computed live, never stored.
    public let actual: [Money]

    public var id: Guid { accountGuid }
}

/// A whole budget grid (accounts down, periods across), built in one
/// `BookStore.budgetGrid` call so a grid screen needs a single actor hop
/// rather than one round trip per cell.
public struct BudgetGrid: Sendable, Hashable {
    public let periods: [BudgetPeriodRange]
    public let rows: [BudgetGridRow]
}

public enum BudgetError: Error, Equatable, Sendable {
    case invalidName
    case invalidPeriodCount
    case invalidPeriodIndex
    case recurrenceExhausted
    case unknownBudget(Guid)
}

/// A GnuCash `GNCPrice` (desktop's own Price Editor / exchange-rate
/// database): `value` units of `currency` per unit of `commodity` as of
/// `date`. The commodity/currency pair is immutable once created -- same
/// convention as scheduled transactions and budgets (delete and recreate
/// instead) -- mirroring the web engine's locked design
/// (`johnarleyburns/saldima#104`). Milestone 1: every price this engine
/// creates carries `source == "user:price-editor"`, never an online quote;
/// no reciprocal-pair fallback and no same-day-only/nearest-before lookup
/// variants (see `BookStore.nearestPrice`).
public struct Price: Sendable, Hashable, Identifiable {
    public let guid: Guid
    public let commodity: CommodityRef
    public let currency: CommodityRef
    /// Plain `YYYY-MM-DD`.
    public let date: String
    public let source: String
    /// Free text (desktop writes `last`/`bid`/`ask`/`nav`/etc.); `""` if unset.
    public let type: String
    public let value: Money

    public var id: Guid { guid }
}

/// The fields a new price is created with.
public struct PriceDraft: Sendable, Hashable {
    public var commodity: CommodityRef
    public var currency: CommodityRef
    public var date: String
    public var type: String
    public var value: Money

    public init(
        commodity: CommodityRef,
        currency: CommodityRef,
        date: String,
        type: String = "",
        value: Money
    ) {
        self.commodity = commodity
        self.currency = currency
        self.date = date
        self.type = type
        self.value = value
    }
}

/// The only fields an existing price can patch -- the commodity/currency
/// pair can't be changed here; delete this price and create a new one
/// instead, matching the web engine's own `UpdatePriceInput`.
public struct PriceEditDraft: Sendable, Hashable {
    public var date: String
    public var type: String
    public var value: Money

    public init(date: String, type: String = "", value: Money) {
        self.date = date
        self.type = type
        self.value = value
    }
}

public enum PriceError: Error, Equatable, Sendable {
    case invalidDate
    case unknownPrice(Guid)
}

/// A Saldima statement: beginning/ending balance and statement date,
/// persisted against one account so a reconciliation pass can run after
/// the import that supplied them -- see `StatementRow`'s own doc comment
/// for why this isn't a real GnuCash object. Mirrors the web engine's
/// `XmlStatement` field-for-field.
public struct Statement: Sendable, Hashable, Identifiable {
    public let guid: Guid
    public let accountGuid: Guid
    public let periodStart: String
    public let periodEnd: String
    public let beginningBalance: Money
    public let endingBalance: Money
    public let source: String
    public let createdAt: String
    public let reconciledAt: String?

    public var id: Guid { guid }
}

/// The fields a new statement is created with. `createdAt` is taken from
/// the caller rather than read from the wall clock here, the same
/// discipline `post`/`voidTransaction` already follow at the `BookSession`
/// layer (this portable module never reads the clock itself).
public struct StatementDraft: Sendable, Hashable {
    public var accountGuid: Guid
    public var periodStart: String
    public var periodEnd: String
    public var beginningBalance: Money
    public var endingBalance: Money
    public var source: String
    public var createdAt: String

    public init(
        accountGuid: Guid,
        periodStart: String,
        periodEnd: String,
        beginningBalance: Money,
        endingBalance: Money,
        source: String = "",
        createdAt: String
    ) {
        self.accountGuid = accountGuid
        self.periodStart = periodStart
        self.periodEnd = periodEnd
        self.beginningBalance = beginningBalance
        self.endingBalance = endingBalance
        self.source = source
        self.createdAt = createdAt
    }
}

public enum StatementError: Error, Equatable, Sendable {
    case unknownAccount(Guid)
    case invalidDate
    case periodEndBeforeStart
}

public enum BillTermEditError: Error, Equatable, Sendable {
    case invalidName
    case unknownBillTerm(Guid)
    case billTermInUse
    /// `.proximo` terms always carry a cutoff day in real GnuCash; `.days`
    /// terms never do.
    case missingCutoffDay
}

/// A `BillTermDraft`'s editable fields, for `createBillTerm`/`updateBillTerm`.
public struct BillTermDraft: Sendable, Hashable {
    public var name: String
    public var description: String
    public var type: BillTermType
    public var dueDays: Int
    public var discountDays: Int
    public var discount: Money
    public var cutoffDay: Int?
    public var invisible: Bool

    public init(
        name: String,
        description: String = "",
        type: BillTermType,
        dueDays: Int,
        discountDays: Int = 0,
        discount: Money = .zero,
        cutoffDay: Int? = nil,
        invisible: Bool = false
    ) {
        self.name = name
        self.description = description
        self.type = type
        self.dueDays = dueDays
        self.discountDays = discountDays
        self.discount = discount
        self.cutoffDay = cutoffDay
        self.invisible = invisible
    }
}

public enum BookStoreError: Error, Equatable, Sendable {
    case cannotOpen
    case notSQLite
    case missingSchema
    case corruptData
    case sqlite(String)
}

/// A live, editable GnuCash book. XML is the canonical on-disk format: the
/// whole document is parsed once on open, mutated in memory by `XMLBookDocument`,
/// and atomically rewritten on every change -- the same way desktop GnuCash's
/// own XML backend behaves. A legacy SQLite-dialect file still opens (read
/// through `SQLiteBook` and held as the equivalent in-memory XML model)
/// but is rewritten as XML the first time anything is saved; `BookImporter`
/// is the explicit, immediate version of that same conversion.
public actor BookStore {
    private(set) var document: XMLBookDocument?
    private var fileURL: URL?
    /// The last list of transactions, while it still holds.
    private var stored: (changes: Int, transactions: [StoredTransaction])?
    /// True once this sitting's first save has kept the book as it was.
    private var hasKeptVersion = false

    public init(url: URL) throws {
        document = try Self.load(url)
        fileURL = url
    }

    /// Forgets what was changed and not saved.
    func reload() throws {
        guard let fileURL else { throw BookStoreError.cannotOpen }
        (document, stored) = (try Self.load(fileURL), nil)
    }

    private static func load(_ url: URL) throws -> XMLBookDocument {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw BookStoreError.cannotOpen
        }
        switch try BookFile.detect(prefix: data.prefix(4096)) {
        case .xml:
            let payload = data.starts(with: [0x1f, 0x8b]) ? try Gzip.inflate(data) : data
            return try XMLBookDocument.parse(data: payload)
        case .sqlite:
            return try XMLBookDocument.parse(data: SQLiteBook.xml(at: url))
        }
    }

    public func close() {
        document = nil
        stored = nil
        fileURL = nil
    }

    /// The account tree, roots and siblings sorted by name. Like the desktop
    /// Accounts window, the book root and the structural template root are
    /// not rows: the real root's children become the top level.
    public func accounts() throws -> [Account] {
        guard let document else { throw BookStoreError.cannotOpen }
        let rows = document.accounts()
        let rootCandidates = rows.filter { $0.type == "ROOT" && $0.parentGuid == nil }
        let templateRoot = rootCandidates.first { $0.name == "Template Root" }
        let bookRoot = rootCandidates.first { $0.guid != templateRoot?.guid }

        var flat: [Guid: Account] = [:]
        // What GnuCash's trading accounts say, the reports say as gains.
        for row in rows where row.guid != templateRoot?.guid && row.type != "TRADING" {
            flat[row.guid] = Account(
                guid: row.guid,
                name: row.name,
                accountType: row.type,
                parentGuid: row.parentGuid,
                code: row.code,
                description: row.description,
                hidden: row.hidden,
                placeholder: row.placeholder
            )
        }

        var childGuids: [Guid: [Guid]] = [:]
        var roots: [Guid] = []
        for account in flat.values {
            if let parent = account.parentGuid {
                guard flat[parent] != nil else { throw BookStoreError.corruptData }
                childGuids[parent, default: []].append(account.guid)
            } else {
                roots.append(account.guid)
            }
        }
        if let bookRoot = bookRoot?.guid, flat[bookRoot] != nil {
            let promoted = childGuids[bookRoot] ?? []
            roots = roots.filter { $0 != bookRoot } + promoted
        }

        func tree(_ guid: Guid, depth: Int) throws -> Account {
            guard depth <= flat.count, var account = flat[guid] else {
                throw BookStoreError.corruptData
            }
            let children = (childGuids[guid] ?? []).sorted { left, right in
                (flat[left]?.name ?? "") < (flat[right]?.name ?? "")
            }
            account.children = try children.map { try tree($0, depth: depth + 1) }
            return account
        }

        return try roots
            .sorted { (flat[$0]?.name ?? "") < (flat[$1]?.name ?? "") }
            .map { try tree($0, depth: 0) }
    }

    /// The commodity a new amount should use, normally the book currency.
    public func bookCurrency() throws -> BookCurrency? {
        guard let document else { throw BookStoreError.cannotOpen }
        guard let currency = document.currency() else { return nil }
        return BookCurrency(code: currency.code, fullName: currency.fullName, fraction: currency.fraction)
    }

    // MARK: - Editing

    public func account(_ guid: Guid) throws -> Account? {
        guard let document else { throw BookStoreError.cannotOpen }
        guard let row = document.account(guid) else { return nil }
        return Account(
            guid: row.guid,
            name: row.name,
            accountType: row.type,
            parentGuid: row.parentGuid,
            code: row.code,
            description: row.description,
            hidden: row.hidden,
            placeholder: row.placeholder
        )
    }

    @discardableResult
    public func createAccount(_ draft: AccountDraft, ids: any IDGenerator) throws -> Guid {
        guard let document else { throw BookStoreError.cannotOpen }
        let name = try validate(draft, editing: nil)
        let guid = ids.guid()
        document.createAccount(
            guid: guid,
            name: name,
            type: draft.type.rawValue,
            parentGuid: draft.parentGuid,
            code: draft.code,
            description: draft.description,
            hidden: draft.hidden,
            placeholder: draft.placeholder,
            commodityGuid: nil
        )
        try save()
        return guid
    }

    public func updateAccount(_ guid: Guid, with draft: AccountDraft) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        guard let existing = try account(guid) else { throw AccountEditError.unknownAccount(guid) }
        guard existing.accountType != "ROOT" else { throw AccountEditError.protectedAccount }
        let name = try validate(draft, editing: guid)
        document.updateAccount(
            guid,
            name: name,
            type: draft.type.rawValue,
            parentGuid: draft.parentGuid,
            code: draft.code,
            description: draft.description,
            hidden: draft.hidden,
            placeholder: draft.placeholder
        )
        try save()
    }

    public func deleteAccount(_ guid: Guid) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        guard let existing = try account(guid) else { throw AccountEditError.unknownAccount(guid) }
        guard existing.accountType != "ROOT" else { throw AccountEditError.protectedAccount }
        guard document.accountCount(withParent: guid) == 0 else { throw AccountEditError.accountHasChildren }
        guard document.splitCount(forAccount: guid) == 0 else { throw AccountEditError.accountInUse }
        document.deleteAccount(guid)
        try save()
    }

    /// Validates a draft the way the web does and returns the trimmed name.
    private func validate(_ draft: AccountDraft, editing: Guid?) throws -> String {
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 200 else { throw AccountEditError.invalidName }
        if let parent = draft.parentGuid {
            if let editing, parent == editing { throw AccountEditError.moveIntoSubtree }
            guard try account(parent) != nil else { throw AccountEditError.unknownAccount(parent) }
            if let editing, try descendants(of: editing).contains(parent) {
                throw AccountEditError.moveIntoSubtree
            }
        }
        return name
    }

    private func descendants(of guid: Guid) throws -> Set<Guid> {
        guard let document else { throw BookStoreError.cannotOpen }
        var children: [Guid: [Guid]] = [:]
        for row in document.accounts() {
            if let parent = row.parentGuid {
                children[parent, default: []].append(row.guid)
            }
        }
        var found: Set<Guid> = [guid]
        var queue = [guid]
        while let current = queue.popLast() {
            for child in children[current] ?? [] where found.insert(child).inserted {
                queue.append(child)
            }
        }
        return found
    }

    /// Every transaction in the book, newest first.
    public func transactions() throws -> [StoredTransaction] {
        guard let document else { throw BookStoreError.cannotOpen }
        if let stored, stored.changes == document.changes { return stored.transactions }
        let transactions = document.transactions().map { row in
            StoredTransaction(
                guid: row.guid,
                date: row.date,
                description: row.description,
                splits: row.splits.map {
                    StoredSplit(
                        accountGuid: $0.accountGuid,
                        value: $0.value,
                        guid: $0.guid,
                        memo: $0.memo,
                        reconcileState: $0.reconcileState,
                        reconcileDate: $0.reconcileDate,
                        voidFormerValue: $0.voidFormerValue,
                        quantity: $0.quantity == $0.value ? nil : $0.quantity
                    )
                },
                docLink: row.docLink,
                voided: row.voided,
                voidReason: row.voidReason,
                voidTime: row.voidTime,
                simplefinId: row.simplefinId,
                lots: row.lots
            )
        }
        stored = (document.changes, transactions)
        return transactions
    }

    /// Posts a balanced journal entry. `receiptPath` is a path relative to
    /// the book's own directory -- e.g. a captured receipt image -- stored
    /// as the transaction's "Associate File/Location" the way desktop
    /// GnuCash's own right-click action does. `simplefinId`, when given,
    /// tags the new transaction with the SimpleFIN transaction it was
    /// imported from (`ImportSimplefin.swift`'s "Sync now" path only), so a
    /// later sync can dedup by exact id instead of only the fuzzy
    /// amount+date heuristic.
    @discardableResult
    public func post(
        date: String,
        description: String,
        splits: [StoredSplit],
        receiptPath: String? = nil,
        simplefinId: String? = nil,
        number: String = "",
        notes: String = "",
        as guid: Guid? = nil,
        currency: String? = nil,
        prices: [PriceDraft] = [],
        ids: any IDGenerator
    ) throws -> Guid {
        guard let document else { throw BookStoreError.cannotOpen }
        guard Self.isDate(date) else { throw JournalError.invalidDate }
        guard splits.count >= 2 else { throw JournalError.tooFewSplits }
        let known = Set(document.accounts().map(\.guid))
        var total = Money.zero
        for split in splits {
            guard known.contains(split.accountGuid) else {
                throw JournalError.unknownAccount(split.accountGuid)
            }
            total = try Money.add(total, split.value)
        }
        guard total == .zero else { throw JournalError.unbalanced }

        let txGuid = guid ?? ids.guid()
        guard document.transaction(txGuid) == nil else { throw JournalError.alreadyPosted(txGuid) }
        let placed = splits.map { (guid: ids.guid(), split: $0) }
        document.postTransaction(
            guid: txGuid,
            date: date,
            description: description,
            splits: placed.map { (accountGuid: $0.split.accountGuid, value: $0.split.value, splitGuid: $0.guid) },
            currency: currency, quantities: Dictionary(uniqueKeysWithValues: placed.compactMap { one in one.split.quantity.map { (one.guid, $0) } })
        )
        note(prices, ids, in: document)
        document.setDetails(
            txGuid, number: number, notes: notes,
            memos: Dictionary(uniqueKeysWithValues: placed.filter { !$0.split.memo.isEmpty }.map { ($0.guid, $0.split.memo) }), isTyped: true)
        if let receiptPath {
            document.setTransactionDocLink(txGuid, uri: receiptPath)
        }
        if let simplefinId {
            document.setTransactionSimplefinId(txGuid, simplefinId: simplefinId)
        }
        try save()
        return txGuid
    }

    /// Attaches (or, with `nil`, removes) a receipt on an existing
    /// transaction -- the same "Associate File/Location" slot `post` can
    /// set directly when the receipt is captured at posting time.
    public func attachReceipt(_ receiptPath: String?, to transactionGuid: Guid) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        guard document.transaction(transactionGuid) != nil else {
            throw JournalError.unknownTransaction(transactionGuid)
        }
        document.setTransactionDocLink(transactionGuid, uri: receiptPath)
        try save()
    }

    /// Sets one split's reconcile state, the same action as checking a row
    /// off in GnuCash's Reconcile window. `reconcileDate` is required for
    /// `"y"` (reconciled) and cleared for any other state, matching desktop
    /// GnuCash. Distinct from bank integration/auto-feeds, which this app
    /// does not do -- this only records what the owner checked off by hand.
    public func setSplitReconcileState(
        transactionGuid: Guid,
        splitGuid: Guid,
        state: String,
        reconcileDate: String?
    ) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        guard let transaction = document.transaction(transactionGuid) else {
            throw JournalError.unknownTransaction(transactionGuid)
        }
        guard transaction.splits.contains(where: { $0.guid == splitGuid }) else {
            throw JournalError.unknownSplit(splitGuid)
        }
        if state == "y", reconcileDate == nil {
            throw JournalError.missingReconcileDate
        }
        document.setSplitReconcileState(
            transactionGuid: transactionGuid,
            splitGuid: splitGuid,
            state: state,
            reconcileDate: reconcileDate
        )
        try save()
    }

    /// Whether an account is reconciled with those inside it, when that was ever chosen.
    public func reconcilesInside(_ account: Guid) throws -> Bool? {
        guard let document else { throw BookStoreError.cannotOpen }
        return document.reconcilesInside(account)
    }

    /// The entry that takes this one back, while it is there.
    public func reversal(of transaction: Guid) throws -> StoredTransaction? {
        guard let document else { throw BookStoreError.cannotOpen }
        guard let other = document.reversal(of: transaction) else { return nil }
        return try transactions().first { $0.guid == other }
    }

    /// Enters the same with everything the other way round.
    public func reverse(_ transaction: Guid, on day: String, ids: any IDGenerator) throws -> Guid {
        guard let document else { throw BookStoreError.cannotOpen }
        guard document.transaction(transaction) != nil else { throw JournalError.unknownTransaction(transaction) }
        let new = ids.guid()
        document.reverse(transaction, on: day, as: new, ids: ids)
        try save()
        return new
    }

    public func readOnlyReason(of transaction: Guid) throws -> String? {
        guard let document else { throw BookStoreError.cannotOpen }
        return document.readOnlyReason(of: transaction)
    }

    /// Changes the day, the description and what else is named, and nothing more: the
    /// receipt, the bank's id and every GUID stay. New splits bring their own GUID. A side that was
    /// reconciled and is no longer the same is not reconciled any more.
    public func changeTransaction(
        _ guid: Guid, date: String, description: String, splits: [SplitChange] = [], removing: Set<Guid> = [],
        adding: [StoredSplit] = [], number: String? = nil, notes: String? = nil, currency: String? = nil, prices: [PriceDraft] = [], ids: (any IDGenerator)? = nil
    ) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        guard let transaction = document.transaction(guid) else { throw JournalError.unknownTransaction(guid) }
        guard !transaction.voided, document.readOnlyReason(of: guid) == nil else { throw JournalError.readOnly(guid) }
        guard Self.isDate(date) else { throw JournalError.invalidDate }
        let known = Set(document.accounts().map(\.guid))
        for split in splits {
            guard transaction.splits.contains(where: { $0.guid == split.guid }) else {
                throw JournalError.unknownSplit(split.guid)
            }
            guard known.contains(split.accountGuid) else { throw JournalError.unknownAccount(split.accountGuid) }
        }
        for id in removing where !transaction.splits.contains(where: { $0.guid == id }) { throw JournalError.unknownSplit(id) }
        for split in adding {
            guard known.contains(split.accountGuid) else { throw JournalError.unknownAccount(split.accountGuid) }
            guard let id = split.guid, !transaction.splits.contains(where: { $0.guid == id }) else {
                throw JournalError.unknownSplit(split.guid ?? guid)
            }
        }
        let left = transaction.splits.filter { split in split.guid.map { !removing.contains($0) } ?? true }
        if !splits.isEmpty || !removing.isEmpty || !adding.isEmpty {
            guard left.count + adding.count >= 2 else { throw JournalError.tooFewSplits }
            let kept = try left.reduce(Money.zero) { total, split in
                try Money.add(total, splits.first { $0.guid == split.guid }?.value ?? split.value)
            }
            guard try adding.reduce(kept, { try Money.add($0, $1.value) }) == .zero else { throw JournalError.unbalanced }
        }
        document.changeTransaction(guid, date: date, description: description, splits: splits)
        let new = adding.compactMap { split in split.guid.map { (guid: $0, accountGuid: split.accountGuid, value: split.value) } }
        let quantities = adding.compactMap { split in split.guid.flatMap { id in split.quantity.map { (id, $0) } } }
        document.changeSplits(of: guid, removing: removing, adding: new, quantities: Dictionary(uniqueKeysWithValues: quantities))
        if let currency { document.setCurrency(currency, of: guid) }
        if let ids { note(prices, ids, in: document) }
        let memos = splits.compactMap { split in split.memo.map { (split.guid, $0) } }
            + adding.compactMap { split in split.guid.map { ($0, split.memo) } }
        document.setDetails(
            guid, number: number, notes: notes, memos: Dictionary(memos, uniquingKeysWith: { first, _ in first }), isTyped: true)
        try save()
    }

    /// What was paid for another currency is a price of that day, unless the book has one.
    func note(_ prices: [PriceDraft], _ ids: any IDGenerator, in document: XMLBookDocument, from source: String = "user:xfer-dialog") {
        for price in prices {
            let pair = Set([price.commodity.today, price.currency.today]), day = price.date.prefix(10)
            guard !document.prices().contains(where: { $0.date.prefix(10) == day && Set([$0.commodity.today, $0.currency.today]) == pair }) else { continue }
            document.createPrice(
                guid: ids.guid(), commodity: price.commodity, currency: price.currency, date: price.date, type: price.type, value: price.value,
                source: source)
        }
    }

    public func deleteTransaction(_ guid: Guid) throws { try deleteTransactions([guid]) }

    /// All of them with one save.
    public func deleteTransactions(_ guids: [Guid]) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        for guid in guids { document.deleteTransaction(guid) }
        try save()
    }

    /// Voids a transaction (GnuCash's "Void Transaction", not a delete): the
    /// original splits are preserved for audit but zeroed, so the
    /// transaction stops affecting any balance. Can be reversed with
    /// `unvoidTransaction`.
    public func voidTransaction(_ guid: Guid, reason: String, voidTime: String) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        guard let transaction = document.transaction(guid) else {
            throw JournalError.unknownTransaction(guid)
        }
        guard !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw JournalError.blankVoidReason
        }
        guard !transaction.voided else {
            throw JournalError.alreadyVoided(guid)
        }
        document.voidTransaction(guid, reason: reason, voidTime: voidTime)
        try save()
    }

    /// Reverses `voidTransaction`. A split's reconciled state before voiding
    /// is not restored (reset to `"n"`), matching desktop GnuCash.
    public func unvoidTransaction(_ guid: Guid) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        guard let transaction = document.transaction(guid) else {
            throw JournalError.unknownTransaction(guid)
        }
        guard transaction.voided else {
            throw JournalError.notVoided(guid)
        }
        document.unvoidTransaction(guid)
        try save()
    }

    /// A full snapshot for XML export, including the structural ROOT account
    /// that the account tree deliberately hides.
    public func exportSnapshot() throws -> BookSnapshot {
        guard let document else { throw BookStoreError.cannotOpen }
        guard let bookGuid = document.bookGuid else { throw BookStoreError.missingSchema }
        let currency = try bookCurrency() ?? .usd
        let templateRootGuid = document.accounts()
            .first { $0.type == "ROOT" && $0.parentGuid == nil && $0.name == "Template Root" }?
            .guid
        let accounts = document.accounts().filter { $0.guid != templateRootGuid }
        let snapshotAccounts = accounts.map { row in
            SnapshotAccount(
                guid: row.guid,
                name: row.name,
                type: row.type,
                parentGuid: row.parentGuid,
                commodityCode: row.type == "ROOT" ? nil : currency.code,
                code: row.code,
                description: row.description,
                hidden: row.hidden,
                placeholder: row.placeholder
            )
        }
        let snapshotTransactions = document.transactions().map { row in
            SnapshotTransaction(
                guid: row.guid,
                date: String(row.date.prefix(10)),
                description: row.description,
                currencyCode: currency.code,
                splits: row.splits.map { SnapshotSplit(accountGuid: $0.accountGuid, value: $0.value) }
            )
        }
        return BookSnapshot(
            bookGuid: bookGuid,
            currencyCode: currency.code,
            fraction: currency.fraction,
            accounts: snapshotAccounts,
            transactions: snapshotTransactions
        )
    }

    /// Sums each account's split value (the book currency amount).
    public func balances() throws -> [Guid: Money] {
        guard let document else { throw BookStoreError.cannotOpen }
        return document.balances()
    }

    // MARK: - Scheduled transactions

    public func scheduledTransactions() throws -> [ScheduledTransaction] {
        guard let document else { throw BookStoreError.cannotOpen }
        let foreign = document.foreignAccounts(), own = document.currency()?.code ?? "USD"
        return document.scheduledTransactions().map { Self.toScheduledTransaction($0, foreign, own) }
    }

    public func scheduledTransaction(_ guid: Guid) throws -> ScheduledTransaction? {
        guard let document else { throw BookStoreError.cannotOpen }
        return document.scheduledTransaction(guid).map { Self.toScheduledTransaction($0, document.foreignAccounts(), document.currency()?.code ?? "USD") }
    }

    /// Fixed amounts in the book's own currency.
    private static func isPlain(_ row: ScheduledTransactionRow, _ foreign: [Guid: ForeignAccount], _ own: String) -> Bool {
        isFixed(row, foreign) && (row.template?.currency ?? own) == own && row.templateSplits.allSatisfy { foreign[$0.accountGuid] == nil }
    }

    /// What a share cost is asked for each time, as GnuCash does: "ACME (USD)". No formula can have a letter like that.
    private static func prices(of accounts: [Guid], in code: String, _ foreign: [Guid: ForeignAccount]) -> [String] {
        Set(accounts.compactMap { foreign[$0] }.filter { !$0.isCurrency }.map { "\($0.code) (\(code))" }).sorted()
    }

    /// Fixed amounts, in any currency or for shares.
    private static func isFixed(_ row: ScheduledTransactionRow, _ foreign: [Guid: ForeignAccount]) -> Bool {
        row.templateSplits.count >= 2
    }

    private static func toScheduledTransaction(_ row: ScheduledTransactionRow, _ foreign: [Guid: ForeignAccount], _ own: String) -> ScheduledTransaction {
        let isPlain = isPlain(row, foreign, own), isFixed = isFixed(row, foreign), formulas = isFixed ? [] : formulas(of: row, foreign)
        return ScheduledTransaction(
            guid: row.guid,
            name: row.name,
            enabled: row.enabled,
            autoCreate: row.autoCreate,
            autoCreateNotify: row.autoCreateNotify,
            advanceCreateDays: row.advanceCreateDays,
            advanceRemindDays: row.advanceRemindDays,
            instanceCount: row.instanceCount,
            start: row.start,
            last: row.last,
            end: row.end.map { (end: ScheduledEnd) -> ScheduledEndCondition in
                switch end {
                case .occurrences(let count): return .occurrences(count)
                case .date(let date): return .date(date)
                }
            },
            recurrences: row.recurrences,
            remaining: row.remaining,
            templateSplits: row.templateSplits.map { ScheduledSplit(accountGuid: $0.accountGuid, value: $0.value, memo: $0.memo) },
            text: row.template?.description ?? row.worked?.description ?? row.name,
            number: row.template?.number ?? row.worked?.number ?? "",
            notes: row.template?.notes ?? row.worked?.notes ?? "",
            isPlain: isPlain,
            currency: row.template?.currency ?? row.worked?.currency ?? own,
            canEnter: formulas != nil,
            asks: (formulas ?? []).reduce(into: Set<String>()) { $0.formUnion($1.letters) }.sorted()
                + prices(of: (row.template?.splits.map(\.accountGuid) ?? []) + (row.worked?.sides.map(\.accountGuid) ?? []), in: row.template?.currency ?? row.worked?.currency ?? own, foreign),
            formulaSplits: formulas == nil || isFixed ? [] : (row.worked?.sides ?? []).map {
                .init(accountGuid: $0.accountGuid, value: .zero, memo: $0.memo, formula: .init(debit: $0.debit, credit: $0.credit))
            }
        )
    }

    /// Creates a schedule: a per-schedule template account and template
    /// transaction mirroring the web's exact XML shape, plus the
    /// `gnc:schedxaction` itself. Validates the way `post` does (known
    /// accounts, splits balance to zero) plus the recurrence's own
    /// multiplier/date validity.
    @discardableResult
    public func createScheduledTransaction(
        _ draft: ScheduledTransactionDraft,
        as id: Guid? = nil,
        ids: any IDGenerator
    ) throws -> Guid {
        guard let document else { throw BookStoreError.cannotOpen }
        let name = try validateScheduledDraft(draft)
        let currency = try bookCurrency() ?? .usd
        let guid = id ?? ids.guid()
        document.createScheduledTransaction(
            guid: guid,
            name: name,
            enabled: draft.enabled,
            autoCreate: draft.autoCreate,
            autoCreateNotify: draft.autoCreateNotify,
            advanceCreateDays: draft.advanceCreateDays,
            advanceRemindDays: draft.advanceRemindDays,
            start: draft.start,
            end: Self.end(draft.end),
            recurrences: draft.recurrences,
            template: Self.template(draft, name),
            currencyCode: draft.currency ?? currency.code,
            currencyFraction: currency.fraction,
            ids: ids
        )
        try save()
        return guid
    }

    private static func end(_ end: ScheduledEndCondition?) -> ScheduledEnd? {
        switch end {
        case .occurrences(let count): .occurrences(count)
        case .date(let date): .date(date)
        case nil: nil
        }
    }

    private static func template(_ draft: ScheduledTransactionDraft, _ name: String) -> ScheduledTemplate {
        .init(
            description: draft.text ?? name, number: draft.number, notes: draft.notes,
            splits: draft.templateSplits.map { ScheduledSplitRow(accountGuid: $0.accountGuid, value: $0.value, memo: $0.memo, formula: $0.formula) },
            currency: draft.currency)
    }

    /// Everything about a plan. With a number of times, that is how often it still happens. Without any sides, those of a
    /// plan that is not plain stay as they are.
    public func changeScheduledTransaction(_ guid: Guid, to draft: ScheduledTransactionDraft, ids: any IDGenerator) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        guard let old = document.scheduledTransaction(guid) else { throw ScheduledTransactionError.unknownScheduledTransaction(guid) }
        let keeps = draft.templateSplits.isEmpty && !Self.isPlain(old, document.foreignAccounts(), document.currency()?.code ?? "USD")
        let name = try validateScheduledDraft(draft, sides: !keeps)
        var template = Self.template(draft, name)
        // The same amounts keep what else GnuCash has beside them.
        func plain(_ splits: [ScheduledSplitRow]) -> [ScheduledSplit] { splits.map { .init(accountGuid: $0.accountGuid, value: $0.value.normalized(), memo: $0.memo) } }
        if let before = old.template, !template.splits.contains(where: { $0.formula != nil }), plain(template.splits) == plain(before.splits) {
            template = .init(description: template.description, number: template.number, notes: template.notes, splits: before.splits, currency: template.currency)
        }
        document.updateScheduledTransaction(
            guid, name: name, enabled: draft.enabled, autoCreate: draft.autoCreate, autoCreateNotify: draft.autoCreateNotify,
            advanceCreateDays: draft.advanceCreateDays, advanceRemindDays: draft.advanceRemindDays)
        document.changeScheduledTransaction(
            guid, start: draft.start, end: Self.end(draft.end), recurrences: draft.recurrences, template: template,
            fraction: (try bookCurrency() ?? .usd).fraction, ids: ids)
        try save()
    }

    private func validateScheduledDraft(_ draft: ScheduledTransactionDraft, sides: Bool = true) throws -> String {
        guard let document else { throw BookStoreError.cannotOpen }
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw ScheduledTransactionError.invalidName }
        guard !draft.recurrences.isEmpty, Self.isDate(draft.start), draft.recurrences.allSatisfy({ $0.multiplier >= 1 && Self.isDate($0.start) }) else {
            throw ScheduledTransactionError.invalidRecurrence
        }
        guard sides else { return name }
        guard draft.templateSplits.count >= 2 else { throw ScheduledTransactionError.tooFewSplits }
        let known = Set(document.accounts().map(\.guid))
        var total = Money.zero
        for split in draft.templateSplits {
            guard known.contains(split.accountGuid) else {
                throw ScheduledTransactionError.unknownAccount(split.accountGuid)
            }
            for text in [split.formula?.debit, split.formula?.credit].compactMap(\.self) where !text.allSatisfy(\.isWhitespace) { _ = try Formula(text) }
            total = try Money.add(total, split.value)
        }
        // What formulas come to is only known when it is entered.
        guard total == .zero || draft.templateSplits.contains(where: { $0.formula != nil }) else { throw ScheduledTransactionError.unbalanced }
        return name
    }

    /// Patches only the six fields the web's own
    /// `UpdateScheduledTransactionInput` allows; everything else is
    /// immutable after creation.
    public func updateScheduledTransaction(_ guid: Guid, with draft: ScheduledTransactionEditDraft) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        guard document.scheduledTransaction(guid) != nil else {
            throw ScheduledTransactionError.unknownScheduledTransaction(guid)
        }
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw ScheduledTransactionError.invalidName }
        document.updateScheduledTransaction(
            guid,
            name: name,
            enabled: draft.enabled,
            autoCreate: draft.autoCreate,
            autoCreateNotify: draft.autoCreateNotify,
            advanceCreateDays: draft.advanceCreateDays,
            advanceRemindDays: draft.advanceRemindDays
        )
        try save()
    }

    public func deleteScheduledTransaction(_ guid: Guid) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        guard document.scheduledTransaction(guid) != nil else {
            throw ScheduledTransactionError.unknownScheduledTransaction(guid)
        }
        document.deleteScheduledTransaction(guid)
        try save()
    }

    /// Every due (or soon-due) instance across every enabled schedule, as
    /// of `asOf` -- mirroring the web's `dueScheduledInstances` exactly:
    /// enumerates every instance since the schedule's last post/skip (not
    /// just the next one, so a missed auto-create instance is caught up),
    /// classifies each by `autoCreate`/`autoCreateNotify` against the
    /// create/remind horizon, and stops at the first reminder per
    /// schedule. A schedule with no occurrence left is skipped entirely.
    public func dueScheduledInstances(asOf: String) throws -> [DueScheduledInstance] {
        guard let document else { throw BookStoreError.cannotOpen }
        var due: [DueScheduledInstance] = []
        for row in document.scheduledTransactions() where row.enabled {
            var left = row.remaining, count = row.instanceCount
            let createBoundary = try addDays(asOf, row.advanceCreateDays)
            for one in row.postponed {
                guard let day = try nextInstance(row.recurrences, after: one.after) else { continue }
                due.append(.init(scheduledTransactionGuid: row.guid, name: row.name, date: day, action: .needsApproval, count: one.count, isPostponed: true))
            }
            let remindBoundary = try addDays(createBoundary, row.advanceRemindDays)
            var current = try row.last ?? addDays(row.start, -1)
            var iterations = 0
            while true {
                iterations += 1
                guard iterations <= 1000 else { break }
                if left == 0 { break }
                left = left.map { $0 - 1 }
                guard let next = try nextInstance(row.recurrences, after: current) else { break }
                if case .date(let endDate) = row.end, next > endDate { break }
                if next > remindBoundary { break }
                let action: ScheduledTransactionAction
                if next <= createBoundary {
                    action = row.autoCreate ? (row.autoCreateNotify ? .autoPostNotify : .autoPost) : .needsApproval
                } else {
                    action = .reminder
                }
                due.append(DueScheduledInstance(
                    scheduledTransactionGuid: row.guid,
                    name: row.name,
                    date: next,
                    action: action,
                    count: count
                ))
                count += 1
                if action == .reminder { break }
                current = next
            }
        }
        return due
    }

    /// Nil when one of them cannot be read.
    private static func formulas(of row: ScheduledTransactionRow, _ foreign: [Guid: ForeignAccount]) -> [Formula]? {
        guard let worked = row.worked else { return nil }
        return try? worked.sides.flatMap { [$0.debit, $0.credit] }.filter { !$0.allSatisfy(\.isWhitespace) }.map { try Formula($0) }
    }

    /// What a plan enters this time, and what is missing for both sides to be the same.
    /// `letters` says what was typed for each letter. `hasDecimalComma`: how this person writes numbers.
    private func worked(
        _ row: ScheduledTransactionRow, on day: String, count: Int, letters: [String: String], hasDecimalComma: Bool
    ) throws -> (template: ScheduledTemplate, left: Money) {
        guard let document else { throw BookStoreError.cannotOpen }
        let foreign = document.foreignAccounts()
        // What a share cost is a number of its own, and not part of a formula.
        let typed = try letters.filter { $0.key.contains("(") }.mapValues { text in
            guard let price = InvoiceFile.number(text), price.num > 0 else { throw FormulaError.unknown(text) }
            return price
        }
        let letters = letters.filter { !$0.key.contains("(") }
        if let template = row.template, Self.isFixed(row, foreign) { return (try turned(template, on: day, foreign, typed), .zero) }
        guard let formulas = row.worked, Self.formulas(of: row, foreign) != nil else { throw ScheduledTransactionError.notPlain }
        var known = try letters.mapValues { try Formula($0, hasDecimalComma: hasDecimalComma).value([:]) }
        known[Formula.count] = .init(num: Int128(count), denom: 1)
        let cents = Money.coins(of: try formulas.currency ?? (bookCurrency() ?? .usd).code)
        func value(_ text: String) throws -> ReportBook.Ratio {
            if text.allSatisfy(\.isWhitespace) { return .init(num: 0, denom: 1) }
            return try Formula(text, hasDecimalComma: hasDecimalComma).value(known)
        }
        var left = Money.zero
        let splits = try formulas.sides.map { side in
            let amount = try value(side.debit).plus(value(side.credit).times(-1)).money(cents: cents)
            left = try Money.subtract(left, amount)
            return ScheduledSplitRow(accountGuid: side.accountGuid, value: amount, memo: side.memo, action: side.action)
        }
        let template = ScheduledTemplate(description: formulas.description, number: formulas.number, notes: formulas.notes, splits: splits, currency: formulas.currency)
        return (try turned(template, on: day, foreign, typed), left.normalized())
    }

    /// With what each account in another currency gets. GnuCash asks for a rate each time; the book's nearest price is that rate.
    private func turned(_ template: ScheduledTemplate, on day: String, _ foreign: [Guid: ForeignAccount], _ prices: [String: Money] = [:]) throws -> ScheduledTemplate {
        let own = document?.currency()?.code ?? "USD", code = template.currency ?? own
        guard template.splits.contains(where: { (foreign[$0.accountGuid]?.code ?? own) != code }) else { return template }
        let table = try currencyTable()
        let splits = try template.splits.map { split in
            let unit = foreign[split.accountGuid]?.code ?? own
            guard unit != code else { return split }
            if foreign[split.accountGuid]?.isCurrency == false {
                let letter = "\(unit) (\(code))", parts = document?.shareParts(of: split.accountGuid) ?? 10_000
                guard let price = prices[letter] else { throw FormulaError.unknown(letter) }
                guard let count = Self.count(of: split.value, for: price, parts: parts) else { throw ScheduledTransactionError.noPrice(of: unit, in: code) }
                var split = split
                split.quantity = count
                return split
            }
            guard let worth = try table.worth(of: split.value, in: code, as: unit, on: day) else { throw ScheduledTransactionError.noPrice(of: code, in: unit) }
            var split = split
            split.quantity = worth
            return split
        }
        return .init(description: template.description, number: template.number, notes: template.notes, splits: splits, currency: template.currency)
    }

    private static func count(of value: Money, for price: Money, parts: Int64) -> Money? {
        let top = Int128(value.num) * Int128(price.denom) * Int128(parts), bottom = Int128(value.denom) * Int128(price.num)
        guard bottom > 0 else { return nil }
        let size = top.magnitude, by = bottom.magnitude, whole = size / by + (size % by * 2 >= by ? 1 : 0)
        return Int64(exactly: whole).flatMap { try? Money(num: top < 0 ? -$0 : $0, denom: parts) }
    }

    /// The sides of the one that is due. Nil when a letter in it means nothing yet, or it cannot be entered at all.
    public func sides(of due: DueScheduledInstance, hasDecimalComma: Bool = false) throws -> [ScheduledSplit]? {
        guard let row = document?.scheduledTransaction(due.scheduledTransactionGuid) else { return nil }
        return sides(of: row, on: due.date, count: due.count, hasDecimalComma: hasDecimalComma)
    }

    /// Tells what is wrong with what was typed, before anything is saved.
    public func check(_ due: DueScheduledInstance, letters: [String: String], hasDecimalComma: Bool = false) throws {
        guard let row = document?.scheduledTransaction(due.scheduledTransactionGuid) else { throw ScheduledTransactionError.unknownScheduledTransaction(due.scheduledTransactionGuid) }
        _ = try worked(row, on: due.date, count: due.count, letters: letters, hasDecimalComma: hasDecimalComma)
    }

    func sides(of row: ScheduledTransactionRow, on day: String, count: Int, hasDecimalComma: Bool) -> [ScheduledSplit]? {
        (try? worked(row, on: day, count: count, letters: [:], hasDecimalComma: hasDecimalComma))?.template.splits
            .map { .init(accountGuid: $0.accountGuid, value: $0.value, memo: $0.memo, quantity: $0.quantity) }
    }

    /// Where GnuCash puts what no side of a transaction says: a third of $100.00 leaves a cent.
    private func imbalanceAccount(_ code: String?, ids: any IDGenerator) throws -> Guid { try unplacedAccount("Imbalance", code, ids: ids) }

    /// "Imbalance-USD" or "Orphan-USD", at the top.
    func unplacedAccount(_ kind: String, _ code: String?, ids: any IDGenerator) throws -> Guid {
        guard let document else { throw BookStoreError.cannotOpen }
        let own = (try bookCurrency() ?? .usd).code, name = "\(kind)-" + (code ?? own), all = document.accounts(), root = all.first { $0.type == "ROOT" }?.guid
        if let there = all.first(where: { $0.name == name && $0.parentGuid == root }) { return there.guid }
        let guid = ids.guid()
        _ = document.createAccount(
            guid: guid, name: name, type: "BANK", parentGuid: root, code: "", description: "", hidden: false, placeholder: false, commodityGuid: nil)
        if let code, code != own { document.keep(guid, in: code) }
        return guid
    }

    private func enter(
        _ row: ScheduledTransactionRow, on date: String, count: Int, postponed: ScheduledDelay?, letters: [String: String], hasDecimalComma: Bool, ids: any IDGenerator
    ) throws -> Guid {
        guard let document else { throw BookStoreError.cannotOpen }
        var (template, left) = try worked(row, on: date, count: count, letters: letters, hasDecimalComma: hasDecimalComma)
        if left.num != 0 {
            template = .init(
                description: template.description, number: template.number, notes: template.notes,
                splits: template.splits + [.init(accountGuid: try imbalanceAccount(template.currency, ids: ids), value: left)], currency: template.currency)
        }
        return document.enterScheduledTransaction(row, template, on: date, postponed: postponed, ids: ids)
    }

    private func postponed(_ row: ScheduledTransactionRow, on date: String) throws -> ScheduledDelay? {
        try row.postponed.first { try nextInstance(row.recurrences, after: $0.after) == date }
    }

    /// Posts a real transaction from what a plan says, with its formulas worked out, and advances the schedule past `date`.
    /// One that was postponed is entered without that.
    @discardableResult
    public func approveScheduledInstance(
        _ guid: Guid, date: String, letters: [String: String] = [:], hasDecimalComma: Bool = false, ids: any IDGenerator
    ) throws -> Guid {
        guard let document else { throw BookStoreError.cannotOpen }
        guard let row = document.scheduledTransaction(guid) else {
            throw ScheduledTransactionError.unknownScheduledTransaction(guid)
        }
        let postponed = try postponed(row, on: date)
        let txGuid = try enter(
            row, on: date, count: postponed?.count ?? row.instanceCount, postponed: postponed, letters: letters, hasDecimalComma: hasDecimalComma, ids: ids)
        try save()
        return txGuid
    }

    /// Advances a schedule past `date` without posting anything, for good. One that was postponed is forgotten.
    public func skipScheduledInstance(_ guid: Guid, date: String) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        guard let row = document.scheduledTransaction(guid) else {
            throw ScheduledTransactionError.unknownScheduledTransaction(guid)
        }
        if let postponed = try postponed(row, on: date) { document.dropPostponed(postponed, of: guid) } else { document.advanceScheduledTransaction(guid, to: date) }
        try save()
    }

    /// "Check on open": computes every due instance and immediately posts
    /// the ones configured to auto-create -- silently for `autoPost`, or
    /// posted-but-still-shown for `autoPostNotify` -- exactly mirroring the
    /// web's `processDueScheduledTransactions`. Call this every time the
    /// journal/register loads; there is no background job. Returns the
    /// review list: everything except the silent auto-posts.
    @discardableResult
    public func processDueScheduledTransactions(asOf: String, hasDecimalComma: Bool = false, ids: any IDGenerator) throws -> [DueScheduledInstance] {
        guard let document else { throw BookStoreError.cannotOpen }
        let due = try dueScheduledInstances(asOf: asOf)
        var posted = false
        for instance in due where instance.action == .autoPost || instance.action == .autoPostNotify {
            // One with a letter waits for somebody.
            guard let row = document.scheduledTransaction(instance.scheduledTransactionGuid),
                  sides(of: row, on: instance.date, count: instance.count, hasDecimalComma: hasDecimalComma) != nil else { continue }
            _ = try enter(row, on: instance.date, count: instance.count, postponed: nil, letters: [:], hasDecimalComma: hasDecimalComma, ids: ids)
            posted = true
        }
        if posted { try save() }
        return due.filter { $0.action != .autoPost }
    }

    // MARK: - Budgets

    public func budgets() throws -> [Budget] {
        guard let document else { throw BookStoreError.cannotOpen }
        return document.budgets().map(Self.toBudget)
    }

    public func budget(_ guid: Guid) throws -> Budget? {
        guard let document else { throw BookStoreError.cannotOpen }
        return document.budget(guid).map(Self.toBudget)
    }

    private static func toBudget(_ row: BudgetRow) -> Budget {
        Budget(
            guid: row.guid,
            name: row.name,
            description: row.description,
            periodCount: row.periodCount,
            recurrence: row.recurrence
        )
    }

    /// Creates a budget: a plain recurrence plus a period count, mirroring
    /// the web's exact XML shape (`johnarleyburns/saldima#102`). The
    /// recurrence is immutable after creation, the same convention
    /// scheduled transactions use.
    @discardableResult
    public func createBudget(_ draft: BudgetDraft, as id: Guid? = nil, ids: any IDGenerator) throws -> Guid {
        guard let document else { throw BookStoreError.cannotOpen }
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw BudgetError.invalidName }
        guard draft.periodCount >= 1 else { throw BudgetError.invalidPeriodCount }
        let guid = id ?? ids.guid()
        document.createBudget(
            guid: guid,
            name: name,
            description: draft.description,
            periodCount: draft.periodCount,
            recurrence: draft.recurrence
        )
        try save()
        return guid
    }

    /// Patches name, description and periodCount only -- the recurrence
    /// can't be changed here; delete this budget and create a new one
    /// instead, matching the web engine's own `UpdateBudgetInput`.
    public func updateBudget(_ guid: Guid, with draft: BudgetEditDraft) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        guard document.budget(guid) != nil else { throw BudgetError.unknownBudget(guid) }
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw BudgetError.invalidName }
        guard draft.periodCount >= 1 else { throw BudgetError.invalidPeriodCount }
        document.updateBudget(guid, name: name, description: draft.description, periodCount: draft.periodCount)
        if let days = draft.recurrence { document.changeBudgetDays(guid, days) }
        try save()
    }

    public func deleteBudget(_ guid: Guid) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        guard document.budget(guid) != nil else { throw BudgetError.unknownBudget(guid) }
        document.deleteBudget(guid)
        try save()
    }

    /// Period *N*'s `[start, end)` range: `instance(N)` to `instance(N+1)`
    /// of the budget's own recurrence.
    public func budgetPeriodRange(_ guid: Guid, periodIndex: Int) throws -> BudgetPeriodRange {
        guard let document else { throw BookStoreError.cannotOpen }
        guard let row = document.budget(guid) else { throw BudgetError.unknownBudget(guid) }
        do {
            let range = try document.periodRange(row, periodIndex: periodIndex)
            return BudgetPeriodRange(start: range.start, end: range.end)
        } catch BudgetRangeError.invalidPeriodIndex {
            throw BudgetError.invalidPeriodIndex
        } catch BudgetRangeError.recurrenceExhausted {
            throw BudgetError.recurrenceExhausted
        }
    }

    /// `nil` if this account's period has never had an amount set -- never a zero placeholder.
    public func budgetAmount(_ budgetGuid: Guid, accountGuid: Guid, periodIndex: Int) throws -> Money? {
        guard let document else { throw BookStoreError.cannotOpen }
        guard document.budget(budgetGuid) != nil else { throw BudgetError.unknownBudget(budgetGuid) }
        return document.budgetAmount(budgetGuid, accountGuid: accountGuid, periodIndex: periodIndex)
    }

    /// Sum of this account's split values whose transaction date falls in
    /// the period's `[start, end)` range -- computed live every time,
    /// never stored, exactly matching desktop GnuCash.
    public func budgetActual(_ budgetGuid: Guid, accountGuid: Guid, periodIndex: Int) throws -> Money {
        guard let document else { throw BookStoreError.cannotOpen }
        do {
            return try document.budgetActual(budgetGuid, accountGuid: accountGuid, periodIndex: periodIndex)
        } catch {
            throw BudgetError.unknownBudget(budgetGuid)
        }
    }

    /// One account/period edit in a whole-grid save.
    public struct BudgetAmountEdit: Sendable, Hashable {
        public let accountGuid: Guid
        public let periodIndex: Int
        /// `nil` clears the amount -- never written as a zero placeholder.
        public let amount: Money?
        /// Nil keeps the one that is there, and an empty one takes it away.
        public let note: String?

        public init(accountGuid: Guid, periodIndex: Int, amount: Money?, note: String? = nil) {
            self.note = note
            self.accountGuid = accountGuid
            self.periodIndex = periodIndex
            self.amount = amount
        }
    }

    /// Applies every edit in one document mutation pass and one atomic
    /// save -- matching the web engine's own `updateBudgetAmountsRoute`,
    /// which the web PR explicitly chose over saving each cell separately.
    public func saveBudgetAmounts(_ budgetGuid: Guid, edits: [BudgetAmountEdit]) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        guard document.budget(budgetGuid) != nil else { throw BudgetError.unknownBudget(budgetGuid) }
        for edit in edits {
            document.setBudgetAmount(budgetGuid, accountGuid: edit.accountGuid, periodIndex: edit.periodIndex, amount: edit.amount)
            if let note = edit.note { document.setBudgetNote(budgetGuid, accountGuid: edit.accountGuid, periodIndex: edit.periodIndex, note: note) }
        }
        try save()
    }

    /// Every amount and note of one budget, for another. What is beyond its periods is left out.
    public func budgetEdits(from budget: Guid, periods: Int) throws -> [BudgetAmountEdit] {
        guard let document else { throw BookStoreError.cannotOpen }
        guard document.budget(budget) != nil else { throw BudgetError.unknownBudget(budget) }
        let (amounts, notes) = document.budgetCells(budget)
        return Set(amounts.keys).union(notes.keys).flatMap { account in
            Set((amounts[account] ?? [:]).keys).union((notes[account] ?? [:]).keys).filter { $0 < periods }.map {
                BudgetAmountEdit(accountGuid: account, periodIndex: $0, amount: amounts[account]?[$0], note: notes[account]?[$0])
            }
        }
    }

    /// Builds a whole grid (every period's range, and every given
    /// account's budgeted amount and live actual for every period) in one
    /// actor call, so a grid screen needs a single round trip rather than
    /// one per cell.
    public func budgetGrid(_ budgetGuid: Guid, accountGuids: [Guid]) throws -> BudgetGrid {
        guard let document else { throw BookStoreError.cannotOpen }
        guard let row = document.budget(budgetGuid) else { throw BudgetError.unknownBudget(budgetGuid) }

        var periods: [BudgetPeriodRange] = []
        for index in 0..<row.periodCount {
            let range = try document.periodRange(row, periodIndex: index)
            periods.append(BudgetPeriodRange(start: range.start, end: range.end))
        }

        var rows: [BudgetGridRow] = []
        for accountGuid in accountGuids {
            guard let account = document.account(accountGuid) else { continue }
            var budgeted: [Money?] = []
            var actual: [Money] = []
            for index in 0..<row.periodCount {
                budgeted.append(document.budgetAmount(budgetGuid, accountGuid: accountGuid, periodIndex: index))
                actual.append(try document.budgetActual(budgetGuid, accountGuid: accountGuid, periodIndex: index))
            }
            rows.append(BudgetGridRow(accountGuid: accountGuid, accountName: account.name, budgeted: budgeted, actual: actual))
        }
        return BudgetGrid(periods: periods, rows: rows)
    }

    // MARK: - Prices

    public func prices() throws -> [Price] {
        guard let document else { throw BookStoreError.cannotOpen }
        return document.prices().map(Self.toPrice)
    }

    /// The book's own currency first, and then whatever else an account is kept in.
    public func unitsInUse() throws -> [(ref: CommodityRef, name: String)] {
        guard let document else { throw BookStoreError.cannotOpen }
        return document.unitsInUse()
    }

    public func price(_ guid: Guid) throws -> Price? {
        guard let document else { throw BookStoreError.cannotOpen }
        return document.price(guid).map(Self.toPrice)
    }

    static func toPrice(_ row: PriceRow) -> Price {
        Price(
            guid: row.guid,
            commodity: row.commodity,
            currency: row.currency,
            date: row.date,
            source: row.source,
            type: row.type,
            value: row.value
        )
    }

    /// Creates a price: a commodity/currency pair, a date, an optional free-text
    /// type and a value, mirroring the web's exact XML shape
    /// (`johnarleyburns/saldima#104`). The commodity/currency pair is
    /// immutable after creation, the same convention scheduled transactions
    /// and budgets use.
    @discardableResult
    public func createPrice(_ draft: PriceDraft, ids: any IDGenerator) throws -> Guid {
        guard let document else { throw BookStoreError.cannotOpen }
        guard Self.isDate(draft.date) else { throw PriceError.invalidDate }
        let guid = ids.guid()
        document.createPrice(
            guid: guid,
            commodity: draft.commodity,
            currency: draft.currency,
            date: draft.date,
            type: draft.type,
            value: draft.value
        )
        try save()
        return guid
    }

    /// Patches date, type and value only -- the commodity/currency pair
    /// can't be changed here; delete this price and create a new one
    /// instead, matching the web engine's own `UpdatePriceInput`.
    public func updatePrice(_ guid: Guid, with draft: PriceEditDraft) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        guard document.price(guid) != nil else { throw PriceError.unknownPrice(guid) }
        guard Self.isDate(draft.date) else { throw PriceError.invalidDate }
        document.updatePrice(guid, date: draft.date, type: draft.type, value: draft.value)
        try save()
    }

    public func deletePrice(_ guid: Guid) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        guard document.price(guid) != nil else { throw PriceError.unknownPrice(guid) }
        document.deletePrice(guid)
        try save()
    }

    /// The price for `commodity`/`currency` closest in time to `asOf`, or
    /// `nil` if none exists for that exact pair. Milestone 1: directional
    /// only -- no reciprocal-pair fallback, matching the web engine's own
    /// `nearestPrice`.
    public func nearestPrice(commodity: CommodityRef, currency: CommodityRef, asOf: String) throws -> Price? {
        guard let document else { throw BookStoreError.cannotOpen }
        do {
            return try document.nearestPrice(commodity: commodity, currency: currency, asOf: asOf).map(Self.toPrice)
        } catch is RecurrenceError {
            throw PriceError.invalidDate
        }
    }

    /// Converts `value` (in `from`'s commodity) to `to`'s commodity using
    /// the nearest price as of `asOf`. `nil` -- never a silent 1:1 guess --
    /// when no price exists for the pair and the commodities aren't
    /// identical.
    public func convertMoney(_ value: Money, from: CommodityRef, to: CommodityRef, asOf: String) throws -> Money? {
        guard let document else { throw BookStoreError.cannotOpen }
        do {
            return try document.convertMoney(value, from: from, to: to, asOf: asOf)
        } catch is RecurrenceError {
            throw PriceError.invalidDate
        }
    }

    // MARK: - Statements

    /// Every statement in the book, or (with `accountGuid`) only that account's.
    public func statements(accountGuid: Guid? = nil) throws -> [Statement] {
        guard let document else { throw BookStoreError.cannotOpen }
        return document.statements(accountGuid: accountGuid).map(Self.toStatement)
    }

    public func statement(_ guid: Guid) throws -> Statement? {
        guard let document else { throw BookStoreError.cannotOpen }
        return document.statement(guid).map(Self.toStatement)
    }

    private static func toStatement(_ row: StatementRow) -> Statement {
        Statement(
            guid: row.guid,
            accountGuid: row.accountGuid,
            periodStart: row.periodStart,
            periodEnd: row.periodEnd,
            beginningBalance: row.beginningBalance,
            endingBalance: row.endingBalance,
            source: row.source,
            createdAt: row.createdAt,
            reconciledAt: row.reconciledAt
        )
    }

    /// Creates a statement against one account: a KVP slot frame, never a
    /// real GnuCash object (see `StatementRow`). Mirrors the web engine's
    /// own `createStatement` validation (unknown account, valid dates,
    /// `periodEnd >= periodStart`).
    @discardableResult
    public func createStatement(_ draft: StatementDraft, ids: any IDGenerator) throws -> Guid {
        guard let document else { throw BookStoreError.cannotOpen }
        guard document.account(draft.accountGuid) != nil else { throw StatementError.unknownAccount(draft.accountGuid) }
        guard Self.isDate(draft.periodStart), Self.isDate(draft.periodEnd) else { throw StatementError.invalidDate }
        guard draft.periodEnd >= draft.periodStart else { throw StatementError.periodEndBeforeStart }
        let guid = ids.guid()
        document.createStatement(
            guid: guid,
            accountGuid: draft.accountGuid,
            periodStart: draft.periodStart,
            periodEnd: draft.periodEnd,
            beginningBalance: draft.beginningBalance,
            endingBalance: draft.endingBalance,
            source: draft.source,
            createdAt: draft.createdAt
        )
        try save()
        return guid
    }

    // MARK: - Bill terms

    public func billTerms() throws -> [BillTerm] {
        guard let document else { throw BookStoreError.cannotOpen }
        return document.billTerms().sorted { $0.name < $1.name }
    }

    public func billTerm(_ guid: Guid) throws -> BillTerm? {
        guard let document else { throw BookStoreError.cannotOpen }
        return document.billTerm(guid)
    }

    @discardableResult
    public func createBillTerm(_ draft: BillTermDraft, ids: any IDGenerator) throws -> Guid {
        guard let document else { throw BookStoreError.cannotOpen }
        let name = try validateBillTerm(draft)
        let guid = ids.guid()
        document.createBillTerm(
            guid: guid,
            name: name,
            description: draft.description,
            type: draft.type,
            dueDays: draft.dueDays,
            discountDays: draft.discountDays,
            discount: draft.discount,
            cutoffDay: draft.cutoffDay
        )
        try save()
        return guid
    }

    public func updateBillTerm(_ guid: Guid, with draft: BillTermDraft) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        guard document.billTerm(guid) != nil else { throw BillTermEditError.unknownBillTerm(guid) }
        let name = try validateBillTerm(draft)
        document.updateBillTerm(
            guid,
            name: name,
            description: draft.description,
            type: draft.type,
            dueDays: draft.dueDays,
            discountDays: draft.discountDays,
            discount: draft.discount,
            cutoffDay: draft.cutoffDay,
            invisible: draft.invisible
        )
        try save()
    }

    /// New, or changed. What is posted keeps the terms it had.
    public func saveBillTerm(_ guid: Guid, _ draft: BillTermDraft) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        guard document.billTerm(guid) == nil else { return try updateBillTerm(guid, with: draft) }
        document.createBillTerm(
            guid: guid, name: try validateBillTerm(draft), description: draft.description, type: draft.type, dueDays: draft.dueDays,
            discountDays: draft.discountDays, discount: draft.discount, cutoffDay: draft.cutoffDay)
        try save()
    }

    public func deleteBillTerm(_ guid: Guid) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        guard document.billTerm(guid) != nil else { throw BillTermEditError.unknownBillTerm(guid) }
        guard !document.billTermInUse(guid) else { throw BillTermEditError.billTermInUse }
        document.deleteBillTerm(guid)
        try save()
    }

    private func validateBillTerm(_ draft: BillTermDraft) throws -> String {
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 200 else { throw BillTermEditError.invalidName }
        if draft.type == .proximo {
            guard draft.cutoffDay != nil else { throw BillTermEditError.missingCutoffDay }
        }
        return name
    }

    // MARK: - Persistence

    /// Rewrites the whole book in one step, the way desktop GnuCash's XML
    /// backend does. The first save of a sitting keeps the old book.
    func save() throws {
        guard let document, let fileURL else { throw BookStoreError.cannotOpen }
        try document.balanceTrading()
        let compressed: Data
        do {
            compressed = try Gzip.deflate { try document.write(to: $0) }
        } catch {
            throw BookStoreError.corruptData
        }
        do {
            try BookVersions(of: fileURL).save(compressed, keepingOld: !hasKeptVersion)
        } catch {
            throw BookStoreError.cannotOpen
        }
        hasKeptVersion = true
    }

    static func isDate(_ value: String) -> Bool {
        guard value.count == 10 else { return false }
        let pieces = value.split(separator: "-")
        return pieces.count == 3
            && pieces[0].count == 4 && pieces[1].count == 2 && pieces[2].count == 2
            && pieces.allSatisfy { $0.allSatisfy(\.isNumber) }
    }
}
