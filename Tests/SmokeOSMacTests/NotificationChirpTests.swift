import Foundation
import SmokeOSCore
import XCTest
@testable import SmokeOSMac

final class NotificationChirpTests: XCTestCase {
    @MainActor
    func testFinishedReplyReturnsToSmokeAndPresentsQueuedUpdatesOnce() async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        var chirps = 0
        let model = AppModel(settings: AppSettings(), inbox: NotificationEngine(fileURL: folder.appendingPathComponent("inbox")),
                             answersURL: folder.appendingPathComponent("answers"), playChirp: { _ in chirps += 1 }) { _ in
            TranscriptPreview(text: "", engine: "mock")
        }
        let text = "One two three four five six seven eight nine ten eleven twelve thirteen fourteen."
        model.answer = text
        _ = await model.applyCLI(.display(text))
        await model.simulateDemoNotification()
        await model.simulateDemoNotification()
        XCTAssertEqual(chirps, 0)
        XCTAssertFalse(model.assistantFrame.pixels.contains(.headphone))
        for tick in 0..<300 {
            if SimulatorRenderer.replyPlayback(text: text, elapsedTicks: tick).finished { break }
            await model.animate()
        }
        _ = await model.applyCLI(.statusQuery)
        for _ in 0...SimulatorRenderer.jumpDurationTicks { await model.animate() }
        XCTAssertEqual(chirps, 1)
        XCTAssertEqual(model.unreadCount, 2)
        XCTAssertTrue(PixelFace.hasHeadphonePixels(in: model.assistantFrame, originX: SimulatorRenderer.notificationOriginX))
        await model.openNotifications()
        XCTAssertTrue(PixelFace.hasHeadphonePixels(in: model.assistantFrame, originX: SimulatorRenderer.faceOriginX))
        XCTAssertEqual(model.answer, text)
    }

    @MainActor
    func testOnlyNewUpdatesChirpOncePerBatch() async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let inbox = NotificationEngine(fileURL: folder.appendingPathComponent("inbox"))
        await inbox.prepare(now: Date(timeIntervalSince1970: 10))
        await inbox.rememberQuestion(ts: "11", marker: "DONE 12345678")
        var volumes: [Double] = []
        let model = AppModel(settings: AppSettings(volume: 0.5), inbox: inbox,
                             answersURL: folder.appendingPathComponent("answers"),
                             playChirp: { volumes.append($0) }) { _ in
            TranscriptPreview(text: "", engine: "mock")
        }
        let user = SmokeConfig.smokeUserID
        let ignored = [
            SlackMessage(user: user, ts: "9", text: "History"),
            SlackMessage(user: user, ts: "12", text: "Answer", threadTS: "11"),
            SlackMessage(user: user, ts: "13", text: "Other answer DONE deadbeef")
        ]
        await model.receiveUpdates(ignored)
        XCTAssertTrue(volumes.isEmpty)
        let updates = [
            SlackMessage(user: user, ts: "14", text: "First"),
            SlackMessage(user: user, ts: "15", text: "Second")
        ]
        await model.receiveUpdates(updates)
        XCTAssertEqual(model.unreadCount, 2)
        await model.receiveUpdates(updates)
        await model.openNotifications()
        XCTAssertEqual(model.unreadCount, 0)
        XCTAssertEqual(volumes, [0.5])

        await model.simulateDemoNotification()
        XCTAssertEqual(volumes, [0.5, 0.5])
        model.notificationChirpEnabled = false
        await model.addLocalTestNotification()
        model.notificationChirpEnabled = true
        model.settings.volume = 0
        await model.addLocalTestNotification()
        XCTAssertEqual(volumes, [0.5, 0.5])

        model.settings.volume = 1
        model.isListening = true
        await model.addLocalTestNotification()
        XCTAssertEqual(volumes, [0.5, 0.5])
        await model.clearNotifications()
    }

    @MainActor
    func testChirpIsShortPCM() async {
        let wave = NotificationChirp.wave
        XCTAssertEqual(String(decoding: wave[0..<4], as: UTF8.self), "RIFF")
        XCTAssertEqual(wave.count, 44 + 24_000 * 160 / 1000 * 2)
        XCTAssertTrue(wave.dropFirst(44).contains(where: { $0 != 0 }))
    }
}
