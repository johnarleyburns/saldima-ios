// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// Work for a customer, or by a vendor, that several invoices or bills belong to.
public struct Job: Equatable, Identifiable, Sendable {
    public let id: Guid
    public var kind: BusinessKind
    public var partner: Guid
    /// Empty for the next one.
    public var number: String
    public var name: String
    /// The customer's own word for it, such as an order number.
    public var reference: String
    /// Only those can be chosen for something new.
    public var isActive: Bool
    /// What an hour costs, for new lines. Zero for none.
    public var rate: Money

    public init(id: Guid, kind: BusinessKind, partner: Guid, number: String = "", name: String, reference: String = "", isActive: Bool = true, rate: Money = .zero) {
        self.rate = rate
        self.id = id
        self.kind = kind
        self.partner = partner
        self.number = number
        self.name = name
        self.reference = reference
        self.isActive = isActive
    }
}

extension BookStore {
    public func jobs() throws -> [Job] {
        guard let document else { throw BookStoreError.cannotOpen }
        return document.jobs().sorted { ($0.name.lowercased(), $0.number, $0.id.rawValue) < ($1.name.lowercased(), $1.number, $1.id.rawValue) }
    }

    /// New, or changed. One with invoices stays with its customer.
    public func saveJob(_ job: Job) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        guard !job.name.isEmpty else { throw BusinessError.nameMissing }
        guard document.owners(job.kind).contains(where: { $0.guid == job.partner }) else { throw BusinessError.unknownPartner }
        let all = document.jobs(), old = all.first { $0.id == job.id }
        if let old, old.partner != job.partner, document.documents().contains(where: { $0.job == job.id }) { throw BusinessError.jobInUse }
        var job = job
        if job.number.isEmpty, let old { job.number = old.number }
        if job.number.isEmpty { job.number = next("gncJob", taken: all.map(\.number), in: document) }
        document.setJob(job)
        try save()
    }

    public func deleteJob(_ guid: Guid) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        guard document.jobs().contains(where: { $0.id == guid }) else { throw BusinessError.unknownJob }
        guard !document.documents().contains(where: { $0.job == guid }), !document.ownerInUse(guid) else { throw BusinessError.jobInUse }
        document.deleteJob(guid)
        try save()
    }
}
