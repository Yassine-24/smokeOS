import XCTest
@testable import SmokeOSCore

final class NotificationTests: XCTestCase {
    func testOtherHostThreadIsNotAnUpdate() async {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let engine = NotificationEngine(fileURL: url, state: NotificationState())
        await engine.prepare(now: Date(timeIntervalSince1970: 100))
        let fresh = await engine.ingest([
            SlackMessage(user: SmokeConfig.smokeUserID, ts: "102.0", text: "Working", threadTS: "101.0"),
            SlackMessage(user: SmokeConfig.ownerUserID, ts: "101.0",
                         text: "<@\(SmokeConfig.smokeUserID)> Planet? End your reply with DONE aabbccdd"),
            SlackMessage(user: SmokeConfig.smokeUserID, ts: "103.0", text: "Genuine update")
        ])
        XCTAssertEqual(fresh.map(\.text), ["Genuine update"])
        let reloaded = NotificationEngine(fileURL: url)
        let later = await reloaded.ingest([
            SlackMessage(user: SmokeConfig.smokeUserID, ts: "104.0", text: "Still working", threadTS: "101.0")
        ])
        XCTAssertTrue(later.isEmpty)
    }

    func testIgnoresOtherUsersAndQuestionReplies() {
        let questionTS: Set<String> = ["1000.000100"]
        let markers: Set<String> = ["DONE abcd1234"]
        XCTAssertFalse(
            UnsolicitedUpdateMatcher.isUnsolicitedUpdate(
                SlackMessage(user: SmokeConfig.ownerUserID, ts: "1001.0", text: "overnight test"),
                questionTS: questionTS,
                questionMarkers: markers
            )
        )
        XCTAssertFalse(
            UnsolicitedUpdateMatcher.isUnsolicitedUpdate(
                SlackMessage(user: SmokeConfig.smokeUserID, ts: "1002.0", text: "Neptune. DONE abcd1234"),
                questionTS: questionTS,
                questionMarkers: markers
            )
        )
        XCTAssertFalse(
            UnsolicitedUpdateMatcher.isUnsolicitedUpdate(
                SlackMessage(user: SmokeConfig.smokeUserID, ts: "1003.0", text: "Thread reply", threadTS: "1000.000100"),
                questionTS: questionTS,
                questionMarkers: markers
            )
        )
        XCTAssertTrue(
            UnsolicitedUpdateMatcher.isUnsolicitedUpdate(
                SlackMessage(user: SmokeConfig.smokeUserID, ts: "1004.0", text: "Standup starts in 10 minutes.", botID: "B0DEMO"),
                questionTS: questionTS,
                questionMarkers: markers
            )
        )
        XCTAssertFalse(
            UnsolicitedUpdateMatcher.isUnsolicitedUpdate(
                SlackMessage(user: SmokeConfig.smokeUserID, ts: "1005.0", text: "Saturn. DONE 11177e7a"),
                questionTS: [],
                questionMarkers: []
            )
        )
        XCTAssertFalse(
            UnsolicitedUpdateMatcher.isUnsolicitedUpdate(
                SlackMessage(user: SmokeConfig.smokeUserID, ts: "1006.0", text: "Bridge answer. done E79AF872"),
                questionTS: [],
                questionMarkers: []
            )
        )
        XCTAssertTrue(
            UnsolicitedUpdateMatcher.isUnsolicitedUpdate(
                SlackMessage(user: SmokeConfig.smokeUserID, ts: "1007.0", text: "Package arrived. DONE soon"),
                questionTS: [],
                questionMarkers: []
            )
        )
    }

    func testFirstEnablementIgnoresHistoryAtOrBeforeStart() async {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("smoke-notify-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let engine = NotificationEngine(fileURL: url, state: NotificationState())
        let now = Date(timeIntervalSince1970: 2_000)
        await engine.prepare(now: now)
        let cursor = await engine.state.cursorTS
        let baseline = await engine.state.baselineTS
        XCTAssertEqual(cursor, SlackTimestamp.string(from: now))
        XCTAssertEqual(baseline, cursor)
        let oldest = await engine.historyOldest(now: now)
        XCTAssertEqual(oldest, SlackTimestamp.lookback(from: cursor!, seconds: SmokeConfig.updateLookbackSeconds))

        let ignored = await engine.ingest(
            [
                SlackMessage(user: SmokeConfig.smokeUserID, ts: "1999.0", text: "Old update"),
                SlackMessage(user: SmokeConfig.smokeUserID, ts: SlackTimestamp.string(from: now), text: "At enablement"),
            ],
            now: now
        )
        XCTAssertTrue(ignored.isEmpty)
        let unreadAfterHistory = await engine.unreadCount
        XCTAssertEqual(unreadAfterHistory, 0)
        let cursorAfterHistory = await engine.state.cursorTS
        XCTAssertEqual(cursorAfterHistory, cursor)

        let fresh = await engine.ingest(
            [SlackMessage(user: SmokeConfig.smokeUserID, ts: "2000.000001", text: "New update")],
            now: now
        )
        XCTAssertEqual(fresh.map(\.text), ["New update"])
    }

    func testCatchUpAfterRestartNotifiesMissedUpdatesOnce() async {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("smoke-notify-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let engine = NotificationEngine(fileURL: url, state: NotificationState())
        await engine.prepare(now: Date(timeIntervalSince1970: 2_000))
        _ = await engine.ingest([
            SlackMessage(user: SmokeConfig.smokeUserID, ts: "2100.0", text: "Seen before close"),
        ])

        let reloaded = NotificationEngine(fileURL: url)
        let caughtUp = await reloaded.ingest([
            SlackMessage(user: SmokeConfig.smokeUserID, ts: "2099.0", text: "Late history before cursor"),
            SlackMessage(user: SmokeConfig.smokeUserID, ts: "2100.0", text: "Seen before close"),
            SlackMessage(user: SmokeConfig.smokeUserID, ts: "2200.0", text: "Missed while closed"),
        ])
        XCTAssertEqual(caughtUp.map(\.text), ["Late history before cursor", "Missed while closed"])
        let again = await reloaded.ingest([
            SlackMessage(user: SmokeConfig.smokeUserID, ts: "2200.0", text: "Missed while closed"),
        ])
        XCTAssertTrue(again.isEmpty)
        let unread = await reloaded.unreadCount
        XCTAssertEqual(unread, 3)
    }

    func testDedupesByTimestampAndPersistsUnreadState() async {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("smoke-notify-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let engine = NotificationEngine(fileURL: url, state: NotificationState(initialized: true, cursorTS: "1000.0"))
        await engine.rememberQuestion(ts: "1500.0", marker: "DONE deadbeef")
        let first = await engine.ingest([
            SlackMessage(user: SmokeConfig.smokeUserID, ts: "1501.0", text: "Answer. DONE deadbeef"),
            SlackMessage(user: SmokeConfig.smokeUserID, ts: "1502.0", text: "Package arrived."),
            SlackMessage(user: "UOTHER", ts: "1503.0", text: "Ignore me"),
            SlackMessage(user: SmokeConfig.smokeUserID, ts: "1503.5", text: "Python bridge answer. DONE 11177e7a"),
        ])
        XCTAssertEqual(first.map(\.text), ["Package arrived."])
        let second = await engine.ingest([
            SlackMessage(user: SmokeConfig.smokeUserID, ts: "1502.0", text: "Package arrived."),
            SlackMessage(user: SmokeConfig.smokeUserID, ts: "1504.0", text: "Second update."),
        ])
        XCTAssertEqual(second.map(\.text), ["Second update."])
        let unreadBeforeReload = await engine.unreadCount
        XCTAssertEqual(unreadBeforeReload, 2)

        let reloaded = NotificationEngine(fileURL: url)
        let unreadAfterReload = await reloaded.unreadCount
        XCTAssertEqual(unreadAfterReload, 2)
        await reloaded.markAllRead()
        let unreadAfterRead = await reloaded.unreadCount
        XCTAssertEqual(unreadAfterRead, 0)
        await reloaded.clearAll()
        let remaining = await reloaded.allNotifications
        XCTAssertTrue(remaining.isEmpty)
    }

    func testDemoSimulationDoesNotNeedSlack() async {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("smoke-notify-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let engine = NotificationEngine(fileURL: url, state: NotificationState())
        let item = await engine.simulate(text: "Demo update from Smoke. Nothing was sent to Slack.")
        XCTAssertTrue(item.text.contains("Nothing was sent to Slack"))
        let demoUnread = await engine.unreadCount
        XCTAssertEqual(demoUnread, 1)
    }

    func testPollerReadsHistoryAndBacksOff() async throws {
        let client = ScriptedSlackClient(
            historyPages: [
                SlackReadResult(
                    ok: true,
                    httpStatus: 200,
                    messages: [
                        SlackMessage(user: SmokeConfig.smokeUserID, ts: "2001.0", text: "Periodic update"),
                    ]
                ),
            ]
        )
        let messages = try await UpdatePoller.fetchMessages(client: client, oldest: "2000.0")
        XCTAssertEqual(messages.first?.text, "Periodic update")
        let historyReads = await client.historyCount
        XCTAssertEqual(historyReads, 1)
        XCTAssertEqual(UpdatePoller.backoff(after: SlackTransportError.rateLimited(12), failures: 1), 12)
        XCTAssertGreaterThan(UpdatePoller.backoff(after: SlackTransportError.network("offline"), failures: 3), SmokeConfig.updatePollInterval)
    }
}
