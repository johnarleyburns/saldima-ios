// SPDX-License-Identifier: AGPL-3.0-only
import AuthenticationServices
import SwiftUI

import SaldimaClient

/// The system's sign-in sheet. Only an app signed by our team, and named in
/// saldima.com's own association file, is given the address it comes back to.
struct BrowserSignIn: WebSignIn {
    func open(_ page: URL, returningTo callback: URL) async throws -> URL {
        try await Self.show(page, callback)
    }

    @MainActor
    private static func show(_ page: URL, _ callback: URL) async throws -> URL {
        let anchor = Anchor()
        return try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(
                url: page,
                callback: .https(host: callback.host() ?? "", path: callback.path())
            ) { returned, error in
                if let returned {
                    continuation.resume(returning: returned)
                } else if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin {
                    continuation.resume(throwing: SignInError.cancelled)
                } else {
                    continuation.resume(throwing: SignInError.refused)
                }
            }
            session.presentationContextProvider = anchor
            // No cookies in or out: signing out here has to mean it.
            session.prefersEphemeralWebBrowserSession = true
            anchor.session = session
            if !session.start() { continuation.resume(throwing: SignInError.refused) }
        }
    }
}

@MainActor
private final class Anchor: NSObject, ASWebAuthenticationPresentationContextProviding {
    var session: ASWebAuthenticationSession?

    func presentationAnchor(for _: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        else { preconditionFailure("the sign-in button was not on any screen") }
        return scene.keyWindow ?? ASPresentationAnchor(windowScene: scene)
    }
}
