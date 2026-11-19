import Foundation

/// Parses only text exposed by a currently visible Notification Center banner.
enum AccessibilityNotificationParser {
    static func canonicalAppKey(
        forDisplayName displayName: String,
        runningApps: [(localizedName: String, bundleIdentifier: String?)]
    ) -> String {
        let name = BannerSuppressionPolicy.cleanName(displayName)
        let bundleIDs = Set(runningApps.compactMap { app -> String? in
            guard app.localizedName.localizedCaseInsensitiveCompare(name) == .orderedSame else { return nil }
            return app.bundleIdentifier
        })
        return bundleIDs.count == 1 ? (bundleIDs.first ?? name) : name
    }

    static func parse(
        description: String?,
        identifiedText: [String: String],
        staticText: [String],
        identifier: String?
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

        let id = cleaned(identifier).isEmpty ? nil : "ax:\(cleaned(identifier))"
        return PulauNotification(app: app, title: title, body: body, id: id)
    }

    private static func cleaned(_ value: String?) -> String {
        value.map(BannerSuppressionPolicy.cleanName) ?? ""
    }
}
