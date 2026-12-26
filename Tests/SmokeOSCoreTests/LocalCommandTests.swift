import XCTest
@testable import SmokeOSCore

final class LocalCommandTests: XCTestCase {
    func testTimerCommandsStayLocal() {
        XCTAssertEqual(LocalCommandParser.parse("timer 25"), .timer(minutes: 25))
        XCTAssertEqual(LocalCommandParser.parse("Set a timer for 10 minutes"), .timer(minutes: 10))
        XCTAssertEqual(LocalCommandParser.parse("cancel timer"), .cancelTimer)
        XCTAssertEqual(LocalCommandParser.parse("timer"), .timerStatus)
        XCTAssertNil(LocalCommandParser.parse("Name one planet."))
        XCTAssertNil(LocalCommandParser.parse("timer 0"))
        XCTAssertNil(LocalCommandParser.parse("timer 999"))
    }

    func testEngineRunsTimerWithoutContactingSmoke() {
        var engine = LocalCommandEngine()
        let start = Date(timeIntervalSince1970: 1_000)
        let set = engine.handle(.timer(minutes: 25), now: start)
        XCTAssertEqual(set.message, "Timer set for 25 minutes.")
        XCTAssertEqual(engine.status, .working)
        let status = engine.handle(.timerStatus, now: start.addingTimeInterval(60))
        XCTAssertTrue(status.message.contains("24:00") || status.message.contains("Timer remaining"))
        let finished = engine.tick(now: start.addingTimeInterval(25 * 60))
        XCTAssertEqual(finished?.message, "Timer finished.")
        XCTAssertEqual(engine.status, .needsAttention)
    }

    func testFocusSleepAndHelp() {
        var engine = LocalCommandEngine()
        XCTAssertEqual(engine.handle(.focusOn).status, .focus)
        XCTAssertEqual(engine.handle(.sleep).status, .sleeping)
        XCTAssertEqual(engine.handle(.wake).status, .focus)
        XCTAssertEqual(engine.handle(.focusOff).status, .idle)
        XCTAssertTrue(engine.handle(.help).message.contains("do not contact Smoke"))
    }

    func testCLIValidation() throws {
        XCTAssertEqual(try CLIParser.parse(["smoke", "face", "happy"]), .face(.happy))
        XCTAssertEqual(try CLIParser.parse(["status", "working"]), .statusSet(.working))
        XCTAssertEqual(try CLIParser.parse(["speak", "Hello", "there"]), .speak("Hello there"))
        XCTAssertEqual(try CLIParser.parse(["display", "READY"]), .display("READY"))
        XCTAssertEqual(try CLIParser.parse(["timer", "25"]), .timer(25))
        XCTAssertEqual(try CLIParser.parse(["notify", "Stand up"]), .notify("Stand up"))
        XCTAssertThrowsError(try CLIParser.parse(["face", "angry"]))
        XCTAssertThrowsError(try CLIParser.parse(["timer", "0"]))
        XCTAssertThrowsError(try CLIParser.parse(["exec", "rm -rf /"]))
        XCTAssertThrowsError(try CLIParser.parse(["display"]))
        XCTAssertThrowsError(try CLIParser.parse(["speak", String(repeating: "a", count: 400)]))
    }

    func testIPCRejectsUnknownOperations() {
        XCTAssertThrowsError(try IPCCodec.validate(IPCRequest(op: "shell", value: "ls")))
        XCTAssertThrowsError(try IPCCodec.validate(IPCRequest(op: "eval", value: "1+1")))
        XCTAssertNoThrow(try IPCCodec.validate(IPCRequest(op: "face", value: "happy")))
    }
}
