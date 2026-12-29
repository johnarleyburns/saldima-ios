// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers

import SaldimaCore
import SaldimaPresentation

/// Where backups go, and whether they are locked.
struct BackupView: View {
    let backup: BackupModel
    @State private var usesPassword = true
    @State private var password = ""
    @State private var again = ""
    @State private var isPicking = false
    @State private var asksToStop = false

    private var passwordProblem: String? {
        usesPassword ? BackupModel.problem(with: password, again: again) : nil
    }

    var body: some View {
        Form {
            if let folder = backup.folderName { running(in: folder) } else { setup }
            if let problem = backup.problem {
                Section { Text(problem).foregroundStyle(Color.saldimaProblem) }
            }
        }
        .navigationTitle("Backup")
        .navigationBarTitleDisplayMode(.inline)
        .announces(backup.problem)
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.folder]) { result in
            guard case .success(let url) = result else { return }
            let secret = usesPassword ? password : nil
            Task {
                await backup.turnOn(in: url, password: secret)
                if backup.folderName != nil { (password, again) = ("", "") }
            }
        }
    }

    @ViewBuilder private var setup: some View {
        Section {
            Toggle("Lock with a password", isOn: $usesPassword)
            if usesPassword {
                SecureField("Password", text: $password).textContentType(.newPassword)
                SecureField("Password again", text: $again).textContentType(.newPassword)
                if !again.isEmpty, let passwordProblem {
                    Text(passwordProblem).font(.saldimaNote).foregroundStyle(.secondary)
                }
            }
        } footer: {
            Text(usesPassword
                ? say("Nobody can open a locked backup without the password, and nobody can recover it. Write it down.")
                : say("Anyone who gets the file can read your books."))
        }
        Section {
            Button("Choose a folder") { isPicking = true }
                .disabled(passwordProblem != nil || backup.isRunning)
        } footer: {
            Text("Pick one in iCloud Drive or another place that is not only on this iPhone. Saldima saves a backup there when you open or leave it and something has changed.")
        }
    }

    @ViewBuilder private func running(in folder: String) -> some View {
        Section {
            LabeledContent("Folder", value: folder)
            LabeledContent("Last backup", value: backup.last)
            LabeledContent("Locked", value: backup.isLocked ? say("With your password") : say("No"))
        } footer: {
            Text(say("One file for each day with changes, for the last \(count: BackupModel.limit) of them. To go back to one, open it with \u{201C}Open a GnuCash file or backup\u{201D} in the Books menu."))
        }
        Section {
            Button { Task { await backup.run(everything: true) } } label: {
                HStack {
                    Text("Back up now")
                    if backup.isRunning {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(backup.isRunning)
            Button("Turn backups off\u{2026}", role: .destructive) { asksToStop = true }
                .confirmationDialog("Turn backups off?", isPresented: $asksToStop, titleVisibility: .visible) {
                    Button("Turn off", role: .destructive) { Task { await backup.turnOff() } }
                } message: {
                    Text("The backups you have stay where they are.")
                }
        }
    }
}

/// On the front page, while there is something to say about backups.
struct BackupCard: View {
    let backup: BackupModel
    let advice: BackupModel.Advice

    var body: some View {
        switch advice {
        case .offer:
            VStack(alignment: .leading, spacing: Spacing.s) {
                Label("Keep a backup", systemImage: "externaldrive.badge.checkmark").font(.saldimaTitle)
                Text("Your book is only on this iPhone. If the phone is lost, so is the book.")
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            NavigationLink("Set up a backup", value: Route.backup)
            Button("Not now") { backup.notNow() }
        case .overdue(let text):
            NavigationLink(value: Route.backup) {
                Label(text, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.saldimaWarning)
            }
        }
    }
}
