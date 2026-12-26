import Foundation

/// Original recreations of AWTRIX Hub designs. No Hub script code or assets are copied.
public enum AwtrixHubApp: String, CaseIterable, Equatable, Sendable {
    case upNext
    case spectrum
    case aquarium

    public var title: String {
        switch self {
        case .upNext: return "NEXT"
        case .spectrum: return "SPEC"
        case .aquarium: return "TANK"
        }
    }

    public var hubName: String {
        switch self {
        case .upNext: return "Google UpNext"
        case .spectrum: return "Spectrum Visualization"
        case .aquarium: return "Pixel Aquarium"
        }
    }

    public var author: String {
        switch self {
        case .upNext: return "floodedcodeboy"
        case .spectrum: return "Blueforcer"
        case .aquarium: return "Galadril"
        }
    }

    public var hubURL: String {
        switch self {
        case .upNext: return "https://awtrix.de/script/b6hagOVekVq7"
        case .spectrum: return "https://awtrix.de/script/9AZhB3aASWVr"
        case .aquarium: return "https://awtrix.de/script/OlcCJsf8ARNX"
        }
    }
}

public enum UpNextPreview: String, CaseIterable, Equatable, Sendable {
    case live
    case upcoming
    case imminent
    case inProgress
    case maybe

    public var label: String {
        switch self {
        case .live: return "SAMPLE"
        case .upcoming: return "SOON"
        case .imminent: return "NEAR"
        case .inProgress: return "NOW"
        case .maybe: return "MAYBE"
        }
    }

    public var next: UpNextPreview {
        let all = Self.allCases
        let index = all.firstIndex(of: self) ?? 0
        return all[(index + 1) % all.count]
    }
}

public struct UpNextEvent: Equatable, Sendable {
    public var title: String
    public var weekday: String
    public var day: Int
    public var color: PixelRGB
    public var maybe: Bool
    public var startOffset: TimeInterval
    public var duration: TimeInterval

    public init(
        title: String,
        weekday: String,
        day: Int,
        color: PixelRGB,
        maybe: Bool = false,
        startOffset: TimeInterval,
        duration: TimeInterval
    ) {
        self.title = title
        self.weekday = weekday
        self.day = day
        self.color = color
        self.maybe = maybe
        self.startOffset = startOffset
        self.duration = duration
    }
}

public enum UpNextPhase: Equatable, Sendable {
    case upcoming
    case imminent
    case inProgress
    case finished
}

public struct UpNextSnapshot: Equatable, Sendable {
    public var event: UpNextEvent
    public var phase: UpNextPhase
    public var secondsUntilStart: Int
    public var secondsRemaining: Int
    public var startLabel: String
    public var countdownLabel: String
    public var showingCountdown: Bool
    public var pageFill: Double
    public var shaking: Bool
    public var chiming: Bool
}

public struct HubState: Equatable, Sendable {
    public static let sampleEvents: [UpNextEvent] = [
        UpNextEvent(title: "Stand-up", weekday: "SAT", day: 31, color: PixelRGB(51, 182, 121), startOffset: 12 * 60, duration: 30 * 60),
        UpNextEvent(title: "Review", weekday: "SAT", day: 31, color: PixelRGB(3, 155, 229), startOffset: 45 * 60, duration: 45 * 60),
        UpNextEvent(title: "Lunch?", weekday: "SAT", day: 31, color: PixelRGB(140, 140, 148), maybe: true, startOffset: 70 * 60, duration: 40 * 60),
        UpNextEvent(title: "Demo", weekday: "SAT", day: 31, color: PixelRGB(244, 81, 30), startOffset: 120 * 60, duration: 60 * 60),
        UpNextEvent(title: "Walk", weekday: "SAT", day: 31, color: PixelRGB(142, 36, 170), startOffset: 180 * 60, duration: 30 * 60),
        UpNextEvent(title: "Call", weekday: "SAT", day: 31, color: PixelRGB(11, 128, 67), startOffset: 240 * 60, duration: 25 * 60),
        UpNextEvent(title: "Notes", weekday: "SUN", day: 1, color: PixelRGB(246, 191, 38), startOffset: 26 * 3600, duration: 20 * 60),
        UpNextEvent(title: "Wrap", weekday: "SUN", day: 1, color: PixelRGB(213, 0, 0), startOffset: 28 * 3600, duration: 30 * 60)
    ]

    public var aquariumBiome: Int
    public var aquariumFoodUntil: Date?
    public var spectrumStyle: Int
    public var spectrumPlaying: Bool
    public var upNextIndex: Int
    public var upNextPreview: UpNextPreview
    public var upNextAnchor: Date?
    public var upNextDropAt: Date?
    public var upNextChimeUntil: Date?
    public var upNextLastChimeKey: String?
    public var upNextFlashUntil: Date?

    public init() {
        aquariumBiome = 0
        aquariumFoodUntil = nil
        spectrumStyle = 0
        spectrumPlaying = true
        upNextIndex = 0
        upNextPreview = .live
        upNextAnchor = nil
        upNextDropAt = nil
        upNextChimeUntil = nil
        upNextLastChimeKey = nil
        upNextFlashUntil = nil
    }

    public mutating func prepareUpNext(now: Date) {
        if upNextAnchor == nil {
            upNextAnchor = now
        }
    }

    public mutating func stepUpNext(_ delta: Int, now: Date) {
        prepareUpNext(now: now)
        let count = Self.sampleEvents.count
        upNextIndex = (upNextIndex + delta + count) % count
        upNextDropAt = now
        if upNextPreview == .maybe {
            upNextPreview = .live
        }
    }

    public mutating func cycleUpNextPreview(now: Date) {
        prepareUpNext(now: now)
        upNextPreview = upNextPreview.next
        upNextFlashUntil = now.addingTimeInterval(1.2)
        upNextDropAt = now
        if upNextPreview == .maybe, let index = Self.sampleEvents.firstIndex(where: \.maybe) {
            upNextIndex = index
        }
    }

    public func upNextSnapshot(now: Date, tick: Int) -> UpNextSnapshot {
        let anchor = upNextAnchor ?? now
        var event = Self.sampleEvents[min(max(0, upNextIndex), Self.sampleEvents.count - 1)]
        let elapsed = now.timeIntervalSince(anchor)
        var startIn = event.startOffset - elapsed
        var endIn = event.startOffset + event.duration - elapsed

        switch upNextPreview {
        case .live:
            break
        case .upcoming:
            startIn = 12 * 60
            endIn = startIn + event.duration
        case .imminent:
            startIn = 4 * 60
            endIn = startIn + event.duration
        case .inProgress:
            startIn = -8 * 60
            endIn = 11 * 60 + 38
        case .maybe:
            if let maybe = Self.sampleEvents.first(where: \.maybe) {
                event = maybe
            }
            startIn = 18 * 60
            endIn = startIn + event.duration
        }

        let phase: UpNextPhase
        if endIn <= 0 {
            phase = .finished
        } else if startIn <= 0 {
            phase = .inProgress
        } else if startIn <= 10 * 60 {
            phase = .imminent
        } else {
            phase = .upcoming
        }

        let secondsUntilStart = max(0, Int(ceil(startIn)))
        let secondsRemaining = phase == .inProgress ? max(0, Int(ceil(endIn))) : secondsUntilStart
        let startDate = now.addingTimeInterval(startIn)
        let startLabel = Self.clockLabel(startDate)
        let countdownLabel: String
        if phase == .inProgress {
            countdownLabel = String(format: "%d:%02d", secondsRemaining / 60, secondsRemaining % 60)
        } else if secondsUntilStart >= 3600 {
            countdownLabel = "\(secondsUntilStart / 3600)h"
        } else {
            countdownLabel = "\(max(1, Int(ceil(Double(secondsUntilStart) / 60.0))))m"
        }

        let showingCountdown = phase == .inProgress || ((tick / 33) % 2 == 1)
        let pageFill: Double
        if phase == .imminent {
            pageFill = min(1, max(0, startIn / (10 * 60)))
        } else if phase == .inProgress || phase == .finished {
            pageFill = 0
        } else {
            pageFill = 1
        }

        let chiming = upNextChimeUntil.map { now < $0 } ?? false
        return UpNextSnapshot(
            event: event,
            phase: phase,
            secondsUntilStart: secondsUntilStart,
            secondsRemaining: secondsRemaining,
            startLabel: startLabel,
            countdownLabel: countdownLabel,
            showingCountdown: showingCountdown,
            pageFill: pageFill,
            shaking: chiming,
            chiming: chiming
        )
    }

    public mutating func tick(now: Date, screen: AwtrixScreen) {
        prepareUpNext(now: now)
        let snapshot = upNextSnapshot(now: now, tick: 0)
        if upNextPreview == .live,
           !snapshot.event.maybe,
           snapshot.phase == .imminent || snapshot.phase == .upcoming,
           snapshot.secondsUntilStart <= 5 * 60,
           snapshot.secondsUntilStart > 0 {
            let key = "\(upNextIndex)-\(snapshot.event.title)"
            if upNextLastChimeKey != key {
                upNextLastChimeKey = key
                upNextChimeUntil = now.addingTimeInterval(1.4)
            }
        }
        _ = screen
    }

    public mutating func feedAquarium(now: Date) {
        aquariumFoodUntil = now.addingTimeInterval(2.4)
    }

    public mutating func stepAquarium(_ delta: Int) {
        aquariumBiome = (aquariumBiome + delta + 4) % 4
    }

    public mutating func stepSpectrum(_ delta: Int) {
        spectrumStyle = (spectrumStyle + (delta > 0 ? 1 : 2)) % 3
    }

    private static func clockLabel(_ date: Date) -> String {
        let calendar = Calendar.current
        let hour = calendar.component(.hour, from: date)
        let minute = calendar.component(.minute, from: date)
        return String(format: "%d:%02d", hour, minute)
    }
}
