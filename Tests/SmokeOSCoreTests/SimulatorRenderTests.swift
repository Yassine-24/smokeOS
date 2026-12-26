import XCTest
@testable import SmokeOSCore

final class SimulatorRenderTests: XCTestCase {
    func testFrameIsExactly52By16() {
        let frame = SimulatorRenderer.render(SimulatorInput())
        XCTAssertEqual(frame.pixels.count, 52 * 16)
        XCTAssertEqual(PixelFrame.width, 52)
        XCTAssertEqual(PixelFrame.height, 16)
    }

    func testIdleFaceLooksLikeSmoke() {
        let frame = SimulatorRenderer.render(SimulatorInput(status: .idle, text: "", tick: 3))
        XCTAssertGreaterThan(frame.litCount(), 20)
        XCTAssertTrue(PixelFace.hasHeadphonePixels(in: frame, originX: SimulatorRenderer.faceOriginX, originY: SimulatorRenderer.restOriginY))
        XCTAssertEqual(frame[SimulatorRenderer.faceOriginX + 5, SimulatorRenderer.restOriginY + 5], .eyeHighlight)
        XCTAssertEqual(frame[SimulatorRenderer.faceOriginX + 1, SimulatorRenderer.restOriginY + 4], .headphone)
    }

    func testEachStatusProducesADistinctFaceOrPalette() {
        var checksums = Set<UInt64>()
        for status in DeviceStatus.allCases {
            let frame = SimulatorRenderer.render(SimulatorInput(status: status, text: "", tick: 4))
            checksums.insert(frame.checksum())
            XCTAssertEqual(frame.pixels.count, 52 * 16)
        }
        XCTAssertGreaterThanOrEqual(checksums.count, 6)
    }

    func testShortReplyWrapsIntoTwoStaticLines() {
        let text = "Tailtyme is social."
        let layout = SimulatorRenderer.layout(for: text)
        XCTAssertLessThanOrEqual(layout.lines.count, 2)
        XCTAssertTrue(layout.fitsWithoutScrolling)
        let playback = SimulatorRenderer.replyPlayback(text: text, elapsedTicks: 0)
        XCTAssertFalse(playback.finished)
        XCTAssertEqual(playback.lineOffset, 0)
        let later = SimulatorRenderer.replyPlayback(text: text, elapsedTicks: 4)
        XCTAssertEqual(later.visibleLines, playback.visibleLines)
    }

    func testLongReplyScrollsOnceThenReturnsToFace() {
        let text = "Tailtyme is a social sports prediction app with extra detail that cannot fit."
        let layout = SimulatorRenderer.layout(for: text)
        XCTAssertGreaterThan(layout.lines.count, 2)
        XCTAssertFalse(layout.fitsWithoutScrolling)

        let start = SimulatorRenderer.replyPlayback(text: text, elapsedTicks: 0)
        XCTAssertEqual(start.lineOffset, 0)
        XCTAssertFalse(start.finished)

        let stillPaused = SimulatorRenderer.replyPlayback(text: text, elapsedTicks: SimulatorRenderer.startPauseTicks - 1)
        XCTAssertEqual(stillPaused.lineOffset, 0)

        let scrolled = SimulatorRenderer.replyPlayback(
            text: text,
            elapsedTicks: SimulatorRenderer.startPauseTicks + SimulatorRenderer.ticksPerScrollStep
        )
        XCTAssertGreaterThan(scrolled.lineOffset, 0)
        XCTAssertNotEqual(scrolled.visibleLines.first, start.visibleLines.last)
        XCTAssertFalse(scrolled.visibleLines.contains(start.visibleLines[1]))

        let first = SimulatorRenderer.render(SimulatorInput(status: .completed, text: text, tick: 1, showingReply: true, replyTick: 0))
        let mid = SimulatorRenderer.render(SimulatorInput(status: .completed, text: text, tick: 2, showingReply: true, replyTick: SimulatorRenderer.startPauseTicks + SimulatorRenderer.ticksPerScrollStep))
        XCTAssertNotEqual(first.checksum(), mid.checksum())

        let pageCount = Int(ceil(Double(layout.lines.count) / 2.0))
        let doneAt = SimulatorRenderer.startPauseTicks
            + max(0, pageCount - 1) * SimulatorRenderer.ticksPerScrollStep
            + SimulatorRenderer.endPauseTicks
        let finished = SimulatorRenderer.replyPlayback(text: text, elapsedTicks: doneAt)
        XCTAssertTrue(finished.finished)
        let face = SimulatorRenderer.render(SimulatorInput(status: .completed, text: "", tick: 3))
        let after = SimulatorRenderer.render(SimulatorInput(status: .completed, text: text, tick: 3, showingReply: true, replyTick: doneAt))
        XCTAssertEqual(face.checksum(), after.checksum())
    }

    func testPaginationUsesWrappedLines() {
        let text = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
        XCTAssertGreaterThan(SimulatorRenderer.pageCount(for: text), 1)
        XCTAssertFalse(SimulatorRenderer.page(of: text, index: 0).isEmpty)
        XCTAssertNotEqual(SimulatorRenderer.page(of: text, index: 0), SimulatorRenderer.page(of: text, index: 1))
        let page0 = SimulatorRenderer.render(SimulatorInput(status: .completed, text: text, pageIndex: 0, presentation: .page))
        let page1 = SimulatorRenderer.render(SimulatorInput(status: .completed, text: text, pageIndex: 1, presentation: .page))
        XCTAssertNotEqual(page0.checksum(), page1.checksum())
    }

    func testDisconnectedFrameDiffersFromConnected() {
        let connected = SimulatorRenderer.render(SimulatorInput(connected: true, tick: 2))
        let disconnected = SimulatorRenderer.render(SimulatorInput(connected: false, tick: 2))
        XCTAssertNotEqual(connected.checksum(), disconnected.checksum())
        XCTAssertGreaterThan(disconnected.litCount(), 0)
    }

    func testListeningAndSpeakingAnimate() {
        let listenA = SimulatorRenderer.render(SimulatorInput(status: .listening, text: "", tick: 1))
        let listenB = SimulatorRenderer.render(SimulatorInput(status: .listening, text: "", tick: 2))
        XCTAssertNotEqual(listenA.checksum(), listenB.checksum())
        let speakA = SimulatorRenderer.render(SimulatorInput(status: .speaking, text: "", tick: 1))
        let speakB = SimulatorRenderer.render(SimulatorInput(status: .speaking, text: "", tick: 3))
        XCTAssertNotEqual(speakA.checksum(), speakB.checksum())
    }

    func testDeviceInterfaceDoesNotClaimHardwareAudio() {
        XCTAssertEqual(DeviceCapabilities.tc002Simulator.displayWidth, 52)
        XCTAssertEqual(DeviceCapabilities.tc002Simulator.displayHeight, 16)
        XCTAssertFalse(DeviceCapabilities.tc002Simulator.hasMicrophone)
        XCTAssertFalse(DeviceCapabilities.tc002Simulator.hasSpeaker)
        XCTAssertFalse(DeviceCapabilities.futureBLE.hasMicrophone)
        XCTAssertFalse(DeviceCapabilities.futureBLE.hasSpeaker)
    }
}
