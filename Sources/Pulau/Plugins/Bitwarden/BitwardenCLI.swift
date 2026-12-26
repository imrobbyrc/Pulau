import Foundation

/// Thin async wrapper around the Bitwarden CLI (`bw`). Every call spawns a
/// short-lived process and returns; nothing about the vault is cached here.
/// The CLI is the only supported vault source — the desktop app exposes no API.
enum BitwardenCLI {
    enum CLIError: Error, Equatable {
        case notInstalled
        case failed(exitCode: Int32, message: String)
        case timedOut
        case invalidOutput
    }

    /// Brew's Apple Silicon and Intel prefixes, then a PATH scan — GUI apps get
    /// a minimal PATH, so the scan is a fallback rather than the main route.
    static let defaultExecutableCandidates = [
        "/opt/homebrew/bin/bw",
        "/usr/local/bin/bw",
        "/usr/bin/bw",
    ]

    static func locateExecutable(
        candidates: [String] = defaultExecutableCandidates,
        fileManager: FileManager = .default,
        path: String = ProcessInfo.processInfo.environment["PATH"] ?? ""
    ) -> String? {
        for candidate in candidates where fileManager.isExecutableFile(atPath: candidate) {
            return candidate
        }
        for directory in path.split(separator: ":") where !directory.isEmpty {
            let candidate = String(directory) + "/bw"
            if fileManager.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }
    static func status(executable: String) async throws -> BitwardenStatus {
        // `bw status` emits JSON by default; newer CLI builds reject --json.
        let data = try await run(executable: executable, arguments: ["status"])
        guard let status = BitwardenStatus.parse(data) else { throw CLIError.invalidOutput }
        return status
    }

    /// Exchanges the master password for a session key. The password travels
    /// in an environment variable — never in argv (visible in `ps`) or on disk.
    static func unlock(executable: String, masterPassword: String) async throws -> String {
        var environment = baseEnvironment
        environment["BW_PASSWORD"] = masterPassword
        let data = try await run(
            executable: executable,
            arguments: ["unlock", "--passwordenv", "BW_PASSWORD", "--raw"],
            environment: environment
        )
        guard let key = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
            throw CLIError.invalidOutput
        }
        return key
    }

    static func listItems(executable: String, sessionKey: String) async throws -> [BitwardenVaultItem] {
        // List commands emit JSON by default; --json is rejected by newer builds.
        let data = try await run(
            executable: executable,
            arguments: ["list", "items"],
            environment: sessionEnvironment(sessionKey)
        )
        return try BitwardenVaultMapper.items(from: data)
    }

    static func sync(executable: String, sessionKey: String) async throws {
        _ = try await run(
            executable: executable,
            arguments: ["sync"],
            environment: sessionEnvironment(sessionKey)
        )
    }

    private static func sessionEnvironment(_ sessionKey: String) -> [String: String] {
        var environment = baseEnvironment
        environment["BW_SESSION"] = sessionKey
        return environment
    }

    private static var baseEnvironment: [String: String] {
        var environment = ProcessInfo.processInfo.environment
        // CLI JSON output is stable; color/TTY niceties are unwanted in pipes.
        environment["NO_COLOR"] = "1"
        environment["CI"] = "1"
        return environment
    }

    /// Blocking process run on a utility queue with a hard timeout, matching
    /// DeviceBatteryStore's process pattern plus stderr capture for error text.
    static func run(
        executable: String,
        arguments: [String],
        environment: [String: String]? = nil,
        timeout: TimeInterval = 25
    ) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments
                if let environment { process.environment = environment }
                let outputPipe = Pipe()
                let errorPipe = Pipe()
                process.standardOutput = outputPipe
                process.standardError = errorPipe

                let stdoutCollector = DataCollector()
                let stderrCollector = DataCollector()
                outputPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    guard !chunk.isEmpty else {
                        handle.readabilityHandler = nil
                        return
                    }
                    stdoutCollector.append(chunk)
                }
                errorPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    guard !chunk.isEmpty else {
                        handle.readabilityHandler = nil
                        return
                    }
                    stderrCollector.append(chunk)
                }

                let timeoutState = TimeoutState()
                let timeoutItem = DispatchWorkItem {
                    timeoutState.fire()
                    if process.isRunning { process.terminate() }
                }
                DispatchQueue.global(qos: .userInitiated).asyncAfter(
                    deadline: .now() + timeout, execute: timeoutItem
                )

                do {
                    try process.run()
                } catch {
                    outputPipe.fileHandleForReading.readabilityHandler = nil
                    errorPipe.fileHandleForReading.readabilityHandler = nil
                    timeoutItem.cancel()
                    continuation.resume(throwing: CLIError.notInstalled)
                    return
                }
                process.waitUntilExit()
                timeoutItem.cancel()
                outputPipe.fileHandleForReading.readabilityHandler = nil
                errorPipe.fileHandleForReading.readabilityHandler = nil
                // Handlers stop delivering after nil; drain what already arrived.
                stdoutCollector.append(outputPipe.fileHandleForReading.readDataToEndOfFile())
                stderrCollector.append(errorPipe.fileHandleForReading.readDataToEndOfFile())

                let exitCode = process.terminationStatus
                if timeoutState.didFire {
                    continuation.resume(throwing: CLIError.timedOut)
                } else if exitCode == 0 {
                    continuation.resume(returning: stdoutCollector.current)
                } else {
                    let stderrData = stderrCollector.current
                    let message = String(data: stderrData, encoding: .utf8)
                        ?? String(data: stdoutCollector.current, encoding: .utf8)
                        ?? ""
                    continuation.resume(throwing: CLIError.failed(exitCode: exitCode, message: message))
                }
            }
        }
    }
}

/// Thread-safe stdout/stderr accumulator for readability handlers, which must
/// be `@Sendable`.
private final class DataCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func append(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        lock.lock()
        data.append(chunk)
        lock.unlock()
    }

    var current: Data {
        lock.lock()
        defer { lock.unlock() }
        return data
    }
}

/// Lock-protected timeout flag shared between the timer and the wait thread.
private final class TimeoutState: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false

    func fire() {
        lock.lock()
        fired = true
        lock.unlock()
    }

    var didFire: Bool {
        lock.lock()
        defer { lock.unlock() }
        return fired
    }
}
