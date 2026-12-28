import Foundation
import Testing
@testable import Pulau

private func envelope(_ groupsJSON: String) -> Data {
    Data(#"{"event":"result","result":{"command":{"name":"usage","data":{"groups":[\#(groupsJSON)]}}}}"#.utf8)
}

@Test func agyParsesStreamJSONEnvelope() throws {
    let data = envelope(#"{"name":"Kimi K2","buckets":[{"id":"prompts_5h","name":"Prompts (5h)","window":"5h","remaining_fraction":0.62,"reset_time":"2030-01-01T00:00:00Z"},{"id":"prompts_weekly","name":"Prompts (weekly)","window":"weekly","remaining_fraction":0.9,"reset_time":"2030-01-06T00:00:00Z"}]}"#)
    let usage = try AGYUsageParser.reading(from: data)
    #expect(usage.primary?.remainingPercent == 62)
    #expect(usage.primary?.resetAt == ISO8601DateFormatter().date(from: "2030-01-01T00:00:00Z"))
    #expect(usage.secondary?.remainingPercent == 90)
    #expect(usage.planName == "Kimi K2")
}

@Test func agyParsesBarePayloadShape() throws {
    let data = Data(#"{"data":{"groups":[{"name":"Gemini","buckets":[{"name":"Prompts","window":"5h","remaining_fraction":0.5}]}]}}"#.utf8)
    let usage = try AGYUsageParser.reading(from: data)
    #expect(usage.primary?.remainingPercent == 50)
    #expect(usage.secondary == nil)
    #expect(usage.planName == "Gemini")
}

@Test func agyFallsBackToFirstBucketWithoutWindowLabels() throws {
    let data = envelope(#"{"name":"Any","buckets":[{"name":"Tokens","window":"tokens","remaining_fraction":0.25}]}"#)
    let usage = try AGYUsageParser.reading(from: data)
    #expect(usage.primary?.remainingPercent == 25)
    #expect(usage.secondary == nil)
}

@Test func agyRejectsInvalidAndEmptyReports() {
    #expect(throws: (any Error).self) { try AGYUsageParser.reading(from: Data("nope".utf8)) }
    #expect(throws: (any Error).self) { try AGYUsageParser.reading(from: Data(#"{"groups":[]}"#.utf8)) }
}

@Test func agyResolvesBinaryFromEnvPathAndHome() {
    let home = "/tmp/pulau-agy-test-home"
    let binDir = URL(fileURLWithPath: home).appendingPathComponent(".gemini/bin")
    try? FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
    let managed = binDir.appendingPathComponent("agy").path
    FileManager.default.createFile(atPath: managed, contents: Data("#!/bin/sh\n".utf8), attributes: [.posixPermissions: 0o755])

    // Managed fallback wins when PATH has no agy.
    #expect(AGYUsageProvider.resolveBinary(homeDirectory: home, environment: ["PATH": "/usr/bin:/bin"]) == managed)

    // PATH entry wins when it exists — reuse the managed binary dir as a fake PATH entry.
    #expect(AGYUsageProvider.resolveBinary(homeDirectory: home, environment: ["PATH": binDir.path]) == binDir.appendingPathComponent("agy").path)

    // AGY_BINARY override wins over everything.
    #expect(AGYUsageProvider.resolveBinary(homeDirectory: home, environment: ["PATH": binDir.path, "AGY_BINARY": managed]) == managed)

    // Nothing anywhere → nil.
    #expect(AGYUsageProvider.resolveBinary(homeDirectory: "/tmp/pulau-agy-missing-home", environment: ["PATH": "/nonexistent"]) == nil)

    try? FileManager.default.removeItem(atPath: home)
}
