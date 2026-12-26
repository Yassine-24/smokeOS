import XCTest
@testable import SmokeOSCore

final class ReplyWaiterTests: XCTestCase {
    func testTimeoutWhenNoMatchingReplyArrives() async {
        let client = ScriptedSlackClient(
            repliesPages: [SlackReadResult(ok: true, httpStatus: 200, messages: [])],
            historyPages: [SlackReadResult(ok: true, httpStatus: 200, messages: [])]
        )
        let clock = ManualWaitClock()
        let waiter = ReplyWaiter(
            timeout: 9,
            pollInterval: 3,
            clock: clock,
            sleeper: ImmediateWaitSleeper(clock: clock)
        )
        let pending = PendingAsk(
            question: "Name one planet.",
            marker: CompletionMarker(hex: "aaaaaaaa"),
            sentTS: "1000.000100",
            channelID: SmokeConfig.channelID,
            smokeUserID: SmokeConfig.smokeUserID
        )
        let outcome = await waiter.wait(client: client, pending: pending)
        XCTAssertEqual(outcome.status, .timeout)
        XCTAssertNil(outcome.reply)
        XCTAssertGreaterThan(outcome.polls, 0)
        let posts = await client.postCount
        XCTAssertEqual(posts, 0)
    }

    func testFindsReplyInHistoryFallbackAndIgnoresDuplicateLater() async {
        let marker = "DONE 11177e7a"
        let first = SlackMessage(user: SmokeConfig.smokeUserID, ts: "1005.0", text: "Saturn. \(marker)", botID: "B1")
        let duplicate = SlackMessage(user: SmokeConfig.smokeUserID, ts: "1008.0", text: "Saturn again. \(marker)")
        let client = ScriptedSlackClient(
            repliesPages: [SlackReadResult(ok: true, httpStatus: 200, messages: [])],
            historyPages: [SlackReadResult(ok: true, httpStatus: 200, messages: [first, duplicate])]
        )
        let clock = ManualWaitClock()
        let waiter = ReplyWaiter(timeout: 9, pollInterval: 3, clock: clock, sleeper: ImmediateWaitSleeper(clock: clock))
        let pending = PendingAsk(
            question: "Name one planet.",
            marker: CompletionMarker(hex: "11177e7a"),
            sentTS: "1000.000100",
            channelID: SmokeConfig.channelID,
            smokeUserID: SmokeConfig.smokeUserID
        )
        let outcome = await waiter.wait(client: client, pending: pending)
        XCTAssertEqual(outcome.status, .received)
        XCTAssertEqual(outcome.reply?.ts, "1005.0")
        XCTAssertEqual(outcome.reply?.text, "Saturn. \(marker)")
    }

    func testLateReplyCanBeFoundOnASecondWaitWithoutPosting() async {
        let marker = CompletionMarker(hex: "bbbbbbbb")
        let reply = SlackMessage(user: SmokeConfig.smokeUserID, ts: "1010.0", text: "Late. \(marker.text)")
        let client = ScriptedSlackClient(
            repliesPages: [SlackReadResult(ok: true, httpStatus: 200, messages: [])],
            historyPages: [SlackReadResult(ok: true, httpStatus: 200, messages: [])]
        )
        let clock = ManualWaitClock()
        let waiter = ReplyWaiter(timeout: 5, pollInterval: 3, clock: clock, sleeper: ImmediateWaitSleeper(clock: clock))
        let pending = PendingAsk(
            question: "Name one planet.",
            marker: marker,
            sentTS: "1000.000100",
            channelID: SmokeConfig.channelID,
            smokeUserID: SmokeConfig.smokeUserID
        )
        let first = await waiter.wait(client: client, pending: pending)
        XCTAssertEqual(first.status, .timeout)
        await client.replaceReplies([SlackReadResult(ok: true, httpStatus: 200, messages: [reply])])
        let second = await waiter.wait(client: client, pending: pending)
        XCTAssertEqual(second.status, .received)
        XCTAssertEqual(second.reply?.text, "Late. \(marker.text)")
        let posts = await client.postCount
        XCTAssertEqual(posts, 0)
    }

    func testFatalReadErrorStopsWithoutRetryingTheSend() async {
        let client = ScriptedSlackClient(
            repliesPages: [SlackReadResult(ok: false, error: "invalid_auth", httpStatus: 200)],
            historyPages: [SlackReadResult(ok: false, error: "invalid_auth", httpStatus: 200)]
        )
        let clock = ManualWaitClock()
        let waiter = ReplyWaiter(timeout: 9, pollInterval: 3, clock: clock, sleeper: ImmediateWaitSleeper(clock: clock))
        let pending = PendingAsk(
            question: "Name one planet.",
            marker: CompletionMarker(hex: "cccccccc"),
            sentTS: "1000.000100",
            channelID: SmokeConfig.channelID,
            smokeUserID: SmokeConfig.smokeUserID
        )
        let outcome = await waiter.wait(client: client, pending: pending)
        XCTAssertEqual(outcome.status, .readError)
        XCTAssertEqual(outcome.readError, "invalid_auth")
        let posts = await client.postCount
        XCTAssertEqual(posts, 0)
    }
}
