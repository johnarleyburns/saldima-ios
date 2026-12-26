// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI

import SaldimaCore
import SaldimaPresentation

/// Keeping the book in step with a file in iCloud Drive or elsewhere.
struct FileLinkView: View {
    let link: FileLinkModel
    @State private var isPicking = false

    var body: some View {
        Form {
            if let name = link.fileName {
                if let question = link.question { FileLinkQuestion(link: link, question: question) }
                Section {
                    LabeledContent("File", value: name)
                    LabeledContent("Last the same", value: link.last)
                } footer: {
                    Text("Saldima looks when you open or leave it. Close the book in desktop GnuCash before you enter something here, and open it again there afterwards.")
                }
                Section {
                    Button { Task { await link.run() } } label: {
                        HStack {
                            Text("Look now")
                            if link.isRunning {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    Button("Stop keeping in step", role: .destructive) { link.stop() }
                }
                .disabled(link.isRunning)
            } else {
                Section {
                    Button("Choose the file") { isPicking = true }.disabled(link.isRunning)
                } footer: {
                    Text("Pick the GnuCash file that desktop GnuCash opens, in iCloud Drive for example. Changes on either side are brought to the other. If both changed, you are asked. Receipt photos stay on this iPhone and in its backups.")
                }
            }
            if let problem = link.problem {
                Section { Text(problem).foregroundStyle(Color.saldimaProblem) }
            }
        }
        .navigationTitle("GnuCash file")
        .navigationBarTitleDisplayMode(.inline)
        .announces(link.problem)
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.item]) { result in
            if case .success(let url) = result { Task { await link.start(with: url) } }
        }
    }
}

/// Which side counts. Neither is lost.
struct FileLinkQuestion: View {
    let link: FileLinkModel
    let question: FileLinkModel.Question

    var body: some View {
        Section {
            Label(title, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.saldimaWarning)
            Button("Use the book on this iPhone") { Task { await link.keepThisBook() } }
            Button("Use the file") { Task { await link.keepTheFile() } }
        } footer: {
            Text("The other one is kept as a separate book on this iPhone, in the Books menu.")
        }
        .disabled(link.isRunning)
    }

    private var title: String {
        let name = link.fileName ?? say("the file")
        return switch question {
        case .bothChanged: say("This book and \u{201C}\(name)\u{201D} are different.")
        case .phoneWasOverwritten: say("\u{201C}\(name)\u{201D} was saved without what you entered on this iPhone.")
        }
    }
}

extension View {
    /// After a file was opened.
    func offersToKeepInStep(_ link: FileLinkModel) -> some View {
        alert(
            say(say("Keep in step with this file?")),
            isPresented: Binding(get: { link.offer != nil }, set: { if !$0 { link.declineOffer() } })
        ) {
            Button("Keep in step") { Task { await link.acceptOffer() } }
            Button("Only a copy", role: .cancel) { link.declineOffer() }
        } message: {
            Text(say("Saldima can save your changes back to \(link.offer?.name ?? say("the file")), and take in what desktop GnuCash changes there."))
        }
    }
}
