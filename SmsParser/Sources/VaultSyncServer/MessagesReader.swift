import CryptoKit
import Foundation
import SQLite3
import VaultSyncKit

/// Read-only access to the Mac's Messages database. Selects only allowlisted bank senders.
public struct MessagesReader {
    public struct Output {
        public var entries: [SyncWire.Entry] = []
        public var latestRowID: Int64?
        public var unreadable = 0
    }

    public enum ReadError: Error { case open(String), query(String) }

    private static let appleEpoch: TimeInterval = 978_307_200
    public static let defaultDatabase = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Messages/chat.db").path

    public let path: String

    public init(path: String = MessagesReader.defaultDatabase) { self.path = path }

    /// Messages after `afterRowID`, or from `since` when there is no cursor yet, oldest first.
    /// `latestRowID` covers every bank message looked at, so filtered ones aren't revisited.
    public func read(afterRowID: Int64?, since: Date?) throws -> Output {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            throw ReadError.open(String(cString: sqlite3_errmsg(db)))
        }
        let handles = try allowedHandles(db)
        guard !handles.isEmpty else { return Output() }

        let marks = Array(repeating: "?", count: handles.count).joined(separator: ",")
        let sql = """
            SELECT ROWID, handle_id, text, attributedBody, date FROM message
            WHERE is_from_me = 0 AND ROWID > ? AND date >= ? AND handle_id IN (\(marks)) ORDER BY ROWID
            """
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw ReadError.query(String(cString: sqlite3_errmsg(db)))
        }
        let sinceNs = since.map { Int64(($0.timeIntervalSince1970 - Self.appleEpoch) * 1_000_000_000) } ?? 0
        sqlite3_bind_int64(statement, 1, afterRowID ?? 0)
        sqlite3_bind_int64(statement, 2, afterRowID == nil ? sinceNs : 0)
        for (i, id) in handles.keys.enumerated() { sqlite3_bind_int64(statement, Int32(i + 3), id) }

        var output = Output()
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW else { throw ReadError.query(String(cString: sqlite3_errmsg(db))) }
            output.latestRowID = sqlite3_column_int64(statement, 0)
            guard let sender = handles[sqlite3_column_int64(statement, 1)] else { continue }
            guard let body = Self.text(statement) else {
                output.unreadable += 1
                continue
            }
            guard SenderRules.mentionsAmount(body) else { continue }
            let seconds = Double(sqlite3_column_int64(statement, 4)) / 1_000_000_000 + Self.appleEpoch
            output.entries.append(.init(body: body, sender: sender, receivedAt: Date(timeIntervalSince1970: seconds)))
        }
        return output
    }

    private func allowedHandles(_ db: OpaquePointer?) throws -> [Int64: String] {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, "SELECT ROWID, id FROM handle", -1, &statement, nil) == SQLITE_OK else {
            throw ReadError.query(String(cString: sqlite3_errmsg(db)))
        }
        var handles: [Int64: String] = [:]
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let id = sqlite3_column_text(statement, 1) else { continue }
            let sender = String(cString: id)
            if SenderRules.allows(sender) { handles[sqlite3_column_int64(statement, 0)] = sender }
        }
        return handles
    }

    private static func text(_ statement: OpaquePointer?) -> String? {
        if let raw = sqlite3_column_text(statement, 2) {
            let text = String(cString: raw)
            if !text.isEmpty { return text }
        }
        guard let bytes = sqlite3_column_blob(statement, 3) else { return nil }
        return decodeAttributedBody(Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 3))))
    }

    /// Pulls the plain string out of an NSAttributedString typedstream.
    static func decodeAttributedBody(_ blob: Data) -> String? {
        let bytes = [UInt8](blob)
        guard let marker = blob.range(of: Data("NSString".utf8))?.lowerBound,
              let plus = bytes[marker...].firstIndex(of: UInt8(ascii: "+")), plus + 1 < bytes.count else { return nil }
        var i = plus + 1
        var size = Int(bytes[i])
        i += 1
        if size == 0x81 || size == 0x82 {
            let width = size == 0x81 ? 2 : 4
            guard i + width <= bytes.count else { return nil }
            size = bytes[i..<(i + width)].reversed().reduce(0) { $0 << 8 | Int($1) }
            i += width
        }
        guard i + size <= bytes.count else { return nil }
        return String(bytes: bytes[i..<(i + size)], encoding: .utf8)
    }
}

/// Answers one sync request: read, seal each SMS to the vault's public key.
public func answer(_ request: SyncWire.Request, reader: MessagesReader,
                   vaultKey: P256.KeyAgreement.PublicKey) -> SyncWire.Response {
    do {
        let output = try reader.read(afterRowID: request.afterRowID, since: request.since)
        let sealed = try output.entries.map { try VaultSeal.seal(JSONEncoder().encode($0), to: vaultKey) }
        return .init(nonce: request.nonce, latestRowID: output.latestRowID, entries: sealed, unreadable: output.unreadable)
    } catch MessagesReader.ReadError.open {
        return .init(nonce: request.nonce, error: "Your Mac can't read Messages. Give vault-sync Full Disk Access.")
    } catch {
        return .init(nonce: request.nonce, error: "Your Mac couldn't read Messages. Try again.")
    }
}
