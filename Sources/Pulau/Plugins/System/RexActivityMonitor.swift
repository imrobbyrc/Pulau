import Foundation

struct RexActivitySnapshot: Equatable, Sendable {
    let isReachable: Bool
    let records: [KeepAwakeAgentRecord]

    static let unavailable = RexActivitySnapshot(isReachable: false, records: [])
}

enum RexActivityMonitor {
    private static let commandTimeout: TimeInterval = 3
    private static let maxSessions = 12
    private static let maxTerminalBlocks = 32
    private static let terminalCreatorName = "com.superlogical.terminal"

    static func executableURL() -> URL? {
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

    static func parseSessionIDs(from data: Data) -> [String] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sessions = root["sessions"] as? [[String: Any]] else {
            return []
        }
        var seen = Set<String>()
        var ids: [String] = []
        for session in sessions {
            guard let raw = session["session_id"] as? String else { continue }
            let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, seen.insert(id).inserted else { continue }
            ids.append(id)
        }
        return ids
    }

    static func parseTerminalBlockIDs(from data: Data) -> [String] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let blocks = root["blocks"] as? [[String: Any]] else {
            return []
        }
        var seen = Set<String>()
        var ids: [String] = []
        for block in blocks {
            let creator = (block["creator_name"] as? String)
                ?? (block["creator"] as? String)
            guard creator == terminalCreatorName else { continue }
            let rawID = (block["block_id"] as? String) ?? (block["id"] as? String)
            guard let id = rawID?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !id.isEmpty,
                  seen.insert(id).inserted else {
                continue
            }
            ids.append(id)
        }
        return ids
    }

    static func parseProgramStatus(
        from data: Data,
        sessionID: String,
        blockID: String
    ) -> KeepAwakeAgentRecord? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawRecords = root["records"] as? [[String: Any]],
              !rawRecords.isEmpty else {
            return nil
        }

        struct Candidate {
            let state: KeepAwakeAgentRecord.State
            let name: String
            let updatedAt: Date?
        }

        var best: Candidate?
        for entry in rawRecords {
            let state = KeepAwakeAgentRecord.State.fromStatusString(entry["state"] as? String)
            let ownerName = (entry["owner"] as? [String: Any])?["name"] as? String
            let name = firstNonEmpty(
                entry["effective_app"] as? String,
                entry["app"] as? String,
                ownerName
            ) ?? "rex"
            let updatedAt = parseRFC3339Date(entry["updated_at"] as? String)
            let candidate = Candidate(state: state, name: name, updatedAt: updatedAt)

            if let current = best {
                if candidate.state.priorityRank > current.state.priorityRank {
                    best = candidate
                } else if candidate.state.priorityRank == current.state.priorityRank {
                    if let newDate = candidate.updatedAt,
                       let oldDate = current.updatedAt,
                       newDate > oldDate
                    {
                        best = candidate
                    } else if candidate.updatedAt != nil && current.updatedAt == nil {
                        best = candidate
                    }
                }
            } else {
                best = candidate
            }
        }

        guard let selected = best else { return nil }
        return KeepAwakeAgentRecord(
            id: "\(sessionID):\(blockID)",
            name: selected.name,
            source: .rex,
            state: selected.state,
            updatedAt: selected.updatedAt
        )
    }

    static func fetchSnapshot() async -> RexActivitySnapshot {
        guard !Task.isCancelled, let rex = executableURL() else {
            return .unavailable
        }

        let sessionListData: Data
        do {
            sessionListData = try await RexSessionOpener.run(
                rex,
                arguments: ["--autostart=false", "api", "call", "session.list", "{}"],
                timeout: commandTimeout
            )
        } catch {
            return .unavailable
        }

        let sessionIDs = Array(parseSessionIDs(from: sessionListData).prefix(maxSessions))
        guard !sessionIDs.isEmpty, !Task.isCancelled else {
            return RexActivitySnapshot(isReachable: true, records: [])
        }

        let blocksBySession = await withTaskGroup(
            of: (Int, String, [String]).self,
            returning: [(Int, String, [String])].self
        ) { group in
            for (index, sessionID) in sessionIDs.enumerated() {
                group.addTask {
                    guard !Task.isCancelled,
                          let payload = encodeJSON(["session_id": sessionID]) else {
                        return (index, sessionID, [])
                    }
                    guard let data = try? await RexSessionOpener.run(
                        rex,
                        arguments: ["--autostart=false", "api", "call", "session.list_blocks", payload],
                        timeout: commandTimeout
                    ) else {
                        return (index, sessionID, [])
                    }
                    return (index, sessionID, parseTerminalBlockIDs(from: data))
                }
            }

            var results: [(Int, String, [String])] = []
            for await item in group {
                results.append(item)
            }
            return results.sorted { $0.0 < $1.0 }
        }

        var targets: [(sessionID: String, blockID: String)] = []
        for (_, sessionID, blockIDs) in blocksBySession {
            for blockID in blockIDs {
                targets.append((sessionID, blockID))
                if targets.count >= maxTerminalBlocks {
                    break
                }
            }
            if targets.count >= maxTerminalBlocks {
                break
            }
        }

        guard !targets.isEmpty, !Task.isCancelled else {
            return RexActivitySnapshot(isReachable: true, records: [])
        }

        let records = await withTaskGroup(
            of: (Int, KeepAwakeAgentRecord?).self,
            returning: [KeepAwakeAgentRecord].self
        ) { group in
            for (index, target) in targets.enumerated() {
                group.addTask {
                    guard !Task.isCancelled,
                          let payload = encodeJSON([
                              "session_id": target.sessionID,
                              "block_id": target.blockID,
                              "method": "program_status",
                          ]) else {
                        return (index, nil)
                    }
                    guard let data = try? await RexSessionOpener.run(
                        rex,
                        arguments: ["--autostart=false", "api", "call", "block.method", payload],
                        timeout: commandTimeout
                    ) else {
                        return (index, nil)
                    }
                    let record = parseProgramStatus(
                        from: data,
                        sessionID: target.sessionID,
                        blockID: target.blockID
                    )
                    return (index, record)
                }
            }

            var ordered: [(Int, KeepAwakeAgentRecord)] = []
            for await (index, record) in group {
                if let record {
                    ordered.append((index, record))
                }
            }
            return ordered.sorted { $0.0 < $1.0 }.map(\.1)
        }

        return RexActivitySnapshot(isReachable: true, records: records)
    }

    private static func firstNonEmpty(_ values: String?...) -> String? {
        for value in values {
            if let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
                return trimmed
            }
        }
        return nil
    }

    private static func parseRFC3339Date(_ raw: String?) -> Date? {
        guard let string = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !string.isEmpty else {
            return nil
        }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: string) {
            return date
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: string)
    }

    private static func encodeJSON(_ object: [String: String]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
}
