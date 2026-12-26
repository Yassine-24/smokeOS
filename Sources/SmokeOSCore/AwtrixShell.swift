import Foundation

public enum AwtrixRotationApp: String, CaseIterable, Equatable, Sendable {
    case clock
    case status

    public var title: String {
        switch self {
        case .clock: return "CLOCK"
        case .status: return "STATUS"
        }
    }
}

public enum AwtrixOnDemandApp: Equatable, Sendable {
    case busy
    case smokeOS
    case timer
    case hub(AwtrixHubApp)

    public var title: String {
        switch self {
        case .busy: return "BUSY"
        case .smokeOS: return "SMOKE"
        case .timer: return "TIMER"
        case .hub(let app): return app.title
        }
    }
}

public enum AwtrixSwitcherApp: String, CaseIterable, Equatable, Sendable {
    case smokeOS
    case clock
    case status
    case busy
    case timer
    case upNext
    case spectrum
    case aquarium

    public var title: String {
        switch self {
        case .smokeOS: return "SMOKE"
        case .clock: return "CLOCK"
        case .status: return "STATUS"
        case .busy: return "BUSY"
        case .timer: return "TIMER"
        case .upNext: return AwtrixHubApp.upNext.title
        case .spectrum: return AwtrixHubApp.spectrum.title
        case .aquarium: return AwtrixHubApp.aquarium.title
        }
    }

    public var screen: AwtrixScreen {
        switch self {
        case .smokeOS: return .onDemand(.smokeOS)
        case .clock: return .rotation(.clock)
        case .status: return .rotation(.status)
        case .busy: return .onDemand(.busy)
        case .timer: return .onDemand(.timer)
        case .upNext: return .onDemand(.hub(.upNext))
        case .spectrum: return .onDemand(.hub(.spectrum))
        case .aquarium: return .onDemand(.hub(.aquarium))
        }
    }
}

public enum AwtrixScreen: Equatable, Sendable {
    case rotation(AwtrixRotationApp)
    case menu
    case onDemand(AwtrixOnDemandApp)
}

public enum AwtrixDisposition: Equatable, Sendable {
    case handled
    case forwardToSmokeOS
    case beginTalk
    case endTalk
    case openNotifications
}

public struct AwtrixShell: Equatable, Sendable {
    public static let menuIdle: TimeInterval = 20
    public static let menuSlideDuration: TimeInterval = 0.36
    public static let notificationDuration: TimeInterval = 4
    public static let answerDuration: TimeInterval = 8
    public static let holdDuration: TimeInterval = 0.5
    public static let openLockDuration: TimeInterval = 0.35
    public static let levelBannerDuration: TimeInterval = 1.2

    public var screen: AwtrixScreen
    public var returnScreen: AwtrixScreen
    public var menuIndex: Int
    public var menuSlideFrom: Int?
    public var menuSlideDirection: Int
    public var menuSlideStartedAt: Date?
    public var displayOff: Bool
    public var menuUntil: Date?
    public var busyClock: BusyClock
    public var timerMinutes: Int
    public var timerEndsAt: Date?
    public var timerPausedRemaining: Int?
    public var timerFinished: Bool
    public var notificationText: String?
    public var notificationUntil: Date?
    public var answerText: String?
    public var answerUntil: Date?
    public var volume: Double
    public var brightness: Int
    public var unreadCount: Int
    public var clockFace: Int
    public var hub: HubState
    public var levelText: String?
    public var levelUntil: Date?
    public var inputLockUntil: Date?
    public var notificationBorrow: AwtrixScreen?

    public init(volume: Double = 1, brightness: Int = 255) {
        screen = .rotation(.clock)
        returnScreen = .rotation(.clock)
        menuIndex = 0
        menuSlideFrom = nil
        menuSlideDirection = 1
        menuSlideStartedAt = nil
        displayOff = false
        menuUntil = nil
        busyClock = BusyClock()
        timerMinutes = 5
        timerEndsAt = nil
        timerPausedRemaining = nil
        timerFinished = false
        notificationText = nil
        notificationUntil = nil
        answerText = nil
        answerUntil = nil
        self.volume = DeviceControlRouter.clampVolume(volume)
        self.brightness = DeviceControlRouter.clampAwtrixBrightness(brightness)
        unreadCount = 0
        clockFace = 0
        hub = HubState()
        levelText = nil
        levelUntil = nil
        inputLockUntil = nil
        notificationBorrow = nil
    }

    public var busy: Bool { busyClock.isBusy }

    public var smokeOSActive: Bool {
        if case .onDemand(.smokeOS) = screen { return true }
        return false
    }

    public var switcherOpen: Bool {
        if case .menu = screen { return true }
        return false
    }

    public var bannerShowing: Bool {
        notificationText != nil || answerText != nil
    }

    public var switcherEntries: [AwtrixSwitcherApp] {
        AwtrixSwitcherApp.allCases
    }

    public var selectedSwitcherApp: AwtrixSwitcherApp {
        let entries = switcherEntries
        return entries[min(max(0, menuIndex), entries.count - 1)]
    }

    public var screenTitle: String {
        if displayOff { return "OFF" }
        if let levelText { return levelText }
        switch screen {
        case .rotation(let app):
            if app == .clock, clockFace == 2 { return "STATUS" }
            if app == .clock, clockFace == 1 { return "CLOCK" }
            return app.title
        case .menu: return "SWITCH"
        case .onDemand(let app): return app.title
        }
    }

    public mutating func handle(
        _ gesture: DeviceGesture,
        now: Date = Date(),
        recording: Bool,
        dialHolding: Bool
    ) -> AwtrixDisposition {
        tick(now: now)

        if recording {
            if gesture == .release(.knob), dialHolding { return .endTalk }
            return .handled
        }

        if displayOff {
            if case .shortPress = gesture {
                displayOff = false
            }
            return .handled
        }

        if gesture == .hold(.knob) {
            return .beginTalk
        }
        if gesture == .release(.knob) {
            return dialHolding ? .endTalk : .handled
        }

        if let inputLockUntil, now < inputLockUntil, isLockedGesture(gesture) {
            return .handled
        }

        if gesture == .hold(.center) {
            return handleCenterHold(now: now)
        }

        if applySharedLevel(gesture, now: now) {
            return .handled
        }

        if switcherOpen {
            handleSwitcher(gesture, now: now)
            return .handled
        }

        if gesture == .shortPress(.center), bannerShowing, !smokeOSActive {
            dismissOverlays()
            return .handled
        }

        if gesture == .shortPress(.center), !smokeOSActive {
            notificationBorrow = screen
            screen = .onDemand(.smokeOS)
            returnScreen = screen
            return .openNotifications
        }

        if smokeOSActive {
            return .forwardToSmokeOS
        }

        switch screen {
        case .menu:
            break
        case .rotation:
            handleRotation(gesture, now: now)
        case .onDemand(.busy):
            handleBusy(gesture, now: now)
        case .onDemand(.timer):
            handleTimer(gesture, now: now)
        case .onDemand(.smokeOS):
            break
        case .onDemand(.hub(let app)):
            handleHub(app, gesture: gesture, now: now)
        }
        return .handled
    }

    public mutating func tick(now: Date = Date()) {
        if switcherOpen, let menuUntil, now >= menuUntil {
            closeSwitcher()
        }
        if let started = menuSlideStartedAt, now >= started.addingTimeInterval(Self.menuSlideDuration) {
            menuSlideFrom = nil
            menuSlideStartedAt = nil
        }
        if let notificationUntil, now >= notificationUntil {
            notificationText = nil
            self.notificationUntil = nil
        }
        if let answerUntil, now >= answerUntil {
            answerText = nil
            self.answerUntil = nil
        }
        if let levelUntil, now >= levelUntil {
            levelText = nil
            self.levelUntil = nil
        }
        if let inputLockUntil, now >= inputLockUntil {
            self.inputLockUntil = nil
        }
        hub.tick(now: now, screen: screen)
        busyClock.tick(now: now)
        if let timerEndsAt, now >= timerEndsAt {
            self.timerEndsAt = nil
            timerPausedRemaining = 0
            timerFinished = true
            if case .onDemand(.timer) = screen {
                // The timer screen itself shows DONE.
            } else if !smokeOSActive, !displayOff, !switcherOpen {
                notificationText = nil
                notificationUntil = nil
                showAnswer("DONE", now: now)
            }
        }
    }

    public mutating func showNotification(_ text: String, now: Date = Date(), recording: Bool) {
        guard !recording, !smokeOSActive, !displayOff, !switcherOpen else { return }
        notificationText = text
        notificationUntil = now.addingTimeInterval(Self.notificationDuration)
        answerText = nil
        answerUntil = nil
    }

    public mutating func showAnswer(_ text: String, now: Date = Date()) {
        guard !smokeOSActive, !displayOff, !switcherOpen else { return }
        answerText = text
        answerUntil = now.addingTimeInterval(Self.answerDuration)
    }

    public mutating func finishBorrowedNotifications() {
        guard let borrowed = notificationBorrow else { return }
        screen = borrowed
        returnScreen = borrowed
        notificationBorrow = nil
    }

    public mutating func dismissOverlays() {
        notificationText = nil
        notificationUntil = nil
        answerText = nil
        answerUntil = nil
    }

    public func timerRemaining(now: Date = Date()) -> Int {
        if let timerEndsAt {
            return max(0, Int(ceil(timerEndsAt.timeIntervalSince(now))))
        }
        if let timerPausedRemaining {
            return timerPausedRemaining
        }
        return timerMinutes * 60
    }

    public func timerLabel(now: Date = Date()) -> String {
        let remaining = timerRemaining(now: now)
        return String(format: "%d:%02d", remaining / 60, remaining % 60)
    }

    public var timerRunning: Bool { timerEndsAt != nil }

    public func timerStateLabel(now: Date = Date()) -> String {
        if timerFinished || timerRemaining(now: now) == 0 && timerPausedRemaining == 0 {
            return "DONE"
        }
        if timerRunning { return "RUN" }
        if timerPausedRemaining != nil { return "PAUSE" }
        return "READY"
    }

    public func switcherIndicator(for app: AwtrixSwitcherApp, now: Date = Date()) -> String {
        switch app {
        case .smokeOS:
            return unreadCount > 0 ? NotificationCopy.panelLabel(count: unreadCount) : ""
        case .timer:
            if timerRunning || timerPausedRemaining != nil || timerFinished {
                return timerLabel(now: now)
            }
            return ""
        case .busy:
            if busyClock.phase == .running || busyClock.phase == .paused {
                return busyClock.timeLabel(now: now)
            }
            if busyClock.phase == .completing {
                return busyClock.completedInterval?.label ?? busyClock.interval.label
            }
            return busyClock.interval == .rest ? "REST" : ""
        case .upNext:
            return "SAMPLE"
        case .clock, .status, .spectrum, .aquarium:
            return ""
        }
    }

    public func menuSlideProgress(now: Date = Date()) -> Double {
        guard let started = menuSlideStartedAt else { return 1 }
        return min(1, max(0, now.timeIntervalSince(started) / Self.menuSlideDuration))
    }

    public func guide(recording: Bool = false, notificationsOpen: Bool = false) -> String {
        if recording {
            return "Recording. Release the dial to send."
        }
        if displayOff {
            return "Display is off. Press any button to turn it on. The dial does not record while the display is off."
        }
        if switcherOpen {
            return "Turn the dial to browse. Press the dial to open. Center goes back. Left and right change volume."
        }
        if notificationsOpen {
            return "Turn the dial to browse. Press the dial to open an update. Turn past the last one and press the dial to mark all read. Center goes back."
        }
        let shared = "Hold dial to talk. Hold center for apps. Left and right change volume. Hold them for brightness."
        switch screen {
        case .rotation(.clock):
            return "\(shared) Turn the dial for clock faces. Press the dial to turn the display off. Center opens notifications."
        case .rotation(.status):
            return "\(shared) Press the dial to return to the clock. Center opens notifications."
        case .menu:
            return "Turn the dial to browse. Press the dial to open. Center goes back."
        case .onDemand(.smokeOS):
            return "\(shared) Turn the dial to browse answers. Press the dial for the latest answer. Center opens notifications."
        case .onDemand(.busy):
            return "\(shared) Press the dial to start, pause, or resume. Work is 25 minutes and rest is 5 minutes."
        case .onDemand(.timer):
            return "\(shared) Turn the dial to set minutes. A paused timer keeps its countdown. Press the dial to start or pause."
        case .onDemand(.hub(.upNext)):
            return "\(shared) Sample events only. Turn the dial for the next event. Press the dial to preview soon, near, now, and maybe."
        case .onDemand(.hub(.spectrum)):
            return "\(shared) Simulated music. Turn the dial to change the style. Press the dial to pause."
        case .onDemand(.hub(.aquarium)):
            return "\(shared) Turn the dial to change the biome. Press the dial to feed the fish."
        }
    }

    private mutating func handleCenterHold(now: Date) -> AwtrixDisposition {
        if switcherOpen {
            closeSwitcher()
        } else {
            openSwitcher(now: now)
        }
        return .handled
    }

    private mutating func openSwitcher(now: Date) {
        returnScreen = screen
        screen = .menu
        menuIndex = switcherIndex(for: returnScreen)
        menuSlideFrom = nil
        menuSlideStartedAt = nil
        menuUntil = now.addingTimeInterval(Self.menuIdle)
        dismissOverlays()
        levelText = nil
        levelUntil = nil
    }

    private mutating func closeSwitcher() {
        screen = returnScreen
        menuUntil = nil
        menuSlideFrom = nil
        menuSlideStartedAt = nil
    }

    private mutating func handleSwitcher(_ gesture: DeviceGesture, now: Date) {
        menuUntil = now.addingTimeInterval(Self.menuIdle)
        switch gesture {
        case .rotate(-1):
            browseSwitcher(-1, now: now)
        case .rotate(1):
            browseSwitcher(1, now: now)
        case .shortPress(.knob):
            openSelectedApp(now: now)
        case .shortPress(.center):
            closeSwitcher()
        default:
            break
        }
    }

    private mutating func browseSwitcher(_ delta: Int, now: Date) {
        let count = switcherEntries.count
        guard count > 0, delta != 0 else { return }
        menuSlideFrom = menuIndex
        menuSlideDirection = delta > 0 ? 1 : -1
        menuSlideStartedAt = now
        menuIndex = (menuIndex + delta + count) % count
    }

    private mutating func openSelectedApp(now: Date) {
        screen = selectedSwitcherApp.screen
        returnScreen = screen
        menuUntil = nil
        menuSlideFrom = nil
        menuSlideStartedAt = nil
        inputLockUntil = now.addingTimeInterval(Self.openLockDuration)
        if case .onDemand(.hub(.upNext)) = screen {
            hub.prepareUpNext(now: now)
        }
        if case .rotation(.status) = screen {
            clockFace = 2
        }
        if case .rotation(.clock) = screen, clockFace == 2 {
            clockFace = 0
        }
        dismissOverlays()
    }

    private func switcherIndex(for screen: AwtrixScreen) -> Int {
        let app: AwtrixSwitcherApp
        switch screen {
        case .onDemand(.smokeOS): app = .smokeOS
        case .rotation(.clock): app = .clock
        case .rotation(.status): app = .status
        case .onDemand(.busy): app = .busy
        case .onDemand(.timer): app = .timer
        case .onDemand(.hub(.upNext)): app = .upNext
        case .onDemand(.hub(.spectrum)): app = .spectrum
        case .onDemand(.hub(.aquarium)): app = .aquarium
        case .menu: return menuIndex
        }
        return switcherEntries.firstIndex(of: app) ?? 0
    }

    private mutating func handleRotation(_ gesture: DeviceGesture, now: Date) {
        switch gesture {
        case .rotate(let step):
            stepClockFace(step > 0 ? 1 : -1)
        case .shortPress(.knob):
            if case .rotation(.status) = screen {
                screen = .rotation(.clock)
                returnScreen = screen
                clockFace = 0
            } else if clockFace == 2 {
                clockFace = 0
            } else {
                displayOff = true
                dismissOverlays()
            }
        default:
            break
        }
        _ = now
    }

    private mutating func handleBusy(_ gesture: DeviceGesture, now: Date) {
        if gesture == .shortPress(.knob) {
            busyClock.press(now: now)
        }
    }

    private mutating func handleTimer(_ gesture: DeviceGesture, now: Date) {
        switch gesture {
        case .rotate(let step):
            adjustTimer(step > 0 ? 1 : -1)
        case .shortPress(.knob):
            toggleTimer(now: now)
        default:
            break
        }
    }

    private mutating func handleHub(_ app: AwtrixHubApp, gesture: DeviceGesture, now: Date) {
        switch (app, gesture) {
        case (.upNext, .rotate(let step)):
            hub.stepUpNext(step > 0 ? 1 : -1, now: now)
        case (.upNext, .shortPress(.knob)):
            hub.cycleUpNextPreview(now: now)
        case (.spectrum, .rotate(let step)):
            hub.stepSpectrum(step)
        case (.spectrum, .shortPress(.knob)):
            hub.spectrumPlaying.toggle()
        case (.aquarium, .rotate(let step)):
            hub.stepAquarium(step > 0 ? 1 : -1)
        case (.aquarium, .shortPress(.knob)):
            hub.feedAquarium(now: now)
        default:
            break
        }
    }

    private mutating func applySharedLevel(_ gesture: DeviceGesture, now: Date) -> Bool {
        switch gesture {
        case .shortPress(.left):
            volume = DeviceControlRouter.clampVolume(volume - DeviceControlRouter.volumeStep)
            showLevel(DeviceControlRouter.volumeLabel(volume), now: now)
            return true
        case .shortPress(.right):
            volume = DeviceControlRouter.clampVolume(volume + DeviceControlRouter.volumeStep)
            showLevel(DeviceControlRouter.volumeLabel(volume), now: now)
            return true
        case .hold(.left):
            brightness = clampBrightness(brightness - DeviceControlRouter.brightnessStep)
            showLevel(brightnessLabel(), now: now)
            return true
        case .hold(.right):
            brightness = clampBrightness(brightness + DeviceControlRouter.brightnessStep)
            showLevel(brightnessLabel(), now: now)
            return true
        default:
            return false
        }
    }

    private func clampBrightness(_ value: Int) -> Int {
        smokeOSActive ? DeviceControlRouter.clampBrightness(value) : DeviceControlRouter.clampAwtrixBrightness(value)
    }

    private func brightnessLabel() -> String {
        smokeOSActive
            ? DeviceControlRouter.brightnessLabel(brightness)
            : DeviceControlRouter.awtrixBrightnessLabel(brightness)
    }

    private mutating func showLevel(_ text: String, now: Date) {
        levelText = text
        levelUntil = now.addingTimeInterval(Self.levelBannerDuration)
    }

    private mutating func stepClockFace(_ delta: Int) {
        clockFace = (clockFace + delta + 3) % 3
        if case .rotation(.status) = screen {
            screen = .rotation(.clock)
            returnScreen = screen
        }
        dismissOverlays()
    }

    private mutating func adjustTimer(_ delta: Int) {
        guard !timerRunning else { return }
        if timerFinished {
            timerFinished = false
            timerPausedRemaining = nil
            timerMinutes = min(60, max(1, timerMinutes + delta))
            return
        }
        if let paused = timerPausedRemaining {
            let next = min(60 * 60, max(1, paused + delta * 60))
            timerPausedRemaining = next
            timerMinutes = min(60, max(1, Int(ceil(Double(next) / 60.0))))
            return
        }
        timerMinutes = min(60, max(1, timerMinutes + delta))
    }

    private mutating func toggleTimer(now: Date) {
        if timerRunning {
            timerPausedRemaining = timerRemaining(now: now)
            timerEndsAt = nil
            return
        }
        if timerFinished || timerRemaining(now: now) == 0 {
            timerFinished = false
            timerPausedRemaining = nil
            return
        }
        let remaining = timerRemaining(now: now)
        timerEndsAt = now.addingTimeInterval(TimeInterval(remaining))
        timerPausedRemaining = nil
        timerFinished = false
    }

    private func isLockedGesture(_ gesture: DeviceGesture) -> Bool {
        switch gesture {
        case .shortPress, .rotate:
            return true
        default:
            return false
        }
    }
}
