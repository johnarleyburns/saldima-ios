// SPDX-License-Identifier: AGPL-3.0-only

import SaldimaCore

/// The accounts of a template, for a book that has some already.
public struct StartingAccount: Equatable, Sendable {
    /// The names from the top down, in the language of the app.
    public let path: [String]
    public let isThere: Bool
}

extension BookStore {
    /// From the top down, with what the book has already.
    public func startingAccounts(of template: BookTemplate) throws -> [StartingAccount] {
        let there = Set(Self.paths(try accounts()).map(\.path))
        return Self.flat(template.roots, template).map { .init(path: $0.path, isThere: there.contains($0.path)) }
    }

    /// Adds the ones that are chosen, and whatever they are in. What is there stays as it is. Returns how many are new.
    public func addStartingAccounts(of template: BookTemplate, _ chosen: Set<[String]>, ids: any IDGenerator) throws -> Int {
        var there = Dictionary(Self.paths(try accounts()).map { ($0.path, $0.id) }) { first, _ in first }, new = 0
        for (path, account) in Self.flat(template.roots, template) where there[path] == nil && chosen.contains(where: { $0.starts(with: path) }) {
            let made = try createAccount(
                .init(
                    name: path[path.count - 1], type: account.type, parentGuid: there[Array(path.dropLast())], code: account.code,
                    description: account.details, placeholder: account.placeholder), ids: ids)
            there[path] = made
            if let mark = account.tax { try setTaxMark(mark, of: made) }
            new += 1
        }
        return new
    }

    private static func flat(_ accounts: [TemplateAccount], _ template: BookTemplate, in parent: [String] = []) -> [(path: [String], account: TemplateAccount)] {
        accounts.flatMap { account in
            let path = parent + [template.shown(account.name)]
            return [(path, account)] + flat(account.children, template, in: path)
        }
    }

    private static func paths(_ accounts: [Account], in parent: [String] = []) -> [(path: [String], id: Guid)] {
        accounts.flatMap { account in
            if account.accountType == "ROOT" { return paths(account.children) }
            let path = parent + [account.name]
            return [(path, account.guid)] + paths(account.children, in: path)
        }
    }
}
