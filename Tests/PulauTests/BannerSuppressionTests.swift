import Foundation
import Testing
@testable import Pulau

@Test func cleanNameStripsDirectionMarksAndWhitespace() {
    #expect(BannerSuppressionPolicy.cleanName("\u{200E}Mail\u{200E} ") == "Mail")
    #expect(BannerSuppressionPolicy.cleanName("  Slack  ") == "Slack")
    #expect(BannerSuppressionPolicy.cleanName("\u{200E}") == "")
}

@Test func appNameParsesFirstCommaSegmentOfDescription() {
    #expect(BannerSuppressionPolicy.appName(fromAttributedDescription: "Mail, Password reset") == "Mail")
    #expect(BannerSuppressionPolicy.appName(fromAttributedDescription: "\u{200E}Teams, Hi there, body, more") == "Teams")
    // No comma: the whole cleaned description is the app name.
    #expect(BannerSuppressionPolicy.appName(fromAttributedDescription: "Mail") == "Mail")
    #expect(BannerSuppressionPolicy.appName(fromAttributedDescription: "\u{200E} ") == nil)
    // A leading comma yields no name rather than an empty match.
    #expect(BannerSuppressionPolicy.appName(fromAttributedDescription: ", Body") == nil)
}

@Test func matchesIsCaseAndWhitespaceInsensitive() {
    let suppressed: Set<String> = ["Mail", "Microsoft Teams"]
    #expect(BannerSuppressionPolicy.matches("mail", suppressed: suppressed))
    #expect(BannerSuppressionPolicy.matches("\u{200E}MICROSOFT TEAMS\u{200E}", suppressed: suppressed))
    #expect(!BannerSuppressionPolicy.matches("Slack", suppressed: suppressed))
    #expect(!BannerSuppressionPolicy.matches("", suppressed: suppressed))
}

@Test func suppressedDisplayNamesFilterMutedApps() {
    let names = BannerSuppressionPolicy.suppressedDisplayNames(
        for: ["com.apple.mail", "com.tinyspeck.slack", "com.unknown.app"],
        isEnabled: { $0 != "com.tinyspeck.slack" }, // muted
        displayName: { $0 == "com.apple.mail" ? "Mail" : $0 } // unresolvable falls back to bundle ID
    )
    #expect(names == ["Mail", "com.unknown.app"])
    // An unresolvable name never matches a banner description, so that app fails visible.
    #expect(!BannerSuppressionPolicy.matches("Rekursive Gruppe", suppressed: names))
}

@Test func decideParksWindowWhenAllBannersAreMirrored() {
    let suppressed: Set<String> = ["Mail"]
    #expect(BannerSuppressionPolicy.decide(appNames: ["Mail"], suppressedNames: suppressed, isParked: false) == .park)
    #expect(BannerSuppressionPolicy.decide(appNames: ["mail", "Mail"], suppressedNames: suppressed, isParked: true) == .park)
}

@Test func decideLeavesWindowWhenMutedOrUnknownAppPresent() {
    let suppressed: Set<String> = ["Mail"]
    #expect(BannerSuppressionPolicy.decide(appNames: ["Mail", "Slack"], suppressedNames: suppressed, isParked: false) == .leave)
    #expect(BannerSuppressionPolicy.decide(appNames: ["Something Else"], suppressedNames: suppressed, isParked: false) == .leave)
}

@Test func decideRestoresParkedWindowWhenMutedAppJoins() {
    let suppressed: Set<String> = ["Mail"]
    // A muted app appeared in a window Pulau had parked: bring it back.
    #expect(BannerSuppressionPolicy.decide(appNames: ["Mail", "Slack"], suppressedNames: suppressed, isParked: true) == .restore)
    #expect(BannerSuppressionPolicy.decide(appNames: [""], suppressedNames: suppressed, isParked: true) == .restore)
}

@Test func decideFailsVisibleWhenBannerDescriptionsUnreadable() {
    // Empty app names model an unreadable-description window: never hide it.
    #expect(BannerSuppressionPolicy.decide(appNames: [], suppressedNames: ["Mail"], isParked: false) == .leave)
    #expect(BannerSuppressionPolicy.decide(appNames: [], suppressedNames: ["Mail"], isParked: true) == .restore)
}
