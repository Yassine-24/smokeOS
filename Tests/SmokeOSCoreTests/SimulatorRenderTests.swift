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
        XCTAssertEqual(frame[SimulatorRenderer.faceOriginX + 6, SimulatorRenderer.restOriginY + 6], .eyeHighlight)
        XCTAssertEqual(frame[SimulatorRenderer.faceOriginX + 1, SimulatorRenderer.restOriginY + 6], .headphone)
    }

    func testIdleCycleIncludesMusicPuffSparkleAndNapWithReducedMotionOptOut() {
        func frame(_ tick: Int, reduced: Bool = false) -> PixelFrame {
            SimulatorRenderer.render(SimulatorInput(tick: tick, reduceMotion: reduced))
        }
        XCTAssertEqual(frame(34)[38, 12], .headphone)
        XCTAssertEqual(frame(100)[13, 10], .cloudShade)
        XCTAssertEqual(frame(167)[38, 6], PixelRGB(255, 241, 159))
        XCTAssertEqual(frame(225)[9, 7], PixelRGB(146, 188, 255))
        XCTAssertEqual(frame(225)[22, 9], .smokeEye)
        let still = frame(0)
        for tick in [0, 12, 33, 34, 100, 167, 225, 261, 267] {
            XCTAssertEqual(frame(tick, reduced: true), still)
        }
        for tick in 0...267 {
            let current = frame(tick)
            let headband = (0...2).first { current[23, $0] == .headphoneBand }
            XCTAssertNotNil(headband)
            if let y = headband {
                XCTAssertEqual(current[17, y + 6], .headphoneShade)
                XCTAssertEqual(current[34, y + 6], .headphoneShade)
                XCTAssertEqual(current[25, y + 13], .cloudShade)
            }
        }
    }

    func testFramesMatchBerryPreview() {
        // FNV checksums of the 832 RGB values per AWTRIX preview frame, in row-major order.
        let samples: [(String, SimulatorInput, UInt64)] = [
            ("idle", .init(tick: 0), 11245893651080821621),
            ("music", .init(tick: 43), 4731109393305802843),
            ("puff", .init(tick: 117), 17644374916610143278),
            ("spark", .init(tick: 174), 1726640907961184125),
            ("doze", .init(tick: 225), 1822483426755268705),
            ("blink", .init(tick: 33), 1033732333671130999),
            ("thinking", .init(status: .processing, tick: 4), 14263807502873697781),
            ("open envelope", .init(unreadCount: 1, jumpTick: 10), 2377232262418984025),
            ("1 NEW", .init(tick: 25, unreadCount: 1), 944672572920142792),
            ("2 NEW", .init(tick: 0, unreadCount: 2), 2860646226363699314),
            ("9+ NEW", .init(tick: 9, unreadCount: 10), 587681634526731772)
        ]
        for (name, input, checksum) in samples {
            XCTAssertEqual(SimulatorRenderer.render(input).checksum(), checksum, name)
        }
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

        let stillPaused = SimulatorRenderer.replyPlayback(text: text, elapsedTicks: 12)
        XCTAssertEqual(stillPaused.lineOffset, 0)

        let scrolled = SimulatorRenderer.replyPlayback(
            text: text,
            elapsedTicks: 13
        )
        XCTAssertGreaterThan(scrolled.lineOffset, 0)
        XCTAssertNotEqual(scrolled.visibleLines.first, start.visibleLines.last)
        XCTAssertFalse(scrolled.visibleLines.contains(start.visibleLines[1]))

        let first = SimulatorRenderer.render(SimulatorInput(status: .completed, text: text, tick: 1, showingReply: true, replyTick: 0))
        let mid = SimulatorRenderer.render(SimulatorInput(status: .completed, text: text, tick: 2, showingReply: true, replyTick: 13))
        XCTAssertNotEqual(first.checksum(), mid.checksum())

        let pageCount = Int(ceil(Double(layout.lines.count) / 2.0))
        let doneAt = (pageCount * 1_500 + 119) / 120
        for tick in 0..<doneAt {
            let page = SimulatorRenderer.replyPlayback(text: text, elapsedTicks: tick)
            XCTAssertFalse(page.finished)
            XCTAssertEqual(page.lineOffset, (tick * 120 / 1_500) * 2)
        }
        let finished = SimulatorRenderer.replyPlayback(text: text, elapsedTicks: doneAt)
        XCTAssertTrue(finished.finished)
        let face = SimulatorRenderer.render(SimulatorInput(status: .completed, text: "", tick: 3))
        let after = SimulatorRenderer.render(SimulatorInput(status: .completed, text: text, tick: 3, showingReply: true, replyTick: doneAt))
        XCTAssertEqual(face.checksum(), after.checksum())
    }

    func testPinnedReplyRetainsSingleLineFinalPage() {
        let text = String(repeating: "A", count: 29)
        XCTAssertEqual(SimulatorRenderer.layout(for: text).lines.count, 3)
        let lastPage = SimulatorRenderer.render(.init(text: text, showingReply: true, replyTick: 24))
        let pinned = SimulatorRenderer.render(.init(text: text, showingReply: true, replyTick: 25, pinReply: true))
        XCTAssertEqual(pinned, lastPage)
        XCTAssertNotEqual(pinned, SimulatorRenderer.render(.init(text: text, showingReply: true, replyTick: 25)))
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
