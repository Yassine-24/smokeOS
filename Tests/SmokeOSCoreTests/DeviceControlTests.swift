import XCTest
@testable import SmokeOSCore

final class DeviceControlTests: XCTestCase {
    func testCenterOpensAndClosesNotifications() {
        var state = DeviceControlState(notificationCount: 2)
        XCTAssertEqual(DeviceControlRouter.action(for: .shortPress(.center), state: state), .openNotifications)
        state.mode = .notifications
        XCTAssertEqual(DeviceControlRouter.action(for: .shortPress(.center), state: state), .closeNotifications)
        XCTAssertEqual(DeviceControlRouter.action(for: .hold(.center), state: state), .none)
        XCTAssertEqual(DeviceControlRouter.action(for: .doublePress(.center), state: state), .none)
    }

    func testRotationMovesNotificationsAndOffersMarkAll() {
        let state = DeviceControlState(mode: .notifications, notificationIndex: 0, notificationCount: 3)
        XCTAssertEqual(DeviceControlRouter.action(for: .rotate(1), state: state), .showNotification(1))
        XCTAssertEqual(DeviceControlRouter.action(for: .rotate(-1), state: state), .none)
        let last = DeviceControlState(mode: .notifications, notificationIndex: 2, notificationCount: 3)
        XCTAssertEqual(DeviceControlRouter.action(for: .rotate(1), state: last), .showMarkAll)
        let markAll = DeviceControlState(mode: .notifications, notificationIndex: 2, notificationCount: 3, markAllPage: true)
        XCTAssertEqual(DeviceControlRouter.action(for: .shortPress(.knob), state: markAll), .clearUnread)
        XCTAssertEqual(DeviceControlRouter.action(for: .rotate(-1), state: markAll), .showNotification(2))
    }

    func testKnobShowsTheLatestAnswerThenReturnsHome() {
        let home = DeviceControlState(answerCount: 2)
        XCTAssertEqual(DeviceControlRouter.action(for: .shortPress(.knob), state: home), .showAnswer(0))
        let showing = DeviceControlState(mode: .answers, showingAnswer: true, answerCount: 2)
        XCTAssertEqual(DeviceControlRouter.action(for: .shortPress(.knob), state: showing), .returnHome)
        let notification = DeviceControlState(mode: .notifications, notificationCount: 1)
        XCTAssertEqual(DeviceControlRouter.action(for: .shortPress(.knob), state: notification), .revealCurrentNotification)
    }

    func testKnobHoldTalksWithoutSendingADraft() {
        let state = DeviceControlState(showingAnswer: false, answerCount: 1)
        XCTAssertEqual(DeviceControlRouter.action(for: .hold(.knob), state: state), .beginTalk)
        XCTAssertEqual(DeviceControlRouter.action(for: .release(.knob), state: state), .none)
        let talking = DeviceControlState(recording: true, dialHolding: true)
        XCTAssertEqual(DeviceControlRouter.action(for: .release(.knob), state: talking), .endTalk)
    }

    func testRotationBrowsesAnswersOutsideNotifications() {
        let idle = DeviceControlState(answerCount: 2)
        XCTAssertEqual(DeviceControlRouter.action(for: .rotate(1), state: idle), .showAnswer(0))
        let first = DeviceControlState(mode: .answers, answerIndex: 0, answerCount: 2)
        XCTAssertEqual(DeviceControlRouter.action(for: .rotate(1), state: first), .showAnswer(1))
        XCTAssertEqual(DeviceControlRouter.action(for: .rotate(-1), state: first), .returnHome)
    }

    func testVolumeAndBrightnessSteps() {
        let state = DeviceControlState(volume: 0.5, brightness: 180)
        XCTAssertEqual(DeviceControlRouter.action(for: .shortPress(.left), state: state), .setVolume(0.45))
        XCTAssertEqual(DeviceControlRouter.action(for: .shortPress(.right), state: state), .setVolume(0.55))
        XCTAssertEqual(DeviceControlRouter.action(for: .hold(.left), state: state), .setBrightness(167))
        XCTAssertEqual(DeviceControlRouter.action(for: .hold(.right), state: state), .setBrightness(193))
        XCTAssertEqual(DeviceControlRouter.volumeLabel(0.45), "VOL 45")
        XCTAssertEqual(DeviceControlRouter.brightnessLabel(255), "BRI 100")
    }

    func testSleepingShortPressOnlyWakes() {
        let asleep = DeviceControlState(asleep: true, notificationCount: 1, answerCount: 1)
        XCTAssertEqual(DeviceControlRouter.action(for: .shortPress(.center), state: asleep), .wake)
        XCTAssertEqual(DeviceControlRouter.action(for: .shortPress(.knob), state: asleep), .wake)
        XCTAssertEqual(DeviceControlRouter.action(for: .hold(.knob), state: asleep), .beginTalk)
    }

    func testRecordingIgnoresNavigationButKeepsDialRelease() {
        let recording = DeviceControlState(mode: .notifications, recording: true, dialHolding: false, notificationCount: 2)
        XCTAssertEqual(DeviceControlRouter.action(for: .shortPress(.center), state: recording), .none)
        XCTAssertEqual(DeviceControlRouter.action(for: .rotate(1), state: recording), .none)
        XCTAssertEqual(DeviceControlRouter.action(for: .hold(.knob), state: recording), .none)
        let dial = DeviceControlState(recording: true, dialHolding: true)
        XCTAssertEqual(DeviceControlRouter.action(for: .release(.knob), state: dial), .endTalk)
    }

    func testMarkReadLeavesTheRestUnreadAndKeepsHistory() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("device-control-\(UUID().uuidString).json")
        let engine = NotificationEngine(fileURL: url, state: NotificationState())
        let first = await engine.simulate(text: "Older")
        let second = await engine.simulate(text: "Newer")
        await engine.markRead(ts: second.ts)
        let unread = await engine.unread
        XCTAssertEqual(unread.map(\.ts), [first.ts])
        await engine.markAllUnreadRead()
        let remaining = await engine.unread
        let history = await engine.allNotifications
        XCTAssertTrue(remaining.isEmpty)
        XCTAssertEqual(history.count, 2)
    }

    func testOldSettingsDecodeVolumeAndBrightness() throws {
        let data = Data("{\"liveSlackEnabled\":true}".utf8)
        let settings = try JSONDecoder().decode(AppSettings.self, from: data)
        XCTAssertEqual(settings.volume, 1)
        XCTAssertEqual(settings.brightness, 255)
        XCTAssertTrue(settings.liveSlackEnabled)
    }
}
