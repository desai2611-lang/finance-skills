import CryptoKit
import Foundation
import Network

/// Finds the Mac helper on the local network and fetches SMS. Never uses mobile data.
public enum SyncClient {
    public static func fetch(request: SyncWire.Request, key: SymmetricKey,
                             serviceType: String = SyncWire.serviceType,
                             timeout: TimeInterval = 15) async throws -> SyncWire.Response {
        let sealed = try SyncWire.sealRequest(request, key: key)
        let payload: Data = try await withCheckedThrowingContinuation { continuation in
            Exchange(sealed: sealed, serviceType: serviceType, continuation: continuation).start(timeout: timeout)
        }
        return try SyncWire.openResponse(payload, key: key, nonce: request.nonce)
    }
}

/// One browse, connect, send, receive. All state is touched on `queue`.
private final class Exchange {
    private let queue = DispatchQueue(label: "vault.sync.client")
    private let sealed: Data
    private let browser: NWBrowser
    private var connection: NWConnection?
    private var continuation: CheckedContinuation<Data, Error>?
    private var browseError: SyncError = .macNotFound
    private var connectError: SyncError = .noReply

    init(sealed: Data, serviceType: String, continuation: CheckedContinuation<Data, Error>) {
        self.sealed = sealed
        self.continuation = continuation
        browser = NWBrowser(for: .bonjour(type: serviceType, domain: "local."), using: Self.parameters())
    }

    private static func parameters() -> NWParameters {
        let p = NWParameters.tcp
        p.includePeerToPeer = false
        p.prohibitedInterfaceTypes = [.cellular]
        return p
    }

    func start(timeout: TimeInterval) {
        browser.stateUpdateHandler = { [self] state in
            if case .waiting(let error) = state { browseError = Self.browseFailure(error) }
            if case .failed(let error) = state { finish(.failure(Self.browseFailure(error))) }
        }
        browser.browseResultsChangedHandler = { [self] results, _ in
            guard connection == nil, let first = results.first else { return }
            connect(first.endpoint)
        }
        browser.start(queue: queue)
        queue.asyncAfter(deadline: .now() + timeout) { [self] in
            finish(.failure(connection == nil ? browseError : connectError))
        }
    }

    private static func browseFailure(_ error: NWError) -> SyncError {
        if case .dns(let code) = error, code == -65570 { return .localNetworkDenied } // kDNSServiceErr_PolicyDenied
        return .macNotFound
    }

    private func connect(_ endpoint: NWEndpoint) {
        let c = NWConnection(to: endpoint, using: Self.parameters())
        connection = c
        c.stateUpdateHandler = { [self] state in
            switch state {
            case .ready: send(on: c)
            case .waiting(let error): connectError = .cantConnect(error.localizedDescription)
            case .failed(let error): finish(.failure(SyncError.cantConnect(error.localizedDescription)))
            default: break
            }
        }
        c.start(queue: queue)
    }

    private func send(on c: NWConnection) {
        c.send(content: SyncWire.frame(sealed), completion: .contentProcessed { [self] error in
            if error != nil { return finish(.failure(SyncError.noReply)) }
            FrameReader.read(from: c, limit: SyncWire.maxFrame) { [self] payload in
                finish(payload.map { .success($0) } ?? .failure(SyncError.noReply))
            }
        })
    }

    private func finish(_ result: Result<Data, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        browser.cancel()
        connection?.cancel()
        continuation.resume(with: result)
    }
}

/// Reads one length-prefixed frame. Calls back with nil on a short read or oversized frame.
public enum FrameReader {
    public static func read(from c: NWConnection, limit: Int, completion: @escaping (Data?) -> Void) {
        c.receive(minimumIncompleteLength: 4, maximumLength: 4) { header, _, _, error in
            guard error == nil, let header, header.count == 4 else { return completion(nil) }
            let length = SyncWire.frameLength(header)
            guard length > 0, length <= limit else { return completion(nil) }
            c.receive(minimumIncompleteLength: length, maximumLength: length) { body, _, _, error in
                completion(error == nil && body?.count == length ? body : nil)
            }
        }
    }
}
