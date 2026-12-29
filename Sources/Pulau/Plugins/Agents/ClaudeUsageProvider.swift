import Foundation

/// Claude Code OAuth credential: the CLI keeps its access token either in
/// `CLAUDE_CODE_OAUTH_TOKEN` or in `~/.claude/.credentials.json` (written and
/// refreshed by `claude` itself — Pulau never refreshes or stores it).
struct ClaudeTokenReader: Sendable {
    let homeDirectory: String

    init(homeDirectory: String = NSHomeDirectory()) {
        self.homeDirectory = homeDirectory
    }

    func token() -> String? {
        if let env = ProcessInfo.processInfo.environment["CLAUDE_CODE_OAUTH_TOKEN"], !env.isEmpty {
            return env
        }
        let url = URL(fileURLWithPath: homeDirectory).appendingPathComponent(".claude/.credentials.json")
        if let data = try? Data(contentsOf: url), let token = ClaudeTokenReader.accessToken(from: data) {
            return token
        }
        // macOS Claude Code stores its OAuth bundle in the login keychain
        // under service "Claude Code-credentials" (JSON with claudeAiOauth).
        return ClaudeTokenReader.keychainToken()
    }

    static func keychainToken() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["find-generic-password", "-s", "Claude Code-credentials", "-w"]
        process.standardError = Pipe()
        let stdout = Pipe()
        process.standardOutput = stdout
        guard (try? process.run()) != nil else { return nil }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        return accessToken(from: data)
    }

    static func accessToken(from data: Data) -> String? {
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let oauth = object?["claudeAiOauth"] as? [String: Any]
        let token = oauth?["accessToken"] as? String
        return token.flatMap { $0.isEmpty ? nil : $0 }
    }
}

/// One HTTP request to Claude Code's subscription usage endpoint.
struct ClaudeUsageClient: Sendable {
    struct HTTPError: Error {
        let status: Int
        let retryAfter: TimeInterval?
    }

    func usage(accessToken: String) async throws -> Data {
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        // The usage endpoint is gated behind the CLI's OAuth beta flag.
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200..<300).contains(response.statusCode) else {
            throw HTTPError(status: response.statusCode, retryAfter: ClaudeUsageProvider.retryAfter(response.value(forHTTPHeaderField: "Retry-After")))
        }
        return data
    }
}

/// Maps Claude's per-window utilization payloads onto ``UsageReading``.
enum ClaudeUsageMapper {
    struct ParseError: Error {
        enum Kind { case invalidResponse, unauthorized }
        let kind: Kind
    }

    private static let windowKeys: [(key: String, primary: Bool)] = [
        ("five_hour", true),
        ("seven_day", false),
    ]

    /// Reads `five_hour` as primary and `seven_day` as secondary. Field names
    /// vary between CLI builds, so both `utilization` (fraction used) and
    /// `remaining_percentage` (percent left) shapes are accepted.
    static func reading(from data: Data) throws -> UsageReading {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw ParseError(kind: .invalidResponse)
        }
        var primary: UsageWindow?
        var secondary: UsageWindow?
        for entry in windowKeys {
            guard let window = root[entry.key] as? [String: Any], let parsed = usageWindow(from: window) else { continue }
            if entry.primary { primary = parsed } else { secondary = parsed }
        }
        guard primary != nil || secondary != nil else {
            if (root["type"] as? String) == "error" || (root["error"] as? [String: Any]) != nil {
                throw ParseError(kind: .unauthorized)
            }
            throw ParseError(kind: .invalidResponse)
        }
        return UsageReading(primary: primary, secondary: secondary, planName: nil)
    }

    private static func usageWindow(from window: [String: Any]) -> UsageWindow? {
        let remaining: Double?
        // The live API sends utilization as percent used (e.g. 20.1 = 20.1% used).
        if let usedPercent = finite(window["utilization_precise"]) ?? finite(window["utilization"]) {
            remaining = 100 - usedPercent
        } else if let remainingPercent = finite(window["remaining_percentage"]) {
            remaining = remainingPercent
        } else {
            remaining = nil
        }
        guard let remaining else { return nil }
        return UsageWindow(remainingPercent: min(100, max(0, remaining)), resetAt: resetDate(from: window))
    }

    private static func resetDate(from window: [String: Any]) -> Date? {
        if let seconds = finite(window["resets_at_seconds"]) ?? finite(window["resetsAtSeconds"]) {
            return Date(timeIntervalSince1970: seconds)
        }
        if let milliseconds = finite(window["resets_at_milliseconds"]) ?? finite(window["ends_at_ms"]) {
            return Date(timeIntervalSince1970: milliseconds / 1000)
        }
        for key in ["resets_at", "resetsAt", "ends_at"] {
            if let text = window[key] as? String {
                let formatter = ISO8601DateFormatter()
                formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                if let date = formatter.date(from: text) { return date }
                formatter.formatOptions = [.withInternetDateTime]
                if let date = formatter.date(from: text) { return date }
            }
        }
        return nil
    }

    private static func finite(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, number.doubleValue.isFinite else { return nil }
        return number.doubleValue
    }
}

/// Claude Code subscription quota behind ``UsageProvider``: the CLI's OAuth
/// token, then one request to the OAuth usage endpoint.
struct ClaudeUsageProvider: UsageProvider {
    let id = UsageProviderID.claude
    let displayName = "Claude"

    private let tokenReader: ClaudeTokenReader
    private let client = ClaudeUsageClient()

    init(tokenReader: ClaudeTokenReader = ClaudeTokenReader()) {
        self.tokenReader = tokenReader
    }

    func hasCredential() async throws -> Bool {
        tokenReader.token() != nil
    }

    func fetchReading() async throws -> UsageReading {
        guard let token = tokenReader.token() else {
            throw UsageFailure(message: "Claude: no OAuth token; run `claude` and sign in.")
        }
        do {
            let data = try await client.usage(accessToken: token)
            return try ClaudeUsageMapper.reading(from: data)
        } catch let http as ClaudeUsageClient.HTTPError {
            let message = http.status == 401 || http.status == 403
                ? "Claude: token expired; run `claude` and sign in again."
                : "Claude request failed (HTTP \(http.status))."
            throw UsageFailure(message: message, retryAfter: http.retryAfter)
        } catch let parse as ClaudeUsageMapper.ParseError {
            switch parse.kind {
            case .unauthorized: throw UsageFailure(message: "Claude: token expired; run `claude` and sign in again.")
            case .invalidResponse: throw UsageFailure(message: "Claude usage unavailable; retrying.")
            }
        }
    }

    static func retryAfter(_ value: String?) -> TimeInterval? {
        guard let value else { return nil }
        if let seconds = Double(value), seconds.isFinite { return max(0, seconds) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE',' dd MMM yyyy HH':'mm':'ss z"
        return formatter.date(from: value).map { max(0, $0.timeIntervalSinceNow) }
    }
}
