import XCTest
@testable import SmokeOSCore

final class ClockSlackTests: XCTestCase, @unchecked Sendable {
    func testSendAndBothRecoveryPaths() async throws {
        let id = "abcd123456789012"
        let owner = SlackMessage(user: SmokeConfig.ownerUserID, ts: "1000.000100",
                                 text: "<@\(SmokeConfig.smokeUserID)> Planet? End your reply with DONE abcd1234")
        let reply = SlackMessage(user: SmokeConfig.smokeUserID, ts: "1002.000100",
                                 text: "Neptune. DONE abcd1234")
        for step in 0...2 {
            let client = ScriptedSlackClient(
                repliesPages: [SlackReadResult(ok: true, httpStatus: 200, messages: [reply])],
                historyPages: [SlackReadResult(ok: true, httpStatus: 200, messages: [owner])])
            let answer = try await ClockSlack.answer(client: client, id: id,
                question: step == 0 ? "Planet?" : nil, root: step == 1 ? owner.ts : nil) { ts in
                XCTAssertEqual(ts, "1000.000100")
            }
            XCTAssertEqual(answer, "Neptune.")
            let posts = await client.postCount
            XCTAssertEqual(posts, step == 0 ? 1 : 0)
        }
    }
}
