import Foundation

/// On-disk layout, all under Application Support/Vault (excluded from iCloud/iTunes backup):
///   store.bin      whole VaultData, sealed to the vault public key, file protection .complete
///   inbox/*.bin    one sealed SMS per file, written by the Shortcuts intent (may run while locked)
enum Storage {
    static var root: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Vault", isDirectory: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            var u = url
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? u.setResourceValues(values)
        }
        return url
    }

    private static var storeURL: URL { root.appendingPathComponent("store.bin") }
    private static var inboxURL: URL { root.appendingPathComponent("inbox", isDirectory: true) }

    // MARK: Store

    static func loadStore(with key: PrivateKeyHandle) throws -> VaultData? {
        guard let blob = try? Data(contentsOf: storeURL) else { return nil }
        return try JSONDecoder().decode(VaultData.self, from: VaultCrypto.open(blob, with: key))
    }

    static func saveStore(_ data: VaultData) throws {
        let sealed = try VaultCrypto.seal(JSONEncoder().encode(data), to: KeyStore.publicKey())
        try sealed.write(to: storeURL, options: [.atomic, .completeFileProtection])
    }

    // MARK: Inbox

    struct InboxEntry: Codable {
        var body: String
        var sender: String
        var receivedAt: Date
    }

    /// Callable while the vault is locked: needs only the public key.
    static func addToInbox(_ entry: InboxEntry) throws {
        let sealed = try VaultCrypto.seal(JSONEncoder().encode(entry), to: KeyStore.publicKey())
        try FileManager.default.createDirectory(at: inboxURL, withIntermediateDirectories: true)
        let url = inboxURL.appendingPathComponent(UUID().uuidString + ".bin")
        // Shortcuts can fire while the phone is locked, so .complete would fail here.
        // The content is still sealed; only the Face ID key can open it.
        try sealed.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Decrypts and removes pending inbox entries. A file that can't be opened stays for a later try.
    static func drainInbox(with key: PrivateKeyHandle) -> [InboxEntry] {
        let files = (try? FileManager.default.contentsOfDirectory(at: inboxURL, includingPropertiesForKeys: nil)) ?? []
        var entries: [InboxEntry] = []
        for file in files where file.pathExtension == "bin" {
            guard let blob = try? Data(contentsOf: file),
                  let plain = try? VaultCrypto.open(blob, with: key),
                  let entry = try? JSONDecoder().decode(InboxEntry.self, from: plain) else { continue }
            entries.append(entry)
            try? FileManager.default.removeItem(at: file)
        }
        return entries.sorted { $0.receivedAt < $1.receivedAt }
    }

    /// Bank SMS copied over from the Mac by tools/import_mac_messages.py. Unencrypted while it
    /// waits, so it is deleted on first read, even if it can't be decoded.
    static func takeMacImport() -> [InboxEntry] {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sms-import.json")
        guard let raw = try? Data(contentsOf: url) else { return [] }
        try? FileManager.default.removeItem(at: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([InboxEntry].self, from: raw)) ?? []
    }

    // MARK: Mac sync pairing

    /// Lets `vault-sync pair` fetch the public key over USB. Public by design: it can only encrypt.
    static func publishPublicKey() {
        guard let key = try? KeyStore.publicKey() else { return }
        try? key.x963Representation.write(to: root.appendingPathComponent("public.key"), options: .atomic)
    }

    /// Moves a pairing key sent over USB by `vault-sync pair` into the Keychain.
    static func adoptPairingKey() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sync-pairing.key")
        guard let raw = try? Data(contentsOf: url) else { return }
        try? FileManager.default.removeItem(at: url)
        if raw.count == 32 { try? KeyStore.saveSyncKey(raw) }
    }

    static func eraseEverything() {
        try? FileManager.default.removeItem(at: root)
        KeyStore.destroy()
    }
}
