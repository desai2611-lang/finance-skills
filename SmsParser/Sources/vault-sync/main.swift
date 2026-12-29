import CryptoKit
import Foundation
import VaultSyncKit
import VaultSyncServer

// Mac side of Vault's Sync button.
//   vault-sync pair --phone ID    run once with the iPhone connected and Vault unlocked
//   vault-sync serve   run by launchd; needs Full Disk Access
//   vault-sync check   confirm the running service answers; reads no messages
// Prints status only, never message text.

let developerDir = "/Applications/Xcode.app/Contents/Developer"
let bundleID = "com.jd.moneyvault"

struct Config: Codable {
    var syncKey: Data
    var vaultPublicKey: Data
}

let configURL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/VaultSync/config.json")

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func devicectl(_ arguments: [String]) -> Bool {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
    process.arguments = ["devicectl"] + arguments
    process.environment = ProcessInfo.processInfo.environment.merging(["DEVELOPER_DIR": developerDir]) { $1 }
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return false }
    process.waitUntilExit()
    return process.terminationStatus == 0
}

func pair(phone: String) {
    let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    do {
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    } catch { fail("Couldn't create a temporary folder.") }
    defer { try? FileManager.default.removeItem(at: scratch) }

    let publicFile = scratch.appendingPathComponent("public.key")
    let container = ["--device", phone, "--domain-type", "appDataContainer", "--domain-identifier", bundleID]
    guard devicectl(["device", "copy", "from"] + container + ["--source", "Library/Application Support/Vault/public.key",
                                                              "--destination", publicFile.path]),
          let publicKey = try? Data(contentsOf: publicFile),
          (try? P256.KeyAgreement.PublicKey(x963Representation: publicKey)) != nil
    else { fail("Couldn't get Vault's public key. Connect the iPhone, then open and unlock the new Vault build.") }

    let syncKey = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    let keyFile = scratch.appendingPathComponent("sync-pairing.key")
    guard FileManager.default.createFile(atPath: keyFile.path, contents: syncKey, attributes: [.posixPermissions: 0o600]),
          devicectl(["device", "copy", "to"] + container + ["--source", keyFile.path, "--destination", "tmp/sync-pairing.key"])
    else { fail("Couldn't send the pairing key to the iPhone.") }

    do {
        let config = try JSONEncoder().encode(Config(syncKey: syncKey, vaultPublicKey: publicKey))
        try FileManager.default.createDirectory(at: configURL.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try config.write(to: configURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: configURL.path)
    } catch { fail("Couldn't save the pairing on this Mac.") }
    print("Paired. Restart vault-sync, then reopen Vault on the iPhone.")
}

func serve() -> Never {
    guard let raw = try? Data(contentsOf: configURL), let config = try? JSONDecoder().decode(Config.self, from: raw),
          let vaultKey = try? P256.KeyAgreement.PublicKey(x963Representation: config.vaultPublicKey)
    else { fail("Not paired. Run: vault-sync pair") }
    let reader = MessagesReader()
    do {
        let server = try SyncServer(key: SymmetricKey(data: config.syncKey)) { answer($0, reader: reader, vaultKey: vaultKey) }
        server.start()
        print("Waiting for Vault.")
        withExtendedLifetime(server) { dispatchMain() }
    } catch { fail("Couldn't start the sync service.") }
}

/// Asks the running service for nothing newer than the end of time: proves it answers, and
/// that this Mac's key works, without any message being read or returned.
func check() {
    guard let raw = try? Data(contentsOf: configURL), let config = try? JSONDecoder().decode(Config.self, from: raw)
    else { fail("Not paired.") }
    let done = DispatchSemaphore(value: 0)
    Task {
        do {
            let reply = try await SyncClient.fetch(request: .init(afterRowID: Int64.max, since: nil),
                                                   key: SymmetricKey(data: config.syncKey))
            print("Service answered. Messages returned: \(reply.entries.count). Error: \(reply.error ?? "none")")
        } catch {
            print("No answer: \(error.localizedDescription)")
        }
        done.signal()
    }
    done.wait()
}

let arguments = CommandLine.arguments
switch arguments.dropFirst().first {
case "pair":
    let phone = arguments.firstIndex(of: "--phone").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
    guard let phone else { fail("Pass your iPhone's ID: vault-sync pair --phone ID (list IDs with: xcrun devicectl list devices)") }
    pair(phone: phone)
case "serve":
    serve()
case "check":
    check()
default:
    fail("usage: vault-sync pair --phone ID | serve | check")
}
