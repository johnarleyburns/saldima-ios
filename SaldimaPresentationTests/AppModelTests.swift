// SPDX-License-Identifier: AGPL-3.0-only
import Observation
import Synchronization
import Testing

import SaldimaPresentation

@MainActor
@Suite("App model")
struct AppModelTests {
    @Test("a view watching the model hears about a change")
    func observed() {
        let model = AppModel(sourceCommit: "main")
        let changes = Mutex(0)
        withObservationTracking {
            _ = model.isObscured
        } onChange: {
            changes.withLock { $0 += 1 }
        }
        model.sceneChanged(isActive: false)
        #expect(changes.withLock { $0 } == 1)
        #expect(model.isObscured)
    }

    @Test("the content is uncovered only while the app is in front")
    func obscured() {
        let model = AppModel(sourceCommit: "main")
        #expect(!model.isObscured)
        model.sceneChanged(isActive: false)
        model.sceneChanged(isActive: true)
        #expect(!model.isObscured)
    }

    @Test("links the source this build was made from")
    func source() {
        let model = AppModel(sourceCommit: "abc123")
        #expect(model.sourceURL.absoluteString.hasSuffix("/saldima-ios/tree/abc123"))
    }
}
