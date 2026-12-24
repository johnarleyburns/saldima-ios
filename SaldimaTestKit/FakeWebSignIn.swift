// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Synchronization

import SaldimaClient

/// The browser. By default the person signs in and it comes straight back.
public final class FakeWebSignIn: WebSignIn {
    public typealias Person = @Sendable (URL) async throws -> URL

    private let state: Mutex<(person: Person, pages: [URL])>

    public init(_ person: @escaping Person = FakeWebSignIn.signsIn) {
        state = Mutex((person, []))
    }

    public var pages: [URL] { state.withLock { $0.pages } }
    public func person(_ person: @escaping Person) { state.withLock { $0.person = person } }

    public static let signsIn: Person = { page in
        let sent = URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let state = sent.first { $0.name == "state" }?.value ?? ""
        return URL(string: "https://saldima.com/ios/callback?code=the-code&state=\(state)")!
    }

    public func open(_ page: URL, returningTo _: URL) async throws -> URL {
        let person = state.withLock { state in
            state.pages.append(page)
            return state.person
        }
        return try await person(page)
    }
}
