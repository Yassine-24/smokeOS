import Foundation

/// Offline transport. Records questions locally and never contacts Slack.
public actor DemoTransport: SlackAPIClient {
    public private(set) var postedTexts: [String] = []
    public private(set) var replyReads = 0
    public private(set) var historyReads = 0
    private var pendingMarker: String?
    private var pendingTS: String?
    private var scriptedReply: String?
    private var pollsBeforeReply: Int
    private var pollsSeen = 0

    public init(pollsBeforeReply: Int = 1) {
        self.pollsBeforeReply = max(0, pollsBeforeReply)
    }

    public func script(answer: String) {
        scriptedReply = answer
    }

    public func postMessage(channel: String, text: String) async throws -> SlackPostResult {
        postedTexts.append(text)
        let ts = String(format: "%.6f", Date().timeIntervalSince1970)
        pendingTS = ts
        if let marker = Self.extractMarker(from: text) {
            pendingMarker = marker
        }
        pollsSeen = 0
        return SlackPostResult(
            ok: true,
            httpStatus: 200,
            channel: channel,
            ts: ts,
            message: SlackMessage(user: SmokeConfig.ownerUserID, ts: ts, text: text)
        )
    }

    public func conversationsReplies(channel: String, ts: String, oldest: String, limit: Int) async throws -> SlackReadResult {
        replyReads += 1
        return SlackReadResult(ok: true, httpStatus: 200, messages: currentMessages())
    }

    public func conversationsHistory(channel: String, oldest: String, limit: Int) async throws -> SlackReadResult {
        historyReads += 1
        return SlackReadResult(ok: true, httpStatus: 200, messages: snapshotMessages())
    }

    public func conversationsHistory(channel: String, oldest: String, limit: Int, cursor: String?) async throws -> SlackReadResult {
        try await conversationsHistory(channel: channel, oldest: oldest, limit: limit)
    }

    private func currentMessages() -> [SlackMessage] {
        pollsSeen += 1
        return snapshotMessages()
    }

    private func snapshotMessages() -> [SlackMessage] {
        guard let sentTS = pendingTS, let marker = pendingMarker else { return [] }
        var messages = [
            SlackMessage(user: SmokeConfig.ownerUserID, ts: sentTS, text: postedTexts.last ?? ""),
        ]
        if pollsSeen > pollsBeforeReply {
            let answer = scriptedReply ?? Self.demoAnswer(for: postedTexts.last ?? "")
            let replyTS = String(format: "%.6f", (Double(sentTS) ?? 0) + 1.5)
            messages.append(
                SlackMessage(
                    user: SmokeConfig.smokeUserID,
                    ts: replyTS,
                    text: "\(answer) \(marker)",
                    botID: "B0DEMO",
                    appID: "A0DEMO"
                )
            )
        }
        return messages
    }

    public static func extractMarker(from text: String) -> String? {
        guard let range = text.range(of: "DONE ") else { return nil }
        let rest = text[range.upperBound...]
        let hex = rest.prefix(8)
        guard CompletionMarker.isValidHex(String(hex)) else { return nil }
        return "DONE \(hex.lowercased())"
    }

    public static func demoAnswer(for outbound: String) -> String {
        let lowered = outbound.lowercased()
        if lowered.contains("planet") {
            return "Neptune."
        }
        if lowered.contains("internship") {
            return "1. Tactile Medical – Digital Firmware Engineer Intern (Dec. 28 target) 2. CrowdStrike – IT Launch Intern (Dec. 28 target) 3. Lightmatter – Electrical Engineering Intern (Dec. 30 target)"
        }
        return "Demo mode is on, so nothing was sent to Slack. Enable live Slack in Settings when you want to ask Smoke."
    }
}

/// Test double that never talks to the network.
public actor ScriptedSlackClient: SlackAPIClient {
    public var postResult: SlackPostResult
    public var repliesPages: [SlackReadResult]
    public var historyPages: [SlackReadResult]
    public var postCount = 0
    public var repliesCount = 0
    public var historyCount = 0
    public var postError: SlackTransportError?
    public var readError: SlackTransportError?

    public init(
        postResult: SlackPostResult = SlackPostResult(ok: true, httpStatus: 200, channel: SmokeConfig.channelID, ts: "1000.000100"),
        repliesPages: [SlackReadResult] = [],
        historyPages: [SlackReadResult] = []
    ) {
        self.postResult = postResult
        self.repliesPages = repliesPages
        self.historyPages = historyPages
    }

    public func postMessage(channel: String, text: String) async throws -> SlackPostResult {
        postCount += 1
        if let postError { throw postError }
        return postResult
    }

    public func conversationsReplies(channel: String, ts: String, oldest: String, limit: Int) async throws -> SlackReadResult {
        repliesCount += 1
        if let readError { throw readError }
        if repliesPages.isEmpty {
            return SlackReadResult(ok: true, httpStatus: 200, messages: [])
        }
        let index = min(repliesCount - 1, repliesPages.count - 1)
        return repliesPages[index]
    }

    public func conversationsHistory(channel: String, oldest: String, limit: Int) async throws -> SlackReadResult {
        historyCount += 1
        if let readError { throw readError }
        if historyPages.isEmpty {
            return SlackReadResult(ok: true, httpStatus: 200, messages: [])
        }
        let index = min(historyCount - 1, historyPages.count - 1)
        return historyPages[index]
    }
}
