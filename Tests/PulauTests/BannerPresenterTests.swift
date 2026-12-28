import XCTest
@testable import Pulau

@MainActor
final class BannerPresenterTests: XCTestCase {
    func testExpandedGeometryDefaultsMatchRequestedIsland() {
        XCTAssertEqual(IslandState.collapsedDefaultWidth, 190)
        XCTAssertEqual(IslandState.collapsedDefaultHeight, 32)
        XCTAssertEqual(IslandState.compactTopRadius, 6.5)
        XCTAssertEqual(IslandState.compactBottomRadius, 10.5)
        XCTAssertEqual(IslandState.compactLeadingInset, 14)
        XCTAssertEqual(IslandState.compactTrailingInset, 16)
        XCTAssertEqual(IslandState.minimalBaseExtension, 125)
        XCTAssertEqual(Design.expandedTopRadius, 23)
        XCTAssertEqual(Design.expandedBottomRadius, 37)
        XCTAssertEqual(Design.notchContentTopClearance, 40)
        XCTAssertEqual(Design.expandedContentPadding.top, 8)
        XCTAssertEqual(Design.expandedContentPadding.leading, 20)
        XCTAssertEqual(Design.expandedContentPadding.bottom, 16)
        XCTAssertEqual(Design.expandedContentPadding.trailing, 20)
        XCTAssertEqual(Design.notificationBodyWidth, 340)
        XCTAssertEqual(Design.notificationExpandedHeight, 110)
    }

    func testAlertReturnsToCollapsedIdle() {
        let presenter = BannerPresenter()
        XCTAssertEqual(presenter.state, .collapsed)
        presenter.present(PulauNotification(app: "GLM", title: "5h limit: 30% left", body: ""),
                          quotaAlert: QuotaAlert(provider: .glm, remaining: 30))
        presenter.expandFromView()
        XCTAssertEqual(presenter.state, .full)
        XCTAssertEqual(presenter.quotaAlert?.provider, .glm)
        XCTAssertEqual(presenter.quotaAlert?.remaining, 30)
        presenter.dismiss()
        presenter.clear()
        XCTAssertNil(presenter.quotaAlert)
        XCTAssertNil(presenter.note)
        XCTAssertEqual(presenter.state, .collapsed)
    }

    func testAgentRequestStaysVisibleUntilExplicitlyCleared() {
        let presenter = BannerPresenter()
        let request = PiAgentRequest(payload: PiRequestPayload(
            id: "request-1",
            sessionId: "pi-1",
            kind: .question,
            title: "Choose an option",
            context: nil,
            questions: [PiQuestion(id: "q1", prompt: "Which?", kind: .choice, options: ["A", "B"], required: true)],
            toolName: nil,
            toolInput: nil,
            createdAt: .now
        ))

        presenter.presentAgentRequest(request)
        XCTAssertEqual(presenter.state, .full)
        XCTAssertEqual(presenter.presentationHeight, 261)
        presenter.setHovered(false)
        presenter.dismiss()
        presenter.clear()
        XCTAssertEqual(presenter.agentRequest, request)
        XCTAssertEqual(presenter.state, .full)

        presenter.clearAgentRequest()
        XCTAssertNil(presenter.agentRequest)
        XCTAssertEqual(presenter.state, .collapsed)
    }

    func testExpandedUsesDynamicNotchCanvas() {
        let presenter = BannerPresenter()
        let notchWidth: CGFloat = 220
        let collapsedWidth = notchWidth + Design.notchBaseExtension
        let expandedWidth = collapsedWidth + Design.expandedWidthExtension
        presenter.expandPreference = .minimal
        XCTAssertEqual(collapsedWidth, 236)
        XCTAssertEqual(expandedWidth, 416)
        XCTAssertEqual(Design.expandedSurfaceHeight, 192)
        XCTAssertEqual(Design.expandedUsageFallbackHeight, 92)

        XCTAssertEqual(presenter.presentationWidth(minimum: notchWidth, maximum: 600), collapsedWidth)
        XCTAssertEqual(presenter.presentationHeight, IslandState.collapsedDefaultHeight)

        presenter.setHovered(true)
        XCTAssertEqual(presenter.presentationWidth(minimum: notchWidth, maximum: 600), collapsedWidth + IslandState.minimalBaseExtension)
        XCTAssertEqual(presenter.presentationHeight, IslandState.collapsedDefaultHeight)

        presenter.setHovered(false)
        presenter.expandFromView()
        XCTAssertEqual(presenter.presentationWidth(minimum: notchWidth, maximum: 600), expandedWidth)
        XCTAssertEqual(presenter.presentationHeight, Design.expandedUsageFallbackHeight)
        presenter.updateMeasuredExpandedHeight(101)
        XCTAssertEqual(presenter.presentationHeight, 101)
        XCTAssertEqual(presenter.presentationWidth(minimum: notchWidth, maximum: 320), 320)

        presenter.present(PulauNotification(app: "App", title: "Notification", body: "Body"))
        XCTAssertEqual(presenter.presentationWidth(minimum: notchWidth, maximum: 600), expandedWidth)
        XCTAssertEqual(presenter.presentationHeight, 110)

        let request = PiAgentRequest(payload: PiRequestPayload(
            id: "shared-width-request",
            sessionId: "pi-1",
            kind: .question,
            title: "Choose an option",
            context: nil,
            questions: [PiQuestion(id: "q1", prompt: "Which?", kind: .choice, options: ["A", "B"], required: true)],
            toolName: nil,
            toolInput: nil,
            createdAt: .now
        ))
        presenter.presentAgentRequest(request)
        XCTAssertEqual(presenter.presentationWidth(minimum: notchWidth, maximum: 600), expandedWidth)
        XCTAssertEqual(presenter.presentationHeight, 261)
    }

    func testRequestHeightUsesMeasuredContentAfterContentAppears() {
        let presenter = BannerPresenter()
        let request = PiAgentRequest(payload: PiRequestPayload(
            id: "request-height",
            sessionId: "pi-1",
            kind: .question,
            title: "Choose an option",
            context: nil,
            questions: [PiQuestion(id: "q1", prompt: "Which?", kind: .choice, options: ["A", "B"], required: true)],
            toolName: nil,
            toolInput: nil,
            createdAt: .now
        ))
        presenter.presentAgentRequest(request)
        XCTAssertEqual(presenter.presentationHeight, 261)
        presenter.updateMeasuredRequestHeight(501)
        XCTAssertEqual(presenter.presentationHeight, 501)
        presenter.updateMeasuredRequestHeight(.infinity)
        XCTAssertEqual(presenter.presentationHeight, 501)
    }

    func testSameRequestUpdatePreservesMeasuredHeightAndExpandedWidth() {
        let presenter = BannerPresenter()
        let request = PiAgentRequest(payload: PiRequestPayload(
            id: "request-update",
            sessionId: "pi-1",
            kind: .question,
            title: "Choose an option",
            context: nil,
            questions: [PiQuestion(id: "q1", prompt: "Which?", kind: .choice, options: ["A", "B"], required: true)],
            toolName: nil,
            toolInput: nil,
            createdAt: .now
        ))
        presenter.presentAgentRequest(request)
        presenter.updateMeasuredRequestHeight(412)
        presenter.updateMeasuredExpandedContentWidth(360)
        XCTAssertEqual(presenter.presentationHeight, 412)
        XCTAssertEqual(presenter.measuredExpandedContentWidth, 360)

        var answered = request
        answered.answers["q1"] = ["A"]
        presenter.presentAgentRequest(answered)

        XCTAssertEqual(presenter.agentRequest, answered)
        XCTAssertEqual(presenter.presentationHeight, 412)
        XCTAssertEqual(presenter.measuredExpandedContentWidth, 360)
        XCTAssertEqual(presenter.state, .full)

        let next = PiAgentRequest(payload: PiRequestPayload(
            id: "request-next",
            sessionId: "pi-1",
            kind: .question,
            title: "Next question",
            context: nil,
            questions: [PiQuestion(id: "q1", prompt: "Next?", kind: .choice, options: ["A", "B"], required: true)],
            toolName: nil,
            toolInput: nil,
            createdAt: .now
        ))
        presenter.presentAgentRequest(next)
        XCTAssertNil(presenter.measuredRequestHeight)
        XCTAssertNil(presenter.measuredExpandedContentWidth)
        XCTAssertEqual(presenter.presentationHeight, 261)
    }

    func testMinimalIslandHeightMatchesPhysicalNotch() {
        XCTAssertEqual(IslandState.collapsedDefaultHeight, 32)
    }

    func testMinimalHoverShowsDynamicNotchCompactStrip() {
        let presenter = BannerPresenter()
        presenter.expandPreference = .minimal
        let notchWidth: CGFloat = 179
        let baseWidth = notchWidth + 16
        let minimalWidth = baseWidth + IslandState.minimalBaseExtension

        XCTAssertEqual(IslandState.compactTopRadius, 6.5)
        XCTAssertEqual(IslandState.compactBottomRadius, 10.5)
        XCTAssertEqual(IslandState.compactLeadingInset, 14)
        XCTAssertEqual(IslandState.compactTrailingInset, 16)
        XCTAssertEqual(IslandState.minimalBaseExtension, 125)

        presenter.setHovered(true)
        XCTAssertEqual(presenter.state, .minimal)
        XCTAssertEqual(presenter.presentationWidth(minimum: notchWidth, maximum: 537), minimalWidth)
        XCTAssertEqual(presenter.presentationHeight, IslandState.collapsedDefaultHeight)

        presenter.setHovered(false)
        XCTAssertEqual(presenter.state, .collapsed)
        XCTAssertEqual(presenter.presentationWidth(minimum: notchWidth, maximum: 537), baseWidth)
        XCTAssertEqual(presenter.presentationHeight, IslandState.collapsedDefaultHeight)

        presenter.setHovered(true)
        XCTAssertEqual(
            presenter.presentationWidth(minimum: notchWidth, maximum: 300),
            min(minimalWidth, 300)
        )
    }

    func testMaximumSurfaceWidthIsThreeTimesNotchWidth() {
        XCTAssertEqual(Design.maximumSurfaceWidth(notchWidth: 185), 555)
        XCTAssertEqual(Design.maximumSurfaceWidth(notchWidth: 220), 660)
        XCTAssertEqual(Design.maximumSurfaceWidth(notchWidth: 0), 555)
        XCTAssertEqual(Design.maximumSurfaceWidth(notchWidth: .nan), 555)

        let presenter = BannerPresenter()
        presenter.setHovered(true)
        presenter.updateMeasuredExpandedContentWidth(2_000)
        let maximum = Design.maximumSurfaceWidth(notchWidth: 185)
        XCTAssertEqual(presenter.presentationWidth(minimum: 185, maximum: maximum), 381)
        XCTAssertEqual(Design.expandedPanelWidth(surfaceWidth: 381, maximumSurfaceWidth: maximum), 440)
    }

    func testQuotaAlertTemporarilyTakesPriorityOverAgentRequest() {
        let presenter = BannerPresenter()
        presenter.presentAgentRequest(PiAgentRequest(payload: PiRequestPayload(
            id: "request-1",
            sessionId: "pi-1",
            kind: .question,
            title: "Choose an option",
            context: nil,
            questions: [PiQuestion(id: "q1", prompt: "Which?", kind: .choice, options: ["A", "B"], required: true)],
            toolName: nil,
            toolInput: nil,
            createdAt: .now
        )))
        presenter.present(PulauNotification(app: "GLM", title: "Quota", body: ""),
                          quotaAlert: QuotaAlert(provider: .glm, remaining: 10))
        XCTAssertEqual(presenter.presentationHeight, IslandState.collapsedDefaultHeight)
        presenter.clear()
        XCTAssertNotNil(presenter.agentRequest)
        XCTAssertEqual(presenter.state, .full)
        XCTAssertEqual(presenter.presentationHeight, 261)
    }

    func testAgentRequestSuspendsQuotaAlertAndRestoresOnClear() {
        let presenter = BannerPresenter()
        let request = PiAgentRequest(payload: PiRequestPayload(
            id: "suspend-request",
            sessionId: "pi-1",
            kind: .question,
            title: "Choose an option",
            context: nil,
            questions: [PiQuestion(id: "q1", prompt: "Which?", kind: .choice, options: ["A", "B"], required: true)],
            toolName: nil,
            toolInput: nil,
            createdAt: .now
        ))
        let alert = QuotaAlert(provider: .glm, remaining: 12)
        presenter.present(PulauNotification(app: "GLM", title: "Quota", body: ""), quotaAlert: alert)

        var suspendedCount = 0
        var restoredCount = 0
        presenter.onQuotaSuspended = { suspendedCount += 1 }
        presenter.onQuotaRestored = { restoredCount += 1 }

        presenter.presentAgentRequest(request)
        XCTAssertNil(presenter.quotaAlert)
        XCTAssertEqual(presenter.suspendedQuotaAlert, alert)
        XCTAssertEqual(presenter.agentRequest, request)
        XCTAssertEqual(presenter.state, .full)
        XCTAssertEqual(suspendedCount, 1)
        XCTAssertEqual(restoredCount, 0)

        presenter.clearAgentRequest()
        XCTAssertNil(presenter.suspendedQuotaAlert)
        XCTAssertEqual(presenter.quotaAlert, alert)
        XCTAssertNil(presenter.agentRequest)
        XCTAssertEqual(suspendedCount, 1)
        XCTAssertEqual(restoredCount, 1)
    }

    func testAgentRequestUpdateDuringSuspensionKeepsBubbleSuspended() {
        let presenter = BannerPresenter()
        let request = PiAgentRequest(payload: PiRequestPayload(
            id: "update-request",
            sessionId: "pi-1",
            kind: .question,
            title: "Choose an option",
            context: nil,
            questions: [PiQuestion(id: "q1", prompt: "Which?", kind: .choice, options: ["A"], required: true)],
            toolName: nil,
            toolInput: nil,
            createdAt: .now
        ))
        let alert = QuotaAlert(provider: .codex, remaining: 5)
        presenter.present(PulauNotification(app: "Codex", title: "Quota", body: ""), quotaAlert: alert)

        var suspendedCount = 0
        presenter.onQuotaSuspended = { suspendedCount += 1 }

        presenter.presentAgentRequest(request)
        XCTAssertEqual(suspendedCount, 1)

        // An answer republishes the same request id while the bubble is
        // parked: the early update path must keep the bubble suspended.
        presenter.presentAgentRequest(request)
        XCTAssertEqual(suspendedCount, 1)
        XCTAssertNil(presenter.quotaAlert)
        XCTAssertEqual(presenter.suspendedQuotaAlert, alert)
        XCTAssertEqual(presenter.agentRequest, request)
    }

    func testClickOutsideHidesAgentRequestButKeepsItPending() {
        let presenter = BannerPresenter()
        let request = PiAgentRequest(payload: PiRequestPayload(
            id: "outside-request",
            sessionId: "pi-1",
            kind: .question,
            title: "Click outside",
            context: nil,
            questions: [PiQuestion(id: "q1", prompt: "Which?", kind: .choice, options: ["A", "B"], required: false)],
            toolName: nil,
            toolInput: nil,
            createdAt: .now
        ))

        presenter.expandPreference = .minimal
        presenter.setAgentQueue([request])
        presenter.presentAgentRequest(request)
        XCTAssertEqual(presenter.agentRequest, request)
        XCTAssertFalse(presenter.isAgentRequestHidden)

        presenter.clickOutside()
        XCTAssertNil(presenter.agentRequest)
        XCTAssertTrue(presenter.isAgentRequestHidden)
        XCTAssertEqual(presenter.state, .collapsed)
        XCTAssertEqual(presenter.pendingAgentRequests, [request])
        XCTAssertEqual(presenter.pendingAgentRequests.first?.state, .pending)
        XCTAssertFalse(presenter.pendingAgentRequests.first?.isDeferred ?? true)

        // Minimal strip can still reveal the hidden pending request.
        presenter.expandPreference = .minimal
        presenter.setHovered(true)
        XCTAssertEqual(presenter.state, .minimal)
        presenter.expandFromView()
        XCTAssertEqual(presenter.agentRequest, request)
        XCTAssertFalse(presenter.isAgentRequestHidden)
        XCTAssertEqual(presenter.state, .full)
    }

    func testIslandContentSchedulerPrioritizesRequestsAndQuota() {
        XCTAssertGreaterThan(
            IslandContentPriority.agentRequest.rawValue,
            IslandContentPriority.quotaAlert.rawValue
        )
        XCTAssertGreaterThan(
            IslandContentPriority.quotaAlert.rawValue,
            IslandContentPriority.alertNotification.rawValue
        )
        XCTAssertFalse(
            IslandContentScheduler.canInterrupt(
                current: .agentRequest,
                incoming: .quotaAlert
            )
        )
        XCTAssertTrue(
            IslandContentScheduler.canInterrupt(
                current: .reminderNotification,
                incoming: .quotaAlert
            )
        )
        XCTAssertTrue(
            IslandContentScheduler.shouldDelayNotification(
                agentRequestActive: true,
                incoming: .quotaAlert
            )
        )
        XCTAssertFalse(
            IslandContentScheduler.shouldDelayNotification(
                agentRequestActive: false,
                incoming: .alertNotification
            )
        )
    }

    func testLiquidProgressOpensAndCloses() {
        let duration = QuotaLiquidAlert.duration
        XCTAssertEqual(QuotaLiquidAlert.progress(elapsed: 0, closing: false), 0)
        XCTAssertEqual(QuotaLiquidAlert.progress(elapsed: duration / 2, closing: false), 0.5, accuracy: 0.001)
        XCTAssertEqual(QuotaLiquidAlert.progress(elapsed: duration, closing: false), 1)
        XCTAssertEqual(QuotaLiquidAlert.progress(elapsed: 0, closing: true), 1)
        XCTAssertEqual(QuotaLiquidAlert.progress(elapsed: duration, closing: true), 0)
        XCTAssertEqual(QuotaLiquidAlert.progress(elapsed: duration * 2, closing: true), 0)
    }

    func testApprovedLiquidGeometry() {
        XCTAssertEqual(QuotaLiquidAlert.duration, 2)
        XCTAssertEqual(QuotaLiquidAlert.diameter, 23.04, accuracy: 0.001)
        XCTAssertEqual(QuotaLiquidAlert.spread(0), 0)
        XCTAssertEqual(QuotaLiquidAlert.spread(1), 1)
        for width in [CGFloat(179), 185] {
            let edge = 220 + width / 2
            let mask = QuotaLiquidAlert.outsideNotch(notchWidth: width)
            XCTAssertFalse(mask.contains(CGPoint(x: 220, y: 16), eoFill: true))
            XCTAssertTrue(mask.contains(CGPoint(x: edge - 5, y: 28), eoFill: true))
            XCTAssertTrue(mask.contains(CGPoint(x: 220, y: 40), eoFill: true))
            XCTAssertGreaterThan(QuotaLiquidAlert.bridge(circleX: edge + 5, notchWidth: width).boundingRect.height, 28)
            XCTAssertTrue(QuotaLiquidAlert.bridge(circleX: QuotaLiquidAlert.restingX(notchWidth: width), notchWidth: width).isEmpty)
        }
    }

    func testQuotaAnimatesFromCollapsedEvenWhileHovered() {
        let presenter = BannerPresenter()
        presenter.setHovered(true)
        XCTAssertEqual(presenter.state, .full)
        presenter.present(PulauNotification(app: "GLM", title: "30%", body: ""),
                          quotaAlert: QuotaAlert(provider: .glm, remaining: 30))
        XCTAssertEqual(presenter.state, .collapsed)
        presenter.expandFromView()
        presenter.dismiss()
        XCTAssertEqual(presenter.state, .collapsed)
        presenter.clear()
        XCTAssertEqual(presenter.state, .full)
    }

    func testTapOnNotificationRequestsAppOpen() {
        let presenter = BannerPresenter()
        var tapped: [PulauNotification] = []
        presenter.onOpenSourceApp = { tapped.append($0) }
        presenter.handleNotificationTap()
        XCTAssertTrue(tapped.isEmpty)
        let note = PulauNotification(app: "com.example.app", title: "Title", body: "Body")
        presenter.present(note)
        presenter.handleNotificationTap()
        XCTAssertEqual(tapped, [note])
    }

    func testTapOnQuotaAlertDoesNotRequestAppOpen() {
        let presenter = BannerPresenter()
        var tapped: [PulauNotification] = []
        presenter.onOpenSourceApp = { tapped.append($0) }
        presenter.present(PulauNotification(app: "GLM", title: "5h limit: 30% left", body: ""),
                          quotaAlert: QuotaAlert(provider: .glm, remaining: 30))
        presenter.handleNotificationTap()
        XCTAssertTrue(tapped.isEmpty)
    }

    func testHoverAndNotificationTransitions() {
        let presenter = BannerPresenter()
        presenter.setHovered(true)
        XCTAssertEqual(presenter.state, .full)
        presenter.setHovered(false)
        XCTAssertEqual(presenter.state, .collapsed)

        presenter.expandPreference = .minimal
        presenter.setHovered(true)
        XCTAssertEqual(presenter.state, .minimal)
        presenter.expandFromView()
        XCTAssertEqual(presenter.state, .full)
        presenter.setHovered(false)
        XCTAssertEqual(presenter.state, .collapsed)

        presenter.present(PulauNotification(app: "App", title: "Title", body: "Body"))
        presenter.expandFromView()
        presenter.setHovered(true)
        XCTAssertEqual(presenter.state, .full)
        presenter.dismiss()
        presenter.clear()
        XCTAssertEqual(presenter.state, .minimal)
        presenter.expandPreference = .default
        XCTAssertEqual(presenter.state, .full)
    }

    func testNotificationHistoryTracksLatestAndSupportsReplayAndMute() {
        let presenter = BannerPresenter()
        var muted: [PulauNotification] = []
        var replayed: [PulauNotification] = []
        presenter.onMuteApp = { muted.append($0) }
        presenter.onReplayHistory = { replayed.append($0) }

        let mail = PulauNotification(app: "mail", title: "Mail", body: "Hello", id: "note-mail")
        let chat = PulauNotification(app: "chat", title: "Chat", body: "Hi", id: "note-chat")
        let grouped = mail.grouped(with: PulauNotification(
            app: "mail", title: "Mail again", body: "New", id: "note-mail-2"
        ))
        presenter.recordHistory(mail)
        presenter.updateLatestHistory(grouped)
        XCTAssertEqual(presenter.notificationHistory.map(\.id), ["note-mail-2"])

        presenter.recordHistory(chat)
        XCTAssertEqual(presenter.notificationHistory.map(\.id), ["note-chat", "note-mail-2"])
        XCTAssertEqual(presenter.latestHistoryNotification, chat)

        presenter.replayLatestHistoryNotification()
        XCTAssertEqual(replayed.map(\.id), ["note-chat"])

        presenter.present(mail)
        presenter.updateNote(grouped)
        XCTAssertEqual(presenter.note, grouped)

        presenter.clear()
        presenter.present(chat)
        presenter.muteCurrentNotificationApp()
        XCTAssertEqual(muted.map(\.id), ["note-chat"])

        presenter.removeHistory(for: "mail")
        XCTAssertEqual(presenter.notificationHistory.map(\.id), ["note-chat"])

        for index in 0..<12 {
            presenter.recordHistory(PulauNotification(
                app: "chat", title: "Chat \(index)", body: "", id: "history-\(index)"
            ))
        }
        XCTAssertEqual(presenter.notificationHistory.count, BannerPresenter.historyLimit)
        XCTAssertEqual(presenter.notificationHistory.first?.id, "history-11")
        XCTAssertEqual(presenter.notificationHistory.last?.id, "history-2")
    }

    func testReplayHistoryNotificationReplaysSpecificHistoryItem() {
        let presenter = BannerPresenter()
        var replayed: [PulauNotification] = []
        presenter.onReplayHistory = { replayed.append($0) }

        let first = PulauNotification(app: "com.apple.mail", title: "Mail", body: "First", id: "note-1")
        let second = PulauNotification(app: "com.tinyspeck.slackmacgap", title: "Slack", body: "Second", id: "note-2")
        let third = PulauNotification(app: "com.apple.MobileSMS", title: "Messages", body: "Third", id: "note-3")

        presenter.recordHistory(first)
        presenter.recordHistory(second)
        presenter.recordHistory(third)

        XCTAssertEqual(presenter.notificationHistory, [third, second, first])
        XCTAssertEqual(presenter.latestHistoryNotification, third)

        presenter.replayHistoryNotification(second)
        presenter.replayHistoryNotification(first)
        presenter.replayLatestHistoryNotification()

        XCTAssertEqual(replayed, [second, first, third])
    }

    func testIdlePageNavigationTracksDirectionAndRespectsAvailablePages() {
        let presenter = BannerPresenter()
        let allPages: [IslandIdlePage] = [.usage, .vault, .clipboard, .commands, .shelf, .battery]

        XCTAssertEqual(IslandIdlePage.allCases, allPages)
        XCTAssertEqual(IslandIdlePage.clipboard.title, "Clipboard")
        XCTAssertEqual(IslandIdlePage.commands.title, "Commands")
        XCTAssertEqual(IslandIdlePage.shelf.title, "Shelf")
        XCTAssertEqual(presenter.activeIdlePage, .usage)
        XCTAssertFalse(presenter.isVaultPageVisible)

        // Stepping past the left edge is a no-op.
        XCTAssertFalse(presenter.stepIdlePage(delta: -1, availablePages: allPages))
        XCTAssertEqual(presenter.activeIdlePage, .usage)

        // Usage → Vault → Clipboard → Commands → Shelf → Battery (forward direction = +1).
        XCTAssertTrue(presenter.stepIdlePage(delta: 1, availablePages: allPages))
        XCTAssertEqual(presenter.activeIdlePage, .vault)
        XCTAssertTrue(presenter.isVaultPageVisible)
        XCTAssertEqual(presenter.pageSlideDirection, 1)

        XCTAssertTrue(presenter.stepIdlePage(delta: 1, availablePages: allPages))
        XCTAssertEqual(presenter.activeIdlePage, .clipboard)
        XCTAssertFalse(presenter.isVaultPageVisible)
        XCTAssertEqual(presenter.pageSlideDirection, 1)

        XCTAssertTrue(presenter.stepIdlePage(delta: 1, availablePages: allPages))
        XCTAssertEqual(presenter.activeIdlePage, .commands)
        XCTAssertFalse(presenter.isVaultPageVisible)
        XCTAssertEqual(presenter.pageSlideDirection, 1)

        XCTAssertTrue(presenter.stepIdlePage(delta: 1, availablePages: allPages))
        XCTAssertEqual(presenter.activeIdlePage, .shelf)
        XCTAssertFalse(presenter.isVaultPageVisible)
        XCTAssertEqual(presenter.pageSlideDirection, 1)

        XCTAssertTrue(presenter.stepIdlePage(delta: 1, availablePages: allPages))
        XCTAssertEqual(presenter.activeIdlePage, .battery)
        XCTAssertFalse(presenter.isVaultPageVisible)
        XCTAssertEqual(presenter.pageSlideDirection, 1)

        // Stepping past the right edge is a no-op.
        XCTAssertFalse(presenter.stepIdlePage(delta: 1, availablePages: allPages))

        // Battery → Shelf → Commands → Clipboard → Vault → Usage (backward direction = -1).
        XCTAssertTrue(presenter.stepIdlePage(delta: -1, availablePages: allPages))
        XCTAssertEqual(presenter.activeIdlePage, .shelf)
        XCTAssertEqual(presenter.pageSlideDirection, -1)

        XCTAssertTrue(presenter.stepIdlePage(delta: -1, availablePages: allPages))
        XCTAssertEqual(presenter.activeIdlePage, .commands)
        XCTAssertEqual(presenter.pageSlideDirection, -1)

        XCTAssertTrue(presenter.stepIdlePage(delta: -1, availablePages: allPages))
        XCTAssertEqual(presenter.activeIdlePage, .clipboard)
        XCTAssertEqual(presenter.pageSlideDirection, -1)

        XCTAssertTrue(presenter.stepIdlePage(delta: -1, availablePages: allPages))
        XCTAssertEqual(presenter.activeIdlePage, .vault)
        XCTAssertEqual(presenter.pageSlideDirection, -1)

        XCTAssertTrue(presenter.stepIdlePage(delta: -1, availablePages: allPages))
        XCTAssertEqual(presenter.activeIdlePage, .usage)
        XCTAssertEqual(presenter.pageSlideDirection, -1)

        // When Vault is disabled, stepping forward jumps Usage → Clipboard → Commands → Shelf → Battery.
        let withoutVault: [IslandIdlePage] = [.usage, .clipboard, .commands, .shelf, .battery]
        XCTAssertTrue(presenter.stepIdlePage(delta: 1, availablePages: withoutVault))
        XCTAssertEqual(presenter.activeIdlePage, .clipboard)
        XCTAssertEqual(presenter.pageSlideDirection, 1)

        // When Clipboard, Commands, and Shelf are disabled, stepping forward/backward skips them (Vault ↔ Battery).
        presenter.setIdlePage(.vault)
        let withoutClipboardCommandsAndShelf: [IslandIdlePage] = [.usage, .vault, .battery]
        XCTAssertTrue(presenter.stepIdlePage(delta: 1, availablePages: withoutClipboardCommandsAndShelf))
        XCTAssertEqual(presenter.activeIdlePage, .battery)
        XCTAssertEqual(presenter.pageSlideDirection, 1)
        XCTAssertTrue(presenter.stepIdlePage(delta: -1, availablePages: withoutClipboardCommandsAndShelf))
        XCTAssertEqual(presenter.activeIdlePage, .vault)
        XCTAssertEqual(presenter.pageSlideDirection, -1)

        // Transient content resets idle paging back to Usage.
        presenter.present(PulauNotification(app: "com.apple.mail", title: "Hi", body: ""))
        XCTAssertEqual(presenter.activeIdlePage, .usage)
    }

    func testPresenterPresentsAndClearsImageCompressCard() throws {
        let suiteName = "BannerPresenterImageCompressTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pulau-img-presenter-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let imageURL = tempDir.appendingPathComponent("sample.png")
        // Minimal valid 1x1 transparent PNG.
        let pngData = Data([
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
            0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
            0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
            0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
            0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
            0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
            0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
            0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
            0x42, 0x60, 0x82,
        ])
        try pngData.write(to: imageURL)

        let store = ImageCompressStore(defaults: defaults)
        defer {
            store.beginNextAfterDismissal()
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }
        store.isEnabled = true
        store.enqueue([imageURL])
        let job = try XCTUnwrap(store.current)

        let presenter = BannerPresenter()
        presenter.setIdlePage(.shelf)
        presenter.presentImageCompress(job)

        XCTAssertEqual(presenter.imageCompressJob?.id, job.id)
        XCTAssertEqual(presenter.state, .full)
        XCTAssertEqual(presenter.activeIdlePage, .usage)
        XCTAssertTrue(presenter.hasImportantContent)
        XCTAssertTrue(presenter.hasExpandedTransientContent)
        XCTAssertEqual(presenter.activeContentDescriptor, IslandContentRegistry.compressProgress)
        XCTAssertEqual(presenter.presentationHeight, 170)

        presenter.updateMeasuredImageCompressHeight(210)
        XCTAssertEqual(presenter.presentationHeight, 210)

        // Click-outside must not dismiss an active image compress job.
        presenter.clickOutside()
        XCTAssertEqual(presenter.imageCompressJob?.id, job.id)
        XCTAssertEqual(presenter.state, .full)

        // Agent requests preempt and restore the image compress card on clear.
        let request = PiAgentRequest(payload: PiRequestPayload(
            id: "req-img",
            sessionId: "s",
            kind: .question,
            title: "Pick",
            context: nil,
            questions: [PiQuestion(id: "q", prompt: "Which?", kind: .choice, options: ["A"], required: false)],
            toolName: nil,
            toolInput: nil,
            createdAt: Date()
        ))
        presenter.presentAgentRequest(request)
        XCTAssertNotNil(presenter.agentRequest)
        presenter.clearAgentRequest()
        XCTAssertNil(presenter.agentRequest)
        XCTAssertEqual(presenter.imageCompressJob?.id, job.id)
        XCTAssertEqual(presenter.state, .full)

        presenter.clearImageCompress()
        XCTAssertNil(presenter.imageCompressJob)
        XCTAssertNil(presenter.measuredImageCompressHeight)
        XCTAssertFalse(presenter.hasImportantContent)
        XCTAssertEqual(presenter.state, .collapsed)
    }
}
