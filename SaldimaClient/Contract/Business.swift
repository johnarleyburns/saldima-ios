// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

// Customers, vendors, invoices and bills. Only the book on the phone answers these.

/// What only some customers and vendors have. Numbers are empty when there is none.
public struct PartnerExtrasCard: Codable, Equatable, Hashable, Sendable {
    public var fax: String
    /// Where a customer's goods go to.
    public var shipName: String
    public var shipAddress: [String]
    /// "5", in percent, for each new line of an invoice.
    public var discount: String
    public var creditLimit: String
    /// For new lines.
    public var taxId: Guid?
    public var includesTax: Bool
    /// None, whatever is usual in the book.
    public var isUntaxed: Bool

    public init(fax: String = "", shipName: String = "", shipAddress: [String] = [], discount: String = "", creditLimit: String = "", taxId: Guid? = nil, includesTax: Bool = false, isUntaxed: Bool = false) {
        self.isUntaxed = isUntaxed
        (self.fax, self.shipName, self.shipAddress, self.discount) = (fax, shipName, shipAddress, discount)
        (self.creditLimit, self.taxId, self.includesTax) = (creditLimit, taxId, includesTax)
    }
}

/// What can be said about a customer or a vendor.
public struct PartnerCard: Codable, Equatable, Hashable, Sendable {
    public var name: String
    public var contact: String
    /// Up to four lines.
    public var address: [String]
    public var phone: String
    public var email: String
    public var notes: String
    /// The card of the business that an employee has.
    public var cardAccountId: Guid?
    /// What its invoices or bills are in. Nil for the book's own, or for what it has.
    public var currency: String?
    /// Nil for an employee, or to leave all of it as it is.
    public var extras: PartnerExtrasCard?
    /// Of an employee: "42.5" for an hour, "8" hours a day. Empty for none, nil to leave it as it is.
    public var rate: String?
    public var hours: String?

    public init(
        name: String = "", contact: String = "", address: [String] = [], phone: String = "", email: String = "", notes: String = "", cardAccountId: Guid? = nil,
        currency: String? = nil, extras: PartnerExtrasCard? = nil, rate: String? = nil, hours: String? = nil
    ) {
        (self.rate, self.hours) = (rate, hours)
        (self.currency, self.extras) = (currency, extras)
        self.cardAccountId = cardAccountId
        self.name = name
        self.contact = contact
        self.address = address
        self.phone = phone
        self.email = email
        self.notes = notes
    }
}

/// Whose book it is, as it stands on what is printed.
public struct BusinessCard: Codable, Equatable, Hashable, Sendable {
    public var name: String
    /// In lines.
    public var address: String
    public var contact: String
    public var phone: String
    public var fax: String
    public var email: String
    public var website: String
    public var taxNumber: String

    public init(
        name: String = "", address: String = "", contact: String = "", phone: String = "", fax: String = "", email: String = "", website: String = "",
        taxNumber: String = ""
    ) {
        self.name = name
        self.address = address
        self.contact = contact
        self.phone = phone
        self.fax = fax
        self.email = email
        self.website = website
        self.taxNumber = taxNumber
    }
}

public struct SaveBusinessCard: ToolCall, Equatable {
    public static let name = "save_business_card"

    public let card: BusinessCard

    public init(card: BusinessCard) { self.card = card }

    public struct Reply: Codable, Equatable, Sendable { public init() {} }
}

/// How invoices look on paper. It starts as GnuCash's "Printable Invoice" starts.
public struct PageChoices: Codable, Equatable, Hashable, Sendable {
    public enum Style: String, Codable, CaseIterable, Identifiable, Sendable {
        case usual
        /// Each line with its tax rate, its tax and its total.
        case tax
        /// Small, for a till.
        case receipt
        public var id: Self { self }
    }

    public enum Part: String, Codable, CaseIterable, Identifiable, Sendable {
        case due, reference, terms, number, job
        case date, action, quantity, price, discount, tax
        /// The sum before the tax, each tax by itself, and the payments.
        case beforeTax, eachTax, payments
        public var id: Self { self }
    }

    public var style = Style.usual
    public var parts: Set<Part> = [.due, .reference, .terms, .date, .action, .quantity, .price, .discount, .beforeTax, .payments]
    /// Instead of "Invoice".
    public var title = ""
    /// Below everything.
    public var closing = ""
    /// Such as "Please make all checks payable to", and before the contact of the business.
    public var payable = ""
    public var contact = ""
    /// A picture above everything, and how high it is in points. Files from before there was one lack both.
    public var logo: Data?
    public var logoHeight: Int?
    /// How reports look on paper. Nil for the usual.
    public var reports: ReportLook?
    /// What came later. Nil for nothing of it.
    public var more: PageExtras?

    public init() {}
}

/// Words, letters and places of an invoice on paper.
public struct PageExtras: Codable, Equatable, Hashable, Sendable {
    /// A heading that can be called something else, such as "GST" for the tax.
    public enum Word: String, Codable, CaseIterable, Identifiable, Sendable {
        case unit, quantity, price, discount, beforeTax, taxRate, tax, total, due, reference, job
        public var id: Self { self }
    }

    /// By the name of the word. Empty for the usual one.
    public var words: [String: String] = [:]
    public var font = ReportLook.Font.usual
    public var color = ReportLook.Color.black
    /// The business stands on the left, and the customer on the right.
    public var isTurned = false
    public var saysDay = false
    /// What a discount takes off, beside what it is.
    public var showsTakenOff = false
    /// Once it is paid in full, such as "Payment received, thank you".
    public var received = ""

    public init() {}
}

/// On paper, for every report of a book.
public struct ReportLook: Codable, Equatable, Hashable, Sendable {
    public enum Font: String, Codable, Sendable { case usual, serif }
    public enum Color: String, Codable, CaseIterable, Sendable { case black, gray, green, blue, red }

    public var font = Font.usual
    /// Of titles and lines.
    public var color = Color.black
    public var hasStripes = false
    /// Who sends it, at the top.
    public var hasBusiness = false
    /// The one of the invoices.
    public var hasLogo = false
    public var madeBy = ""
    public var madeFor = ""
    /// Below the report.
    public var closing = ""
    public var saysDay = false

    public init() {}
}

public struct SavePageChoices: ToolCall, Equatable {
    public static let name = "save_page_choices"
    public let page: PageChoices

    public init(page: PageChoices) { self.page = page }

    public struct Reply: Codable, Equatable, Sendable { public init() {} }
}

/// Taken off a line of an invoice.
public struct DiscountText: Codable, Equatable, Hashable, Sendable {
    public enum Order: String, Codable, CaseIterable, Sendable {
        case beforeTax, together, afterTax
    }

    /// "10", of a hundred or in money.
    public var amount: String
    public var isPercent: Bool
    public var order: Order

    public init(amount: String, isPercent: Bool, order: Order = .beforeTax) {
        self.amount = amount
        self.isPercent = isPercent
        self.order = order
    }
}

/// Sales tax on a line.
public struct TaxChoice: Codable, Equatable, Hashable, Sendable {
    public var id: Guid
    /// The price has it in it.
    public var isIncluded: Bool

    public init(id: Guid, isIncluded: Bool) {
        self.id = id
        self.isIncluded = isIncluded
    }
}

/// A sales tax, which can have several parts.
public struct TaxRate: Codable, Equatable, Identifiable, Sendable {
    public struct Part: Codable, Equatable, Hashable, Sendable {
        /// "8.25", of a hundred or in money.
        public var amount: String
        public var isPercent: Bool
        /// Where it waits until it is paid to the state. Nil for the app's own choice.
        public var accountId: Guid?

        public init(amount: String, isPercent: Bool, accountId: Guid?) {
            self.amount = amount
            self.isPercent = isPercent
            self.accountId = accountId
        }
    }

    public let id: Guid
    public let name: String
    public let parts: [Part]
    /// Only on posted invoices, from which a new rate is kept away.
    public let isHidden: Bool

    public init(id: Guid, name: String, parts: [Part], isHidden: Bool = false) {
        self.id = id
        self.name = name
        self.parts = parts
        self.isHidden = isHidden
    }
}

/// A new sales tax, a changed one, or none any more.
public struct SaveTaxRate: ToolCall, Equatable {
    public static let name = "save_tax_rate"

    public let id: Guid
    public let title: String
    /// Nil deletes it.
    public let parts: [TaxRate.Part]?

    public init(id: Guid, title: String, parts: [TaxRate.Part]?) {
        self.id = id
        self.title = title
        self.parts = parts
    }

    public typealias Reply = BusinessDone
}

/// When something is to be paid.
public struct PaymentTerms: Codable, Equatable, Identifiable, Sendable {
    public let id: Guid
    public var name: String
    /// So many days after the date. Otherwise it is a day of the next month.
    public var isDays: Bool
    public var dueDays: Int
    /// What is dated later than this day of the month is due a month later. Zero or less
    /// counts from the end of the month.
    public var cutoffDay: Int
    /// Less to pay for whoever pays by then. The app shows it, and takes nothing off by itself.
    public var discountDays: Int
    /// "2", of a hundred.
    public var discount: String
    /// Only on posted invoices, from which a change is kept away.
    public let isHidden: Bool

    public init(
        id: Guid, name: String, isDays: Bool, dueDays: Int, cutoffDay: Int = 0, discountDays: Int = 0, discount: String = "0", isHidden: Bool = false
    ) {
        self.id = id
        self.name = name
        self.isDays = isDays
        self.dueDays = dueDays
        self.cutoffDay = cutoffDay
        self.discountDays = discountDays
        self.discount = discount
        self.isHidden = isHidden
    }
}

public enum TermsChoice: Codable, Equatable, Sendable {
    case none
    case known(Guid)

    public init(_ id: Guid?) { self = id.map { .known($0) } ?? .none }

    public var id: Guid? { if case .known(let id) = self { id } else { nil } }
}

public typealias JobChoice = TermsChoice
public typealias ChargeChoice = TermsChoice

/// Work for a customer, or by a vendor, that several invoices or bills belong to.
public struct JobCard: Codable, Equatable, Identifiable, Sendable {
    public let id: Guid
    public var partnerId: Guid
    public var name: String
    public var reference: String
    /// Empty for the next one.
    public var number: String
    public var isActive: Bool
    /// "85.5" for an hour, which new lines start with. Empty for none.
    public var rate: String

    public init(id: Guid, partnerId: Guid, name: String, reference: String = "", number: String = "", isActive: Bool = true, rate: String = "") {
        self.rate = rate
        self.id = id
        self.partnerId = partnerId
        self.name = name
        self.reference = reference
        self.number = number
        self.isActive = isActive
    }
}

public struct SaveJob: ToolCall, Equatable {
    public static let name = "save_job"

    public let id: Guid
    public let kind: BusinessKind
    /// Nil deletes it.
    public let job: JobCard?

    public init(id: Guid, kind: BusinessKind, job: JobCard?) {
        self.id = id
        self.kind = kind
        self.job = job
    }

    public typealias Reply = BusinessDone
}

public struct SaveTerms: ToolCall, Equatable {
    public static let name = "save_terms"

    public let id: Guid
    /// Nil deletes them.
    public let terms: PaymentTerms?

    public init(id: Guid, terms: PaymentTerms?) {
        self.id = id
        self.terms = terms
    }

    public typealias Reply = BusinessDone
}

/// Takes a credit note off an invoice of the same customer, as far as both go.
public struct UseCredit: ToolCall, Equatable {
    public static let name = "use_credit"

    public let creditId: Guid
    public let documentId: Guid
    /// Chosen by the caller, so that trying again uses it once.
    public let useId: Guid
    public let date: Day

    public init(creditId: Guid, documentId: Guid, useId: Guid, date: Day) {
        self.creditId = creditId
        self.documentId = documentId
        self.useId = useId
        self.date = date
    }

    public typealias Reply = BusinessDone
}

/// Pays an invoice or a bill with what was paid ahead.
public struct UseAhead: ToolCall, Equatable {
    public static let name = "use_ahead"

    public let documentId: Guid
    public let date: Day

    public init(documentId: Guid, date: Day) {
        self.documentId = documentId
        self.date = date
    }

    public typealias Reply = BusinessDone
}

public struct ListBusiness: ToolCall, Equatable {
    public static let name = "list_business"

    public let kind: BusinessKind

    public init(kind: BusinessKind) { self.kind = kind }

    public struct Partner: Codable, Equatable, Identifiable, Sendable {
        public let id: Guid
        public let number: String
        public let card: PartnerCard
        public let isActive: Bool
        /// For new invoices.
        public let termsId: Guid?

        public init(id: Guid, number: String, card: PartnerCard, isActive: Bool, termsId: Guid? = nil) {
            self.termsId = termsId
            self.id = id
            self.number = number
            self.card = card
            self.isActive = isActive
        }
    }

    public struct Line: Codable, Equatable, Sendable {
        public let id: Guid?
        public let date: Day
        public let text: String
        /// "1.5"
        public let quantity: String
        public let price: String
        /// After the discount, and without the tax.
        public let amount: Amount
        public let accountId: Guid?
        public let discount: DiscountText?
        public let tax: TaxChoice?
        /// Only on a voucher: the card of the business paid it.
        public let isByCard: Bool
        /// Only on a bill or voucher: a customer is to pay for it.
        public let isCharged: Bool
        /// It is on a bill or voucher and on an invoice.
        public let isShared: Bool
        /// "Hours", or whatever stands for the unit.
        public let action: String
        /// Rounded by itself. Nil without any.
        public let taxAmount: Amount?

        public init(
            id: Guid?, date: Day, text: String, quantity: String, price: String, amount: Amount, accountId: Guid?,
            discount: DiscountText? = nil, tax: TaxChoice? = nil, isByCard: Bool = false, isCharged: Bool = false,
            isShared: Bool = false, action: String = "", taxAmount: Amount? = nil
        ) {
            (self.action, self.taxAmount) = (action, taxAmount)
            self.isCharged = isCharged
            self.isShared = isShared
            self.isByCard = isByCard
            self.discount = discount
            self.tax = tax
            self.id = id
            self.date = date
            self.text = text
            self.quantity = quantity
            self.price = price
            self.amount = amount
            self.accountId = accountId
        }
    }

    /// What a sales tax comes to on one invoice.
    public struct Tax: Codable, Equatable, Sendable {
        public let account: String
        public let amount: Amount

        public init(account: String, amount: Amount) {
            self.account = account
            self.amount = amount
        }
    }

    /// More than was open, kept for the next invoice or bill.
    public struct Ahead: Codable, Equatable, Sendable {
        public let partnerId: Guid
        public let amount: Amount
        public let currency: String

        public init(partnerId: Guid, amount: Amount, currency: String) {
            self.currency = currency
            self.partnerId = partnerId
            self.amount = amount
        }
    }

    public struct Payment: Codable, Equatable, Identifiable, Sendable {
        public let id: Guid
        public let date: Day
        public let amount: Amount
        public let account: String

        public init(id: Guid, date: Day, amount: Amount, account: String) {
            self.id = id
            self.date = date
            self.amount = amount
            self.account = account
        }
    }

    public struct Document: Codable, Equatable, Identifiable, Sendable {
        public let id: Guid
        public let number: String
        public let partnerId: Guid
        public let partnerName: String
        public let opened: Day
        /// Nil while it is a draft, which no account knows of.
        public let posted: Day?
        /// On the cash basis, one that waits for money always has it.
        public let due: Day?
        public let reference: String
        public let notes: String
        public let isCreditNote: Bool
        /// Nil for a draft that cannot be worked out, because its sales tax is not in the book.
        public let total: Amount?
        /// Still to be paid. Negative for a credit. Zero for a draft, unless the book counts
        /// only what is paid: then a draft is an invoice that waits for its money.
        public let open: Amount
        public let lines: [Line]
        public let payments: [Payment]
        /// Its lines can be changed here.
        public let canEdit: Bool
        public let taxes: [Tax]
        public let termsId: Guid?
        public let jobId: Guid?
        /// What the card of the business paid of a voucher. Nil for nothing.
        public let card: Amount?
        /// The customer or the job that pays for what is on a bill or voucher.
        public let chargeToId: Guid?
        /// The number of the invoice that has a line of this bill or voucher, which can then not be changed.
        public let chargedOn: String?
        public let currency: String
        /// What is open, in the currency of the book, at the price nearest to today. Nil when there is none.
        public let worth: Amount?
        /// A page on the web, or a file on a computer. Empty for none.
        public let link: String

        public init(
            id: Guid, number: String, partnerId: Guid, partnerName: String, opened: Day, posted: Day?, due: Day?, reference: String,
            notes: String, isCreditNote: Bool, total: Amount?, open: Amount, lines: [Line], payments: [Payment], canEdit: Bool,
            taxes: [Tax] = [], termsId: Guid? = nil, jobId: Guid? = nil, card: Amount? = nil, chargeToId: Guid? = nil, chargedOn: String? = nil,
            currency: String, worth: Amount?, link: String = ""
        ) {
            (self.currency, self.worth, self.link) = (currency, worth, link)
            self.chargeToId = chargeToId
            self.chargedOn = chargedOn
            self.card = card
            self.jobId = jobId
            self.termsId = termsId
            self.taxes = taxes
            self.id = id
            self.number = number
            self.partnerId = partnerId
            self.partnerName = partnerName
            self.opened = opened
            self.posted = posted
            self.due = due
            self.reference = reference
            self.notes = notes
            self.isCreditNote = isCreditNote
            self.total = total
            self.open = open
            self.lines = lines
            self.payments = payments
            self.canEdit = canEdit
        }
    }

    /// From a bill or voucher, and still to be put on an invoice.
    public struct Cost: Codable, Equatable, Identifiable, Sendable {
        /// The line's own.
        public let id: Guid
        public let partnerId: Guid
        public let jobId: Guid?
        public let date: Day
        public let text: String
        public let quantity: String
        public let price: String

        public init(id: Guid, partnerId: Guid, jobId: Guid?, date: Day, text: String, quantity: String, price: String) {
            self.id = id
            self.partnerId = partnerId
            self.jobId = jobId
            self.date = date
            self.text = text
            self.quantity = quantity
            self.price = price
        }
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let currency: String
        public let documents: [Document]
        public let partners: [Partner]
        /// True: they count once they are paid. False: on their own date. Nil: nobody has said.
        public let isCash: Bool?
        public let taxRates: [TaxRate]
        public let terms: [PaymentTerms]
        public let ahead: [Ahead]
        public let own: BusinessCard
        public let jobs: [JobCard]
        /// Only with invoices.
        public let costs: [Cost]
        public let page: PageChoices
        public let rules: BusinessRulesCard

        public init(
            currency: String, documents: [Document], partners: [Partner], isCash: Bool? = nil, taxRates: [TaxRate] = [], terms: [PaymentTerms] = [],
            ahead: [Ahead] = [], own: BusinessCard = .init(), jobs: [JobCard] = [], costs: [Cost] = [], page: PageChoices = .init(), rules: BusinessRulesCard = .init()
        ) {
            self.rules = rules
            self.page = page
            self.costs = costs
            self.jobs = jobs
            self.own = own
            self.ahead = ahead
            self.terms = terms
            self.taxRates = taxRates
            self.isCash = isCash
            self.currency = currency
            self.documents = documents
            self.partners = partners
        }
    }
}

public enum PartnerChoice: Codable, Equatable, Sendable {
    case known(Guid)
    case new(PartnerCard, number: String)
}

/// A new draft, or a changed one.
public struct SaveDocument: ToolCall, Equatable {
    public static let name = "save_document"

    public struct Line: Codable, Equatable, Sendable {
        public let id: Guid?
        public let date: Day
        public let text: String
        public let action: String
        public let quantity: String
        public let price: String
        public let accountId: Guid?
        public let discount: DiscountText?
        public let tax: TaxChoice?
        public let isByCard: Bool
        public let isCharged: Bool

        public init(
            id: Guid? = nil, date: Day, text: String, action: String = "", quantity: String, price: String, accountId: Guid?,
            discount: DiscountText? = nil, tax: TaxChoice? = nil, isByCard: Bool = false, isCharged: Bool = false
        ) {
            self.isCharged = isCharged
            self.isByCard = isByCard
            self.discount = discount
            self.tax = tax
            self.id = id
            self.date = date
            self.text = text
            self.action = action
            self.quantity = quantity
            self.price = price
            self.accountId = accountId
        }
    }

    public let kind: BusinessKind
    /// Chosen by the caller, so that trying again makes no second one.
    public let id: Guid
    public let partner: PartnerChoice
    /// Empty for the next one.
    public let number: String
    public let opened: Day
    /// Nil keeps what it has.
    public let due: Day?
    public let reference: String
    public let notes: String
    public let lines: [Line]
    /// Nil keeps what it has. A new one then gets those of its customer.
    public let terms: TermsChoice?
    /// Its quantities are typed without a minus. Only counts for a new one.
    public let isCreditNote: Bool
    /// Nil keeps what it has.
    public let job: JobChoice?
    /// Of a bill or voucher. Nil keeps what it has.
    public let chargeTo: ChargeChoice?

    public init(
        kind: BusinessKind, id: Guid, partner: PartnerChoice, number: String, opened: Day, due: Day? = nil, reference: String, notes: String,
        lines: [Line], terms: TermsChoice? = nil, isCreditNote: Bool = false, job: JobChoice? = nil, chargeTo: ChargeChoice? = nil
    ) {
        self.chargeTo = chargeTo
        self.job = job
        self.terms = terms
        self.isCreditNote = isCreditNote
        self.due = due
        self.kind = kind
        self.id = id
        self.partner = partner
        self.number = number
        self.opened = opened
        self.reference = reference
        self.notes = notes
        self.lines = lines
    }

    public typealias Reply = BusinessDone
}

public struct BusinessDone: Codable, Equatable, Sendable {
    public let id: Guid

    public init(id: Guid) { self.id = id }
}

/// Posts a draft, takes that back, or deletes a draft.
public struct MoveDocument: ToolCall, Equatable {
    public static let name = "move_document"

    public enum Step: Codable, Equatable, Sendable {
        case post(on: Day, due: Day)
        case unpost
        case delete
    }

    public let id: Guid
    public let step: Step
    /// For `post`: where it is owed, words beside it, and whether each line stays by itself. Nil: as always.
    public let accountId: Guid?
    public let memo: String?
    public let isSeparate: Bool?

    public init(id: Guid, step: Step, accountId: Guid? = nil, memo: String? = nil, isSeparate: Bool? = nil) {
        (self.accountId, self.memo, self.isSeparate) = (accountId, memo, isSeparate)
        self.id = id
        self.step = step
    }

    public typealias Reply = BusinessDone
}

/// Links an invoice or bill to a page on the web, or takes the link off.
public struct LinkDocument: ToolCall, Equatable {
    public static let name = "link_document"

    public let id: Guid
    /// Empty takes it off.
    public let link: String

    public init(id: Guid, link: String) { (self.id, self.link) = (id, link) }

    public typealias Reply = BusinessDone
}

public struct PayDocument: ToolCall, Equatable {
    public static let name = "pay_document"

    public let id: Guid
    public let paymentId: Guid
    public let amount: Amount
    public let date: Day
    /// The bank account, say.
    public let accountId: Guid
    public let number: String
    public let memo: String
    /// It is this transaction, which is in the book already. Its own amount, day and
    /// account count then.
    public let existing: Guid?
    /// More than is open is kept for the next one. Otherwise it is refused.
    public let keepsRest: Bool
    /// What went into or out of the account, when that is in another currency. Nil for what the amount is worth that day.
    public let paid: Amount?

    public init(
        id: Guid, paymentId: Guid, amount: Amount, date: Day, accountId: Guid, number: String = "", memo: String = "", existing: Guid? = nil,
        keepsRest: Bool = false, paid: Amount? = nil
    ) {
        self.paid = paid
        self.keepsRest = keepsRest
        self.existing = existing
        self.id = id
        self.paymentId = paymentId
        self.amount = amount
        self.date = date
        self.accountId = accountId
        self.number = number
        self.memo = memo
    }

    public typealias Reply = BusinessDone
}

/// Changes a customer or a vendor, or deletes one that nothing belongs to.
public struct SavePartner: ToolCall, Equatable {
    public static let name = "save_partner"

    public let id: Guid
    /// Nil deletes it.
    public let card: PartnerCard?
    /// Nil keeps them.
    public let terms: TermsChoice?

    public init(id: Guid, card: PartnerCard?, terms: TermsChoice? = nil) {
        self.terms = terms
        self.id = id
        self.card = card
    }

    public typealias Reply = BusinessDone
}

/// Many at once, from a file: all of them or none.
public struct ImportDocuments: ToolCall, Equatable {
    public static let name = "import_documents"

    public struct Item: Encodable, Equatable, Sendable {
        public let document: SaveDocument
        /// Nil for a draft.
        public let posting: Posting?

        public struct Posting: Codable, Equatable, Sendable {
            public let on: Day
            public let due: Day

            public init(on: Day, due: Day) {
                self.on = on
                self.due = due
            }
        }

        public init(document: SaveDocument, posting: Posting?) {
            self.document = document
            self.posting = posting
        }
    }

    public let kind: BusinessKind
    public let items: [Item]

    public init(kind: BusinessKind, items: [Item]) {
        self.kind = kind
        self.items = items
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let count: Int

        public init(count: Int) { self.count = count }
    }
}

/// The invoice or bill is open again. What came from the bank goes back to Review,
/// and what was in the book before stays there.
public struct TakeBackPayment: ToolCall, Equatable {
    public static let name = "take_back_payment"

    public let paymentId: Guid

    public init(paymentId: Guid) { self.paymentId = paymentId }

    public typealias Reply = BusinessDone
}

/// Whether invoices and bills count when they are paid, or on their own date.
public struct SetCashBasis: ToolCall, Equatable {
    public static let name = "set_cash_basis"

    public let isCash: Bool

    public init(isCash: Bool) { self.isCash = isCash }

    public struct Reply: Codable, Equatable, Sendable {
        public init() {}
    }
}

/// What is in the book already and may be the payment of an invoice or bill.
public struct ListPossiblePayments: ToolCall, Equatable {
    public static let name = "list_possible_payments"

    public let documentId: Guid

    public init(documentId: Guid) { self.documentId = documentId }

    public struct Reply: Codable, Equatable, Sendable {
        /// The most likely first.
        public let items: [Item]

        public init(items: [Item]) { self.items = items }
    }

    public struct Item: Codable, Equatable, Identifiable, Sendable {
        public let id: Guid
        public let date: Day
        public let description: String
        public let amount: Amount
        public let accountId: Guid

        public init(id: Guid, date: Day, description: String, amount: Amount, accountId: Guid) {
            self.id = id
            self.date = date
            self.description = description
            self.amount = amount
            self.accountId = accountId
        }
    }
}
