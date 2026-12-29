import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var showAdd = false
    @State private var confirmErase = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink { AccountBreakdownView() } label: { Label("Account balances", systemImage: "building.columns") }
                    Button { showAdd = true } label: { Label { Text("Add expense").foregroundStyle(Theme.ink) } icon: { Image(systemName: "plus.circle") } }
                    NavigationLink { ActivityView() } label: { Label("All transactions", systemImage: "list.bullet") }
                }
                Section {
                    NavigationLink { UnparsedList() } label: {
                        LabeledContent { Text("\(model.data.unparsed.count)") } label: {
                            Label("Unrecognised SMS", systemImage: "questionmark.bubble")
                        }
                    }
                    Button { Task { await model.resyncFullHistory() } } label: {
                        Label { Text("Re-sync full history from Mac").foregroundStyle(Theme.ink) } icon: { Image(systemName: "arrow.triangle.2.circlepath") }
                    }
                    .disabled(model.sync == .syncing)
                } footer: {
                    if model.sync == .idle {
                        Text("Pulls every bank SMS on your Mac again. Transactions already in Vault are skipped.")
                    } else {
                        SyncStatusText()
                    }
                }
                Section {
                    NavigationLink { ProfileView() } label: { Label("Your name", systemImage: "person") }
                    NavigationLink { SecurityView() } label: {
                        LabeledContent { Text("Face ID only") } label: { Label("Security", systemImage: "faceid") }
                    }
                    Button { model.lockNow() } label: { Label { Text("Lock now").foregroundStyle(Theme.ink) } icon: { Image(systemName: "lock") } }
                }
                Section {
                    Button(role: .destructive) { confirmErase = true } label: {
                        Label("Erase all data", systemImage: "trash").foregroundStyle(Theme.red)
                    }
                }
            }
            .tint(Theme.accent)
            .navigationTitle("Settings")
            .sheet(isPresented: $showAdd) { AddTransactionView() }
            .confirmationDialog("Erase all Vault data?", isPresented: $confirmErase, titleVisibility: .visible) {
                Button("Erase everything", role: .destructive) { model.eraseVault() }
            } message: {
                Text("Deletes every transaction, balance and the encryption key. This can't be undone.")
            }
        }
    }
}

struct ProfileView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var selfNames = ""

    var body: some View {
        Form {
            Section {
                TextField("Your first name", text: $name)
                TextField("Your name as banks print it", text: $selfNames)
            } footer: {
                Text("Comma separated, e.g. \"ASHA RAO, ASHA KUMAR RAO\". Money moving between your own accounts is marked Transfer, not Spend.")
            }
        }
        .navigationTitle("Your name")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    model.setProfile(name: name, selfNames: selfNames)
                    dismiss()
                }
            }
        }
        .onAppear {
            name = model.data.displayName
            selfNames = model.data.selfNames.joined(separator: ", ")
        }
    }
}

struct SecurityView: View {
    var body: some View {
        Form {
            LabeledContent("Encryption", value: "Secure Enclave · AES-GCM")
            LabeledContent("Unlock", value: "Face ID only")
            LabeledContent("Network access", value: "Your Mac on local Wi-Fi only")
            LabeledContent("iCloud backup", value: "Excluded")
            LabeledContent("Auto-lock", value: "30 s in background")
        }
        .navigationTitle("Security")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct UnparsedList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            if model.data.unparsed.isEmpty {
                Text("None. Every SMS so far was understood.").foregroundStyle(.secondary)
            }
            ForEach(model.data.unparsed.reversed()) { sms in
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(sms.sender) · \(sms.receivedAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(sms.body).font(.footnote).textSelection(.enabled)
                    Button("Copy with numbers hidden", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = String(sms.body.map { $0.isNumber ? "0" : $0 })
                    }
                    .font(.footnote)
                    .buttonStyle(.borderless)
                    .frame(minHeight: 44)
                }
            }
        }
        .navigationTitle("Unrecognised SMS")
        .toolbar {
            if !model.data.unparsed.isEmpty {
                Button("Clear") { model.clearUnparsed() }
            }
        }
    }
}
