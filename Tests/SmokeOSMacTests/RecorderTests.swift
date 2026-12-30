import Foundation
import SmokeOSCore
import XCTest
@testable import SmokeOSMac

@MainActor
private final class MockRecorder: VoiceRecorder {
    let engineName = "mock"
    var onStart: (() async -> Void)?
    var onFinish: (() async -> Void)?
    var finished = 0
    var cancelled = false

    func start() async throws { await onStart?() }
    func cancel() { cancelled = true }
    func finish() async throws -> TranscriptPreview {
        finished += 1
        if finished == 1 { await onFinish?() }
        return TranscriptPreview(text: "Name one planet", engine: engineName)
    }
}

final class RecorderTests: XCTestCase {
    @MainActor
    func testReleaseDuringPermissionPromptAndCancelDuringTranscription() async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let recorder = MockRecorder()
        let model = AppModel(settings: AppSettings(), inbox: NotificationEngine(fileURL: folder.appendingPathComponent("inbox")),
                             answersURL: folder.appendingPathComponent("answers"), recorder: recorder) { _ in
            TranscriptPreview(text: "", engine: "mock")
        }
        recorder.onStart = { [weak model] in await model?.handleDevice(.release(.knob)) }
        await model.handleDevice(.hold(.knob))
        XCTAssertTrue(recorder.cancelled)
        XCTAssertNil(model.voiceSource)
        XCTAssertFalse(model.isListening)
        XCTAssertEqual(recorder.finished, 0)

        recorder.onStart = nil
        recorder.onFinish = { [weak model] in
            await model?.handleDevice(.release(.knob))
            model?.cancelRecording()
        }
        await model.handleDevice(.hold(.knob))
        XCTAssertTrue(model.isDialHolding)
        await model.handleDevice(.release(.knob))
        XCTAssertEqual(recorder.finished, 1)
        XCTAssertFalse(model.changingCapture)
        XCTAssertNil(model.voiceSource)
        XCTAssertTrue(model.question.isEmpty)
        XCTAssertTrue(model.answer.isEmpty)
        XCTAssertTrue(model.errorText.isEmpty)

        await model.toggleMacDictation()
        XCTAssertTrue(model.isMacDictating)
        await model.toggleMacDictation()
        XCTAssertEqual(model.question, "Name one planet")
        XCTAssertTrue(model.answer.isEmpty)
    }
}
