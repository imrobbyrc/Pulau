import Foundation
import SQLite3
import XCTest
@testable import Pulau

@MainActor
final class NotificationCaptureTests: XCTestCase {
    func testPollRecoversRowsOlderThanThirtySeconds() async throws {
        let database = try DatabaseFixture()
        let start = Date.now.addingTimeInterval(-120)
        let capture = NotificationCapture(databaseURL: database.url)
        await capture.start(at: start)
        try database.insert(id: "01", deliveredAt: start.addingTimeInterval(5), title: "Older alert")

        let received = await capture.poll(at: Date.now)

        XCTAssertEqual(received, [PulauNotification(
            app: "com.example.app", title: "Older alert", body: "", id: "01000000000000000000000000000000"
        )])
    }

    func testUndecodableRowIsRetriedOnLaterPoll() async throws {
        let database = try DatabaseFixture()
        let start = Date.now.addingTimeInterval(-120)
        let capture = NotificationCapture(databaseURL: database.url)
        await capture.start(at: start)
        try database.insertPayload(id: "01", deliveredAt: start.addingTimeInterval(50), payload: ["req": "pending"])

        let firstPoll = await capture.poll(at: start.addingTimeInterval(51))
        XCTAssertTrue(firstPoll.isEmpty)
        try database.replacePayload(id: "01", title: "Now ready")

        let received = await capture.poll(at: start.addingTimeInterval(52))
        XCTAssertEqual(received.map(\.title), ["Now ready"])
    }

    func testPollFailureClearsTypedHealthState() async throws {
        let missingDatabase = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let capture = NotificationCapture(databaseURL: missingDatabase)
        await capture.start()

        _ = await capture.poll()

        let isHealthy = await capture.isHealthy
        XCTAssertFalse(isHealthy)
    }

    func testTransientPollFailuresUseHealthHysteresis() async throws {
        let database = try DatabaseFixture()
        let start = Date.now.addingTimeInterval(-120)
        let capture = NotificationCapture(databaseURL: database.url)
        await capture.start(at: start)
        _ = await capture.poll(at: start.addingTimeInterval(1))
        var healthy = await capture.isHealthy
        XCTAssertTrue(healthy)

        try database.removeDatabase()
        for _ in 0..<3 {
            _ = await capture.poll()
            healthy = await capture.isHealthy
            XCTAssertTrue(healthy)
        }
        _ = await capture.poll()
        healthy = await capture.isHealthy
        XCTAssertFalse(healthy)

        try database.recreateDatabase()
        _ = await capture.poll()
        healthy = await capture.isHealthy
        XCTAssertFalse(healthy)
        _ = await capture.poll()
        healthy = await capture.isHealthy
        XCTAssertTrue(healthy)
    }

    func testCursorOverlapFindsLateRowsWithoutReplayingSeenRows() async throws {
        let database = try DatabaseFixture()
        let start = Date.now.addingTimeInterval(-120)
        let capture = NotificationCapture(databaseURL: database.url)
        await capture.start(at: start)
        try database.insert(id: "01", deliveredAt: start.addingTimeInterval(50), title: "First")

        var received = await capture.poll(at: start.addingTimeInterval(51))
        let status = await capture.status
        let isHealthy = await capture.isHealthy
        XCTAssertEqual(status, "Listening for new notifications")
        XCTAssertTrue(isHealthy)
        XCTAssertEqual(received.map(\.title), ["First"])

        try database.insert(id: "02", deliveredAt: start.addingTimeInterval(49), title: "Late row")
        received += await capture.poll(at: start.addingTimeInterval(52))
        received += await capture.poll(at: start.addingTimeInterval(53))

        XCTAssertEqual(received.map(\.title), ["First", "Late row"])
        XCTAssertEqual(received.map(\.id), [
            "01000000000000000000000000000000",
            "02000000000000000000000000000000",
        ])
    }
}

private final class DatabaseFixture {
    let url: URL
    private let directory: URL
    private var handle: OpaquePointer?

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        url = directory.appendingPathComponent("db")
        guard sqlite3_open(url.path, &handle) == SQLITE_OK, handle != nil else {
            throw NSError(domain: "NotificationCaptureTests", code: 1)
        }
        try execute("""
        CREATE TABLE app (app_id INTEGER PRIMARY KEY, identifier TEXT);
        INSERT INTO app VALUES (1, 'com.example.app');
        CREATE TABLE record (uuid BLOB PRIMARY KEY, delivered_date REAL, app_id INTEGER, data BLOB);
        """)
    }

    deinit {
        if let handle { sqlite3_close(handle) }
        try? FileManager.default.removeItem(at: directory)
    }

    func removeDatabase() throws {
        if let handle {
            sqlite3_close(handle)
            self.handle = nil
        }
        try FileManager.default.removeItem(at: url)
    }

    func recreateDatabase() throws {
        guard sqlite3_open(url.path, &handle) == SQLITE_OK, handle != nil else {
            throw NSError(domain: "NotificationCaptureTests", code: 4)
        }
        try execute("""
        CREATE TABLE app (app_id INTEGER PRIMARY KEY, identifier TEXT);
        INSERT INTO app VALUES (1, 'com.example.app');
        CREATE TABLE record (uuid BLOB PRIMARY KEY, delivered_date REAL, app_id INTEGER, data BLOB);
        """)
    }

    func insert(id: String, deliveredAt date: Date, title: String) throws {
        let payload = try PropertyListSerialization.data(fromPropertyList: ["req": ["titl": title]], format: .binary, options: 0)
        try insertData(id: id, deliveredAt: date, data: payload)
    }

    func insertPayload(id: String, deliveredAt date: Date, payload: Any) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: payload, format: .binary, options: 0)
        try insertData(id: id, deliveredAt: date, data: data)
    }

    private func insertData(id: String, deliveredAt date: Date, data: Data) throws {
        let uuid = id + String(repeating: "0", count: max(0, 32 - id.count))
        let payloadHex = data.map { String(format: "%02x", $0) }.joined()
        try execute("INSERT INTO record VALUES (X'\(uuid)', \(date.timeIntervalSinceReferenceDate), 1, X'\(payloadHex)')")
    }

    func replacePayload(id: String, title: String) throws {
        let payload = try PropertyListSerialization.data(fromPropertyList: ["req": ["titl": title]], format: .binary, options: 0)
        let uuid = id + String(repeating: "0", count: max(0, 32 - id.count))
        let payloadHex = payload.map { String(format: "%02x", $0) }.joined()
        try execute("UPDATE record SET data = X'\(payloadHex)' WHERE uuid = X'\(uuid)'")
    }

    private func execute(_ sql: String) throws {
        guard let handle else { throw NSError(domain: "NotificationCaptureTests", code: 2) }
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else {
            let message = String(cString: sqlite3_errmsg(handle))
            throw NSError(domain: "NotificationCaptureTests", code: 3, userInfo: [NSLocalizedDescriptionKey: message])
        }
    }
}
