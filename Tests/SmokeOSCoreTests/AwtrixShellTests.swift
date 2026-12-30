import XCTest
@testable import SmokeOSCore

final class AwtrixShellTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000)

    func testStartsOnClockAndDoesNotRotateAutomatically() {
        var shell = AwtrixShell()
        XCTAssertEqual(shell.screen, .rotation(.clock))
        shell.tick(now: t0.addingTimeInterval(30))
        XCTAssertEqual(shell.screen, .rotation(.clock))
    }

    func testLeftAndRightChangeVolumeEverywhereAndDialChangesClockFaces() {
        var shell = AwtrixShell(volume: 0.5, brightness: 255)
        XCTAssertEqual(handle(&shell, .shortPress(.right)), .handled)
        XCTAssertEqual(shell.volume, 0.55)
        XCTAssertEqual(shell.screen, .rotation(.clock))
        XCTAssertEqual(handle(&shell, .shortPress(.left)), .handled)
        XCTAssertEqual(shell.volume, 0.5)
        XCTAssertEqual(handle(&shell, .hold(.right)), .handled)
        XCTAssertEqual(shell.brightness, 255)
        XCTAssertEqual(handle(&shell, .hold(.left)), .handled)
        XCTAssertEqual(shell.brightness, 242)
        XCTAssertEqual(handle(&shell, .rotate(1)), .handled)
        XCTAssertEqual(shell.clockFace, 1)
        XCTAssertEqual(handle(&shell, .rotate(1)), .handled)
        XCTAssertEqual(shell.clockFace, 2)
    }

    func testSwitcherStartsOnTheCurrentAppAndIncludesHubApps() {
        var shell = AwtrixShell()
        XCTAssertEqual(
            shell.switcherEntries.map(\.title),
            ["SMOKE", "CLOCK", "STATUS", "BUSY", "TIMER", "NEXT", "SPEC", "TANK"]
        )
        XCTAssertEqual(handle(&shell, .hold(.center)), .handled)
        XCTAssertEqual(shell.screen, .menu)
        XCTAssertEqual(shell.selectedSwitcherApp, .clock)
        XCTAssertEqual(handle(&shell, .rotate(-1)), .handled)
        XCTAssertEqual(shell.selectedSwitcherApp, .smokeOS)
    }

    func testDialWrapsAroundTheSwitcherAndLeftRightStayOnVolume() {
        var shell = AwtrixShell(volume: 0.4)
        _ = handle(&shell, .hold(.center))
        XCTAssertEqual(shell.selectedSwitcherApp, .clock)
        _ = handle(&shell, .rotate(-1))
        XCTAssertEqual(shell.selectedSwitcherApp, .smokeOS)
        _ = handle(&shell, .rotate(-1))
        XCTAssertEqual(shell.selectedSwitcherApp, .aquarium)
        _ = handle(&shell, .shortPress(.right))
        XCTAssertEqual(shell.selectedSwitcherApp, .aquarium)
        XCTAssertEqual(shell.volume, 0.45)
    }

    func testDialPressOpensTheSelectedAppImmediately() {
        var shell = AwtrixShell()
        _ = handle(&shell, .hold(.center))
        _ = handle(&shell, .rotate(-1))
        XCTAssertEqual(shell.selectedSwitcherApp, .smokeOS)
        XCTAssertEqual(handle(&shell, .shortPress(.knob)), .handled)
        XCTAssertEqual(shell.screen, .onDemand(.smokeOS))
        XCTAssertTrue(shell.smokeOSActive)
    }

    func testCenterPressGoesBackFromTheSwitcher() {
        var shell = AwtrixShell()
        _ = handle(&shell, .hold(.center))
        _ = handle(&shell, .rotate(1))
        XCTAssertEqual(shell.selectedSwitcherApp, .status)
        _ = handle(&shell, .shortPress(.center))
        XCTAssertEqual(shell.screen, .rotation(.clock))
    }

    func testQuickSecondPressAfterOpeningDoesNotReachTheNewApp() {
        var shell = AwtrixShell()
        openSwitcherApp(&shell, .busy, unlock: false)
        XCTAssertEqual(shell.screen, .onDemand(.busy))
        _ = handle(&shell, .shortPress(.knob), now: t0.addingTimeInterval(0.1))
        XCTAssertFalse(shell.busy)
        _ = handle(&shell, .shortPress(.knob), now: t0.addingTimeInterval(0.5))
        XCTAssertTrue(shell.busy)
    }

    func testHoldCenterInAnyAppOpensTheSwitcherAndHoldAgainGoesBack() {
        var shell = AwtrixShell()
        openSwitcherApp(&shell, .busy)
        _ = handle(&shell, .shortPress(.knob))
        XCTAssertTrue(shell.busy)
        XCTAssertEqual(handle(&shell, .hold(.center)), .handled)
        XCTAssertEqual(shell.screen, .menu)
        XCTAssertEqual(shell.selectedSwitcherApp, .busy)
        XCTAssertEqual(handle(&shell, .hold(.center)), .handled)
        XCTAssertEqual(shell.screen, .onDemand(.busy))
        XCTAssertTrue(shell.busy)
    }

    func testSwitchingAppsDirectlyPreservesTimerAndBusyState() {
        var shell = AwtrixShell()
        openSwitcherApp(&shell, .busy)
        _ = handle(&shell, .shortPress(.knob))
        XCTAssertTrue(shell.busy)

        openSwitcherApp(&shell, .timer)
        _ = handle(&shell, .rotate(1))
        XCTAssertEqual(shell.timerMinutes, 6)
        _ = handle(&shell, .shortPress(.knob))
        XCTAssertTrue(shell.timerRunning)

        openSwitcherApp(&shell, .smokeOS)
        XCTAssertEqual(shell.screen, .onDemand(.smokeOS))

        openSwitcherApp(&shell, .timer)
        shell.tick(now: t0.addingTimeInterval(2))
        XCTAssertEqual(shell.timerRemaining(now: t0.addingTimeInterval(2)), 6 * 60 - 2)
        XCTAssertTrue(shell.timerRunning)

        openSwitcherApp(&shell, .busy)
        XCTAssertTrue(shell.busy)
    }

    func testSmokeOSForwardsContentControlsAndKeepsSharedVolume() {
        var shell = AwtrixShell(volume: 0.5)
        openSwitcherApp(&shell, .smokeOS)
        XCTAssertEqual(handle(&shell, .shortPress(.left)), .handled)
        XCTAssertEqual(shell.volume, 0.45)
        XCTAssertEqual(handle(&shell, .shortPress(.center)), .forwardToSmokeOS)
        XCTAssertEqual(handle(&shell, .rotate(1)), .forwardToSmokeOS)
        XCTAssertEqual(handle(&shell, .shortPress(.knob)), .forwardToSmokeOS)
        XCTAssertEqual(handle(&shell, .hold(.left)), .handled)
        XCTAssertEqual(shell.screen, .onDemand(.smokeOS))
    }

    func testHoldDialTalksFromTheClockAndReleaseEndsTalk() {
        var shell = AwtrixShell()
        XCTAssertEqual(handle(&shell, .hold(.knob)), .beginTalk)
        XCTAssertEqual(shell.handle(.release(.knob), now: t0, recording: true, dialHolding: true), .endTalk)
        XCTAssertEqual(shell.handle(.shortPress(.right), now: t0, recording: true, dialHolding: true), .handled)
        XCTAssertEqual(shell.screen, .rotation(.clock))
    }

    func testBusyClockTogglesWithTheDialAndTimerKeepsCountingAfterLeaving() {
        var shell = AwtrixShell()
        openSwitcherApp(&shell, .busy)
        XCTAssertFalse(shell.busy)
        _ = handle(&shell, .shortPress(.knob))
        XCTAssertTrue(shell.busy)
        XCTAssertEqual(shell.busyClock.phase, .running)
        XCTAssertEqual(shell.busyClock.remaining(now: t0), 25 * 60)

        openSwitcherApp(&shell, .timer)
        _ = handle(&shell, .rotate(1))
        XCTAssertEqual(shell.timerMinutes, 6)
        _ = handle(&shell, .shortPress(.knob))
        XCTAssertTrue(shell.timerRunning)
        openSwitcherApp(&shell, .clock)
        XCTAssertEqual(shell.screen, .rotation(.clock))
        shell.tick(now: t0.addingTimeInterval(2))
        XCTAssertEqual(shell.timerRemaining(now: t0.addingTimeInterval(2)), 6 * 60 - 2)
        XCTAssertTrue(shell.timerRunning)
    }

    func testPausedTimerKeepsItsCountdownWhenMinutesChange() {
        var shell = AwtrixShell()
        openSwitcherApp(&shell, .timer)
        _ = handle(&shell, .shortPress(.knob))
        shell.tick(now: t0.addingTimeInterval(20))
        _ = handle(&shell, .shortPress(.knob), now: t0.addingTimeInterval(20))
        XCTAssertEqual(shell.timerPausedRemaining, 5 * 60 - 20)
        _ = handle(&shell, .rotate(1), now: t0.addingTimeInterval(20))
        XCTAssertEqual(shell.timerPausedRemaining, 5 * 60 - 20 + 60)
        XCTAssertFalse(shell.timerRunning)
        XCTAssertEqual(shell.timerStateLabel(now: t0.addingTimeInterval(20)), "PAUSE")
    }

    func testNotificationOverlayDismissesWithCenter() {
        var shell = AwtrixShell()
        shell.showNotification("Stand up", now: t0, recording: false)
        XCTAssertEqual(shell.notificationText, "Stand up")
        _ = handle(&shell, .shortPress(.center))
        XCTAssertNil(shell.notificationText)
        XCTAssertEqual(shell.screen, .rotation(.clock))
    }

    func testCenterOpensNotificationsFromAnAppAndCanReturn() {
        var shell = AwtrixShell()
        XCTAssertEqual(handle(&shell, .shortPress(.center)), .openNotifications)
        XCTAssertEqual(shell.screen, .onDemand(.smokeOS))
        shell.finishBorrowedNotifications()
        XCTAssertEqual(shell.screen, .rotation(.clock))
    }

    func testNotificationOverlayWaitsWhileRecording() {
        var shell = AwtrixShell()
        shell.showNotification("Stand up", now: t0, recording: true)
        XCTAssertNil(shell.notificationText)
        XCTAssertEqual(shell.handle(.hold(.center), now: t0, recording: true, dialHolding: true), .handled)
        XCTAssertEqual(shell.screen, .rotation(.clock))
    }

    func testClockDialPressTurnsTheDisplayOffAndAButtonWakesIt() {
        var shell = AwtrixShell()
        _ = handle(&shell, .shortPress(.knob))
        XCTAssertTrue(shell.displayOff)
        XCTAssertEqual(handle(&shell, .hold(.knob)), .handled)
        XCTAssertTrue(shell.displayOff)
        _ = handle(&shell, .rotate(1))
        XCTAssertTrue(shell.displayOff)
        _ = handle(&shell, .shortPress(.center))
        XCTAssertFalse(shell.displayOff)
        XCTAssertEqual(shell.screen, .rotation(.clock))
    }

    func testSwitcherClosesAfterIdleTimeout() {
        var shell = AwtrixShell()
        _ = handle(&shell, .hold(.center))
        shell.tick(now: t0.addingTimeInterval(20))
        XCTAssertEqual(shell.screen, .rotation(.clock))
    }

    func testSwitcherShowsUnreadAndRunningTimerIndicators() {
        var shell = AwtrixShell()
        shell.unreadCount = 2
        openSwitcherApp(&shell, .timer)
        _ = handle(&shell, .shortPress(.knob))
        _ = handle(&shell, .hold(.center))
        XCTAssertEqual(shell.switcherIndicator(for: .smokeOS, now: t0), "2 NEW")
        XCTAssertEqual(shell.switcherIndicator(for: .timer, now: t0), "5:00")
        XCTAssertEqual(shell.switcherIndicator(for: .upNext, now: t0), "SAMPLE")
    }

    func testGuidesStayShortAndNameTheSharedControls() {
        var shell = AwtrixShell()
        XCTAssertTrue(shell.guide().contains("Hold dial to talk"))
        XCTAssertTrue(shell.guide().contains("display off"))
        _ = handle(&shell, .hold(.center))
        XCTAssertTrue(shell.guide().contains("Press the dial to open"))
        openSwitcherApp(&shell, .smokeOS)
        XCTAssertTrue(shell.guide().contains("Center opens notifications"))
        XCTAssertTrue(shell.guide(notificationsOpen: true).contains("mark all read"))
        XCTAssertTrue(shell.guide(recording: true).contains("Release the dial"))
        openSwitcherApp(&shell, .upNext)
        XCTAssertTrue(shell.guide().contains("Sample events only"))
    }

    func testRendererDrawsDistinctScreensIconsAndSwitcherSlide() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01 00:00:00 UTC
        var shell = AwtrixShell()
        let clock = AwtrixRenderer.render(shell: shell, now: now, calendar: calendar)
        XCTAssertEqual(clock.pixels.count, 52 * 16)
        XCTAssertGreaterThan(clock.litCount(), 10)
        XCTAssertEqual(AwtrixRenderer.clockLabel(now: now, calendar: calendar), "0:00")

        _ = handle(&shell, .rotate(1))
        let big = AwtrixRenderer.render(shell: shell, now: now, calendar: calendar)
        XCTAssertNotEqual(clock.checksum(), big.checksum())

        _ = handle(&shell, .hold(.center))
        let switcher = AwtrixRenderer.render(shell: shell, now: t0, calendar: calendar)
        XCTAssertNotEqual(big.checksum(), switcher.checksum())

        while shell.selectedSwitcherApp != .smokeOS {
            _ = handle(&shell, .rotate(-1))
        }
        let sliding = AwtrixRenderer.render(shell: shell, now: t0.addingTimeInterval(0.12), calendar: calendar)
        let settled = AwtrixRenderer.render(shell: shell, now: t0.addingTimeInterval(0.4), calendar: calendar)
        XCTAssertNotEqual(sliding.checksum(), settled.checksum())
        XCTAssertTrue(PixelFace.hasHeadphonePixels(in: settled, originX: 2, originY: SimulatorRenderer.restOriginY))

        openSwitcherApp(&shell, .busy)
        let busy = AwtrixRenderer.render(shell: shell, now: now, calendar: calendar)
        _ = handle(&shell, .shortPress(.knob))
        let busyOn = AwtrixRenderer.render(shell: shell, now: now, calendar: calendar)
        XCTAssertNotEqual(busy.checksum(), busyOn.checksum())

        openSwitcherApp(&shell, .timer)
        let timer = AwtrixRenderer.render(shell: shell, now: t0, calendar: calendar)
        XCTAssertGreaterThan(timer.litCount(), 10)

        shell.showNotification("HELLO", now: t0, recording: false)
        let overlay = AwtrixRenderer.render(shell: shell, now: t0, calendar: calendar)
        XCTAssertNotEqual(timer.checksum(), overlay.checksum())
    }

    func testClockAndTimerSwitcherIconsAreDifferent() {
        var shell = AwtrixShell()
        _ = handle(&shell, .hold(.center))
        while shell.selectedSwitcherApp != .clock {
            _ = handle(&shell, .rotate(1))
        }
        let clockIcon = AwtrixRenderer.render(shell: shell, now: t0.addingTimeInterval(1))
        while shell.selectedSwitcherApp != .timer {
            _ = handle(&shell, .rotate(1))
        }
        let timerIcon = AwtrixRenderer.render(shell: shell, now: t0.addingTimeInterval(2))
        XCTAssertNotEqual(clockIcon.checksum(), timerIcon.checksum())
    }

    private func handle(_ shell: inout AwtrixShell, _ gesture: DeviceGesture, now: Date? = nil) -> AwtrixDisposition {
        shell.handle(gesture, now: now ?? t0, recording: false, dialHolding: false)
    }

    private func openSwitcherApp(_ shell: inout AwtrixShell, _ app: AwtrixSwitcherApp, unlock: Bool = true) {
        if shell.screen != .menu {
            _ = handle(&shell, .hold(.center))
        }
        var guardCount = 0
        while shell.selectedSwitcherApp != app, guardCount < 20 {
            _ = handle(&shell, .rotate(1))
            guardCount += 1
        }
        _ = handle(&shell, .shortPress(.knob))
        XCTAssertEqual(shell.screen, app.screen)
        if unlock {
            shell.tick(now: t0.addingTimeInterval(AwtrixShell.openLockDuration))
        }
    }
}
