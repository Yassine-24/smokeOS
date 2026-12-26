import XCTest
@testable import SmokeOSCore

final class ReplyMatcherTests: XCTestCase {
    func testScopeDetectionMatchesPhase1() {
        XCTAssertEqual(SlackScopes.parse("chat:write groups:history"), ["chat:write", "groups:history"])
        XCTAssertEqual(SlackScopes.parse(["chat:write", "groups:history"]), ["chat:write", "groups:history"])
        XCTAssertFalse(SlackScopes.hasReadScope(["chat:write"], channelID: SmokeConfig.channelID))
        XCTAssertTrue(SlackScopes.hasReadScope(["chat:write", "groups:history"], channelID: SmokeConfig.channelID))
        XCTAssertFalse(SlackScopes.hasReadScope(["chat:write", "groups:history"], channelID: "D0D0BGJLHRP"))
        XCTAssertTrue(SlackScopes.hasReadScope(["chat:write", "im:history"], channelID: "D0D0BGJLHRP"))
    }

    func testIgnoresEchoOldUnrelatedAndPicksEarliestMarkerMatch() {
        let marker = "DONE a1b2c3d4"
        let sentTS = "1000.000100"
        let messages = [
            SlackMessage(user: SmokeConfig.ownerUserID, ts: "1000.000100", text: "<@\(SmokeConfig.smokeUserID)> Hi. \(marker)"),
            SlackMessage(user: SmokeConfig.smokeUserID, ts: "999.000000", text: "Old. \(marker)"),
            SlackMessage(user: SmokeConfig.smokeUserID, ts: "1005.000000", text: "Checking..."),
            SlackMessage(user: SmokeConfig.smokeUserID, ts: "1019.883000", text: "Valencia. \(marker)"),
            SlackMessage(user: SmokeConfig.smokeUserID, ts: "1025.000000", text: "Duplicate. \(marker)"),
        ]
        let hit = SlackReplyMatcher.findMatchingReply(
            messages: messages,
            smokeUserID: SmokeConfig.smokeUserID,
            sentTS: sentTS,
            marker: marker
        )
        XCTAssertEqual(hit?.ts, "1019.883000")
        XCTAssertEqual(hit?.text?.hasPrefix("Valencia."), true)
    }

    func testAcceptsSmokeEvenWhenBotMetadataIsPresent() {
        let marker = "DONE e79af872"
        let messages = [
            SlackMessage(
                user: SmokeConfig.smokeUserID,
                ts: "1798274829.565739",
                text: "Neptune. \(marker)",
                botID: "B0D07MZ39V4",
                appID: "A0D1427B00G",
                subtype: nil
            ),
        ]
        let hit = SlackReplyMatcher.findMatchingReply(
            messages: messages,
            smokeUserID: SmokeConfig.smokeUserID,
            sentTS: "1798274811.163739",
            marker: marker
        )
        XCTAssertEqual(hit?.text, "Neptune. \(marker)")
    }

    func testRejectsWrongMarkerAndWrongUser() {
        let messages = [
            SlackMessage(user: SmokeConfig.smokeUserID, ts: "2000.1", text: "Saturn. DONE deadbeef"),
            SlackMessage(user: "UOTHER", ts: "2000.2", text: "Saturn. DONE 11177e7a"),
        ]
        let hit = SlackReplyMatcher.findMatchingReply(
            messages: messages,
            smokeUserID: SmokeConfig.smokeUserID,
            sentTS: "1999.0",
            marker: "DONE 11177e7a"
        )
        XCTAssertNil(hit)
    }

    func testAnswerFormatterRemovesMarker() {
        let display = AnswerFormatter.displayAnswer(from: "Neptune. DONE e79af872", marker: "DONE e79af872")
        XCTAssertEqual(display, "Neptune.")
    }

    func testOutboundTextUsesVerifiedRootFormat() {
        let marker = CompletionMarker(hex: "d5b4a0d7")
        let text = OutboundMessage.slackText(
            question: "Name my top 3 internships i want to apply to soon",
            smokeUserID: SmokeConfig.smokeUserID,
            marker: marker
        )
        XCTAssertEqual(
            text,
            "<@U0D09EK1C4S> Name my top 3 internships i want to apply to soon End your reply with DONE d5b4a0d7"
        )
        XCTAssertFalse(text.contains("one short, complete, useful sentence"))
        XCTAssertFalse(text.contains("Do not give a two-word answer"))
        XCTAssertTrue(text.hasPrefix("<@U0D09EK1C4S> "))
        XCTAssertTrue(text.contains("Name my top 3 internships i want to apply to soon"))
        XCTAssertTrue(text.hasSuffix("DONE d5b4a0d7"))
    }
}
