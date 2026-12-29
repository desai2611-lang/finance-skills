import AppIntents
import Foundation

/// Called by a Shortcuts automation when a bank SMS arrives.
/// Runs without opening the app and works while the vault is locked: the SMS is encrypted to the
/// vault's public key and parked in the inbox. It is only read after the next Face ID unlock.
struct SaveBankSmsIntent: AppIntent {
    static var title: LocalizedStringResource = "Save Bank SMS"
    static var description = IntentDescription("Encrypts a bank SMS into Vault. Vault reads it after you unlock with Face ID.")
    static var openAppWhenRun = false

    @Parameter(title: "Message")
    var message: String

    @Parameter(title: "Sender")
    var sender: String

    // Shows in Shortcuts as "Save [Message] from [Sender] in Vault", two blue fields to fill.
    static var parameterSummary: some ParameterSummary {
        Summary("Save \(\.$message) from \(\.$sender) in Vault")
    }

    func perform() async throws -> some IntentResult {
        // Drop anything not from a known bank header before it touches disk.
        guard SenderAllowlist.allows(sender) else { return .result() }
        try Storage.addToInbox(.init(body: message, sender: sender, receivedAt: Date()))
        await MainActor.run { NotificationCenter.default.post(name: .vaultInboxChanged, object: nil) }
        return .result()
    }
}

struct VaultShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: SaveBankSmsIntent(),
                    phrases: ["Save bank SMS in \(.applicationName)"],
                    shortTitle: "Save Bank SMS",
                    systemImageName: "tray.and.arrow.down")
    }
}
