import Foundation

/// Outcome of resolving a banner's app display name to a source-app identity.
enum AccessibilityAppIdentity: Equatable {
    /// Exactly one app matches the display name.
    case bundleID(String)
    /// No running or persisted app matches; the banner is mirrored under its
    /// display name (e.g. an iPhone app without a Mac bundle ID).
    case unresolved
    /// More than one app matches; the banner must fail visible.
    case ambiguous
}

/// Parses only text exposed by a currently visible Notification Center banner.
enum AccessibilityNotificationParser {
    /// Resolves a banner's display name against running apps and persisted
    /// source-app identities (recorded source apps and muted apps, which
    /// resolve even when the app is not running). Both pools contribute
    /// candidates: duplicate records for the same bundle ID collapse to one,
    /// but a persisted identity recorded under the same display name with a
    /// different bundle ID makes the name ambiguous — resolving to the
    /// running app alone could bypass a mute recorded under the known bundle
    /// ID.
    ///
    /// An ambiguous name fails visible: the banner is not mirrored and no
    /// alias is recorded, so a mute recorded under a known bundle ID cannot
    /// be bypassed. An unresolved name is a display-name-only app (for
    /// example an iPhone app notification mirrored by iPhone Mirroring):
    /// there is no known bundle ID to bypass, so it is mirrored under its
    /// cleaned display name and can be muted from Source Apps.
    static func resolveAppIdentity(
        forDisplayName displayName: String,
        runningApps: [(localizedName: String, bundleIdentifier: String?)],
        knownApps: [(bundleID: String, displayName: String)]
    ) -> AccessibilityAppIdentity {
        let name = BannerSuppressionPolicy.cleanName(displayName)
        guard !name.isEmpty else { return .unresolved }
        var candidates = Set<String>()
        for app in runningApps where isSameName(app.localizedName, name) {
            if let bundleID = app.bundleIdentifier { candidates.insert(bundleID) }
        }
        for app in knownApps where isSameName(app.displayName, name) {
            candidates.insert(app.bundleID)
        }
        switch candidates.count {
        case 1: return .bundleID(candidates.first ?? "")
        case 0: return .unresolved
        default: return .ambiguous
        }
    }

    /// Stable source-app key for an observed banner. A uniquely resolved Mac
    /// app uses its bundle ID; an unresolved display name stands in as the
    /// identity for apps without a Mac bundle ID (such as iPhone Mirroring
    /// apps). Ambiguous identities are rejected so a mute or another app's
    /// identity cannot be bypassed.
    static func sourceAppKey(
        forDisplayName displayName: String,
        identity: AccessibilityAppIdentity
    ) -> String? {
        switch identity {
        case .bundleID(let bundleID):
            return bundleID
        case .unresolved:
            let name = BannerSuppressionPolicy.cleanName(displayName)
            return name.isEmpty ? nil : name
        case .ambiguous:
            return nil
        }
    }

    private static func isSameName(_ rawlhs: String, _ rawRhs: String) -> Bool {
        let lhs = BannerSuppressionPolicy.cleanName(rawlhs)
        let rhs = BannerSuppressionPolicy.cleanName(rawRhs)
        return !lhs.isEmpty && lhs.localizedCaseInsensitiveCompare(rhs) == .orderedSame
    }

    /// Stable identity for one AX banner within an observer session, used to
    /// deduplicate capture at the banner-lifetime layer. Combines the banner's
    /// AX identifier (stable across AX tree rebuilds) with the observed
    /// element's hash so concurrent banners sharing an identifier stay
    /// distinct; the element hash alone when no identifier is exposed.
    static func bannerIdentity(identifier: String?, elementHash: CFHashCode) -> String {
        let cleanedID = identifier.map(BannerSuppressionPolicy.cleanName) ?? ""
        return cleanedID.isEmpty ? "ax-element:\(elementHash)" : "ax-banner:\(cleanedID)#\(elementHash)"
    }

    static func parse(
        description: String?,
        identifiedText: [String: String],
        staticText: [String],
        identifier: String?,
        elementHash: CFHashCode
    ) -> PulauNotification? {
        guard let description else { return nil }
        let titleText = cleaned(identifiedText["title"])
        guard let app = BannerSuppressionPolicy.appName(
            fromAttributedDescription: description,
            title: titleText
        ) else { return nil }

        let fallback = staticText.map(BannerSuppressionPolicy.cleanName).filter { !$0.isEmpty }
        let title = titleText.isEmpty ? (fallback.first ?? "") : titleText
        let identifiedBody = [identifiedText["subtitle"], identifiedText["body"]]
            .compactMap { $0 }
            .map(BannerSuppressionPolicy.cleanName)
            .filter { !$0.isEmpty && $0 != title }
        let bodyParts = identifiedBody.isEmpty
            ? Array(fallback.dropFirst(titleText.isEmpty ? 1 : 0)).filter { $0 != title }
            : identifiedBody
        let body = bodyParts.joined(separator: "\n")
        guard !title.isEmpty || !body.isEmpty else { return nil }

        let id = notificationID(identifier: identifier, elementHash: elementHash)
        return PulauNotification(app: app, title: title, body: body, id: id)
    }

    /// Queue id for one AX banner. Combines the banner's AX identifier with
    /// the observed element's hash — the same distinct banner identity the
    /// capture tracker uses — so concurrent banners sharing an identifier
    /// keep distinct ids in the notification queue, while repeated
    /// observations of the same banner element stay deduplicated. Banners
    /// without an AX identifier still get a stable element-hash id: falling
    /// back to nil would route distinct same-content banners into the queue's
    /// payload fingerprint, silently dropping the second while acceptance
    /// still claims it was mirrored.
    static func notificationID(identifier: String?, elementHash: CFHashCode) -> String {
        let cleanedID = cleaned(identifier)
        return cleanedID.isEmpty ? "ax:\(elementHash)" : "ax:\(cleanedID)#\(elementHash)"
    }

    private static func cleaned(_ value: String?) -> String {
        value.map(BannerSuppressionPolicy.cleanName) ?? ""
    }
}
