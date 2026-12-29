import CryptoKit
import Foundation
import Network
import os
import VaultSyncKit

/// Bonjour-advertised TCP service. Answers only requests sealed with the pairing key;
/// anything else gets its connection closed with no reply.
public final class SyncServer {
    public typealias Handler = (SyncWire.Request) -> SyncWire.Response

    private let log = Logger(subsystem: "com.jd.vaultsync", category: "server") // status only, never message text
    private let queue = DispatchQueue(label: "vault.sync.server")
    private let listener: NWListener
    private let key: SymmetricKey
    private let handler: Handler

    public init(key: SymmetricKey, serviceType: String = SyncWire.serviceType, handler: @escaping Handler) throws {
        self.key = key
        self.handler = handler
        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = false
        listener = try NWListener(using: parameters)
        listener.service = NWListener.Service(name: "Vault Sync", type: serviceType)
    }

    public func start() {
        listener.newConnectionHandler = { [self] connection in serve(connection) }
        listener.start(queue: queue)
    }

    public func stop() { listener.cancel() }

    private func serve(_ c: NWConnection) {
        log.info("connection from \(String(describing: c.endpoint), privacy: .public)")
        c.stateUpdateHandler = { [log] state in
            if case .failed(let error) = state { log.error("connection failed: \(String(describing: error), privacy: .public)") }
        }
        c.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 20) { c.cancel() }
        FrameReader.read(from: c, limit: SyncWire.maxRequestFrame) { [self] payload in
            guard let payload else {
                log.error("no complete request frame")
                return c.cancel()
            }
            guard let request = try? SyncWire.openRequest(payload, key: key) else {
                log.error("request rejected: wrong key or damaged")
                return c.cancel()
            }
            let response = handler(request)
            log.info("answering: \(response.entries.count) sealed entries, mac error: \(response.error != nil)")
            guard let reply = try? SyncWire.sealResponse(response, key: key) else { return c.cancel() }
            c.send(content: SyncWire.frame(reply), completion: .contentProcessed { [log] error in
                log.info("reply sent, error: \(String(describing: error), privacy: .public)")
                c.cancel()
            })
        }
    }
}
