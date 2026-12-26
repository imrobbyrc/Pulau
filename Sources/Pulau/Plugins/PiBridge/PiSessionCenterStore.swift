import AppKit
import Combine
import Foundation

@MainActor
final class PiSessionCenterStore: ObservableObject {
    @Published private(set) var sessions: [PiSession] = []
    @Published private(set) var requests: [PiAgentRequest] = []
    @Published private(set) var activeRequest: PiAgentRequest?
    /// Live pending requests in oldest-first order. Used by the compact split
    /// state and by tests that verify queueing without driving the bridge.
    @Published private(set) var pendingRequests: [PiAgentRequest] = []
    @Published private(set) var bridgeState: PiBridgeState = .starting
    @Published private(set) var rexOpenError: String?

    private let bridge: PiBridgeServer
    let vault: BitwardenVaultStore?
    private let requestHistoryLimit = 100
    private let maximumDisconnectedSessions: Int
    private let disconnectedSessionGraceSeconds: TimeInterval
    private var stopCommandIds: [String: String] = [:]
    private var disconnectCleanupTasks: [String: Task<Void, Never>] = [:]
    private var terminationObserver: NSObjectProtocol?
    /// Resolves the secret for an approved credential request. Production
    /// reads from the Bitwarden vault; tests inject their own resolver.
    var credentialValueResolver: ((_ itemID: String, _ field: BitwardenVaultStore.Field) -> (name: String, value: String)?)?

    init(
        endpointDirectory: URL? = nil,
        maximumDisconnectedSessions: Int = 20,
        disconnectedSessionGraceSeconds: TimeInterval = 15 * 60,
        vault: BitwardenVaultStore? = nil
    ) {
        self.maximumDisconnectedSessions = max(1, maximumDisconnectedSessions)
        self.disconnectedSessionGraceSeconds = max(0, disconnectedSessionGraceSeconds)
        bridge = PiBridgeServer(endpointDirectory: endpointDirectory)
        self.vault = vault
        if let vault {
            credentialValueResolver = { [weak vault] itemID, field in
                guard let vault, let item = vault.items.first(where: { $0.id == itemID }) else { return nil }
                guard let value = vault.value(for: field, of: item), !value.isEmpty else { return nil }
                return (name: item.name, value: value)
            }
        }
        bridge.onStateChange = { [weak self] in self?.bridgeState = $0 }
        bridge.onSessionConnected = { [weak self] in self?.connect($0) }
        bridge.onSessionDisconnected = { [weak self] in self?.disconnect($0) }
        bridge.onMessage = { [weak self] in self?.receive($0) }
        bridge.start()
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak bridge] _ in
            MainActor.assumeIsolated { bridge?.stop() }
        }
        refreshDerivedState()
    }

    isolated deinit {
        if let terminationObserver {
            NotificationCenter.default.removeObserver(terminationObserver)
        }
        for task in disconnectCleanupTasks.values {
            task.cancel()
        }
        disconnectCleanupTasks.removeAll()
        bridge.onStateChange = nil
        bridge.onSessionConnected = nil
        bridge.onSessionDisconnected = nil
        bridge.onMessage = nil
        bridge.stop()
    }

    var launchCommand: String? {
        guard let url = Bundle.module.url(
            forResource: "pulau-bridge",
            withExtension: "ts",
            subdirectory: "PiBridge"
        ) else { return nil }
        let escapedPath = url.path.replacingOccurrences(of: "'", with: "'\\''")
        return "pi -e '\(escapedPath)'"
    }

    func sessionName(for sessionId: String) -> String {
        sessions.first(where: { $0.id == sessionId })?.name ?? "Pi session"
    }

    func isSessionConnected(_ sessionId: String) -> Bool {
        sessions.first(where: { $0.id == sessionId })?.connected == true
    }

    func canRespond(to request: PiAgentRequest) -> Bool {
        guard request.state == .pending, isSessionConnected(request.sessionId) else { return false }
        if request.kind == .approval { return true }
        if request.kind == .credential { return false }
        return request.questions.allSatisfy { question in
            let values = request.answers[question.id] ?? []
            guard values.count <= (question.kind == .multiSelect ? 12 : 1),
                  values.allSatisfy({ value in question.kind == .text
                      ? value.utf8.count <= 2_000
                      : question.options.contains(value) }),
                  Set(values).count == values.count else { return false }
            let hasRequiredAnswer = question.kind == .text
                ? values.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                : !values.isEmpty
            return !question.required || hasRequiredAnswer
        }
    }

    func answer(for requestId: String, questionId: String) -> [String] {
        guard let index = requestIndex(requestId) else { return [] }
        return requests[index].answers[questionId] ?? []
    }

    func clearRexOpenError() {
        rexOpenError = nil
    }

    func openInRex(sessionId: String) {
        guard let session = sessions.first(where: { $0.id == sessionId }) else { return }
        rexOpenError = nil
        Task { [weak self] in
            do { try await RexSessionOpener.open(session) }
            catch { self?.rexOpenError = error.localizedDescription }
        }
    }

    func setAnswer(_ values: [String], requestId: String, questionId: String) {
        guard let index = requestIndex(requestId), requests[index].state == .pending,
              let question = requests[index].questions.first(where: { $0.id == questionId }),
              values.count <= (question.kind == .multiSelect ? 12 : 1),
              values.allSatisfy({ value in question.kind == .text
                  ? value.utf8.count <= 2_000
                  : question.options.contains(value) }),
              Set(values).count == values.count else { return }
        requests[index].answers[questionId] = values
        refreshActiveRequest()
    }

    func requery(sessionId: String) {
        guard isSessionConnected(sessionId) else { return }
        _ = bridge.send(PiBridgeMessage(type: "requery", sessionId: sessionId), to: sessionId)
    }

    func submitAnswers(requestId: String) {
        guard let index = requestIndex(requestId), requests[index].state == .pending,
              requests[index].kind == .question else { return }
        let request = requests[index]
        guard canRespond(to: request) else { return }
        requests[index].state = .sending
        refreshActiveRequest()
        let message = PiBridgeMessage(type: "answer", requestId: request.id, answers: request.answers)
        guard bridge.send(message, to: request.sessionId) else {
            requests[index].state = .deliveryUnknown
            refreshActiveRequest()
            return
        }
        markDeliveryUnknownIfUnacknowledged(requestId)
    }

    func decideApproval(requestId: String, approved: Bool) {
        guard let index = requestIndex(requestId), requests[index].state == .pending,
              requests[index].kind == .approval else { return }
        requests[index].approval = approved
        requests[index].state = .sending
        refreshActiveRequest()
        let message = PiBridgeMessage(type: "approval", requestId: requestId, approved: approved)
        guard bridge.send(message, to: requests[index].sessionId) else {
            requests[index].state = .deliveryUnknown
            refreshActiveRequest()
            return
        }
        markDeliveryUnknownIfUnacknowledged(requestId)
    }

    /// Whether the credential request can currently be resolved: a resolver
    /// must exist, and in production the vault must be unlocked and ready.
    /// (Tests inject a resolver without a vault store, which counts as ready.)
    func canResolveCredential(_ request: PiAgentRequest) -> Bool {
        guard request.kind == .credential, request.state == .pending,
              isSessionConnected(request.sessionId), credentialValueResolver != nil else { return false }
        if let vault { return vault.phase == .ready }
        return true
    }

    func submitCredential(requestId: String, itemID: String, field: BitwardenVaultStore.Field) {
        guard let index = requestIndex(requestId), requests[index].state == .pending,
              requests[index].kind == .credential, canResolveCredential(requests[index]) else { return }
        guard let resolution = credentialValueResolver?(itemID, field),
              !resolution.value.isEmpty, resolution.value.utf8.count <= 2_000 else { return }
        requests[index].state = .sending
        refreshActiveRequest()
        let message = PiBridgeMessage(
            type: "credential",
            requestId: requestId,
            approved: true,
            value: resolution.value,
            item: resolution.name,
            itemID: itemID,
            field: field.rawValue
        )
        guard bridge.send(message, to: requests[index].sessionId) else {
            requests[index].state = .deliveryUnknown
            refreshActiveRequest()
            return
        }
        markDeliveryUnknownIfUnacknowledged(requestId)
    }

    func denyCredential(requestId: String) {
        guard let index = requestIndex(requestId), requests[index].state == .pending,
              requests[index].kind == .credential else { return }
        requests[index].state = .sending
        refreshActiveRequest()
        let message = PiBridgeMessage(type: "credential", requestId: requestId, approved: false)
        guard bridge.send(message, to: requests[index].sessionId) else {
            requests[index].state = .deliveryUnknown
            refreshActiveRequest()
            return
        }
        markDeliveryUnknownIfUnacknowledged(requestId)
    }

    func deferRequest(_ requestId: String) {
        guard let index = requestIndex(requestId), requests[index].state == .pending else { return }
        requests[index].isDeferred = true
        if activeRequest?.id == requestId { activeRequest = nil }
        chooseNextRequest()
    }

    func pendingRequestPosition(for requestId: String) -> (index: Int, total: Int)? {
        guard pendingRequests.count > 1,
              let index = pendingRequests.firstIndex(where: { $0.id == requestId }) else {
            return nil
        }
        return (index: index + 1, total: pendingRequests.count)
    }

    func selectPendingRequest(offset: Int) {
        let count = pendingRequests.count
        guard count > 1 else { return }
        let currentIndex = activeRequest
            .flatMap { active in pendingRequests.firstIndex(where: { $0.id == active.id }) } ?? 0
        let targetIndex = ((currentIndex + offset) % count + count) % count
        activeRequest = pendingRequests[targetIndex]
    }

    func requestStop(sessionId: String) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionId }),
              sessions[index].connected,
              ["working", "blocked"].contains(sessions[index].status),
              !sessions[index].stopPending else { return }
        let commandId = UUID().uuidString
        sessions[index].stopPending = true
        sessions[index].stopError = nil
        stopCommandIds[sessionId] = commandId
        let message = PiBridgeMessage(type: "stop", sessionId: sessionId, commandId: commandId)
        guard bridge.send(message, to: sessionId) else {
            sessions[index].stopPending = false
            sessions[index].stopError = "Could not send stop request to Pi."
            stopCommandIds.removeValue(forKey: sessionId)
            return
        }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard let self, self.stopCommandIds[sessionId] == commandId,
                  let index = self.sessions.firstIndex(where: { $0.id == sessionId }) else { return }
            self.sessions[index].stopPending = false
            self.sessions[index].stopError = "Pi did not confirm the stop request."
            self.stopCommandIds.removeValue(forKey: sessionId)
        }
    }

    private func connect(_ snapshot: PiSessionSnapshot) {
        disconnectCleanupTasks.removeValue(forKey: snapshot.id)?.cancel()
        if let index = sessions.firstIndex(where: { $0.id == snapshot.id }) {
            sessions[index].name = snapshot.name
            sessions[index].workingDirectory = snapshot.workingDirectory
            sessions[index].rexSessionId = snapshot.rexSessionId
            sessions[index].rexWindowId = snapshot.rexWindowId
            sessions[index].rexBlockId = snapshot.rexBlockId
            sessions[index].connected = true
            sessions[index].disconnectedAt = nil
        } else {
            sessions.append(PiSession(
                id: snapshot.id,
                name: snapshot.name,
                workingDirectory: snapshot.workingDirectory,
                rexSessionId: snapshot.rexSessionId,
                rexWindowId: snapshot.rexWindowId,
                rexBlockId: snapshot.rexBlockId,
                status: "idle",
                connected: true
            ))
        }
        refreshDerivedState()
    }

    private func disconnect(_ sessionId: String) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionId }) else { return }
        let wasConnected = sessions[index].connected
        sessions[index].connected = false
        if sessions[index].stopPending {
            sessions[index].stopError = "Pi disconnected before confirming the stop request."
        }
        sessions[index].stopPending = false
        stopCommandIds.removeValue(forKey: sessionId)
        if sessions[index].status != "idle" { sessions[index].status = "unknown" }
        if wasConnected || sessions[index].disconnectedAt == nil {
            sessions[index].disconnectedAt = Date()
            scheduleDisconnectedSessionCleanup(for: sessionId)
        }
        pruneDisconnectedSessions()
        refreshDerivedState()
    }

    private func scheduleDisconnectedSessionCleanup(for sessionId: String) {
        disconnectCleanupTasks[sessionId]?.cancel()
        let grace = disconnectedSessionGraceSeconds
        disconnectCleanupTasks[sessionId] = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(grace)) } catch { return }
            guard !Task.isCancelled, let self,
                  let index = self.sessions.firstIndex(where: { $0.id == sessionId }),
                  !self.sessions[index].connected else { return }
            self.removeDisconnectedSession(sessionId)
        }
    }

    /// Keeps disconnected session records bounded. Older sessions and their
    /// undelivered requests are retired first so long-running use does not
    /// accumulate stale Pi state indefinitely.
    private func pruneDisconnectedSessions() {
        let disconnected = sessions.filter { !$0.connected }
        let excess = disconnected.count - maximumDisconnectedSessions
        guard excess > 0 else { return }
        let evicted = disconnected
            .sorted { ($0.disconnectedAt ?? .distantPast) < ($1.disconnectedAt ?? .distantPast) }
            .prefix(excess)
            .map(\.id)
        for sessionId in evicted {
            removeDisconnectedSession(sessionId)
        }
    }

    private func removeDisconnectedSession(_ sessionId: String) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionId }) else { return }
        disconnectCleanupTasks.removeValue(forKey: sessionId)?.cancel()
        sessions.remove(at: index)
        stopCommandIds.removeValue(forKey: sessionId)
        for requestIndex in requests.indices where requests[requestIndex].sessionId == sessionId {
            switch requests[requestIndex].state {
            case .answered, .withdrawn:
                break
            case .pending, .sending, .deliveryUnknown:
                requests[requestIndex].state = .withdrawn("Session disconnected")
                requests[requestIndex].isDeferred = false
                if activeRequest?.id == requests[requestIndex].id { activeRequest = nil }
            }
        }
        pruneRequestHistory()
        chooseNextRequest()
    }

    private func receive(_ message: PiBridgeMessage) {
        switch message.type {
        case "snapshot":
            guard let snapshot = message.session else { return }
            connect(snapshot)
            if let status = message.status { updateStatus(status, sessionId: snapshot.id) }
            let liveIds = Set((message.requests ?? []).map(\.id))
            let answeredIds = Set(message.acknowledgedRequestIds ?? [])
            let withdrawnIds = Set(message.withdrawnRequestIds ?? [])
            for id in answeredIds { markAnswered(id, sessionId: snapshot.id) }
            for id in withdrawnIds { markWithdrawn(id, sessionId: snapshot.id, reason: nil) }
            for index in requests.indices where requests[index].sessionId == snapshot.id
                && !liveIds.contains(requests[index].id)
                && !answeredIds.contains(requests[index].id)
                && !withdrawnIds.contains(requests[index].id)
                && (requests[index].state == .pending || requests[index].state == .sending) {
                requests[index].state = .deliveryUnknown
            }
            for request in message.requests ?? [] { upsert(request, fromSnapshot: true) }
            chooseNextRequest()
        case "request":
            if let request = message.request { upsert(request) }
        case "status":
            if let status = message.status, let sessionId = message.sessionId { updateStatus(status, sessionId: sessionId) }
        case "response_ack":
            if let requestId = message.requestId, let sessionId = message.sessionId {
                markAnswered(requestId, sessionId: sessionId)
            }
        case "withdraw":
            if let requestId = message.requestId, let sessionId = message.sessionId {
                markWithdrawn(requestId, sessionId: sessionId, reason: message.reason)
            }
        case "stop_ack":
            guard let sessionId = message.sessionId,
                  let commandId = message.commandId,
                  stopCommandIds[sessionId] == commandId,
                  let index = sessions.firstIndex(where: { $0.id == sessionId }) else { return }
            stopCommandIds.removeValue(forKey: sessionId)
            sessions[index].stopPending = false
            if message.success == true {
                sessions[index].stopError = nil
                sessions[index].status = "stopping"
            } else {
                sessions[index].stopError = message.reason ?? "Pi could not stop this operation."
            }
        case "session_end":
            if let sessionId = message.sessionId { disconnect(sessionId) }
        default:
            break
        }
    }

    private func upsert(_ payload: PiRequestPayload, fromSnapshot: Bool = false) {
        guard let index = requestIndex(payload.id) else {
            requests.append(PiAgentRequest(payload: payload))
            pruneRequestHistory()
            chooseNextRequest()
            return
        }
        guard requests[index].sessionId == payload.sessionId else { return }
        let old = requests[index]
        var updated = PiAgentRequest(payload: payload)
        updated.state = fromSnapshot && (old.state == .deliveryUnknown || old.state == .sending) ? .pending : old.state
        updated.isDeferred = old.isDeferred
        updated.answers = old.answers
        updated.approval = old.approval
        requests[index] = updated
        chooseNextRequest()
    }

    private func markAnswered(_ requestId: String, sessionId: String) {
        guard let index = requestIndex(requestId), requests[index].sessionId == sessionId else { return }
        requests[index].state = .answered
        requests[index].isDeferred = false
        if activeRequest?.id == requestId { activeRequest = nil }
        pruneRequestHistory()
        chooseNextRequest()
    }

    private func markWithdrawn(_ requestId: String, sessionId: String, reason: String?) {
        guard let index = requestIndex(requestId), requests[index].sessionId == sessionId else { return }
        requests[index].state = .withdrawn(reason)
        requests[index].isDeferred = false
        if activeRequest?.id == requestId { activeRequest = nil }
        pruneRequestHistory()
        chooseNextRequest()
    }

    private func pruneRequestHistory() {
        let excess = requests.count - requestHistoryLimit
        guard excess > 0 else { return }
        let terminal = requests.indices.filter { index in
            switch requests[index].state {
            case .answered, .withdrawn: true
            case .pending, .sending, .deliveryUnknown: false
            }
        }.sorted { requests[$0].createdAt < requests[$1].createdAt }
        for index in terminal.prefix(excess).sorted(by: >) { requests.remove(at: index) }
    }

    private func updateStatus(_ status: String, sessionId: String) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionId }) else { return }
        sessions[index].status = status
        if status != "working" && status != "blocked" { sessions[index].stopError = nil }
        refreshDerivedState()
    }

    private func markDeliveryUnknownIfUnacknowledged(_ requestId: String) {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard let self, let index = self.requestIndex(requestId), self.requests[index].state == .sending else { return }
            self.requests[index].state = .deliveryUnknown
            self.refreshActiveRequest()
        }
    }

    private func requestIndex(_ id: String) -> Int? {
        requests.firstIndex(where: { $0.id == id })
    }

    private func chooseNextRequest() {
        refreshDerivedState()
        if let activeRequest,
           let index = requestIndex(activeRequest.id),
           !requests[index].isDeferred,
           requests[index].state == .pending || requests[index].state == .sending || requests[index].state == .deliveryUnknown {
            refreshActiveRequest()
            return
        }
        activeRequest = pendingRequests.first
        refreshDerivedState()
    }

    private func refreshActiveRequest() {
        guard let id = activeRequest?.id, let index = requestIndex(id) else { return }
        activeRequest = requests[index]
        refreshDerivedState()
    }

    /// Publishes the notch-facing projections of request/session state. Called
    /// after every mutation that can affect pending requests or working jobs.
    private func refreshDerivedState() {
        pendingRequests = requests
            .filter { !$0.isDeferred && ($0.state == .pending || $0.state == .sending || $0.state == .deliveryUnknown) }
            .sorted { $0.createdAt < $1.createdAt }
    }
}
