// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import FoundationModels

import SaldimaPresentation

/// Apple's large model in its Private Cloud Compute, not the small one on the phone.
struct AppleCloudAssistant: Assistant {
    let name = "Apple"

    /// Apple grants its use to a developer account. Without that, touching the model
    /// stops the app, so nothing here runs until the build says that it is granted.
    static var ifOffered: (any Assistant)? {
        guard Bundle.main.object(forInfoDictionaryKey: "SaldimaAppleCloud") as? String == "YES",
              case .available = PrivateCloudComputeLanguageModel().availability else { return nil }
        return AppleCloudAssistant()
    }

    @concurrent func answer(_ question: AssistantQuestion) async throws -> Data {
        let model = PrivateCloudComputeLanguageModel()
        // The day's share is used up.
        guard !model.quotaUsage.isLimitReached else { throw AssistantTrouble.busy }
        let session = LanguageModelSession(model: model, instructions: question.instructionsWithForm)
        let text: String
        do {
            text = try await session.respond(to: question.material, contextOptions: ContextOptions(reasoningLevel: .moderate)).content
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw model.quotaUsage.isLimitReached ? AssistantTrouble.busy : .unreadable
        }
        return try AssistantQuestion.json(in: text)
    }
}
