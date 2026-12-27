import XCTest
@testable import SmokeOSCore

final class SmokePanelTests: XCTestCase {
    func testPanelKeepsSequenceForNoticesAndChangesForIdenticalAnswers() throws {
        var panel = SmokePanel()
        panel.show(.reply, "Smoke")
        let first = panel.seq
        panel.update(unread: 1, notice: "Hello")
        XCTAssertEqual(panel.seq, first)
        panel.show(.reply, "Smoke")
        XCTAssertNotEqual(panel.seq, first)
        panel.show(.reply, String(repeating: "😀", count: 1000))
        XCTAssertTrue(panel.text.hasSuffix("SEE MAC"))
        XCTAssertLessThanOrEqual(panel.text.utf8.count, 1000)
        XCTAssertEqual(try IPCCodec.validate(.from(command: .panel)), .panel)
        XCTAssertThrowsError(try IPCCodec.validate(IPCRequest(op: "panel", value: "open Safari")))
    }

    func testLimitedClockProtocol() {
        func read(_ line: String, _ headers: String = "", key: String = "test") -> ClockRequest {
            ClockRequest.parse(Data((line + " HTTP/1.1\r\nAuthorization: Bearer test\r\n" + headers + "\r\n").utf8), key: key)
        }
        XCTAssertEqual(read("GET /smokeos/state"), .state)
        XCTAssertEqual(read("GET /smokeos/state", key: "other"), .reject(401))
        XCTAssertEqual(read("GET /smokeos/state", "Authorization: Bearer test\r\n"), .reject(400))
        XCTAssertEqual(read("GET /smokeos/state", "Origin: http://example.com\r\n"), .reject(400))
        XCTAssertEqual(read("POST /smokeos/event"), .reject(404))
        XCTAssertEqual(read("POST /smokeos/audio"), .reject(415))
        XCTAssertEqual(read("POST /smokeos/audio", "Content-Type: audio/wav\r\nContent-Length: 999999\r\n"), .reject(413))
        XCTAssertEqual(read("POST /smokeos/audio", "Content-Type: audio/wav\r\nContent-Length: 1000\r\n"), .more)
        XCTAssertFalse(ClockAudio.valid(Data(repeating: 0, count: 4096)))
    }

    func testClockCannotLaunchApps() async {
        let session = BridgeSession()
        let result = await session.ask("open Safari", fromClock: true)
        XCTAssertFalse(result.ok)
        XCTAssertEqual(result.error, "Open apps from the Mac only.")
    }
}
