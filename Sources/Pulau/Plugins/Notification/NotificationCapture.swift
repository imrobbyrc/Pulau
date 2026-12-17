import Foundation
import SQLite3

enum NotificationCaptureMode: String, CaseIterable, Identifiable, Sendable {
    case sqlite
    case accessibility

    static let defaultsKey = "notificationCaptureMode"

    var id: String { rawValue }
    var usesSQLitePolling: Bool { self == .sqlite }
    var requiresAccessibilityPermission: Bool { self == .accessibility }

    var title: String {
        switch self {
        case .sqlite: "SQLite"
        case .accessibility: "Accessibility"
        }
    }

    var detail: String {
        switch self {
        case .sqlite: "Reads stored notifications; requires Full Disk Access."
        case .accessibility: "Reads only visible banners; requires Accessibility permission and can miss brief alerts."
        }
    }

    static func load(from defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: defaultsKey).flatMap(Self.init(rawValue:)) ?? .sqlite
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.defaultsKey)
    }
}

struct PulauNotification: Equatable, Sendable {
    let app: String
    let title: String
    let body: String
    let id: String?
    /// Number of consecutive notifications from the same app folded into this
    /// banner. 1 means this is a single notification.
    let groupCount: Int
    /// Delivery timestamp when the capture source can provide one (SQLite
    /// catch-up); nil for live accessibility observations.
    let deliveredAt: Date?

    init(
        app: String,
        title: String,
        body: String,
        id: String? = nil,
        groupCount: Int = 1,
        deliveredAt: Date? = nil
    ) {
        self.app = app
        self.title = title
        self.body = body
        self.id = id
        self.groupCount = max(1, groupCount)
        self.deliveredAt = deliveredAt
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.app == rhs.app
            && lhs.title == rhs.title
            && lhs.body == rhs.body
            && lhs.id == rhs.id
            && lhs.groupCount == rhs.groupCount
    }

    func grouped(with newer: PulauNotification) -> PulauNotification {
        PulauNotification(
            app: app,
            title: newer.title,
            body: newer.body,
            id: newer.id ?? id,
            groupCount: groupCount + newer.groupCount,
            deliveredAt: newer.deliveredAt ?? deliveredAt
        )
    }

    var clipboardText: String {
        let parts = [title, body].filter { !$0.isEmpty }
        return parts.isEmpty ? app : parts.joined(separator: "\n")
    }

    static func decode(_ data: Data, app: String, id: String? = nil) -> PulauNotification? {
        guard let plist = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
              let request = plist["req"] as? [String: Any] else { return nil }
        let title = request["titl"] as? String ?? ""
        let body = [request["subt"] as? String, request["body"] as? String]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        guard !title.isEmpty || !body.isEmpty else { return nil }
        return PulauNotification(app: app, title: title, body: body, id: id)
    }
}

actor NotificationCapture {
    private let database: String
    private var startedAt = 0.0
    private var cursor = 0.0
    private var seen: [String: Double] = [:]
    private var consecutivePollFailures = 0
    private var consecutiveRecoverySuccesses = 0
    private var hasReachedHealthyOnce = false
    private(set) var status = "Off"
    private(set) var isHealthy = false

    init(databaseURL: URL? = nil) {
        let url = databaseURL ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Group Containers/group.com.apple.usernoted/db2/db")
        database = url.path
    }

    func start(at date: Date = .now) {
        isHealthy = false
        consecutivePollFailures = 0
        consecutiveRecoverySuccesses = 0
        hasReachedHealthyOnce = false
        startedAt = date.timeIntervalSinceReferenceDate
        cursor = startedAt
        seen.removeAll()
    }

    func stop() {
        seen.removeAll()
        status = "Off"
        isHealthy = false
        consecutivePollFailures = 0
        consecutiveRecoverySuccesses = 0
        hasReachedHealthyOnce = false
    }

    func poll(at date: Date = .now) -> [PulauNotification] {
        var notifications: [PulauNotification] = []
        let fd = open(database, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else {
            recordPollFailure("Grant Full Disk Access, then relaunch Pulau.")
            return notifications
        }
        close(fd)

        var db: OpaquePointer?
        guard sqlite3_open_v2(database, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            if let db { sqlite3_close(db) }
            recordPollFailure("Cannot open notification store; check Full Disk Access.")
            return notifications
        }
        defer { sqlite3_close(db) }

        let sql = "SELECT hex(r.uuid), r.delivered_date, a.identifier, r.data FROM record AS r JOIN app AS a ON a.app_id = r.app_id WHERE r.delivered_date >= ? ORDER BY r.delivered_date ASC, hex(r.uuid) ASC"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            recordPollFailure("Notification store unsupported on this macOS version.")
            return notifications
        }
        defer { sqlite3_finalize(statement) }

        let overlap = 30.0
        let cutoff = max(startedAt, cursor - overlap)
        sqlite3_bind_double(statement, 1, cutoff)
        var result = sqlite3_step(statement)
        var highWater = cursor
        while result == SQLITE_ROW {
            let deliveredAt = sqlite3_column_double(statement, 1)
            highWater = max(highWater, deliveredAt)
            if let rawID = sqlite3_column_text(statement, 0),
               let rawApp = sqlite3_column_text(statement, 2),
               let bytes = sqlite3_column_blob(statement, 3) {
                let id = String(cString: rawID)
                if seen[id] == nil {
                    let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 3)))
                    if let decoded = PulauNotification.decode(data, app: String(cString: rawApp), id: id) {
                        let notification = PulauNotification(
                            app: decoded.app,
                            title: decoded.title,
                            body: decoded.body,
                            id: decoded.id,
                            groupCount: decoded.groupCount,
                            deliveredAt: Date(timeIntervalSinceReferenceDate: deliveredAt)
                        )
                        seen[id] = deliveredAt
                        notifications.append(notification)
                    }
                }
            }
            result = sqlite3_step(statement)
        }
        cursor = result == SQLITE_DONE ? max(highWater, date.timeIntervalSinceReferenceDate) : highWater
        seen = seen.filter { $0.value >= max(startedAt, cursor - overlap) }
        if result == SQLITE_DONE {
            recordPollSuccess()
        } else {
            recordPollFailure("Read failed; retrying.")
        }
        return notifications
    }

    private func recordPollFailure(_ message: String) {
        consecutivePollFailures += 1
        consecutiveRecoverySuccesses = 0
        status = "Notification store retrying (\(consecutivePollFailures)/4)."
        if consecutivePollFailures >= 4 {
            isHealthy = false
            status = message
        }
    }

    private func recordPollSuccess() {
        consecutivePollFailures = 0
        if !hasReachedHealthyOnce {
            hasReachedHealthyOnce = true
            isHealthy = true
        } else if !isHealthy {
            consecutiveRecoverySuccesses += 1
            if consecutiveRecoverySuccesses >= 2 {
                consecutiveRecoverySuccesses = 0
                isHealthy = true
            }
        }
        status = isHealthy ? "Listening for new notifications" : "Recovering notification store (1/2)."
    }

}
