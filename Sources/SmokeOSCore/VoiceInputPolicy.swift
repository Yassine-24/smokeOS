import Foundation

public enum VoiceInputSource: String, Sendable, Equatable {
    case macToggle
    case dialHold
}

/// Keeps Mac dictation and dial hold-to-talk from starting or stopping each other.
public enum VoiceInputPolicy: Sendable {
    public static func canStart(active: VoiceInputSource?, requested: VoiceInputSource) -> Bool {
        active == nil
    }

    public static func canStop(active: VoiceInputSource?, requested: VoiceInputSource) -> Bool {
        active == requested
    }

    public static func shouldAutoStop(elapsed: TimeInterval, limit: TimeInterval = SmokeConfig.recordingMaxSeconds) -> Bool {
        elapsed >= limit
    }

    public static func elapsedLabel(_ elapsed: TimeInterval) -> String {
        let total = max(0, Int(elapsed.rounded(.down)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
