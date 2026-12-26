import Foundation

public enum DeviceControl: String, Equatable, Sendable {
    case left
    case center
    case right
    case knob
}

public enum DeviceGesture: Equatable, Sendable {
    case shortPress(DeviceControl)
    case hold(DeviceControl)
    case release(DeviceControl)
    case rotate(Int)
    case doublePress(DeviceControl)
}

public enum PanelMode: Equatable, Sendable {
    case home
    case notifications
    case answers
}

public struct DeviceControlState: Equatable, Sendable {
    public var mode: PanelMode
    public var notificationIndex: Int
    public var answerIndex: Int?
    public var showingAnswer: Bool
    public var asleep: Bool
    public var recording: Bool
    public var dialHolding: Bool
    public var volume: Double
    public var brightness: Int
    public var notificationCount: Int
    public var answerCount: Int
    public var markAllPage: Bool

    public init(
        mode: PanelMode = .home,
        notificationIndex: Int = 0,
        answerIndex: Int? = nil,
        showingAnswer: Bool = false,
        asleep: Bool = false,
        recording: Bool = false,
        dialHolding: Bool = false,
        volume: Double = 1,
        brightness: Int = 255,
        notificationCount: Int = 0,
        answerCount: Int = 0,
        markAllPage: Bool = false
    ) {
        self.mode = mode
        self.notificationIndex = notificationIndex
        self.answerIndex = answerIndex
        self.showingAnswer = showingAnswer
        self.asleep = asleep
        self.recording = recording
        self.dialHolding = dialHolding
        self.volume = volume
        self.brightness = brightness
        self.notificationCount = notificationCount
        self.answerCount = answerCount
        self.markAllPage = markAllPage
    }
}

public enum DeviceControlAction: Equatable, Sendable {
    case none
    case wake
    case beginTalk
    case endTalk
    case openNotifications
    case showNotification(Int)
    case showMarkAll
    case closeNotifications
    case clearUnread
    case showAnswer(Int)
    case returnHome
    case revealCurrentNotification
    case setVolume(Double)
    case setBrightness(Int)
}

/// Shared TC002 mapping. The simulator and a later physical clock both use this.
public enum DeviceControlRouter: Sendable {
    public static let volumeStep = 0.05
    public static let brightnessStep = 13
    public static let minimumBrightness = 30
    public static let awtrixMinimumBrightness = 13

    public static func action(for gesture: DeviceGesture, state: DeviceControlState) -> DeviceControlAction {
        if state.recording {
            if gesture == .release(.knob), state.dialHolding {
                return .endTalk
            }
            if gesture == .hold(.knob), !state.dialHolding {
                return .none
            }
            return .none
        }

        if state.asleep, case .shortPress = gesture {
            return .wake
        }

        switch gesture {
        case .hold(.knob):
            return .beginTalk
        case .release(.knob):
            return state.dialHolding ? .endTalk : .none
        case .shortPress(.knob):
            if state.mode == .notifications {
                return state.markAllPage ? .clearUnread : .revealCurrentNotification
            }
            if state.showingAnswer || state.mode == .answers {
                return .returnHome
            }
            return state.answerCount > 0 ? .showAnswer(0) : .none
        case .shortPress(.center):
            if state.mode == .notifications || state.mode == .answers || state.showingAnswer {
                return .closeNotifications
            }
            return .openNotifications
        case .doublePress:
            return .none
        case .hold(.center):
            return .none
        case .shortPress(.left):
            return .setVolume(clampVolume(state.volume - volumeStep))
        case .shortPress(.right):
            return .setVolume(clampVolume(state.volume + volumeStep))
        case .hold(.left):
            return .setBrightness(clampBrightness(state.brightness - brightnessStep))
        case .hold(.right):
            return .setBrightness(clampBrightness(state.brightness + brightnessStep))
        case .rotate(let step):
            return rotate(step, state: state)
        case .release, .hold:
            return .none
        }
    }

    public static func clampVolume(_ value: Double) -> Double {
        min(1, max(0, (value * 20).rounded() / 20))
    }

    public static func clampBrightness(_ value: Int) -> Int {
        min(255, max(minimumBrightness, value))
    }

    public static func clampAwtrixBrightness(_ value: Int) -> Int {
        min(255, max(awtrixMinimumBrightness, value))
    }

    public static func volumeLabel(_ volume: Double) -> String {
        "VOL \(Int((clampVolume(volume) * 100).rounded()))"
    }

    public static func brightnessLabel(_ brightness: Int) -> String {
        "BRI \(Int((Double(clampBrightness(brightness)) / 255.0 * 100).rounded()))"
    }

    public static func awtrixBrightnessLabel(_ brightness: Int) -> String {
        "BRI \(Int((Double(clampAwtrixBrightness(brightness)) / 255.0 * 100).rounded()))"
    }

    private static func rotate(_ step: Int, state: DeviceControlState) -> DeviceControlAction {
        guard step != 0 else { return .none }
        if state.mode == .notifications {
            guard state.notificationCount > 0 else { return .none }
            if state.markAllPage {
                if step < 0 {
                    return .showNotification(state.notificationCount - 1)
                }
                return .none
            }
            if step > 0, state.notificationIndex >= state.notificationCount - 1 {
                return .showMarkAll
            }
            let next = min(state.notificationCount - 1, max(0, state.notificationIndex + (step > 0 ? 1 : -1)))
            if next == state.notificationIndex { return .none }
            return .showNotification(next)
        }
        guard state.answerCount > 0 else { return .none }
        let current = state.answerIndex ?? -1
        let next = current + (step > 0 ? 1 : -1)
        if next < 0 || next >= state.answerCount {
            return .returnHome
        }
        return .showAnswer(next)
    }
}
