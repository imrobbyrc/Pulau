import Foundation
import Network

@MainActor
final class PiBridgeServer {
    private static let protocolVersion = 1
    private static let maximumReadSize = 16 * 1024
    private static let maximumPeers = 16
    private static let handshakeTimeout: Duration = .seconds(10)
    private static let maximumPendingRequests = 3
    private static let maximumRememberedRequestIds = 8

    private let endpointDirectory: URL
    private let descriptorURL: URL
    private let token = UUID().uuidString + UUID().uuidString
    private var listener: NWListener?
    private var peers: [ObjectIdentifier: Peer] = [:]
    private var clients: [String: Peer] = [:]

    private(set) var state: PiBridgeState = .starting {
        didSet { onStateChange?(state) }
    }
    var onStateChange: ((PiBridgeState) -> Void)?
    var onSessionConnected: ((PiSessionSnapshot) -> Void)?
    var onSessionDisconnected: ((String) -> Void)?
    var onMessage: ((PiBridgeMessage) -> Void)?

    init(endpointDirectory: URL? = nil) {
        let directory = endpointDirectory ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Pulau", isDirectory: true)
        self.endpointDirectory = directory
        descriptorURL = directory.appendingPathComponent("pi-bridge.json")
    }

    isolated deinit {
        listener?.cancel()
        listener = nil
        for peer in peers.values {
            peer.handshakeTimeoutTask?.cancel()
            peer.handshakeTimeoutTask = nil
            peer.connection.cancel()
        }
        peers.removeAll()
        clients.removeAll()
        removeDescriptorIfOwned()
    }

    func start() {
        guard listener == nil else { return }
        do {
            try prepareEndpointDirectory()
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
            let listener = try NWListener(using: parameters)
            self.listener = listener
            listener.stateUpdateHandler = { [weak self] listenerState in
                Task { @MainActor [weak self] in
                    self?.handle(listenerState)
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor [weak self] in
                    self?.accept(connection)
                }
            }
            listener.start(queue: .main)
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        for peer in peers.values {
            peer.handshakeTimeoutTask?.cancel()
            peer.handshakeTimeoutTask = nil
            peer.connection.cancel()
        }
        peers.removeAll()
        clients.removeAll()
        removeDescriptorIfOwned()
        state = .stopped
    }

    @discardableResult
    func send(_ message: PiBridgeMessage, to sessionId: String, completion: (@MainActor @Sendable (Bool) -> Void)? = nil) -> Bool {
        guard let peer = clients[sessionId], peer.authenticated else { return false }
        send(message, to: peer, completion: completion)
        return true
    }

    private func prepareEndpointDirectory() throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: endpointDirectory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: endpointDirectory.path)
    }

    private func handle(_ listenerState: NWListener.State) {
        switch listenerState {
        case .ready:
            guard let port = listener?.port else {
                state = .failed("Listener did not provide a port")
                listener?.cancel()
                listener = nil
                removeDescriptorIfOwned()
                return
            }
            do {
                let endpoint = PiBridgeEndpoint(host: "127.0.0.1", port: port.rawValue, token: token)
                let data = try JSONEncoder().encode(endpoint)
                try data.write(to: descriptorURL, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: descriptorURL.path)
                state = .listening
            } catch {
                state = .failed(error.localizedDescription)
                listener?.cancel()
                listener = nil
                removeDescriptorIfOwned()
            }
        case let .failed(error):
            state = .failed(error.localizedDescription)
            listener?.cancel()
            listener = nil
            removeDescriptorIfOwned()
        case .cancelled:
            if state != .stopped { state = .stopped }
        default:
            state = .starting
        }
    }

    private func accept(_ connection: NWConnection) {
        guard peers.count < Self.maximumPeers else {
            connection.cancel()
            return
        }
        let peer = Peer(connection: connection)
        peers[ObjectIdentifier(connection)] = peer
        peer.handshakeTimeoutTask = Task { @MainActor [weak self, weak peer] in
            do {
                try await Task.sleep(for: Self.handshakeTimeout)
            } catch {
                return
            }
            guard !Task.isCancelled, let self, let peer,
                  !peer.authenticated, !peer.disconnected else { return }
            self.disconnect(peer)
        }
        connection.stateUpdateHandler = { [weak self, weak peer] connectionState in
            Task { @MainActor [weak self, weak peer] in
                guard let self, let peer else { return }
                self.handle(connectionState, from: peer)
            }
        }
        connection.start(queue: .main)
        receive(from: peer)
    }

    private func handle(_ connectionState: NWConnection.State, from peer: Peer) {
        switch connectionState {
        case .failed, .cancelled:
            disconnect(peer)
        default:
            break
        }
    }

    private func receive(from peer: Peer) {
        guard !peer.disconnected else { return }
        peer.connection.receive(
            minimumIncompleteLength: 1,
            maximumLength: Self.maximumReadSize
        ) { [weak self, weak peer] data, _, isComplete, error in
            Task { @MainActor [weak self, weak peer] in
                guard let self, let peer, !peer.disconnected else { return }
                do {
                    if let data {
                        for frame in try peer.decoder.append(data) {
                            guard !peer.disconnected else { break }
                            let message = try JSONDecoder.piBridge.decode(PiBridgeMessage.self, from: frame)
                            try self.handle(message, from: peer)
                        }
                    }
                    if isComplete || error != nil {
                        self.disconnect(peer)
                    } else {
                        self.receive(from: peer)
                    }
                } catch {
                    self.disconnect(peer)
                }
            }
        }
    }

    private func handle(_ message: PiBridgeMessage, from peer: Peer) throws {
        guard peer.authenticated else {
            guard message.type == "hello",
                  Self.hasOnlyFields(message, allowed: ["protocolVersion", "token", "session"]),
                  message.protocolVersion == Self.protocolVersion,
                  message.token == token,
                  let session = message.session,
                  Self.isValid(session) else {
                throw BridgeError.invalidMessage
            }
            if let oldPeer = clients[session.id], oldPeer !== peer {
                oldPeer.superseded = true
                oldPeer.handshakeTimeoutTask?.cancel()
                oldPeer.handshakeTimeoutTask = nil
                peers.removeValue(forKey: ObjectIdentifier(oldPeer.connection))
                oldPeer.connection.cancel()
            }
            peer.handshakeTimeoutTask?.cancel()
            peer.handshakeTimeoutTask = nil
            peer.sessionId = session.id
            peer.authenticated = true
            clients[session.id] = peer
            state = .connected
            send(PiBridgeMessage(type: "welcome", protocolVersion: Self.protocolVersion), to: peer)
            onSessionConnected?(session)
            return
        }

        guard message.type != "hello", !peer.disconnected, !peer.superseded,
              let sessionId = peer.sessionId, clients[sessionId] === peer else {
            throw BridgeError.invalidMessage
        }
        switch message.type {
        case "snapshot":
            guard Self.hasOnlyFields(message, allowed: [
                "session", "status", "requests", "acknowledgedRequestIds", "withdrawnRequestIds"
            ]),
                  message.session.map(Self.isValid) == true,
                  message.session?.id == sessionId,
                  ["idle", "working", "blocked", "done", "error"].contains(message.status ?? ""),
                  (message.requests?.count ?? 0) <= Self.maximumPendingRequests,
                  (message.acknowledgedRequestIds?.count ?? 0) <= Self.maximumRememberedRequestIds,
                  (message.withdrawnRequestIds?.count ?? 0) <= Self.maximumRememberedRequestIds,
                  (message.requests ?? []).allSatisfy({ Self.isValid($0, sessionId: sessionId) }),
                  (message.acknowledgedRequestIds ?? []).allSatisfy(Self.isValidIdentifier),
                  (message.withdrawnRequestIds ?? []).allSatisfy(Self.isValidIdentifier),
                  Set(message.acknowledgedRequestIds ?? []).count == (message.acknowledgedRequestIds ?? []).count,
                  Set(message.withdrawnRequestIds ?? []).count == (message.withdrawnRequestIds ?? []).count,
                  Set(message.acknowledgedRequestIds ?? []).isDisjoint(with: Set(message.withdrawnRequestIds ?? [])),
                  Set((message.requests ?? []).map(\.id)).count == (message.requests ?? []).count,
                  Set((message.requests ?? []).map(\.id)).isDisjoint(with: Set(message.acknowledgedRequestIds ?? [])),
                  Set((message.requests ?? []).map(\.id)).isDisjoint(with: Set(message.withdrawnRequestIds ?? [])) else {
                throw BridgeError.invalidMessage
            }
            peer.requestIds = Set((message.requests ?? []).map(\.id))
        case "request":
            guard Self.hasOnlyFields(message, allowed: ["request"]),
                  let request = message.request, Self.isValid(request, sessionId: sessionId) else {
                throw BridgeError.invalidMessage
            }
            guard clients[sessionId]?.requestIds.contains(request.id) != true else { return }
            guard (clients[sessionId]?.requestIds.count ?? 0) < Self.maximumPendingRequests else {
                throw BridgeError.invalidMessage
            }
            clients[sessionId]?.requestIds.insert(request.id)
        case "status":
            guard Self.hasOnlyFields(message, allowed: ["sessionId", "status"]),
                  message.sessionId == sessionId,
                  ["idle", "working", "blocked", "done", "error"].contains(message.status ?? "") else {
                throw BridgeError.invalidMessage
            }
        case "response_ack", "withdraw":
            let allowedFields: Set<String> = message.type == "response_ack" ? ["requestId"] : ["requestId", "reason"]
            guard Self.hasOnlyFields(message, allowed: allowedFields),
                  Self.isValidIdentifier(message.requestId),
                  clients[sessionId]?.requestIds.contains(message.requestId ?? "") == true else {
                throw BridgeError.invalidMessage
            }
            if let requestId = message.requestId {
                clients[sessionId]?.requestIds.remove(requestId)
            }
        case "stop_ack":
            guard Self.hasOnlyFields(message, allowed: ["sessionId", "commandId", "success"]),
                  message.sessionId == sessionId, Self.isValidIdentifier(message.commandId),
                  message.success != nil else {
                throw BridgeError.invalidMessage
            }
        case "session_end":
            guard Self.hasOnlyFields(message, allowed: ["sessionId"]), message.sessionId == sessionId else {
                throw BridgeError.invalidMessage
            }
        default:
            throw BridgeError.invalidMessage
        }
        var deliveredMessage = message
        if message.type == "response_ack" || message.type == "withdraw" {
            deliveredMessage.sessionId = sessionId
        }
        onMessage?(deliveredMessage)
        if message.type == "session_end" { disconnect(peer) }
    }

    private func send(_ message: PiBridgeMessage, to peer: Peer, completion: (@MainActor @Sendable (Bool) -> Void)? = nil) {
        do {
            var data = try JSONEncoder.piBridge.encode(message)
            data.append(0x0A)
            guard data.count <= 64 * 1024 else {
                completion?(false)
                return
            }
            peer.connection.send(content: data, completion: .contentProcessed { error in
                let succeeded = error == nil
                Task { @MainActor in completion?(succeeded) }
            })
        } catch {
            completion?(false)
        }
    }

    private func disconnect(_ peer: Peer) {
        guard !peer.disconnected else { return }
        peer.disconnected = true
        peer.handshakeTimeoutTask?.cancel()
        peer.handshakeTimeoutTask = nil
        peer.connection.cancel()
        peers.removeValue(forKey: ObjectIdentifier(peer.connection))
        guard !peer.superseded, let sessionId = peer.sessionId,
              clients[sessionId] === peer else { return }
        clients.removeValue(forKey: sessionId)
        onSessionDisconnected?(sessionId)
        if clients.isEmpty, state == .connected { state = .listening }
    }

    private func removeDescriptorIfOwned() {
        guard let data = try? Data(contentsOf: descriptorURL),
              let endpoint = try? JSONDecoder().decode(PiBridgeEndpoint.self, from: data),
              endpoint.token == token else { return }
        try? FileManager.default.removeItem(at: descriptorURL)
    }

    private static func hasOnlyFields(_ message: PiBridgeMessage, allowed: Set<String>) -> Bool {
        let fields: [(String, Bool)] = [
            ("protocolVersion", message.protocolVersion != nil),
            ("token", message.token != nil),
            ("session", message.session != nil),
            ("requests", message.requests != nil),
            ("acknowledgedRequestIds", message.acknowledgedRequestIds != nil),
            ("withdrawnRequestIds", message.withdrawnRequestIds != nil),
            ("request", message.request != nil),
            ("requestId", message.requestId != nil),
            ("sessionId", message.sessionId != nil),
            ("status", message.status != nil),
            ("answers", message.answers != nil),
            ("approved", message.approved != nil),
            ("commandId", message.commandId != nil),
            ("reason", message.reason != nil),
            ("success", message.success != nil),
            ("value", message.value != nil),
            ("item", message.item != nil),
            ("itemID", message.itemID != nil),
            ("field", message.field != nil),
        ]
        return fields.allSatisfy { !$0.1 || allowed.contains($0.0) }
    }

    private static func isValid(_ session: PiSessionSnapshot) -> Bool {
        isValidIdentifier(session.id) && isNonEmptyText(session.name, maximum: 200)
            && (session.workingDirectory.map { isValidText($0, maximum: 1_024) } ?? true)
            && [session.rexSessionId, session.rexWindowId, session.rexBlockId]
                .allSatisfy { $0.map { isValidText($0, maximum: 200) } ?? true }
    }

    private static func isValid(_ request: PiRequestPayload, sessionId: String) -> Bool {
        guard isValidIdentifier(request.id), request.sessionId == sessionId,
              isNonEmptyText(request.title, maximum: 200),
              request.context.map({ isValidText($0, maximum: 2_000) }) ?? true,
              request.questions.count <= 8,
              Set(request.questions.map(\.id)).count == request.questions.count,
              request.questions.allSatisfy({ question in
                  isValidIdentifier(question.id) && isNonEmptyText(question.prompt, maximum: 1_000)
                      && question.options.count <= 12
                      && question.options.allSatisfy { isNonEmptyText($0, maximum: 200) }
                      && Set(question.options).count == question.options.count
                      && ((question.kind == .choice || question.kind == .multiSelect) ? !question.options.isEmpty : question.options.isEmpty)
              }) else { return false }
        if request.kind == .approval {
            return isNonEmptyText(request.toolName ?? "", maximum: 100)
                && isValidText(request.toolInput ?? "", maximum: 4_000)
                && request.questions.isEmpty
        }
        if request.kind == .credential {
            return isNonEmptyText(request.credentialQuery ?? "", maximum: 200)
                && (request.credentialField.map { ["password", "username", "totp", "uri"].contains($0) } ?? true)
                && request.questions.isEmpty
                && request.toolName == nil && request.toolInput == nil
        }
        return !request.questions.isEmpty && request.toolName == nil && request.toolInput == nil
    }

    private static func isValidIdentifier(_ value: String?) -> Bool {
        guard let value, !value.isEmpty else { return false }
        return isValidText(value, maximum: 200)
    }

    private static func isNonEmptyText(_ value: String, maximum: Int) -> Bool {
        isValidText(value, maximum: maximum) && !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func isValidText(_ value: String, maximum: Int) -> Bool {
        value.utf8.count <= maximum && !value.contains("\0")
    }

    @MainActor
    private final class Peer {
        let connection: NWConnection
        var decoder = PiJSONLineDecoder()
        var sessionId: String?
        var authenticated = false
        var disconnected = false
        var superseded = false
        var requestIds: Set<String> = []
        var handshakeTimeoutTask: Task<Void, Never>?

        init(connection: NWConnection) { self.connection = connection }
    }

    private enum BridgeError: Error {
        case invalidMessage
    }
}

private extension JSONEncoder {
    static var piBridge: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return encoder
    }
}

private extension JSONDecoder {
    static var piBridge: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }
}
