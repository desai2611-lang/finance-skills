import CryptoKit
import Foundation
import LocalAuthentication
import Security
import VaultSyncKit

enum VaultError: LocalizedError {
    case keychain(OSStatus)
    case badBlob
    case notSetUp
    case noSecureEnclave

    var errorDescription: String? {
        switch self {
        case .keychain(let s): "Keychain error \(s)"
        case .badBlob: "Encrypted data is damaged"
        case .notSetUp: "Open Vault once and unlock it before saving SMS"
        case .noSecureEnclave: "This device has no Secure Enclave"
        }
    }
}

/// Decrypt capability. Only exists in memory after a successful Face ID unlock.
struct PrivateKeyHandle {
    let sharedSecret: (P256.KeyAgreement.PublicKey) throws -> SharedSecret
}

/// Hybrid (ECIES-style) encryption.
///
/// Anything can *encrypt* with the public key: that lets the Shortcuts intent drop SMS into the
/// inbox while the app is locked. Only the Secure Enclave private key can *decrypt*, and the
/// enclave refuses to use it without a Face ID match from the currently enrolled face.
enum VaultCrypto {
    private static let info = Data("MoneyVault v1".utf8)
    private static let pubLength = 65 // uncompressed X9.63 P-256 point

    static func seal(_ plaintext: Data, to recipient: P256.KeyAgreement.PublicKey) throws -> Data {
        try VaultSeal.seal(plaintext, to: recipient)
    }

    static func open(_ blob: Data, with key: PrivateKeyHandle) throws -> Data {
        guard blob.count > pubLength else { throw VaultError.badBlob }
        let ephemeralPub = Data(blob.prefix(pubLength))
        let symmetric = try key.sharedSecret(try P256.KeyAgreement.PublicKey(x963Representation: ephemeralPub))
            .hkdfDerivedSymmetricKey(using: SHA256.self, salt: ephemeralPub, sharedInfo: info, outputByteCount: 32)
        return try AES.GCM.open(AES.GCM.SealedBox(combined: Data(blob.dropFirst(pubLength))), using: symmetric)
    }
}

enum KeyStore {
    private static let privateAccount = "private"
    private static let publicAccount = "public"

    static var isSetUp: Bool { Keychain.load(publicAccount) != nil }

    static func publicKey() throws -> P256.KeyAgreement.PublicKey {
        guard let data = Keychain.load(publicAccount) else { throw VaultError.notSetUp }
        return try P256.KeyAgreement.PublicKey(x963Representation: data)
    }

    /// Loads the private key, creating it on first run. `context` must already have passed Face ID.
    static func privateKey(context: LAContext) throws -> PrivateKeyHandle {
        if let data = Keychain.load(privateAccount) {
            return try load(data, context: context)
        }
        return try create(context: context)
    }

    static func destroy() {
        Keychain.delete(privateAccount)
        Keychain.delete(publicAccount)
        Keychain.delete(syncAccount)
    }

    // MARK: Mac sync

    private static let syncAccount = "sync"

    /// The key shared with the Mac helper, if paired.
    static func syncKey() -> SymmetricKey? {
        Keychain.load(syncAccount).map { SymmetricKey(data: $0) }
    }

    static func saveSyncKey(_ data: Data) throws {
        try Keychain.save(data, account: syncAccount, accessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly)
    }

    #if targetEnvironment(simulator)
    // The simulator has no Secure Enclave. Software key, simulator builds only.
    private static func create(context: LAContext) throws -> PrivateKeyHandle {
        let key = P256.KeyAgreement.PrivateKey()
        try Keychain.save(key.rawRepresentation, account: privateAccount, accessible: kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly)
        try Keychain.save(key.publicKey.x963Representation, account: publicAccount, accessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
        return PrivateKeyHandle { try key.sharedSecretFromKeyAgreement(with: $0) }
    }

    private static func load(_ data: Data, context: LAContext) throws -> PrivateKeyHandle {
        let key = try P256.KeyAgreement.PrivateKey(rawRepresentation: data)
        return PrivateKeyHandle { try key.sharedSecretFromKeyAgreement(with: $0) }
    }
    #else
    private static func create(context: LAContext) throws -> PrivateKeyHandle {
        guard SecureEnclave.isAvailable else { throw VaultError.noSecureEnclave }
        var error: Unmanaged<CFError>?
        // .biometryCurrentSet: re-enrolling Face ID (e.g. by someone who learned your passcode)
        // permanently invalidates the key. Passcode alone can never decrypt.
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,
                                                           [.privateKeyUsage, .biometryCurrentSet], &error)
        else { throw error!.takeRetainedValue() as Error }
        let key = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: access, authenticationContext: context)
        // dataRepresentation is an enclave-wrapped handle, useless on any other device.
        try Keychain.save(key.dataRepresentation, account: privateAccount, accessible: kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly)
        try Keychain.save(key.publicKey.x963Representation, account: publicAccount, accessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
        return PrivateKeyHandle { try key.sharedSecretFromKeyAgreement(with: $0) }
    }

    private static func load(_ data: Data, context: LAContext) throws -> PrivateKeyHandle {
        let key = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: data, authenticationContext: context)
        return PrivateKeyHandle { try key.sharedSecretFromKeyAgreement(with: $0) }
    }
    #endif
}

enum Keychain {
    private static let service = "com.jd.moneyvault.keys"

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account,
         kSecAttrSynchronizable as String: false]
    }

    static func save(_ data: Data, account: String, accessible: CFString) throws {
        SecItemDelete(query(account) as CFDictionary)
        var q = query(account)
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = accessible
        let status = SecItemAdd(q as CFDictionary, nil)
        guard status == errSecSuccess else { throw VaultError.keychain(status) }
    }

    static func load(_ account: String) -> Data? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }

    static func delete(_ account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }
}
