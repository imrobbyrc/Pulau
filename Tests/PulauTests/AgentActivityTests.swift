import XCTest
@testable import Pulau

@MainActor
final class AgentActivityTests: XCTestCase {
    private func report(_ id: String, _ state: RexAgentState, _ agent: RexAgent = .pi,
                       child: Bool = false, title: String? = nil,
                       kind: RexAttentionKind? = nil, message: String? = nil) -> RexAgentReport {
        RexAgentReport(agent: agent, state: state, isSubagent: child, identity: id,
                       taskTitle: title, statusMessage: message, attentionKind: kind)
    }

    func testSelectingActivityTabExpandsIsland() {
        let presenter = BannerPresenter()
        presenter.selectActivity()
        XCTAssertEqual(presenter.selectedTab, .activity)
        XCTAssertEqual(presenter.state, .full)
    }

    func testHorizontalSwipeChangesPageOnlyPastThreshold() {
        let presenter = BannerPresenter()
        presenter.handleHorizontalSwipe(-50)
        XCTAssertEqual(presenter.selectedTab, .activity)
        presenter.handleHorizontalSwipe(50)
        XCTAssertEqual(presenter.selectedTab, .usage)
        presenter.handleHorizontalSwipe(-20)
        XCTAssertEqual(presenter.selectedTab, .usage)
    }

    func testNeedsInputBannerShowsRexKindAndAgentAndExpandsOnce() {
        let presenter = BannerPresenter()
        let blocked = report("session|block|Pi", .blocked, title: "Write config",
                             kind: .permission, message: "Approve the file write?")
        presenter.updateAgentActivity(RexSnapshot(connection: .connected, reports: [blocked]))
        XCTAssertEqual(presenter.note?.title, "Permission needed")
        XCTAssertEqual(presenter.note?.body, "Pi — Write config — Approve the file write?")
        XCTAssertEqual(presenter.state, .full)
        XCTAssertEqual(presenter.selectedTab, .activity)

        presenter.clear()
        let generation = presenter.generation
        presenter.updateAgentActivity(RexSnapshot(connection: .connected, reports: [blocked]))
        XCTAssertEqual(presenter.generation, generation)

        let changed = report("session|block|Pi", .blocked, title: "Push",
                             kind: .question, message: "Approve push?")
        presenter.updateAgentActivity(RexSnapshot(connection: .connected, reports: [changed]))
        XCTAssertNotEqual(presenter.generation, generation)
        XCTAssertEqual(presenter.note?.title, "Your answer needed")
        XCTAssertEqual(presenter.note?.body, "Pi — Push — Approve push?")
    }

    func testNeedsInputPreemptsOrdinaryNotification() {
        let presenter = BannerPresenter()
        var preempted = false
        presenter.onAgentActionPreempt = { preempted = true }
        presenter.present(PulauNotification(app: "mail", title: "Inbox", body: "New message"))

        presenter.updateAgentActivity(RexSnapshot(connection: .connected, reports: [
            report("session|block|Pi", .blocked, title: "Write config",
                   kind: .permission, message: "Approve the file write?")
        ]))

        XCTAssertTrue(preempted)
        XCTAssertEqual(presenter.note?.title, "Permission needed")
        XCTAssertEqual(presenter.state, .full)
        XCTAssertNotNil(presenter.activeActionKey)
    }

    func testSubagentAwaitingParentDoesNotTriggerUserAttention() {
        let presenter = BannerPresenter()
        presenter.updateAgentActivity(RexSnapshot(connection: .connected, reports: [
            report("child", .blocked, child: true, title: "Review")
        ]))
        XCTAssertNil(presenter.note)
        XCTAssertEqual(presenter.state, .collapsed)
    }

    func testBlockedSubagentIsSurfaced() {
        let presenter = BannerPresenter()
        presenter.updateAgentActivity(RexSnapshot(connection: .connected, reports: [
            report("child", .blocked, child: true, title: "Review", kind: .auth, message: "Sign in")
        ]))
        XCTAssertEqual(presenter.note?.title, "Sign-in needed")
        XCTAssertEqual(presenter.note?.body, "Pi subagent — Review — Sign in")
    }

    func testMultipleBlockedAgentsSurfaceOneAtATime() {
        let presenter = BannerPresenter()
        let first = report("a", .blocked, title: "First", kind: .question, message: "First question")
        let second = report("b", .blocked, .codex, title: "Second", kind: .permission, message: "Second question")
        presenter.updateAgentActivity(RexSnapshot(connection: .connected, reports: [second, first]))
        XCTAssertEqual(presenter.note?.body, "Pi — First — First question")

        presenter.clear()
        XCTAssertEqual(presenter.note?.body, "Codex — Second — Second question")
    }
}
