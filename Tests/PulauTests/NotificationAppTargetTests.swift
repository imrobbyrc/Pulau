import Foundation
import Testing
@testable import Pulau

@Test func resolvesTargetByExactBundleID() {
    let url = URL(fileURLWithPath: "/Applications/App.app")
    var lookedUp: [String] = []
    let target = NotificationAppTarget.resolve(bundleID: "com.example.app") { bundleID in
        lookedUp.append(bundleID)
        return bundleID == "com.example.app" ? url : nil
    }
    #expect(target == .openable(url))
    #expect(lookedUp == ["com.example.app"])
}

@Test func nonBundleIDIdentityIsUnresolvable() {
    #expect(NotificationAppTarget.resolve(bundleID: "not.a.real.bundle", urlForBundleID: { _ in nil }) == .unresolvable)
    // Display names (quota alerts, agent-action banners, the test banner) are
    // not bundle IDs and must never resolve to a guessed app.
    #expect(NotificationAppTarget.resolve(bundleID: "Codex subagent", urlForBundleID: { _ in nil }) == .unresolvable)
    #expect(NotificationAppTarget.resolve(bundleID: "Pulau", urlForBundleID: { _ in nil }) == .unresolvable)
    #expect(NotificationAppTarget.resolve(bundleID: "", urlForBundleID: { _ in nil }) == .unresolvable)
}
