// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing

import SaldimaClient
import SaldimaCore
import SaldimaTestKit

@Suite("Kept on the phone")
struct SecureCacheTests {
    private let files = FakeCacheFiles()
    private let clock = ManualClock(Date(timeIntervalSince1970: 1_800_000_000))
    private let account = Guid(String(repeating: "a", count: 32))!

    private func cache(key: UInt8 = 1) -> SecureCache {
        SecureCache(
            files: files, cryptography: FakeCryptography(), clock: clock, key: Data(repeating: key, count: 32))
    }

    private func overview() throws -> Overview {
        try Contract.decoder().decode(Overview.self, from: ContractFixtures.reply("get_overview"))
    }

    @Test("comes back exactly, with when it was kept")
    func roundTrip() async throws {
        await cache().keep(try overview(), as: .overview)
        let savedAt = clock.now()
        try clock.advance(by: 500)
        let kept = await cache().kept(Overview.self, as: .overview)
        #expect(kept?.value == (try overview()))
        #expect(kept?.savedAt == savedAt)
        #expect(await cache().kept(Overview.self, as: .activity(account: account)) == nil)
    }

    @Test("neither the files nor their names say anything")
    func hidden() async throws {
        await cache().keep(try overview(), as: .overview)
        await cache().keep(try overview(), as: .activity(account: account))
        let files = await files.files
        #expect(files.count == 2)
        for (name, data) in files {
            #expect(!name.contains("overview") && !name.contains(account.rawValue))
            #expect(data.range(of: Data("Alder Lane".utf8)) == nil)
        }
    }

    @Test("a file that is damaged, swapped or from another sign-in is dropped quietly")
    func untrusted() async throws {
        await cache().keep(try overview(), as: .overview)
        await cache().keep(try overview(), as: .activity(account: account))
        await files.shuffle()
        #expect(await cache().kept(Overview.self, as: .overview) == nil)
        #expect(await files.files.count == 1)

        await cache().keep(try overview(), as: .overview)
        #expect(await cache(key: 2).kept(Overview.self, as: .overview) == nil)

        await files.replaceAll(with: Data("junk".utf8))
        #expect(await cache().kept(Overview.self, as: .overview) == nil)
        await files.replaceAll(with: Data())
        #expect(await cache().kept(Overview.self, as: .activity(account: account)) == nil)
    }

    @Test("a full or broken disk costs nothing but the copy")
    func broken() async throws {
        await files.setBroken(true)
        await cache().keep(try overview(), as: .overview)
        #expect(await cache().kept(Overview.self, as: .overview) == nil)
    }

    @Test("signing out erases it, and a late reply cannot bring it back")
    func erase() async throws {
        let cache = cache()
        await cache.keep(try overview(), as: .overview)
        try await cache.erase()
        #expect(await files.files.isEmpty)
        await cache.keep(try overview(), as: .overview)
        #expect(await files.files.isEmpty)
        #expect(await cache.kept(Overview.self, as: .overview) == nil)
    }
}
