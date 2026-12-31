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
        return Self.flat(template.roots).map { .init(path: $0.path, isThere: there.contains($0.path)) }
    }

    /// Adds the ones that are chosen, and whatever they are in. What is there stays as it is. Returns how many are new.
    public func addStartingAccounts(of template: BookTemplate, _ chosen: Set<[String]>, ids: any IDGenerator) throws -> Int {
        var there = Dictionary(Self.paths(try accounts()).map { ($0.path, $0.id) }) { first, _ in first }, new = 0
        for (path, account) in Self.flat(template.roots) where there[path] == nil && chosen.contains(where: { $0.starts(with: path) }) {
            there[path] = try createAccount(
                .init(name: path[path.count - 1], type: account.type, parentGuid: there[Array(path.dropLast())], placeholder: account.placeholder), ids: ids)
            new += 1
        }
        return new
    }

    private static func flat(_ accounts: [TemplateAccount], in parent: [String] = []) -> [(path: [String], account: TemplateAccount)] {
        accounts.flatMap { account in
            let path = parent + [say(Phrase(stringLiteral: account.name))]
            return [(path, account)] + flat(account.children, in: path)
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
