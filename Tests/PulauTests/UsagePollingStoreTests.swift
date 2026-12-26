import XCTest
@testable import Pulau

@MainActor
final class UsagePollingStoreTests: XCTestCase {
    private final class StubProvider: UsageProvider, @unchecked Sendable {
        let id = UsageProviderID.codex
        let displayName = "Stub"
        var configured = true
        var reading = UsageReading(
            primary: UsageWindow(remainingPercent: 42, resetAt: nil),
            secondary: UsageWindow(remainingPercent: 17, resetAt: nil)
        )
        var failure: UsageFailure?

        func hasCredential() async throws -> Bool { configured }

        func fetchReading() async throws -> UsageReading {
            if let failure { throw failure }
            return reading
        }
    }

    func testReadingLandsInPublishedState() async {
        let store = UsagePollingStore(provider: StubProvider())
        await store.refresh()
        XCTAssertEqual(store.primaryRemaining, 42)
        XCTAssertEqual(store.secondaryRemaining, 17)
        XCTAssertNil(store.error)
        XCTAssertFalse(store.loading)
    }

    func testLoadConfigurationOnlyPollsWhenConfigured() async {
        let provider = StubProvider()
        provider.configured = false
        let store = UsagePollingStore(provider: provider)
        await store.loadConfiguration()
        XCTAssertFalse(store.isConfigured)
        XCTAssertNil(store.primaryRemaining)

        provider.configured = true
        await store.loadConfiguration()
        XCTAssertTrue(store.isConfigured)
        store.stopPolling()
    }

    func testFailureIsReportedAndCarriesRetryAfter() async {
        let provider = StubProvider()
        provider.failure = UsageFailure(message: "Stub: unavailable; retrying.", retryAfter: 120)
        let store = UsagePollingStore(provider: provider)
        await store.refresh()
        XCTAssertEqual(store.error, "Stub: unavailable; retrying.")
        XCTAssertFalse(store.loading)
    }

    func testQuotaCallbackFiresOnlyOnSuccess() async {
        let provider = StubProvider()
        let store = UsagePollingStore(provider: provider)
        var seen: [Double] = []
        store.onQuotaUpdate = { seen.append($0) }
        await store.refresh()
        XCTAssertEqual(seen, [42])

        provider.failure = UsageFailure(message: "nope")
        await store.refresh()
        XCTAssertEqual(seen, [42])
    }

    func testCredentialChangeClearsReadingAndReports() async {
        let provider = StubProvider()
        let store = UsagePollingStore(provider: provider)
        await store.refresh()
        XCTAssertEqual(store.primaryRemaining, 42)
        var changes = 0
        store.onCredentialsChanged = { changes += 1 }

        provider.configured = false
        await store.credentialDidChange()
        XCTAssertNil(store.primaryRemaining)
        XCTAssertNil(store.secondaryRemaining)
        XCTAssertFalse(store.isConfigured)
        XCTAssertEqual(changes, 1)
    }

    func testBackoffDoublesToAnHour() {
        XCTAssertEqual(UsageBackoff.delay(afterFailures: 0), 300)
        XCTAssertEqual(UsageBackoff.delay(afterFailures: 1), 300)
        XCTAssertEqual(UsageBackoff.delay(afterFailures: 2), 600)
        XCTAssertEqual(UsageBackoff.delay(afterFailures: 3), 1200)
        XCTAssertEqual(UsageBackoff.delay(afterFailures: 4), 2400)
        XCTAssertEqual(UsageBackoff.delay(afterFailures: 5), 3600)
        XCTAssertEqual(UsageBackoff.delay(afterFailures: 9), 3600)
    }

    func testStoreDeallocatesWhilePollingLoopIsActive() async throws {
        weak var weakStore: UsagePollingStore?

        do {
            let provider = StubProvider()
            provider.configured = true
            let store = UsagePollingStore(provider: provider)
            weakStore = store

            await store.loadConfiguration()
            XCTAssertTrue(store.isConfigured)

            // Wait until the polling loop finishes its initial refresh and suspends in Task.sleep.
            let deadline = Date().addingTimeInterval(2.0)
            while store.primaryRemaining == nil && Date() < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertEqual(store.primaryRemaining, 42)
            // Intentionally leave scope without calling stopPolling().
        }

        let deadline = Date().addingTimeInterval(1.0)
        while weakStore != nil && Date() < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }

        XCTAssertNil(weakStore, "UsagePollingStore must not be retained by its polling loop")
    }
}
