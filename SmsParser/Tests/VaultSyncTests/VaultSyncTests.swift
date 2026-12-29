import CryptoKit
import Foundation
import SQLite3
import XCTest
@testable import VaultSyncKit
@testable import VaultSyncServer

private let appleEpoch: TimeInterval = 978_307_200
private func ns(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 - appleEpoch) * 1_000_000_000) }

/// Opens a sealed entry the way the app's VaultCrypto.open does.
private func openSealed(_ blob: Data, with key: P256.KeyAgreement.PrivateKey) throws -> SyncWire.Entry {
    let ephemeralPub = Data(blob.prefix(65))
    let symmetric = try key.sharedSecretFromKeyAgreement(with: P256.KeyAgreement.PublicKey(x963Representation: ephemeralPub))
        .hkdfDerivedSymmetricKey(using: SHA256.self, salt: ephemeralPub, sharedInfo: Data("MoneyVault v1".utf8), outputByteCount: 32)
    let plain = try AES.GCM.open(AES.GCM.SealedBox(combined: Data(blob.dropFirst(65))), using: symmetric)
    return try JSONDecoder().decode(SyncWire.Entry.self, from: plain)
}

private func archive(_ text: String) -> Data {
    NSArchiver.archivedData(withRootObject: NSAttributedString(string: text))
}

final class SenderRulesTests: XCTestCase {
    func testAllowlist() {
        XCTAssertTrue(SenderRules.allows("SCBANK-S"))
        XCTAssertTrue(SenderRules.allows("VM-SBICRD-T"))
        XCTAssertFalse(SenderRules.allows("+919800000000"))
        XCTAssertFalse(SenderRules.allows("scbank@example.com"))
        XCTAssertFalse(SenderRules.allows("JIOPAY-S"))
    }

    func testAmountWords() {
        XCTAssertTrue(SenderRules.mentionsAmount("₹10 spent"))
        XCTAssertFalse(SenderRules.mentionsAmount("Your OTP is 1234"))
    }
}

final class WireTests: XCTestCase {
    let key = SymmetricKey(size: .bits256)

    func testRoundTrip() throws {
        let request = SyncWire.Request(afterRowID: 5, since: nil)
        XCTAssertEqual(try SyncWire.openRequest(SyncWire.sealRequest(request, key: key), key: key), request)
    }

    func testWrongKeyRejected() throws {
        let sealed = try SyncWire.sealRequest(.init(afterRowID: 1, since: nil), key: key)
        XCTAssertThrowsError(try SyncWire.openRequest(sealed, key: SymmetricKey(size: .bits256)))
    }

    func testTamperedFrameRejected() throws {
        var sealed = try SyncWire.sealRequest(.init(afterRowID: 1, since: nil), key: key)
        sealed[sealed.count - 1] ^= 1
        XCTAssertThrowsError(try SyncWire.openRequest(sealed, key: key))
    }

    func testRequestCannotPassAsResponse() throws {
        let request = SyncWire.Request(afterRowID: 1, since: nil)
        let sealed = try SyncWire.sealRequest(request, key: key)
        XCTAssertThrowsError(try SyncWire.openResponse(sealed, key: key, nonce: request.nonce))
    }

    func testReplayedResponseRejected() throws {
        let old = try SyncWire.sealResponse(.init(nonce: SyncWire.newNonce()), key: key)
        XCTAssertThrowsError(try SyncWire.openResponse(old, key: key, nonce: SyncWire.newNonce()))
    }
}

final class ReaderTests: XCTestCase {
    var folder: URL!
    var path: String { folder.appendingPathComponent("chat.db").path }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        exec(db, "CREATE TABLE handle (ROWID INTEGER PRIMARY KEY, id TEXT)")
        exec(db, "CREATE TABLE message (ROWID INTEGER PRIMARY KEY, handle_id INT, text TEXT, attributedBody BLOB, date INT, is_from_me INT)")
        exec(db, "INSERT INTO handle VALUES (1,'SCBANK-S'),(2,'+919800000000'),(3,'JIOPAY-S')")
        let t = Date(timeIntervalSince1970: 1_790_000_000)
        insert(db, 1, 1, "Rs 10 one", nil, t)
        insert(db, 2, 1, nil, archive("INR 20 ₹ from blob " + String(repeating: "x", count: 300)), t.addingTimeInterval(60))
        insert(db, 3, 1, "OTP is 1234", nil, t.addingTimeInterval(120))
        insert(db, 4, 2, "Rs 30 friend", nil, t.addingTimeInterval(180))
        insert(db, 5, 3, "Rs 40 recharge", nil, t.addingTimeInterval(240))
        insert(db, 6, 1, nil, Data("junk".utf8), t.addingTimeInterval(300))
        insert(db, 7, 1, "Rs 50 mine", nil, t.addingTimeInterval(360), fromMe: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func exec(_ db: OpaquePointer?, _ sql: String) {
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
    }

    private func insert(_ db: OpaquePointer?, _ row: Int64, _ handle: Int64, _ text: String?, _ blob: Data?, _ date: Date, fromMe: Bool = false) {
        var s: OpaquePointer?
        sqlite3_prepare_v2(db, "INSERT INTO message VALUES (?,?,?,?,?,?)", -1, &s, nil)
        defer { sqlite3_finalize(s) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_int64(s, 1, row)
        sqlite3_bind_int64(s, 2, handle)
        if let text { sqlite3_bind_text(s, 3, text, -1, transient) } else { sqlite3_bind_null(s, 3) }
        if let blob { blob.withUnsafeBytes { _ = sqlite3_bind_blob(s, 4, $0.baseAddress, Int32(blob.count), transient) } } else { sqlite3_bind_null(s, 4) }
        sqlite3_bind_int64(s, 5, ns(date))
        sqlite3_bind_int64(s, 6, fromMe ? 1 : 0)
        XCTAssertEqual(sqlite3_step(s), SQLITE_DONE)
    }

    func testFiltersToBankAmountsFromOthers() throws {
        let out = try MessagesReader(path: path).read(afterRowID: nil, since: nil)
        XCTAssertEqual(out.entries.map(\.body.first), ["R", "I"])
        XCTAssertEqual(out.entries[0].sender, "SCBANK-S")
        XCTAssertTrue(out.entries[1].body.hasSuffix("xxx"))
        XCTAssertEqual(out.unreadable, 1)
        XCTAssertEqual(out.latestRowID, 6)
    }

    func testCursorReturnsOnlyNewer() throws {
        let out = try MessagesReader(path: path).read(afterRowID: 1, since: nil)
        XCTAssertEqual(out.entries.count, 1)
        XCTAssertTrue(out.entries[0].body.hasPrefix("INR 20"))
    }

    func testCursorBeyondEndIsEmptyAndHasNoLatest() throws {
        let out = try MessagesReader(path: path).read(afterRowID: 6, since: nil)
        XCTAssertTrue(out.entries.isEmpty)
        XCTAssertNil(out.latestRowID)
    }

    func testSinceDateAppliesWithoutCursor() throws {
        let since = Date(timeIntervalSince1970: 1_790_000_030)
        let out = try MessagesReader(path: path).read(afterRowID: nil, since: since)
        XCTAssertEqual(out.entries.count, 1)
    }

    func testMissingDatabaseReportsFullDiskAccess() {
        let vault = P256.KeyAgreement.PrivateKey()
        let reply = answer(.init(afterRowID: nil, since: nil), reader: MessagesReader(path: "/nonexistent/chat.db"), vaultKey: vault.publicKey)
        XCTAssertEqual(reply.error?.contains("Full Disk Access"), true)
    }

    func testEndToEndOverBonjour() async throws {
        let type = "_vaultsynctest._tcp"
        let pairing = SymmetricKey(size: .bits256)
        let vault = P256.KeyAgreement.PrivateKey()
        let reader = MessagesReader(path: path)
        let server = try SyncServer(key: pairing, serviceType: type) { answer($0, reader: reader, vaultKey: vault.publicKey) }
        server.start()
        defer { server.stop() }

        let reply = try await SyncClient.fetch(request: .init(afterRowID: nil, since: nil), key: pairing, serviceType: type)
        XCTAssertEqual(reply.entries.count, 2)
        XCTAssertEqual(try openSealed(reply.entries[0], with: vault).body, "Rs 10 one")
        XCTAssertEqual(reply.latestRowID, 6)

        do {
            _ = try await SyncClient.fetch(request: .init(afterRowID: nil, since: nil), key: SymmetricKey(size: .bits256),
                                           serviceType: type, timeout: 5)
            XCTFail("wrong key got an answer")
        } catch {
            XCTAssertEqual(error as? SyncError, .noReply)
        }
    }
}
