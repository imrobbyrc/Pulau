import Foundation
import Network
import XCTest
@testable import Pulau

@MainActor
final class PiSessionCenterStoreTests: XCTestCase {
    private struct TimeoutError: Error {}

    func testDisconnectedSessionsAndRequestsStayBounded() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PiSessionCenterStore(
            endpointDirectory: directory,
            maximumDisconnectedSessions: 2,
            disconnectedSessionGraceSeconds: 60
        )
        let endpoint = try await waitForEndpoint(in: directory)

        for index in 0..<4 {
            let session = sessionSnapshot(index: index)
            let connection = try await openClient(to: endpoint, session: session)
            let request = pendingRequest(index: index, sessionId: session.id)
            try await send(PiBridgeMessage(
                type: "snapshot",
                session: session,
                requests: [request],
                acknowledgedRequestIds: [],
                withdrawnRequestIds: [],
                status: "blocked"
            ), on: connection)
            try await waitUntil { store.sessions.contains { $0.id == session.id && $0.connected } }
            connection.cancel()
            try await waitUntil {
                store.sessions.first(where: { $0.id == session.id })?.connected == false
                    || !store.sessions.contains(where: { $0.id == session.id })
            }
        }

        let remainingIds = Set(store.sessions.map(\.id))
        XCTAssertEqual(remainingIds, Set([sessionSnapshot(index: 2).id, sessionSnapshot(index: 3).id]))
        XCTAssertEqual(store.sessions.filter { !$0.connected }.count, 2)

        for index in 0..<2 {
            let requests = store.requests.filter { $0.sessionId == sessionSnapshot(index: index).id }
            XCTAssertFalse(requests.isEmpty)
            for request in requests {
                if case .withdrawn = request.state {} else {
                    XCTFail("Expected evicted session request to be withdrawn, got \(request.state)")
                }
            }
        }
        XCTAssertEqual(
            Set(store.pendingRequests.map(\.sessionId)),
            Set([sessionSnapshot(index: 2).id, sessionSnapshot(index: 3).id])
        )
        XCTAssertFalse(store.pendingRequests.contains { $0.sessionId == sessionSnapshot(index: 0).id })
        XCTAssertFalse(store.pendingRequests.contains { $0.sessionId == sessionSnapshot(index: 1).id })
    }

    func testDisconnectedSessionExpiresAfterGracePeriod() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PiSessionCenterStore(
            endpointDirectory: directory,
            maximumDisconnectedSessions: 20,
            disconnectedSessionGraceSeconds: 0.1
        )
        let endpoint = try await waitForEndpoint(in: directory)
        let session = sessionSnapshot(index: 0)
        let connection = try await openClient(to: endpoint, session: session)
        let request = pendingRequest(index: 0, sessionId: session.id)
        try await send(PiBridgeMessage(
            type: "snapshot",
            session: session,
            requests: [request],
            acknowledgedRequestIds: [],
            withdrawnRequestIds: [],
            status: "blocked"
        ), on: connection)
        try await waitUntil { store.sessions.contains { $0.id == session.id && $0.connected } }
        connection.cancel()

        try await waitUntil { store.sessions.isEmpty }
        XCTAssertTrue(store.requests.allSatisfy {
            if case .withdrawn = $0.state { return true }
            return false
        })
        XCTAssertTrue(store.pendingRequests.isEmpty)
        XCTAssertNil(store.activeRequest)
    }

    private func sessionSnapshot(index: Int) -> PiSessionSnapshot {
        PiSessionSnapshot(
            id: "stale-session-\(index)",
            name: "Stale \(index)",
            workingDirectory: nil,
            rexSessionId: nil,
            rexWindowId: nil,
            rexBlockId: nil
        )
    }

    private func pendingRequest(index: Int, sessionId: String, createdAt: Date = Date()) -> PiRequestPayload {
        PiRequestPayload(
            id: "request-\(index)",
            sessionId: sessionId,
            kind: .question,
            title: "Question \(index)",
            context: nil,
            questions: [
                PiQuestion(
                    id: "q0",
                    prompt: "Pick one",
                    kind: .choice,
                    options: ["A", "B"],
                    required: true
                )
            ],
            toolName: nil,
            toolInput: nil,
            createdAt: createdAt
        )
    }

    private func waitForEndpoint(in directory: URL) async throws -> PiBridgeEndpoint {
        let descriptorURL = directory.appendingPathComponent("pi-bridge.json")
        var endpoint: PiBridgeEndpoint?
        let deadline = Date().addingTimeInterval(3)
        while endpoint == nil && Date() < deadline {
            if let data = try? Data(contentsOf: descriptorURL) {
                endpoint = try? JSONDecoder().decode(PiBridgeEndpoint.self, from: data)
            }
            if endpoint == nil { try await Task.sleep(for: .milliseconds(10)) }
        }
        return try XCTUnwrap(endpoint)
    }

    private func openClient(
        to endpoint: PiBridgeEndpoint,
        session: PiSessionSnapshot
    ) async throws -> NWConnection {
        let port = try XCTUnwrap(NWEndpoint.Port(rawValue: endpoint.port))
        let connection = NWConnection(
            to: .hostPort(host: .ipv4(.loopback), port: port),
            using: .tcp
        )
        connection.start(queue: .main)
        try await waitUntil {
            switch connection.state {
            case .ready: return true
            case .failed(let error): XCTFail("Connection failed: \(error)"); return true
            default: return false
            }
        }
        try await send(PiBridgeMessage(
            type: "hello",
            protocolVersion: 1,
            token: endpoint.token,
            session: session
        ), on: connection)
        let welcome = try await receiveMessage(from: connection)
        XCTAssertEqual(welcome.type, "welcome")
        return connection
    }

    private func send(_ message: PiBridgeMessage, on connection: NWConnection) async throws {
        var data = try JSONEncoder().encode(message)
        data.append(0x0A)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            })
        }
    }

    private func receiveMessage(from connection: NWConnection) async throws -> PiBridgeMessage {
        var buffer = Data()
        while true {
            let chunk: Data? = try await withCheckedThrowingContinuation { continuation in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, isComplete, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else if let data {
                        continuation.resume(returning: data)
                    } else if isComplete {
                        continuation.resume(throwing: TimeoutError())
                    } else {
                        continuation.resume(returning: nil)
                    }
                }
            }
            if let chunk { buffer.append(chunk) }
            if let newline = buffer.firstIndex(of: 0x0A) {
                let line = Data(buffer[..<newline])
                return try JSONDecoder().decode(PiBridgeMessage.self, from: line)
            }
            if chunk == nil { throw TimeoutError() }
        }
    }

    private func waitUntil(
        timeout: TimeInterval = 3,
        _ condition: @MainActor () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() >= deadline { throw TimeoutError() }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    func testPendingRequestPositionAndSelectionCycling() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PiSessionCenterStore(
            endpointDirectory: directory,
            maximumDisconnectedSessions: 20,
            disconnectedSessionGraceSeconds: 60
        )

        // 0 pending requests: position is nil and cycling is a no-op.
        XCTAssertNil(store.pendingRequestPosition(for: "request-0"))
        store.selectPendingRequest(offset: 1)
        store.selectPendingRequest(offset: -1)
        XCTAssertNil(store.activeRequest)

        let endpoint = try await waitForEndpoint(in: directory)
        let session = sessionSnapshot(index: 0)
        let connection = try await openClient(to: endpoint, session: session)
        defer { connection.cancel() }

        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        let first = pendingRequest(index: 0, sessionId: session.id, createdAt: baseDate)
        try await send(PiBridgeMessage(
            type: "snapshot",
            session: session,
            requests: [first],
            acknowledgedRequestIds: [],
            withdrawnRequestIds: [],
            status: "blocked"
        ), on: connection)
        try await waitUntil { store.pendingRequests.count == 1 }

        // 1 pending request: position is nil and cycling keeps the single request active.
        XCTAssertEqual(store.activeRequest?.id, "request-0")
        XCTAssertNil(store.pendingRequestPosition(for: "request-0"))
        store.selectPendingRequest(offset: 1)
        XCTAssertEqual(store.activeRequest?.id, "request-0")
        store.selectPendingRequest(offset: -1)
        XCTAssertEqual(store.activeRequest?.id, "request-0")

        // Multiple pending requests: 1-based positions and forward/backward wrap-around.
        let second = pendingRequest(index: 1, sessionId: session.id, createdAt: baseDate.addingTimeInterval(1))
        let third = pendingRequest(index: 2, sessionId: session.id, createdAt: baseDate.addingTimeInterval(2))
        try await send(PiBridgeMessage(type: "request", request: second), on: connection)
        try await send(PiBridgeMessage(type: "request", request: third), on: connection)
        try await waitUntil { store.pendingRequests.count == 3 }

        XCTAssertEqual(store.pendingRequests.map(\.id), ["request-0", "request-1", "request-2"])
        XCTAssertEqual(store.activeRequest?.id, "request-0")

        let pos0 = try XCTUnwrap(store.pendingRequestPosition(for: "request-0"))
        XCTAssertEqual(pos0.index, 1)
        XCTAssertEqual(pos0.total, 3)

        let pos1 = try XCTUnwrap(store.pendingRequestPosition(for: "request-1"))
        XCTAssertEqual(pos1.index, 2)
        XCTAssertEqual(pos1.total, 3)

        let pos2 = try XCTUnwrap(store.pendingRequestPosition(for: "request-2"))
        XCTAssertEqual(pos2.index, 3)
        XCTAssertEqual(pos2.total, 3)

        XCTAssertNil(store.pendingRequestPosition(for: "unknown-request"))

        store.selectPendingRequest(offset: 1)
        XCTAssertEqual(store.activeRequest?.id, "request-1")
        store.selectPendingRequest(offset: 1)
        XCTAssertEqual(store.activeRequest?.id, "request-2")
        store.selectPendingRequest(offset: 1)
        XCTAssertEqual(store.activeRequest?.id, "request-0")

        store.selectPendingRequest(offset: -1)
        XCTAssertEqual(store.activeRequest?.id, "request-2")
        store.selectPendingRequest(offset: -1)
        XCTAssertEqual(store.activeRequest?.id, "request-1")
        store.selectPendingRequest(offset: -1)
        XCTAssertEqual(store.activeRequest?.id, "request-0")

        // Cycling must not mutate pending state or defer any request.
        XCTAssertEqual(store.pendingRequests.count, 3)
        XCTAssertTrue(store.requests.allSatisfy { $0.state == .pending && !$0.isDeferred })
    }

    // MARK: - Credential requests

    func testCanRespondReturnsFalseForCredentialRequests() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PiSessionCenterStore(
            endpointDirectory: directory,
            maximumDisconnectedSessions: 20,
            disconnectedSessionGraceSeconds: 60
        )
        store.credentialValueResolver = { _, _ in (name: "GitHub", value: "s3cret") }
        let endpoint = try await waitForEndpoint(in: directory)
        let session = sessionSnapshot(index: 0)
        let connection = try await openClient(to: endpoint, session: session)
        let request = credentialRequest(sessionId: session.id)
        try await send(PiBridgeMessage(
            type: "snapshot",
            session: session,
            requests: [request],
            acknowledgedRequestIds: [],
            withdrawnRequestIds: [],
            status: "blocked"
        ), on: connection)
        try await waitUntil { store.requests.contains { $0.id == request.id } }

        let stored = try XCTUnwrap(store.requests.first(where: { $0.id == request.id }))
        XCTAssertEqual(stored.kind, .credential)
        XCTAssertTrue(store.canResolveCredential(stored))
        XCTAssertFalse(store.canRespond(to: stored))
        connection.cancel()
    }

    func testCredentialRequestRoundTripApproveDenyAndGuards() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PiSessionCenterStore(
            endpointDirectory: directory,
            maximumDisconnectedSessions: 20,
            disconnectedSessionGraceSeconds: 60
        )
        store.credentialValueResolver = { itemID, _ in
            itemID == "item-1" ? (name: "GitHub", value: "s3cret-value") : nil
        }
        let endpoint = try await waitForEndpoint(in: directory)
        let session = sessionSnapshot(index: 0)
        let connection = try await openClient(to: endpoint, session: session)
        let request = credentialRequest(sessionId: session.id)
        try await send(PiBridgeMessage(
            type: "snapshot",
            session: session,
            requests: [request],
            acknowledgedRequestIds: [],
            withdrawnRequestIds: [],
            status: "blocked"
        ), on: connection)
        try await waitUntil { store.requests.contains { $0.id == request.id } }

        let stored = try XCTUnwrap(store.requests.first(where: { $0.id == request.id }))
        XCTAssertEqual(stored.kind, .credential)
        XCTAssertEqual(stored.credentialQuery, "GitHub")
        XCTAssertEqual(stored.credentialField, "password")
        XCTAssertTrue(store.pendingRequests.contains { $0.id == request.id })

        // Without a resolver (vault unavailable) the approval is guarded:
        // nothing is sent and the request stays pending.
        let resolver = store.credentialValueResolver
        store.credentialValueResolver = nil
        store.submitCredential(requestId: request.id, itemID: "item-1", field: .password)
        try await Task.sleep(for: .seconds(0.15))
        XCTAssertEqual(store.requests.first(where: { $0.id == request.id })?.state, .pending)
        store.credentialValueResolver = resolver

        // Deny flows through the bridge; the extension acks it like the real one.
        store.denyCredential(requestId: request.id)
        let denial = try await receiveMessage(from: connection)
        XCTAssertEqual(denial.type, "credential")
        XCTAssertEqual(denial.approved, false)
        XCTAssertNil(denial.value)
        try await send(PiBridgeMessage(type: "response_ack", requestId: request.id), on: connection)
        try await waitUntil { store.requests.first(where: { $0.id == request.id })?.state == .answered }

        // A second request round-trips an approved value.
        let second = credentialRequest(sessionId: session.id)
        try await send(PiBridgeMessage(type: "request", request: second), on: connection)
        try await waitUntil { store.requests.contains { $0.id == second.id } }
        store.submitCredential(requestId: second.id, itemID: "item-1", field: .password)
        let approval = try await receiveMessage(from: connection)
        XCTAssertEqual(approval.type, "credential")
        XCTAssertEqual(approval.approved, true)
        XCTAssertEqual(approval.value, "s3cret-value")
        XCTAssertEqual(approval.item, "GitHub")
        XCTAssertEqual(approval.itemID, "item-1")
        XCTAssertEqual(approval.field, "password")
        try await send(PiBridgeMessage(type: "response_ack", requestId: second.id), on: connection)
        try await waitUntil { store.requests.first(where: { $0.id == second.id })?.state == .answered }

        // Submitting again does nothing: the request already resolved.
        store.submitCredential(requestId: second.id, itemID: "item-1", field: .password)
        store.denyCredential(requestId: second.id)
        connection.cancel()
    }

    private func credentialRequest(sessionId: String) -> PiRequestPayload {
        PiRequestPayload(
            id: "credential-\(UUID().uuidString)",
            sessionId: sessionId,
            kind: .credential,
            title: "Credential · GitHub",
            context: "Needed to push the release tag.",
            questions: [],
            toolName: nil,
            toolInput: nil,
            credentialQuery: "GitHub",
            credentialField: "password",
            createdAt: Date()
        )
    }
}
