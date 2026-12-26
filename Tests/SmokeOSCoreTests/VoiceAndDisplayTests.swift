import XCTest
@testable import SmokeOSCore

final class VoiceAndDisplayTests: XCTestCase {
    func testMacToggleAndDialHoldDoNotInterfere() {
        XCTAssertTrue(VoiceInputPolicy.canStart(active: nil, requested: .macToggle))
        XCTAssertFalse(VoiceInputPolicy.canStart(active: .macToggle, requested: .dialHold))
        XCTAssertFalse(VoiceInputPolicy.canStart(active: .dialHold, requested: .macToggle))
        XCTAssertTrue(VoiceInputPolicy.canStop(active: .macToggle, requested: .macToggle))
        XCTAssertFalse(VoiceInputPolicy.canStop(active: .macToggle, requested: .dialHold))
        XCTAssertFalse(VoiceInputPolicy.canStop(active: .dialHold, requested: .macToggle))
        XCTAssertTrue(VoiceInputPolicy.canStop(active: .dialHold, requested: .dialHold))
    }

    func testRecordingLimitAndElapsedLabel() {
        XCTAssertFalse(VoiceInputPolicy.shouldAutoStop(elapsed: 12))
        XCTAssertTrue(VoiceInputPolicy.shouldAutoStop(elapsed: SmokeConfig.recordingMaxSeconds))
        XCTAssertEqual(VoiceInputPolicy.elapsedLabel(0), "0:00")
        XCTAssertEqual(VoiceInputPolicy.elapsedLabel(75), "1:15")
    }

    func testCompactFontKeepsSideMargins() {
        XCTAssertGreaterThan(PixelFontCompact.glyphWidth(for: "W"), PixelFontCompact.glyphWidth(for: "I"))
        XCTAssertGreaterThan(PixelFontCompact.glyphWidth(for: "M"), PixelFontCompact.glyphWidth(for: "I"))
        XCTAssertGreaterThanOrEqual(PixelFontCompact.glyphWidth(for: "W"), 5)
        let frame = SimulatorRenderer.render(
            SimulatorInput(status: .completed, text: "TAILTYME IS A SOCIAL APP.", tick: 1, showingReply: true, replyTick: 0)
        )
        XCTAssertFalse(frame[0, 2].isLit)
        XCTAssertFalse(frame[51, 2].isLit)
        XCTAssertFalse(frame[0, 4].isLit)
        XCTAssertFalse(frame[51, 4].isLit)
        let layout = SimulatorRenderer.layout(for: "Tailtyme is a social sports prediction app.")
        XCTAssertGreaterThan(layout.lines.count, 2)
        let page2 = SimulatorRenderer.replyPlayback(
            text: "Tailtyme is a social sports prediction app.",
            elapsedTicks: SimulatorRenderer.startPauseTicks + SimulatorRenderer.ticksPerScrollStep
        )
        XCTAssertNotEqual(page2.visibleLines.first, layout.lines[1])
        XCTAssertFalse(page2.visibleLines.contains(layout.lines[1]))
    }

    func testNotificationLayoutShowsCompactCount() {
        let one = SimulatorRenderer.render(SimulatorInput(status: .idle, text: "", tick: 2, unreadCount: 1))
        let two = SimulatorRenderer.render(SimulatorInput(status: .idle, text: "", tick: 2, unreadCount: 2))
        XCTAssertNotEqual(one.checksum(), two.checksum())
        XCTAssertTrue(PixelFace.hasHeadphonePixels(in: one, originX: SimulatorRenderer.notificationOriginX, originY: SimulatorRenderer.restOriginY))
        XCTAssertEqual(NotificationCopy.macLabel(count: 1), "1 notification")
        XCTAssertEqual(NotificationCopy.macLabel(count: 2), "2 notifications")
        XCTAssertEqual(NotificationCopy.panelLabel(count: 1), "1 NEW")
        XCTAssertEqual(NotificationCopy.panelLabel(count: 2), "2 NEW")
    }

    func testNotificationFramesMatchTheCompleteSprite() {
        let tick = 3
        let expected = PixelFace.sprite(expression: .neutral, tick: tick)
        XCTAssertEqual(PixelFace.spriteHeight, 12)
        XCTAssertLessThanOrEqual(
            SimulatorRenderer.restOriginY + PixelFace.spriteHeight,
            PixelFrame.height
        )

        var sawPeak = false
        for jumpTick in 0...SimulatorRenderer.jumpDurationTicks {
            let frame = SimulatorRenderer.render(
                SimulatorInput(status: .idle, text: "", tick: tick, unreadCount: 1, jumpTick: jumpTick)
            )
            let originY = SimulatorRenderer.jumpFaceOriginY(tick: jumpTick)
            XCTAssertGreaterThanOrEqual(originY, 0, "sprite starts above the panel at jump tick \(jumpTick)")
            XCTAssertLessThanOrEqual(
                originY + PixelFace.spriteHeight,
                PixelFrame.height,
                "sprite extends below the panel at jump tick \(jumpTick)"
            )
            assertCompleteSprite(expected, matches: frame, originX: SimulatorRenderer.notificationOriginX, originY: originY, jumpTick: jumpTick)
            if SimulatorRenderer.jumpOffset(tick: jumpTick) == -2 {
                sawPeak = true
                XCTAssertEqual(originY, 0)
                XCTAssertNotEqual(
                    frame.checksum(),
                    SimulatorRenderer.render(SimulatorInput(status: .idle, text: "", tick: tick, unreadCount: 1)).checksum()
                )
            }
        }
        XCTAssertTrue(sawPeak)
        XCTAssertEqual(SimulatorRenderer.restOriginY - SimulatorRenderer.jumpFaceOriginY(tick: 4), 2)

        let two = SimulatorRenderer.render(SimulatorInput(status: .idle, text: "", tick: tick, unreadCount: 2))
        assertCompleteSprite(expected, matches: two, originX: SimulatorRenderer.notificationOriginX, originY: SimulatorRenderer.restOriginY, jumpTick: 0)

        let idle = SimulatorRenderer.render(SimulatorInput(status: .idle, text: "", tick: tick, reduceMotion: true))
        assertCompleteSprite(expected, matches: idle, originX: SimulatorRenderer.faceOriginX, originY: SimulatorRenderer.restOriginY, jumpTick: 0)
    }

    func testReducedMotionAndSleepFreezeIdleFloat() {
        let moving = SimulatorRenderer.render(SimulatorInput(status: .idle, text: "", tick: 12))
        let still = SimulatorRenderer.render(SimulatorInput(status: .idle, text: "", tick: 12, reduceMotion: true))
        XCTAssertNotEqual(moving.checksum(), still.checksum())
        let sleepA = SimulatorRenderer.render(SimulatorInput(status: .sleeping, text: "", tick: 12))
        let sleepB = SimulatorRenderer.render(SimulatorInput(status: .sleeping, text: "", tick: 18))
        XCTAssertEqual(sleepA.checksum(), sleepB.checksum())
    }

    private func assertCompleteSprite(_ expected: PixelFrame, matches frame: PixelFrame, originX: Int, originY: Int, jumpTick: Int) {
        for y in 0..<PixelFace.spriteHeight {
            for x in 0..<PixelFace.spriteWidth {
                XCTAssertEqual(
                    frame[originX + x, originY + y],
                    expected[x, y],
                    "sprite pixel (\(x), \(y)) missing or changed at jump tick \(jumpTick)"
                )
            }
        }
    }
}
