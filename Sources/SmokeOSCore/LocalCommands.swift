import Foundation

public enum FaceExpression: String, CaseIterable, Sendable, Codable {
    case happy
    case neutral
    case thinking
    case listening
    case speaking
    case error
    case sleeping
    case focus
    case attention
}

public enum DeviceStatus: String, CaseIterable, Sendable, Codable {
    case idle
    case listening
    case processing
    case working
    case speaking
    case needsAttention = "attention"
    case completed
    case error
    case sleeping
    case focus

    public var displayName: String {
        switch self {
        case .idle: return "idle"
        case .listening: return "listening"
        case .processing: return "processing"
        case .working: return "working"
        case .speaking: return "speaking"
        case .needsAttention: return "needs attention"
        case .completed: return "completed"
        case .error: return "error"
        case .sleeping: return "sleeping"
        case .focus: return "focus mode"
        }
    }

    public static func parse(_ raw: String) -> DeviceStatus? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch value {
        case "idle": return .idle
        case "listening": return .listening
        case "processing": return .processing
        case "working": return .working
        case "speaking": return .speaking
        case "attention", "needs attention", "needs-attention", "needs_attention": return .needsAttention
        case "completed", "complete", "done": return .completed
        case "error": return .error
        case "sleeping", "sleep": return .sleeping
        case "focus", "focus mode", "focus-mode": return .focus
        default: return nil
        }
    }
}

public enum LocalCommand: Equatable, Sendable {
    case timer(minutes: Int)
    case cancelTimer
    case timerStatus
    case sleep
    case wake
    case focusOn
    case focusOff
    case stopSpeaking
    case status
    case help
}

public enum LocalCommandParser: Sendable {
    /// Returns a local command when the utterance should stay on-device.
    public static func parse(_ raw: String) -> LocalCommand? {
        let text = normalize(raw)
        guard !text.isEmpty else { return nil }

        if matches(text, ["help", "commands", "what can you do locally"]) {
            return .help
        }
        if matches(text, ["status", "smoke status", "what is the status"]) {
            return .status
        }
        if matches(text, ["cancel timer", "stop timer", "clear timer", "timer cancel"]) {
            return .cancelTimer
        }
        if matches(text, ["timer", "timer status", "how much time is left", "time left"]) {
            return .timerStatus
        }
        if let minutes = parseTimerMinutes(text) {
            return .timer(minutes: minutes)
        }
        if matches(text, ["sleep", "go to sleep", "good night"]) {
            return .sleep
        }
        if matches(text, ["wake", "wake up"]) {
            return .wake
        }
        if matches(text, ["focus", "focus mode", "start focus", "focus on"]) {
            return .focusOn
        }
        if matches(text, ["focus off", "end focus", "leave focus"]) {
            return .focusOff
        }
        if matches(text, ["stop", "stop speaking", "be quiet", "silence"]) {
            return .stopSpeaking
        }
        return nil
    }

    public static func parseTimerMinutes(_ text: String) -> Int? {
        let patterns = [
            #"^(?:set (?:a |the )?)?timer(?: for)? (\d{1,3})(?: ?(?:m|min|mins|minute|minutes))?$"#,
            #"^(\d{1,3})(?: ?(?:m|min|mins|minute|minutes)) timer$"#,
        ]
        for pattern in patterns {
            if let minutes = firstInt(in: text, pattern: pattern) {
                if minutes >= SmokeConfig.timerMinMinutes && minutes <= SmokeConfig.timerMaxMinutes {
                    return minutes
                }
                return nil
            }
        }
        return nil
    }

    public static func helpText() -> String {
        "Local commands: timer 25, cancel timer, timer status, sleep, wake, focus, focus off, stop speaking, status, open Safari. These stay on this Mac and do not contact Smoke."
    }

    private static func normalize(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "?", with: "")
            .replacingOccurrences(of: "!", with: "")
            .replacingOccurrences(of: ".", with: "")
    }

    private static func matches(_ text: String, _ options: [String]) -> Bool {
        options.contains(text)
    }

    private static func firstInt(in text: String, pattern: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range), match.numberOfRanges >= 2,
              let intRange = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return Int(text[intRange])
    }
}

public struct LocalTimer: Equatable, Sendable {
    public var minutes: Int
    public var endsAt: Date

    public init(minutes: Int, now: Date = Date()) {
        self.minutes = minutes
        self.endsAt = now.addingTimeInterval(TimeInterval(minutes * 60))
    }

    public func remainingSeconds(now: Date = Date()) -> Int {
        max(0, Int(endsAt.timeIntervalSince(now).rounded(.up)))
    }

    public func isFinished(now: Date = Date()) -> Bool {
        now >= endsAt
    }

    public func displayText(now: Date = Date()) -> String {
        let remaining = remainingSeconds(now: now)
        let minutes = remaining / 60
        let seconds = remaining % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
}

public struct LocalCommandResult: Equatable, Sendable {
    public var handled: Bool
    public var message: String
    public var status: DeviceStatus?
    public var speak: Bool

    public init(handled: Bool, message: String, status: DeviceStatus? = nil, speak: Bool = false) {
        self.handled = handled
        self.message = message
        self.status = status
        self.speak = speak
    }
}

public struct LocalCommandEngine: Sendable {
    public var timer: LocalTimer?
    public var status: DeviceStatus
    public var focusMode: Bool

    public init(timer: LocalTimer? = nil, status: DeviceStatus = .idle, focusMode: Bool = false) {
        self.timer = timer
        self.status = status
        self.focusMode = focusMode
    }

    public mutating func handle(_ command: LocalCommand, now: Date = Date()) -> LocalCommandResult {
        switch command {
        case .timer(let minutes):
            timer = LocalTimer(minutes: minutes, now: now)
            status = .working
            return LocalCommandResult(
                handled: true,
                message: "Timer set for \(minutes) minute\(minutes == 1 ? "" : "s").",
                status: .working
            )
        case .cancelTimer:
            if timer == nil {
                return LocalCommandResult(handled: true, message: "No timer is running.", status: status)
            }
            timer = nil
            status = focusMode ? .focus : .idle
            return LocalCommandResult(handled: true, message: "Timer cancelled.", status: status)
        case .timerStatus:
            if let timer {
                if timer.isFinished(now: now) {
                    return LocalCommandResult(handled: true, message: "Timer finished.", status: .needsAttention)
                }
                return LocalCommandResult(
                    handled: true,
                    message: "Timer remaining \(timer.displayText(now: now)).",
                    status: .working
                )
            }
            return LocalCommandResult(handled: true, message: "No timer is running.", status: status)
        case .sleep:
            status = .sleeping
            return LocalCommandResult(handled: true, message: "Sleeping.", status: .sleeping)
        case .wake:
            status = focusMode ? .focus : .idle
            return LocalCommandResult(handled: true, message: "Awake.", status: status)
        case .focusOn:
            focusMode = true
            status = .focus
            return LocalCommandResult(handled: true, message: "Focus mode on.", status: .focus)
        case .focusOff:
            focusMode = false
            status = .idle
            return LocalCommandResult(handled: true, message: "Focus mode off.", status: .idle)
        case .stopSpeaking:
            if status == .speaking {
                status = .completed
            }
            return LocalCommandResult(handled: true, message: "Stopped speaking.", status: status)
        case .status:
            var parts = ["Status: \(status.displayName)."]
            if let timer {
                parts.append("Timer \(timer.displayText(now: now)).")
            }
            if focusMode {
                parts.append("Focus mode is on.")
            }
            return LocalCommandResult(handled: true, message: parts.joined(separator: " "), status: status)
        case .help:
            return LocalCommandResult(handled: true, message: LocalCommandParser.helpText(), status: status)
        }
    }

    public mutating func tick(now: Date = Date()) -> LocalCommandResult? {
        guard let timer, timer.isFinished(now: now) else { return nil }
        self.timer = nil
        status = .needsAttention
        return LocalCommandResult(handled: true, message: "Timer finished.", status: .needsAttention, speak: true)
    }
}
