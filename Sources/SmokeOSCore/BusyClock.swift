import Foundation

public enum BusyInterval: Equatable, Sendable {
    case work
    case rest

    public var label: String {
        switch self {
        case .work: return "BUSY"
        case .rest: return "REST"
        }
    }

    public var duration: Int {
        switch self {
        case .work: return BusyClock.workDuration
        case .rest: return BusyClock.restDuration
        }
    }

    public var next: BusyInterval {
        self == .work ? .rest : .work
    }
}

public enum BusyPhase: Equatable, Sendable {
    case ready
    case running
    case paused
    case completing
}

public struct BusyClock: Equatable, Sendable {
    public static let workDuration = 25 * 60
    public static let restDuration = 5 * 60
    public static let completionDuration: TimeInterval = 2.0
    public static let wipeDuration: TimeInterval = 0.42

    public var interval: BusyInterval
    public var phase: BusyPhase
    public var endsAt: Date?
    public var pausedRemaining: Int?
    public var transitionStartedAt: Date?
    public var completedInterval: BusyInterval?

    public init() {
        interval = .work
        phase = .ready
        endsAt = nil
        pausedRemaining = nil
        transitionStartedAt = nil
        completedInterval = nil
    }

    public var isBusy: Bool {
        interval == .work && (phase == .running || phase == .paused)
    }

    public func remaining(now: Date) -> Int {
        if phase == .completing { return 0 }
        if let endsAt, phase == .running {
            return max(0, Int(ceil(endsAt.timeIntervalSince(now))))
        }
        if let pausedRemaining, phase == .paused {
            return pausedRemaining
        }
        return interval.duration
    }

    public func timeLabel(now: Date) -> String {
        let value = remaining(now: now)
        return String(format: "%02d:%02d", value / 60, value % 60)
    }

    public func progress(now: Date) -> Double {
        let duration = max(1, interval.duration)
        return min(1, max(0, Double(remaining(now: now)) / Double(duration)))
    }

    public func wipeProgress(now: Date) -> Double {
        guard let transitionStartedAt else { return 1 }
        return min(1, max(0, now.timeIntervalSince(transitionStartedAt) / Self.wipeDuration))
    }

    public mutating func press(now: Date) {
        tick(now: now)
        switch phase {
        case .ready:
            start(now: now)
        case .running:
            pausedRemaining = remaining(now: now)
            endsAt = nil
            phase = .paused
            transitionStartedAt = nil
        case .paused:
            let left = max(1, pausedRemaining ?? interval.duration)
            endsAt = now.addingTimeInterval(TimeInterval(left))
            pausedRemaining = nil
            phase = .running
        case .completing:
            finishCompletion()
        }
    }

    public mutating func tick(now: Date) {
        if phase == .running, let endsAt, now >= endsAt {
            beginCompletion(now: now)
        }
        if phase == .completing, let started = transitionStartedAt,
           now >= started.addingTimeInterval(Self.completionDuration) {
            finishCompletion()
        }
    }

    private mutating func start(now: Date) {
        phase = .running
        endsAt = now.addingTimeInterval(TimeInterval(interval.duration))
        pausedRemaining = nil
        transitionStartedAt = now
        completedInterval = nil
    }

    private mutating func beginCompletion(now: Date) {
        completedInterval = interval
        phase = .completing
        endsAt = nil
        pausedRemaining = 0
        transitionStartedAt = now
    }

    private mutating func finishCompletion() {
        interval = (completedInterval ?? interval).next
        phase = .ready
        endsAt = nil
        pausedRemaining = nil
        transitionStartedAt = nil
        completedInterval = nil
    }
}
