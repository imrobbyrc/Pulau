import Foundation
import Testing
@testable import Pulau

@Test func claudeMapsUtilizationWindows() throws {
    let data = Data(#"{"five_hour":{"utilization":40,"utilization_precise":40.1,"resets_at":"2026-12-29T05:50:00+00:00"},"seven_day":{"utilization_precise":25}}"#.utf8)
    let usage = try ClaudeUsageMapper.reading(from: data)
    #expect(usage.primary?.remainingPercent == 59.9)
    #expect(usage.primary?.resetAt == ISO8601DateFormatter().date(from: "2026-12-29T05:50:00+00:00"))
    #expect(usage.secondary?.remainingPercent == 75)
    #expect(usage.secondary?.resetAt == nil)
}

@Test func claudeClampsOutOfRangeUtilization() throws {
    let data = Data(#"{"five_hour":{"utilization":-5},"seven_day":{"utilization":120}}"#.utf8)
    let usage = try ClaudeUsageMapper.reading(from: data)
    #expect(usage.primary?.remainingPercent == 100)
    #expect(usage.secondary?.remainingPercent == 0)
}

@Test func claudeMapsRemainingPercentageShape() throws {
    let data = Data(#"{"five_hour":{"remaining_percentage":88.5},"seven_day":{"remaining_percentage":70}}"#.utf8)
    let usage = try ClaudeUsageMapper.reading(from: data)
    #expect(usage.primary?.remainingPercent == 88.5)
    #expect(usage.secondary?.remainingPercent == 70)
}

@Test func claudeMapsISOReset() throws {
    let data = Data(#"{"five_hour":{"utilization":0,"resets_at":"2030-01-01T00:00:00Z"}}"#.utf8)
    let usage = try ClaudeUsageMapper.reading(from: data)
    #expect(usage.primary?.resetAt == ISO8601DateFormatter().date(from: "2030-01-01T00:00:00Z"))
}

@Test func claudeRejectsInvalidAndErrorBodies() {
    #expect(throws: (any Error).self) { try ClaudeUsageMapper.reading(from: Data("not json".utf8)) }
    #expect(throws: (any Error).self) { try ClaudeUsageMapper.reading(from: Data(#"{"type":"error"}"#.utf8)) }
    #expect(throws: (any Error).self) { try ClaudeUsageMapper.reading(from: Data(#"{}"#.utf8)) }
}

@Test func claudeRetryAfterParsesSecondsAndHTTPDate() {
    #expect(ClaudeUsageProvider.retryAfter("12") == 12)
    #expect(ClaudeUsageProvider.retryAfter("-3") == 0)
    #expect(ClaudeUsageProvider.retryAfter(nil) == nil)
    #expect(ClaudeUsageProvider.retryAfter("nonsense") == nil)
    let httpDate = "Wed, 21 Oct 2026 07:28:00 GMT"
    #expect((ClaudeUsageProvider.retryAfter(httpDate) ?? -1) >= 0)
}

@Test func claudeTokenReaderReadsCredentialsFile() {
    let data = Data(#"{"claudeAiOauth":{"accessToken":"tok","refreshToken":"r"}}"#.utf8)
    #expect(ClaudeTokenReader.accessToken(from: data) == "tok")
    #expect(ClaudeTokenReader.accessToken(from: Data(#"{}"#.utf8)) == nil)
    #expect(ClaudeTokenReader.accessToken(from: Data(#"{"claudeAiOauth":{"accessToken":""}}"#.utf8)) == nil)
}
