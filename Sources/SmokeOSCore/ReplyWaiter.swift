import Foundation

public struct PendingAsk: Equatable, Sendable {
    public var question: String
    public var marker: CompletionMarker
    public var sentTS: String
    public var channelID: String
    public var smokeUserID: String
    public var sentAt: Date
    public var acceptedReplyTS: String?

    public init(
        question: String,
        marker: CompletionMarker,
        sentTS: String,
        channelID: String,
        smokeUserID: String,
        sentAt: Date = Date(),
        acceptedReplyTS: String? = nil
    ) {
        self.question = question
        self.marker = marker
        self.sentTS = sentTS
        self.channelID = channelID
        self.smokeUserID = smokeUserID
        self.sentAt = sentAt
        self.acceptedReplyTS = acceptedReplyTS
    }
}

public struct WaitOutcome: Equatable, Sendable {
    public enum Status: String, Equatable, Sendable {
        case received
        case timeout
        case readError
        case cancelled
    }

    public var status: Status
    public var reply: SlackMessage?
    public var readError: String?
    public var polls: Int

    public init(status: Status, reply: SlackMessage? = nil, readError: String? = nil, polls: Int = 0) {
        self.status = status
        self.reply = reply
        self.readError = readError
        self.polls = polls
    }
}

public struct ReplyWaiter: Sendable {
    public var timeout: TimeInterval
    public var pollInterval: TimeInterval
    public var clock: any WaitClock
    public var sleeper: any WaitSleeper

    public init(
        timeout: TimeInterval = SmokeConfig.defaultReplyTimeout,
        pollInterval: TimeInterval = SmokeConfig.pollInterval,
        clock: any WaitClock = SystemWaitClock(),
        sleeper: any WaitSleeper = SystemWaitSleeper()
    ) {
        self.timeout = min(max(timeout, SmokeConfig.minReplyTimeout), SmokeConfig.maxReplyTimeout)
        self.pollInterval = max(pollInterval, SmokeConfig.minPollInterval)
        self.clock = clock
        self.sleeper = sleeper
    }

    /// Poll Slack only while waiting. Never posts a message.
    public func wait(
        client: SlackAPIClient,
        pending: PendingAsk,
        isCancelled: @escaping @Sendable () -> Bool = { false }
    ) async -> WaitOutcome {
        let deadline = clock.now().addingTimeInterval(timeout)
        var polls = 0
        var lastReadError: String?
        var seenReplyTS = Set<String>()
        if let accepted = pending.acceptedReplyTS {
            seenReplyTS.insert(accepted)
        }

        while clock.now() < deadline {
            if isCancelled() {
                return WaitOutcome(status: .cancelled, polls: polls)
            }

            polls += 1
            do {
                if let match = try await lookup(client: client, pending: pending, seenReplyTS: &seenReplyTS) {
                    return WaitOutcome(status: .received, reply: match, polls: polls)
                }
            } catch let SlackTransportError.rateLimited(retryAfter) {
                lastReadError = "ratelimited"
                let remaining = deadline.timeIntervalSince(clock.now())
                if remaining <= 0 { break }
                await sleeper.sleep(seconds: min(max(retryAfter, pollInterval), remaining))
                continue
            } catch let SlackTransportError.slack(code) {
                lastReadError = code
                if Self.fatalReadErrors.contains(code) {
                    return WaitOutcome(status: .readError, readError: code, polls: polls)
                }
            } catch let SlackTransportError.readFailed(code) {
                lastReadError = code
                if Self.fatalReadErrors.contains(code) {
                    return WaitOutcome(status: .readError, readError: code, polls: polls)
                }
            } catch {
                lastReadError = Redaction.scrub(String(describing: error))
            }

            let remaining = deadline.timeIntervalSince(clock.now())
            if remaining <= 0 { break }
            await sleeper.sleep(seconds: min(pollInterval, remaining))
        }

        if let lastReadError, lastReadError != "ratelimited" {
            return WaitOutcome(status: .readError, readError: lastReadError, polls: polls)
        }
        return WaitOutcome(status: .timeout, readError: lastReadError, polls: polls)
    }

    private func lookup(
        client: SlackAPIClient,
        pending: PendingAsk,
        seenReplyTS: inout Set<String>
    ) async throws -> SlackMessage? {
        let replies = try await client.conversationsReplies(
            channel: pending.channelID,
            ts: pending.sentTS,
            oldest: pending.sentTS,
            limit: 20
        )
        if replies.httpStatus == 429 {
            throw SlackTransportError.rateLimited(replies.retryAfter ?? pollInterval)
        }
        if replies.ok {
            if let match = SlackReplyMatcher.findMatchingReply(
                messages: replies.messages,
                smokeUserID: pending.smokeUserID,
                sentTS: pending.sentTS,
                marker: pending.marker.text
            ), let ts = match.ts, !seenReplyTS.contains(ts) {
                return match
            }
        } else if let error = replies.error {
            if Self.fatalReadErrors.contains(error) {
                throw SlackTransportError.readFailed(error)
            }
        }

        let history = try await client.conversationsHistory(
            channel: pending.channelID,
            oldest: pending.sentTS,
            limit: 20
        )
        if history.httpStatus == 429 {
            throw SlackTransportError.rateLimited(history.retryAfter ?? pollInterval)
        }
        if history.ok {
            if let match = SlackReplyMatcher.findMatchingReply(
                messages: history.messages,
                smokeUserID: pending.smokeUserID,
                sentTS: pending.sentTS,
                marker: pending.marker.text
            ), let ts = match.ts, !seenReplyTS.contains(ts) {
                return match
            }
            return nil
        }
        if let error = history.error {
            throw SlackTransportError.readFailed(error)
        }
        if let error = replies.error {
            throw SlackTransportError.readFailed(error)
        }
        return nil
    }

    private static let fatalReadErrors: Set<String> = [
        "missing_scope", "not_in_channel", "invalid_auth", "token_expired", "token_revoked",
    ]
}

public protocol WaitClock: Sendable {
    func now() -> Date
}

public protocol WaitSleeper: Sendable {
    func sleep(seconds: TimeInterval) async
}

public struct SystemWaitClock: WaitClock {
    public init() {}
    public func now() -> Date { Date() }
}

public struct SystemWaitSleeper: WaitSleeper {
    public init() {}
    public func sleep(seconds: TimeInterval) async {
        let nanos = UInt64(max(0, seconds) * 1_000_000_000)
        try? await Task.sleep(nanoseconds: nanos)
    }
}

/// Deterministic clock for timeout tests.
public final class ManualWaitClock: WaitClock, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    public init(start: Date = Date(timeIntervalSince1970: 1_000_000)) {
        self.current = start
    }

    public func now() -> Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    public func advance(_ seconds: TimeInterval) {
        lock.lock()
        current = current.addingTimeInterval(seconds)
        lock.unlock()
    }
}

public struct ImmediateWaitSleeper: WaitSleeper {
    public let clock: ManualWaitClock
    public init(clock: ManualWaitClock) {
        self.clock = clock
    }

    public func sleep(seconds: TimeInterval) async {
        clock.advance(seconds)
    }
}
