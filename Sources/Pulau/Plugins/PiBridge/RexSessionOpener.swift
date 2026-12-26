import Foundation

/// Runs only after an explicit click. Never starts Rex or sends terminal input.
enum RexSessionOpener {
    static func open(_ session: PiSession) async throws {
        guard let sessionId = session.rexSessionId else {
            throw RexSessionError.unavailable("This Pi session is not attached to a Rex session.")
        }
        guard let rex = executableURL() else {
            throw RexSessionError.unavailable("Rex CLI was not found. Open the session from Rex manually.")
        }

        let targetData: Data
        do {
            targetData = try await run(rex, arguments: [
                "--autostart=false", "api", "call", "target.resolve",
                try jsonArgument(["kinds": ["client"], "queries": [""]])
            ])
        } catch is RexCommandTimeout {
            throw RexSessionError.unavailable("Rex client lookup timed out.")
        }
        guard let target = try JSONSerialization.jsonObject(with: targetData) as? [String: Any],
              let results = target["results"] as? [[String: Any]],
              let first = results.first,
              first["status"] as? String == "resolved",
              let client = first["target"] as? [String: Any],
              let clientId = client["client_id"] as? String else {
            throw RexSessionError.unavailable("Could not uniquely resolve a connected Rex client. Open the session from Rex manually.")
        }

        var actionArgs: [String: String] = ["session_id": sessionId]
        if let windowId = session.rexWindowId { actionArgs["window_id"] = windowId }
        let request: [String: Any] = [
            "client_id": clientId,
            "action": "session.select",
            "args": actionArgs,
            "session_id": sessionId,
            "origin": "pulau",
            "timeout_ms": 10_000,
        ]
        do {
            _ = try await run(rex, arguments: [
                "--autostart=false", "api", "call", "client.perform",
                try jsonArgument(request)
            ])
        } catch is RexCommandTimeout {
            throw RexSessionError.uncertain("Rex did not respond in time. It may still switch to this session.")
        }
    }

    private static func executableURL() -> URL? {
        let manager = FileManager.default
        let pathCandidates = (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":")
            .map { URL(fileURLWithPath: String($0), isDirectory: true).appendingPathComponent("rex").path }
        let home = manager.homeDirectoryForCurrentUser
        let candidates = pathCandidates + [
            home.appendingPathComponent("Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex").path,
            "/opt/homebrew/bin/rex",
            "/usr/local/bin/rex",
        ]
        return candidates.first(where: manager.isExecutableFile(atPath:)).map(URL.init(fileURLWithPath:))
    }

    private static func jsonArgument(_ value: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
        guard let string = String(data: data, encoding: .utf8) else {
            throw RexSessionError.unavailable("Could not encode Rex navigation request.")
        }
        return string
    }

    static func run(_ executable: URL, arguments: [String], timeout: TimeInterval = 12) async throws -> Data {
        try await Task.detached(priority: .utility) {
            let process = Process()
            let output = Pipe()
            process.executableURL = executable
            process.arguments = arguments
            process.standardOutput = output
            process.standardError = output
            do {
                try process.run()
            } catch {
                throw RexSessionError.unavailable("Could not run Rex CLI: \(error.localizedDescription)")
            }
            let processBox = ProcessBox(process)
            let timeoutItem = DispatchWorkItem {
                processBox.terminateForTimeout()
            }
            DispatchQueue.global(qos: .utility).asyncAfter(
                deadline: .now() + timeout,
                execute: timeoutItem
            )
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            timeoutItem.cancel()
            guard !processBox.didTimeout else { throw RexCommandTimeout() }
            guard process.terminationStatus == 0 else {
                let message = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                throw RexSessionError.unavailable(message.isEmpty ? "Rex could not switch sessions." : message)
            }
            return data
        }.value
    }
}

struct RexCommandTimeout: Error {}

private final class ProcessBox: @unchecked Sendable {
    let process: Process
    private let lock = NSLock()
    private var timedOut = false

    init(_ process: Process) { self.process = process }

    var didTimeout: Bool {
        lock.lock()
        defer { lock.unlock() }
        return timedOut
    }

    func terminateForTimeout() {
        lock.lock()
        defer { lock.unlock() }
        guard process.isRunning else { return }
        timedOut = true
        process.terminate()
    }
}

private enum RexSessionError: LocalizedError {
    case unavailable(String)
    case uncertain(String)

    var errorDescription: String? {
        switch self {
        case .unavailable(let message), .uncertain(let message): message
        }
    }
}
