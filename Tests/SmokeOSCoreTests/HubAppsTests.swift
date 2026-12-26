import XCTest
@testable import SmokeOSCore

final class HubAppsTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000)

    func testHubAppsRecordTheirSourcePagesAndAreRecreations() {
        XCTAssertEqual(AwtrixHubApp.allCases.map(\.title), ["NEXT", "SPEC", "TANK"])
        XCTAssertEqual(AwtrixHubApp.upNext.hubURL, "https://awtrix.de/script/b6hagOVekVq7")
        XCTAssertEqual(AwtrixHubApp.spectrum.hubURL, "https://awtrix.de/script/9AZhB3aASWVr")
        XCTAssertEqual(AwtrixHubApp.aquarium.hubURL, "https://awtrix.de/script/OlcCJsf8ARNX")
        XCTAssertEqual(HubState.sampleEvents.count, 8)
        XCTAssertTrue(HubState.sampleEvents.contains(where: \.maybe))
    }

    func testUpNextDialStepsEventsAndPressCyclesPreviewStates() {
        var shell = AwtrixShell()
        open(&shell, .upNext)
        let first = shell.hub.upNextSnapshot(now: t0, tick: 0)
        XCTAssertEqual(first.event.title, "Stand-up")
        XCTAssertEqual(first.phase, .upcoming)
        _ = shell.handle(.rotate(1), now: t0, recording: false, dialHolding: false)
        XCTAssertEqual(shell.hub.upNextSnapshot(now: t0, tick: 0).event.title, "Review")

        _ = shell.handle(.shortPress(.knob), now: t0, recording: false, dialHolding: false)
        XCTAssertEqual(shell.hub.upNextPreview, .upcoming)
        _ = shell.handle(.shortPress(.knob), now: t0, recording: false, dialHolding: false)
        let imminent = shell.hub.upNextSnapshot(now: t0, tick: 40)
        XCTAssertEqual(shell.hub.upNextPreview, .imminent)
        XCTAssertEqual(imminent.phase, .imminent)
        XCTAssertLessThan(imminent.pageFill, 1)
        XCTAssertEqual(imminent.countdownLabel, "4m")

        _ = shell.handle(.shortPress(.knob), now: t0, recording: false, dialHolding: false)
        let live = shell.hub.upNextSnapshot(now: t0, tick: 40)
        XCTAssertEqual(shell.hub.upNextPreview, .inProgress)
        XCTAssertEqual(live.phase, .inProgress)
        XCTAssertEqual(live.countdownLabel, "11:38")

        _ = shell.handle(.shortPress(.knob), now: t0, recording: false, dialHolding: false)
        let maybe = shell.hub.upNextSnapshot(now: t0, tick: 0)
        XCTAssertEqual(shell.hub.upNextPreview, .maybe)
        XCTAssertTrue(maybe.event.maybe)
    }

    func testUpNextRendererDrawsCalendarPageAndBigDigits() {
        var shell = AwtrixShell()
        open(&shell, .upNext)
        shell.hub.upNextPreview = .upcoming
        let upcoming = AwtrixRenderer.render(shell: shell, now: t0, tick: 0)
        shell.hub.upNextPreview = .inProgress
        let running = AwtrixRenderer.render(shell: shell, now: t0, tick: 0)
        shell.hub.upNextPreview = .maybe
        let maybe = AwtrixRenderer.render(shell: shell, now: t0, tick: 0)
        XCTAssertGreaterThan(upcoming.litCount(), 40)
        XCTAssertNotEqual(upcoming.checksum(), running.checksum())
        XCTAssertNotEqual(running.checksum(), maybe.checksum())
        XCTAssertTrue(upcoming.pixels.contains(PixelRGB(51, 182, 121)))
        XCTAssertTrue(running.pixels.contains(PixelRGB(48, 220, 96)))
    }

    func testSpectrumAndAquariumRespondToSharedControls() {
        var shell = AwtrixShell()
        open(&shell, .spectrum)
        _ = shell.handle(.rotate(1), now: t0, recording: false, dialHolding: false)
        XCTAssertEqual(shell.hub.spectrumStyle, 1)
        let playing = AwtrixRenderer.render(shell: shell, now: t0, tick: 4)
        _ = shell.handle(.shortPress(.knob), now: t0, recording: false, dialHolding: false)
        XCTAssertFalse(shell.hub.spectrumPlaying)
        XCTAssertGreaterThan(playing.litCount(), 20)

        open(&shell, .aquarium)
        _ = shell.handle(.rotate(1), now: t0, recording: false, dialHolding: false)
        XCTAssertEqual(shell.hub.aquariumBiome, 1)
        _ = shell.handle(.shortPress(.knob), now: t0, recording: false, dialHolding: false)
        XCTAssertNotNil(shell.hub.aquariumFoodUntil)
        let tank = AwtrixRenderer.render(shell: shell, now: t0, tick: 8)
        XCTAssertGreaterThan(tank.litCount(), 30)
    }

    private func open(_ shell: inout AwtrixShell, _ app: AwtrixSwitcherApp) {
        _ = shell.handle(.hold(.center), now: t0, recording: false, dialHolding: false)
        var guardCount = 0
        while shell.selectedSwitcherApp != app, guardCount < 20 {
            _ = shell.handle(.rotate(1), now: t0, recording: false, dialHolding: false)
            guardCount += 1
        }
        _ = shell.handle(.shortPress(.knob), now: t0, recording: false, dialHolding: false)
        shell.tick(now: t0.addingTimeInterval(AwtrixShell.openLockDuration))
        XCTAssertEqual(shell.screen, app.screen)
    }
}
