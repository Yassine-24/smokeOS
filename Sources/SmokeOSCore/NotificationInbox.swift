import Foundation

public struct SmokeNotification: Equatable, Sendable, Codable, Identifiable {
    public var ts: String
    public var text: String
    public var receivedAt: Date
    public var read: Bool
    public var localTest: Bool

    public var id: String { ts }

    public init(ts: String, text: String, receivedAt: Date = Date(), read: Bool = false, localTest: Bool = false) {
        self.ts = ts
        self.text = text
        self.receivedAt = receivedAt
        self.read = read
        self.localTest = localTest
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ts = try container.decode(String.self, forKey: .ts)
        text = try container.decode(String.self, forKey: .text)
        receivedAt = try container.decodeIfPresent(Date.self, forKey: .receivedAt) ?? Date()
        read = try container.decodeIfPresent(Bool.self, forKey: .read) ?? false
        localTest = try container.decodeIfPresent(Bool.self, forKey: .localTest) ?? false
    }
}

public struct NotificationState: Equatable, Sendable, Codable {
    public var initialized: Bool
    public var cursorTS: String?
    /// Messages at or before this timestamp are history from before notifications were enabled.
    public var baselineTS: String?
    public var seenTS: [String]
    public var notifications: [SmokeNotification]
    public var questionTS: [String]
    public var questionMarkers: [String]

    public init(
        initialized: Bool = false,
        cursorTS: String? = nil,
        baselineTS: String? = nil,
        seenTS: [String] = [],
        notifications: [SmokeNotification] = [],
        questionTS: [String] = [],
        questionMarkers: [String] = []
    ) {
        self.initialized = initialized
        self.cursorTS = cursorTS
        self.baselineTS = baselineTS
        self.seenTS = seenTS
        self.notifications = notifications
        self.questionTS = questionTS
        self.questionMarkers = questionMarkers
    }

    public var unread: [SmokeNotification] {
        notifications.filter { !$0.read }
    }

    public var unreadCount: Int { unread.count }
}

public enum NotificationCopy: Sendable {
    public static func macLabel(count: Int) -> String {
        if count == 1 { return "1 notification" }
        return "\(count) notifications"
    }

    public static func panelLabel(count: Int) -> String {
        if count <= 0 { return "" }
        if count == 1 { return "1 NEW" }
        if count > 9 { return "9+ NEW" }
        return "\(count) NEW"
    }
}

public enum SlackTimestamp: Sendable {
    public static func string(from date: Date) -> String {
        String(format: "%.6f", date.timeIntervalSince1970)
    }

    public static func lookback(from ts: String, seconds: TimeInterval) -> String {
        guard let value = Double(ts) else { return ts }
        return String(format: "%.6f", max(0, value - seconds))
    }

    public static func newer(_ lhs: String, than rhs: String) -> Bool {
        (Double(lhs) ?? 0) > (Double(rhs) ?? 0)
    }
}

/// Classifies unsolicited Smoke updates separately from answers to questions.
public enum UnsolicitedUpdateMatcher: Sendable {
    public static func isUnsolicitedUpdate(
        _ message: SlackMessage,
        smokeUserID: String = SmokeConfig.smokeUserID,
        questionTS: Set<String>,
        questionMarkers: Set<String>
    ) -> Bool {
        guard message.user == smokeUserID else { return false }
        guard let ts = message.ts, !ts.isEmpty else { return false }
        let text = message.text ?? ""
        if CompletionMarker.containsCompletionMarker(in: text) {
            return false
        }
        if questionMarkers.contains(where: { !$0.isEmpty && text.contains($0) }) {
            return false
        }
        if let threadTS = message.threadTS, threadTS != ts, questionTS.contains(threadTS) {
            return false
        }
        return true
    }
}

/// Persisted inbox for Smoke's unsolicited #smokeos-test updates.
public actor NotificationEngine {
    public private(set) var state: NotificationState
    private let fileURL: URL
    private let seenLimit = 400
    private let questionLimit = 80

    public init(fileURL: URL = SmokeConfig.notificationStateURL, state: NotificationState? = nil) {
        self.fileURL = fileURL
        self.state = state ?? Self.load(from: fileURL)
    }

    public var unreadCount: Int { state.unreadCount }
    public var unread: [SmokeNotification] { state.unread }
    public var allNotifications: [SmokeNotification] { state.notifications }

    /// First enablement starts at `now` so old channel history does not flood the user.
    public func prepare(now: Date = Date()) {
        if !state.initialized {
            state.initialized = true
            let stamp = SlackTimestamp.string(from: now)
            state.cursorTS = stamp
            state.baselineTS = stamp
            persist()
        } else if state.baselineTS == nil {
            state.baselineTS = state.cursorTS
            persist()
        }
    }

    public func rememberQuestion(ts: String?, marker: String?) {
        if let ts, !ts.isEmpty, !state.questionTS.contains(ts) {
            state.questionTS.append(ts)
        }
        if let marker, !marker.isEmpty, !state.questionMarkers.contains(marker) {
            state.questionMarkers.append(marker)
        }
        trimQuestions()
        persist()
    }

    @discardableResult
    public func ingest(_ messages: [SlackMessage], now: Date = Date()) -> [SmokeNotification] {
        prepare(now: now)
        var fresh: [SmokeNotification] = []
        // A question sent by the other host can have unmarked thread updates.
        // Remember its root before classifying this whole batch, even out of order.
        for message in messages where message.user == SmokeConfig.ownerUserID {
            guard let ts = message.ts, message.threadTS == nil || message.threadTS == ts,
                  let text = message.text, text.hasPrefix("<@\(SmokeConfig.smokeUserID)> "),
                  CompletionMarker.isValidHex(String(text.suffix(8))),
                  text.dropLast(8).hasSuffix(" End your reply with DONE "),
                  !state.questionTS.contains(ts) else { continue }
            state.questionTS.append(ts)
        }
        trimQuestions()
        let questionTS = Set(state.questionTS)
        let markers = Set(state.questionMarkers)
        let baseline = state.baselineTS
        var seen = Set(state.seenTS)
        var newest = state.cursorTS

        let ordered = messages.sorted { (Double($0.ts ?? "0") ?? 0) < (Double($1.ts ?? "0") ?? 0) }
        for message in ordered {
            guard let ts = message.ts else { continue }
            if newest == nil || SlackTimestamp.newer(ts, than: newest!) {
                newest = ts
            }
            if seen.contains(ts) { continue }
            seen.insert(ts)
            state.seenTS.append(ts)
            if let baseline, !SlackTimestamp.newer(ts, than: baseline) {
                continue
            }
            guard UnsolicitedUpdateMatcher.isUnsolicitedUpdate(
                message,
                questionTS: questionTS,
                questionMarkers: markers
            ) else { continue }
            let item = SmokeNotification(
                ts: ts,
                text: (message.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                receivedAt: now,
                read: false
            )
            if item.text.isEmpty { continue }
            state.notifications.append(item)
            fresh.append(item)
        }

        if let newest, state.cursorTS == nil || SlackTimestamp.newer(newest, than: state.cursorTS!) {
            state.cursorTS = newest
        }
        trimSeen()
        persist()
        return fresh
    }

    public func markAllRead() {
        for index in state.notifications.indices {
            state.notifications[index].read = true
        }
        persist()
    }

    public func markRead(ts: String) {
        guard let index = state.notifications.firstIndex(where: { $0.ts == ts }) else { return }
        state.notifications[index].read = true
        persist()
    }

    public func markAllUnreadRead() {
        for index in state.notifications.indices where !state.notifications[index].read {
            state.notifications[index].read = true
        }
        persist()
    }

    public func clearAll() {
        state.notifications.removeAll()
        persist()
    }

    @discardableResult
    public func simulate(text: String, now: Date = Date(), localTest: Bool = false) -> SmokeNotification {
        let prefix = localTest ? "local-test" : "demo"
        let item = SmokeNotification(
            ts: "\(prefix)-\(SlackTimestamp.string(from: now))-\(state.notifications.count)",
            text: text,
            receivedAt: now,
            read: false,
            localTest: localTest
        )
        state.notifications.append(item)
        persist()
        return item
    }

    public func historyOldest(now: Date = Date()) -> String {
        prepare(now: now)
        let cursor = state.cursorTS ?? SlackTimestamp.string(from: now)
        return SlackTimestamp.lookback(from: cursor, seconds: SmokeConfig.updateLookbackSeconds)
    }

    private func trimSeen() {
        if state.seenTS.count > seenLimit {
            state.seenTS = Array(state.seenTS.suffix(seenLimit))
        }
        if state.notifications.count > 100 {
            state.notifications = Array(state.notifications.suffix(100))
        }
    }

    private func trimQuestions() {
        if state.questionTS.count > questionLimit {
            state.questionTS = Array(state.questionTS.suffix(questionLimit))
        }
        if state.questionMarkers.count > questionLimit {
            state.questionMarkers = Array(state.questionMarkers.suffix(questionLimit))
        }
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(state)
            try data.write(to: fileURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            // Persistence failure should not crash the menu-bar app.
        }
    }

    private static func load(from url: URL) -> NotificationState {
        guard let data = try? Data(contentsOf: url),
              let state = try? JSONDecoder().decode(NotificationState.self, from: data) else {
            return NotificationState()
        }
        return state
    }
}

public enum UpdatePoller: Sendable {
    public static func fetchMessages(
        client: SlackAPIClient,
        oldest: String,
        limit: Int = 200
    ) async throws -> [SlackMessage] {
        var collected: [SlackMessage] = []
        var cursor: String?
        var pages = 0
        repeat {
            let result = try await client.conversationsHistory(
                channel: SmokeConfig.channelID,
                oldest: oldest,
                limit: limit,
                cursor: cursor
            )
            if let retry = result.retryAfter, result.httpStatus == 429 {
                throw SlackTransportError.rateLimited(retry)
            }
            guard result.ok else {
                throw SlackTransportError.readFailed(result.error ?? "history_failed")
            }
            collected.append(contentsOf: result.messages)
            cursor = result.nextCursor
            pages += 1
        } while cursor != nil && pages < 5
        return collected
    }

    public static func backoff(after error: Error, failures: Int) -> TimeInterval {
        if case SlackTransportError.rateLimited(let retry) = error {
            return min(max(retry, SmokeConfig.updatePollInterval), SmokeConfig.updatePollMaxBackoff)
        }
        let stepped = SmokeConfig.updatePollInterval * pow(2.0, Double(min(failures, 4)))
        return min(stepped, SmokeConfig.updatePollMaxBackoff)
    }
}
