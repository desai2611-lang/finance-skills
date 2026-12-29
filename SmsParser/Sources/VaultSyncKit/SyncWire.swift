import CryptoKit
import Foundation

/// Which SMS may reach Vault. Shared by the iPhone app and the Mac helper.
public enum SenderRules {
    static let cores = ["IDFCFB", "SCBANK", "ICICIT", "ICICIB", "KOTAKB", "SBICRD", "MYSBIC",
                        "AXISBK", "YESBNK", "JTEDGE"]
    private static let amountWords = ["Rs", "INR", "₹", "USD"]

    /// Real headers look like "VM-SBICRD-S". Rejects phone numbers and iMessage emails.
    public static func allows(_ sender: String) -> Bool {
        let s = sender.uppercased()
        guard !s.contains("@"), let first = s.first, first.isLetter else { return false }
        return cores.contains { s.contains($0) }
    }

    /// Drops OTPs and other messages that mention no amount.
    public static func mentionsAmount(_ body: String) -> Bool {
        amountWords.contains { body.contains($0) }
    }
}

/// Hybrid encryption to the vault's public key. Only the Face ID protected key can open the result.
public enum VaultSeal {
    private static let info = Data("MoneyVault v1".utf8)

    public static func seal(_ plaintext: Data, to recipient: P256.KeyAgreement.PublicKey) throws -> Data {
        let ephemeral = P256.KeyAgreement.PrivateKey()
        let ephemeralPub = ephemeral.publicKey.x963Representation
        let key = try ephemeral.sharedSecretFromKeyAgreement(with: recipient)
            .hkdfDerivedSymmetricKey(using: SHA256.self, salt: ephemeralPub, sharedInfo: info, outputByteCount: 32)
        guard let combined = try AES.GCM.seal(plaintext, using: key).combined else { throw SyncError.damaged }
        return ephemeralPub + combined
    }
}

public enum SyncError: LocalizedError, Equatable {
    case macNotFound
    case localNetworkDenied
    case noReply
    case cantConnect(String)
    case notPaired
    case damaged
    case mac(String)

    public var errorDescription: String? {
        switch self {
        case .macNotFound: "Mac not found. Be on the same Wi-Fi with your Mac awake."
        case .localNetworkDenied: "Allow Local Network for Vault in iPhone Settings → Privacy & Security."
        case .noReply: "Your Mac didn't answer. Try again, or pair again if this keeps happening."
        case .cantConnect(let reason): "Found your Mac but couldn't connect: \(reason)"
        case .notPaired: "Not paired with your Mac yet."
        case .damaged: "Your Mac's reply couldn't be verified. Pair again."
        case .mac(let message): message
        }
    }
}

/// Phone and Mac share a key set up over USB. Every frame is AES-GCM sealed with it, so nothing
/// else on the Wi-Fi can read a frame, forge one, or get an answer. SMS inside a reply are
/// additionally sealed to the vault's public key.
public enum SyncWire {
    public static let serviceType = "_vaultsync._tcp"
    static let maxFrame = 32 * 1024 * 1024
    public static let maxRequestFrame = 4 * 1024

    public struct Request: Codable, Equatable {
        public var afterRowID: Int64?
        public var since: Date?
        public var nonce: Data

        public init(afterRowID: Int64?, since: Date?, nonce: Data = SyncWire.newNonce()) {
            self.afterRowID = afterRowID
            self.since = since
            self.nonce = nonce
        }
    }

    public struct Response: Codable, Equatable {
        public var nonce: Data
        public var latestRowID: Int64?
        public var entries: [Data]
        public var unreadable: Int
        public var error: String?

        public init(nonce: Data, latestRowID: Int64? = nil, entries: [Data] = [], unreadable: Int = 0, error: String? = nil) {
            self.nonce = nonce
            self.latestRowID = latestRowID
            self.entries = entries
            self.unreadable = unreadable
            self.error = error
        }
    }

    public struct Entry: Codable, Equatable {
        public var body: String
        public var sender: String
        public var receivedAt: Date

        public init(body: String, sender: String, receivedAt: Date) {
            self.body = body
            self.sender = sender
            self.receivedAt = receivedAt
        }
    }

    enum Direction: String { case request, response }

    public static func newNonce() -> Data { Data(SymmetricKey(size: .bits128).withUnsafeBytes { Array($0) }) }

    public static func sealRequest(_ r: Request, key: SymmetricKey) throws -> Data {
        try seal(r, key: key, direction: .request)
    }
    public static func openRequest(_ d: Data, key: SymmetricKey) throws -> Request {
        try open(d, key: key, direction: .request)
    }
    public static func sealResponse(_ r: Response, key: SymmetricKey) throws -> Data {
        try seal(r, key: key, direction: .response)
    }
    /// Rejects a reply to any other request, so an old recorded reply can't be played back.
    public static func openResponse(_ d: Data, key: SymmetricKey, nonce: Data) throws -> Response {
        let r: Response = try open(d, key: key, direction: .response)
        guard r.nonce == nonce else { throw SyncError.damaged }
        return r
    }

    private static func seal<T: Encodable>(_ value: T, key: SymmetricKey, direction: Direction) throws -> Data {
        let sealed = try AES.GCM.seal(JSONEncoder().encode(value), using: key,
                                      authenticating: Data(direction.rawValue.utf8))
        guard let combined = sealed.combined else { throw SyncError.damaged }
        return combined
    }

    private static func open<T: Decodable>(_ data: Data, key: SymmetricKey, direction: Direction) throws -> T {
        do {
            let box = try AES.GCM.SealedBox(combined: data)
            let plain = try AES.GCM.open(box, using: key, authenticating: Data(direction.rawValue.utf8))
            return try JSONDecoder().decode(T.self, from: plain)
        } catch {
            throw SyncError.damaged
        }
    }

    public static func frame(_ payload: Data) -> Data {
        var length = UInt32(payload.count).bigEndian
        return Data(bytes: &length, count: 4) + payload
    }

    static func frameLength(_ header: Data) -> Int {
        header.reduce(0) { $0 << 8 | Int($1) }
    }
}
