import Foundation

/// Runs the Antigravity CLI's `/usage` slash command in print mode — the same
/// path the `@tian.zuo/pi-antigravity` extension uses — and parses the JSON
/// quota report. The CLI owns auth and token refresh; Pulau only reads its
/// standalone OAuth token file to decide "configured".
struct AGYUsageClient: Sendable {
    struct RunError: Error {
        let message: String
        let timedOut: Bool
    }

    let binary: String

    func runUsage(timeout: TimeInterval = 45) async throws -> Data {
        let binary = self.binary
        return try await Task.detached(priority: .utility) {
            try Self.runBlocking(binary: binary, timeout: timeout)
        }.value
    }

    /// Blocking process run on a background thread; `agy` can take tens of
    /// seconds, so this never runs on the main actor.
    private static func runBlocking(binary: String, timeout: TimeInterval) throws -> Data {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: binary)
            process.arguments = ["--print", "/usage", "--output-format", "json", "--print-timeout", "30s"]
            process.environment = ProcessInfo.processInfo.environment
            process.standardError = Pipe()
            let stdout = Pipe()
            process.standardOutput = stdout
            do {
                try process.run()
            } catch {
                throw RunError(message: "Antigravity: unable to launch \(binary).", timedOut: false)
            }
            let deadline = Date().addingTimeInterval(timeout)
            while process.isRunning && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.1)
            }
            if process.isRunning {
                process.terminate()
                process.waitUntilExit()
            }
            let data = stdout.fileHandleForReading.readDataToEndOfFile()
            guard process.terminationStatus == 0 else {
                throw RunError(
                    message: process.terminationStatus == 15
                        ? "Antigravity: quota command timed out."
                        : "Antigravity: quota command failed (exit \(process.terminationStatus)).",
                    timedOut: process.terminationStatus == 15
                )
            }
            return data
    }
}

/// Maps `agy --print /usage --output-format json` output onto ``UsageReading``.
enum AGYUsageParser {
    struct ParseError: Error {
        enum Kind { case invalidResponse, noGroups }
        let kind: Kind
    }

    struct Bucket {
        let name: String
        let window: String
        let remainingFraction: Double
        let resetTime: Date?
    }

    struct Group {
        let name: String
        let buckets: [Bucket]
    }

    /// Accepts both a bare command payload and the stream-json result envelope
    /// (`{"event":"result","result":{...}}`).
    static func report(from data: Data) throws -> [Group] {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw ParseError(kind: .invalidResponse)
        }
        var root: [String: Any] = json
        if json["event"] as? String == "result", let inner = json["result"] as? [String: Any] {
            root = inner
        }
        let command = root["command"] as? [String: Any]
        let payload = (command?["data"] as? [String: Any]) ?? (root["data"] as? [String: Any]) ?? root
        let rawGroups = payload["groups"] as? [[String: Any]] ?? []
        let groups = rawGroups.compactMap(group(from:))
        guard !groups.isEmpty else {
            throw ParseError(kind: .noGroups)
        }
        return groups
    }

    /// Primary = the 5-hour bucket, secondary = the weekly bucket, plan name =
    /// the owning group's name. Falls back to the first bucket when no window
    /// labels match.
    static func reading(from data: Data) throws -> UsageReading {
        let groups = try report(from: data)
        let all = groups.map { (name: $0.name, buckets: $0.buckets) }
        let fiveHour = all.first { $0.buckets.contains { isFiveHour($0) } }
        if let fiveHour, let bucket = fiveHour.buckets.first(where: isFiveHour) {
            return UsageReading(
                primary: window(from: bucket),
                secondary: all.first { $0.buckets.contains { isWeekly($0) } }?
                    .buckets.first(where: isWeekly).map(window(from:)),
                planName: fiveHour.name
            )
        }
        guard let first = all.first?.buckets.first else {
            throw ParseError(kind: .noGroups)
        }
        return UsageReading(primary: window(from: first), secondary: nil, planName: all.first?.name)
    }

    static func isFiveHour(_ bucket: Bucket) -> Bool {
        let window = bucket.window.lowercased()
        return window == "5h" || window.contains("hour") || window.contains("5h")
    }

    static func isWeekly(_ bucket: Bucket) -> Bool {
        bucket.window.lowercased().contains("week")
    }

    private static func group(from raw: [String: Any]) -> Group? {
        guard let name = string(raw["name"]) else { return nil }
        let buckets = (raw["buckets"] as? [[String: Any]] ?? []).compactMap(bucket(from:))
        return Group(name: name, buckets: buckets)
    }

    private static func bucket(from raw: [String: Any]) -> Bucket? {
        let name = string(raw["name"]) ?? string(raw["id"])
        let remaining = number(raw["remaining_fraction"]) ?? number(raw["remainingFraction"]) ?? number(raw["remaining"])
        guard let name, let remaining else { return nil }
        let reset = (string(raw["reset_time"]) ?? string(raw["resetTime"])).flatMap { ISO8601DateFormatter().date(from: $0) }
        return Bucket(
            name: name,
            window: string(raw["window"]) ?? name,
            remainingFraction: remaining,
            resetTime: reset
        )
    }

    static func window(from bucket: Bucket) -> UsageWindow {
        UsageWindow(
            remainingPercent: min(100, max(0, bucket.remainingFraction * 100)),
            resetAt: bucket.resetTime
        )
    }

    private static func string(_ value: Any?) -> String? {
        guard let text = value as? String, !text.isEmpty else { return nil }
        return text
    }

    private static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, number.doubleValue.isFinite else { return nil }
        return number.doubleValue
    }
}

/// Antigravity quota behind ``UsageProvider``: the `agy` CLI and its own
/// Google OAuth credential.
struct AGYUsageProvider: UsageProvider {
    let id = UsageProviderID.antigravity
    let displayName = "Antigravity"

    private let homeDirectory: String

    init(homeDirectory: String = NSHomeDirectory()) {
        self.homeDirectory = homeDirectory
    }

    func hasCredential() async throws -> Bool {
        AGYUsageProvider.resolveBinary(homeDirectory: homeDirectory) != nil
            && FileManager.default.fileExists(
                atPath: URL(fileURLWithPath: homeDirectory)
                    .appendingPathComponent(".gemini/jetski-standalone-oauth-token").path
            )
    }

    /// Mirrors the agy tooling's lookup: `AGY_BINARY`, PATH, then
    /// `~/.gemini/bin/agy`.
    static func resolveBinary(homeDirectory: String, environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        if let override = environment["AGY_BINARY"], FileManager.default.isExecutableFile(atPath: override) {
            return override
        }
        let candidates = (environment["PATH"] ?? "").split(separator: ":").map {
            URL(fileURLWithPath: String($0)).appendingPathComponent("agy").path
        }
        for candidate in candidates where FileManager.default.isExecutableFile(atPath: candidate) {
            return candidate
        }
        let managed = URL(fileURLWithPath: homeDirectory).appendingPathComponent(".gemini/bin/agy").path
        return FileManager.default.isExecutableFile(atPath: managed) ? managed : nil
    }

    func fetchReading() async throws -> UsageReading {
        guard let binary = AGYUsageProvider.resolveBinary(homeDirectory: homeDirectory) else {
            throw UsageFailure(message: "Antigravity: install the `agy` CLI and sign in.")
        }
        do {
            let data = try await AGYUsageClient(binary: binary).runUsage()
            return try AGYUsageParser.reading(from: data)
        } catch let parse as AGYUsageParser.ParseError {
            switch parse.kind {
            case .noGroups, .invalidResponse: throw UsageFailure(message: "Antigravity usage unavailable; retrying.")
            }
        } catch let run as AGYUsageClient.RunError {
            throw UsageFailure(message: run.message, retryAfter: run.timedOut ? 300 : nil)
        } catch {
            throw UsageFailure(message: "Antigravity usage unavailable; retrying.")
        }
    }
}
