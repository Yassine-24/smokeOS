import XCTest
@testable import SmokeOSCore

final class BusyClockTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 2_000)

    func testWorkAndRestDurationsAndDialPauseResume() {
        var shell = AwtrixShell()
        openBusy(&shell)
        XCTAssertEqual(shell.busyClock.phase, .ready)
        XCTAssertEqual(shell.busyClock.interval, .work)
        XCTAssertEqual(shell.busyClock.timeLabel(now: t0), "25:00")

        _ = handle(&shell, .shortPress(.knob))
        XCTAssertEqual(shell.busyClock.phase, .running)
        XCTAssertTrue(shell.busy)
        shell.tick(now: t0.addingTimeInterval(40))
        XCTAssertEqual(shell.busyClock.remaining(now: t0.addingTimeInterval(40)), 25 * 60 - 40)

        _ = handle(&shell, .shortPress(.knob), now: t0.addingTimeInterval(40))
        XCTAssertEqual(shell.busyClock.phase, .paused)
        XCTAssertEqual(shell.busyClock.remaining(now: t0.addingTimeInterval(80)), 25 * 60 - 40)
        XCTAssertTrue(shell.busy)

        _ = handle(&shell, .shortPress(.knob), now: t0.addingTimeInterval(80))
        XCTAssertEqual(shell.busyClock.phase, .running)
        shell.tick(now: t0.addingTimeInterval(90))
        XCTAssertEqual(shell.busyClock.remaining(now: t0.addingTimeInterval(90)), 25 * 60 - 50)
    }

    func testFinishedWorkShowsCompletionThenRestReady() {
        var shell = AwtrixShell()
        openBusy(&shell)
        _ = handle(&shell, .shortPress(.knob))
        let end = t0.addingTimeInterval(TimeInterval(BusyClock.workDuration))
        shell.tick(now: end)
        XCTAssertEqual(shell.busyClock.phase, .completing)
        XCTAssertEqual(shell.busyClock.completedInterval, .work)
        XCTAssertFalse(shell.busy)

        shell.tick(now: end.addingTimeInterval(BusyClock.completionDuration))
        XCTAssertEqual(shell.busyClock.phase, .ready)
        XCTAssertEqual(shell.busyClock.interval, .rest)
        XCTAssertEqual(shell.busyClock.timeLabel(now: end.addingTimeInterval(BusyClock.completionDuration)), "05:00")

        _ = handle(&shell, .shortPress(.knob), now: end.addingTimeInterval(BusyClock.completionDuration + 1))
        XCTAssertEqual(shell.busyClock.phase, .running)
        XCTAssertFalse(shell.busy)
        let restEnd = end.addingTimeInterval(BusyClock.completionDuration + 1 + TimeInterval(BusyClock.restDuration))
        shell.tick(now: restEnd)
        XCTAssertEqual(shell.busyClock.completedInterval, .rest)
        shell.tick(now: restEnd.addingTimeInterval(BusyClock.completionDuration))
        XCTAssertEqual(shell.busyClock.interval, .work)
        XCTAssertEqual(shell.busyClock.phase, .ready)
    }

    func testBusyClockKeepsSharedControlsAndContinuesOffScreen() {
        var shell = AwtrixShell(volume: 0.5)
        openBusy(&shell)
        _ = handle(&shell, .shortPress(.knob))
        _ = handle(&shell, .shortPress(.right))
        XCTAssertEqual(shell.volume, 0.55)
        XCTAssertEqual(shell.busyClock.phase, .running)
        XCTAssertEqual(handle(&shell, .shortPress(.center)), .openNotifications)
        shell.finishBorrowedNotifications()
        XCTAssertEqual(shell.screen, .onDemand(.busy))

        openBusy(&shell, reopen: true)
        shell.screen = .rotation(.clock)
        shell.tick(now: t0.addingTimeInterval(12))
        XCTAssertEqual(shell.busyClock.remaining(now: t0.addingTimeInterval(12)), 25 * 60 - 12)
        XCTAssertTrue(shell.busy)
    }

    func testBusyScreensAreDistinctAndReadable() {
        var shell = AwtrixShell()
        openBusy(&shell)
        let ready = AwtrixRenderer.render(shell: shell, now: t0, tick: 1)
        XCTAssertGreaterThan(ready.litCount(), 20)

        _ = handle(&shell, .shortPress(.knob))
        let busy = AwtrixRenderer.render(shell: shell, now: t0.addingTimeInterval(1), tick: 2)
        XCTAssertNotEqual(ready.checksum(), busy.checksum())
        XCTAssertGreaterThan(busy.litCount(), 40)

        shell.tick(now: t0.addingTimeInterval(TimeInterval(BusyClock.workDuration)))
        let done = AwtrixRenderer.render(
            shell: shell,
            now: t0.addingTimeInterval(TimeInterval(BusyClock.workDuration) + 0.5),
            tick: 3
        )
        XCTAssertNotEqual(busy.checksum(), done.checksum())

        shell.tick(now: t0.addingTimeInterval(TimeInterval(BusyClock.workDuration) + BusyClock.completionDuration))
        _ = handle(&shell, .shortPress(.knob), now: t0.addingTimeInterval(TimeInterval(BusyClock.workDuration) + BusyClock.completionDuration + 1))
        let rest = AwtrixRenderer.render(
            shell: shell,
            now: t0.addingTimeInterval(TimeInterval(BusyClock.workDuration) + BusyClock.completionDuration + 2),
            tick: 4
        )
        XCTAssertNotEqual(done.checksum(), rest.checksum())
        XCTAssertGreaterThan(rest.litCount(), 30)
    }

    private func handle(_ shell: inout AwtrixShell, _ gesture: DeviceGesture, now: Date? = nil) -> AwtrixDisposition {
        shell.handle(gesture, now: now ?? t0, recording: false, dialHolding: false)
    }

    private func openBusy(_ shell: inout AwtrixShell, reopen: Bool = false) {
        if shell.screen != .menu {
            _ = handle(&shell, .hold(.center))
        }
        var guardCount = 0
        while shell.selectedSwitcherApp != .busy, guardCount < 20 {
            _ = handle(&shell, .rotate(1))
            guardCount += 1
        }
        _ = handle(&shell, .shortPress(.knob))
        shell.tick(now: t0.addingTimeInterval(AwtrixShell.openLockDuration))
        _ = reopen
    }
}
