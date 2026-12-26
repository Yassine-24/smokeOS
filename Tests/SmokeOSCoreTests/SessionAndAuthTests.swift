import XCTest
@testable import SmokeOSCore

final class SessionAndAuthTests: XCTestCase {
    func testPKCEMatchesSlackExample() {
        XCTAssertEqual(
            PKCE.challengeS256(for: "secretpassword"),
            "ldMBaaWcQYtSATMV_IG8mf3wp7A6EW80arYoSW80ntU"
        )
        let pair = PKCE.makePair()
        XCTAssertGreaterThanOrEqual(pair.verifier.count, 43)
        XCTAssertEqual(pair.method, "S256")
        XCTAssertEqual(pair.challenge, PKCE.challengeS256(for: pair.verifier))
    }

    func testSHA256EmptyAndAbc() {
        let empty = SHA256Digest.hash(Data()).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(empty, "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        let abc = SHA256Digest.hash(Data("abc".utf8)).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(abc, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testCredentialFileParseDoesNotRequireWriting() throws {
        let json = """
        {"access_token":"xoxe.xoxp-test-token","refresh_token":"xoxe-1-refresh","expires_in":43200,"scopes":"chat:write,groups:history","team_id":"T123"}
        """.data(using: .utf8)!
        let credential = try CredentialFile.parse(json)
        XCTAssertTrue(credential.isUserToken)
        XCTAssertEqual(credential.scopeSet, ["chat:write", "groups:history"])
        XCTAssertEqual(credential.teamID, "T123")
    }

    func testOAuthResponseParsingAcceptsNestedUserToken() throws {
        let json: [String: Any] = [
            "ok": true,
            "team": ["id": "T999"],
            "authed_user": [
                "id": "U123",
                "scope": "chat:write,groups:history",
                "access_token": "xoxe.xoxp-abc",
                "refresh_token": "xoxe-1-def",
                "expires_in": 43200,
            ],
        ]
        let parsed = try SlackOAuth.parseTokenResponse(json, obtainedAt: Date())
        XCTAssertEqual(parsed.credential.accessToken, "xoxe.xoxp-abc")
        XCTAssertEqual(parsed.userID, "U123")
        XCTAssertEqual(parsed.credential.teamID, "T999")
    }

    func testDemoAskNeverNeedsLiveClientAndLocalTimerDoesNotPost() async {
        let demo = DemoTransport(pollsBeforeReply: 0)
        let clock = ManualWaitClock()
        let waiter = ReplyWaiter(timeout: 9, pollInterval: 2, clock: clock, sleeper: ImmediateWaitSleeper(clock: clock))
        let session = BridgeSession(settings: AppSettings(liveSlackEnabled: false), demoClient: demo, waiter: waiter)

        let local = await session.ask("timer 25")
        XCTAssertTrue(local.ok)
        XCTAssertTrue(local.local)
        XCTAssertEqual(local.answer, "Timer set for 25 minutes.")
        let postsAfterLocal = await demo.postedTexts
        XCTAssertTrue(postsAfterLocal.isEmpty)

        let asked = await session.ask("Name one planet.")
        XCTAssertTrue(asked.ok)
        XCTAssertEqual(asked.answer, "Neptune.")
        XCTAssertEqual(asked.mode, .demo)
        let posts = await demo.postedTexts
        XCTAssertEqual(posts.count, 1)
        XCTAssertTrue(posts[0].contains("End your reply with DONE "))
        XCTAssertFalse(posts[0].contains("one short, complete, useful sentence"))
        XCTAssertFalse(posts[0].contains("Do not give a two-word answer or extra background"))
        XCTAssertTrue(posts[0].contains("<@\(SmokeConfig.smokeUserID)>"))
        XCTAssertTrue(posts[0].contains("Name one planet."))
        XCTAssertFalse(posts[0].contains("xox"))
    }

    func testUncertainSendDoesNotRetry() async {
        let client = ScriptedSlackClient()
        await client.setPostError(.network("offline"))
        let session = BridgeSession(
            settings: AppSettings(liveSlackEnabled: true),
            liveClient: client,
            waiter: ReplyWaiter(timeout: 5, pollInterval: 2, clock: ManualWaitClock(), sleeper: ImmediateWaitSleeper(clock: ManualWaitClock()))
        )
        let result = await session.ask("Name one planet.")
        XCTAssertFalse(result.ok)
        XCTAssertTrue(result.sendUncertain)
        let posts = await client.postCount
        XCTAssertEqual(posts, 1)
        let second = await session.ask("Name one planet.")
        // A later explicit ask is a new user action, still only one post per ask.
        let postsAfterSecondAsk = await client.postCount
        XCTAssertEqual(postsAfterSecondAsk, 2)
        XCTAssertTrue(second.sendUncertain)
    }

    func testCheckAgainDoesNotPostAgain() async {
        let markerHolder = MarkerBox()
        let client = ScriptedSlackClient(
            postResult: SlackPostResult(ok: true, httpStatus: 200, channel: SmokeConfig.channelID, ts: "1000.000100"),
            repliesPages: [SlackReadResult(ok: true, httpStatus: 200, messages: [])],
            historyPages: [SlackReadResult(ok: true, httpStatus: 200, messages: [])]
        )
        let clock = ManualWaitClock()
        let session = BridgeSession(
            settings: AppSettings(liveSlackEnabled: true, replyTimeout: 5),
            liveClient: client,
            waiter: ReplyWaiter(timeout: 5, pollInterval: 3, clock: clock, sleeper: ImmediateWaitSleeper(clock: clock))
        )
        let first = await session.ask("Name one planet.")
        XCTAssertFalse(first.ok)
        XCTAssertTrue(first.canCheckAgain)
        let postsAfterAsk = await client.postCount
        XCTAssertEqual(postsAfterAsk, 1)

        let reply = SlackMessage(
            user: SmokeConfig.smokeUserID,
            ts: "1012.0",
            text: "Neptune. \(first.marker ?? "")",
            botID: "B0"
        )
        await client.replaceReplies([SlackReadResult(ok: true, httpStatus: 200, messages: [reply])])
        let second = await session.checkAgain()
        XCTAssertTrue(second.ok)
        XCTAssertEqual(second.answer, "Neptune.")
        let postsAfterCheck = await client.postCount
        XCTAssertEqual(postsAfterCheck, 1)
        _ = markerHolder
    }

    func testRedactionScrubsTokens() {
        let scrubbed = Redaction.scrub("token xoxe.xoxp-abc123 and xoxe-1-refresh")
        XCTAssertFalse(scrubbed.contains("xoxe.xoxp-abc123"))
        XCTAssertTrue(scrubbed.contains("[redacted]"))
    }

    func testDefaultSettingsStayOffline() {
        let settings = AppSettings()
        XCTAssertFalse(settings.liveSlackEnabled)
        XCTAssertFalse(settings.launchAtLogin)
    }
}

private final class MarkerBox: @unchecked Sendable {}

extension ScriptedSlackClient {
    func setPostError(_ error: SlackTransportError) {
        postError = error
    }

    func replaceReplies(_ pages: [SlackReadResult]) {
        repliesPages = pages
        repliesCount = 0
    }
}
