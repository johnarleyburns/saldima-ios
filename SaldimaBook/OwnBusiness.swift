// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

import SaldimaCore

/// What a book says about the business it belongs to. The words are those that GnuCash
/// writes into the file, under File, Properties, Business.
public enum OwnBusinessPart: String, CaseIterable, Sendable {
    case name = "Company Name"
    /// In lines.
    case address = "Company Address"
    case contact = "Company Contact Person"
    case phone = "Company Phone Number"
    case fax = "Company Fax Number"
    case email = "Company Email Address"
    case website = "Company Website URL"
    case taxNumber = "Company ID"
}

extension BookStore {
    public func ownBusiness() throws -> [OwnBusinessPart: String] {
        guard let document else { throw BookStoreError.cannotOpen }
        return document.ownBusiness()
    }

    /// What is empty or missing is taken out.
    public func setOwnBusiness(_ parts: [OwnBusinessPart: String]) throws {
        guard let document else { throw BookStoreError.cannotOpen }
        document.setOwnBusiness(parts)
        try save()
    }
}
