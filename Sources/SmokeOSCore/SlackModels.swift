import Foundation

public struct SlackMessage: Equatable, Sendable, Codable {
    public var user: String?
    public var ts: String?
    public var text: String?
    public var botID: String?
    public var appID: String?
    public var subtype: String?
    public var threadTS: String?

    public init(
        user: String? = nil,
        ts: String? = nil,
        text: String? = nil,
        botID: String? = nil,
        appID: String? = nil,
        subtype: String? = nil,
        threadTS: String? = nil
    ) {
        self.user = user
        self.ts = ts
        self.text = text
        self.botID = botID
        self.appID = appID
        self.subtype = subtype
        self.threadTS = threadTS
    }

    enum CodingKeys: String, CodingKey {
        case user, ts, text, subtype
        case botID = "bot_id"
        case appID = "app_id"
        case threadTS = "thread_ts"
    }
}

public struct SlackPostResult: Equatable, Sendable {
    public var ok: Bool
    public var error: String?
    public var httpStatus: Int
    public var channel: String?
    public var ts: String?
    public var message: SlackMessage?
    public var retryAfter: TimeInterval?

    public init(
        ok: Bool,
        error: String? = nil,
        httpStatus: Int,
        channel: String? = nil,
        ts: String? = nil,
        message: SlackMessage? = nil,
        retryAfter: TimeInterval? = nil
    ) {
        self.ok = ok
        self.error = error
        self.httpStatus = httpStatus
        self.channel = channel
        self.ts = ts
        self.message = message
        self.retryAfter = retryAfter
    }
}

public struct SlackReadResult: Equatable, Sendable {
    public var ok: Bool
    public var error: String?
    public var httpStatus: Int
    public var messages: [SlackMessage]
    public var retryAfter: TimeInterval?
    public var nextCursor: String?

    public init(
        ok: Bool,
        error: String? = nil,
        httpStatus: Int,
        messages: [SlackMessage] = [],
        retryAfter: TimeInterval? = nil,
        nextCursor: String? = nil
    ) {
        self.ok = ok
        self.error = error
        self.httpStatus = httpStatus
        self.messages = messages
        self.retryAfter = retryAfter
        self.nextCursor = nextCursor
    }
}

public enum SlackTransportError: Error, Equatable, Sendable {
    case missingToken
    case liveModeDisabled
    case questionTooLong
    case emptyQuestion
    case http(Int)
    case slack(String)
    case rateLimited(TimeInterval)
    case decoding
    case network(String)
    case sendUncertain
    case timeout
    case readFailed(String)
    case cancelled
    case reconnectRequired
    case refreshTemporarilyUnavailable

    public var isPreSendAuthFailure: Bool {
        switch self {
        case .missingToken, .reconnectRequired, .refreshTemporarilyUnavailable:
            return true
        default:
            return false
        }
    }
}

public enum SlackConnectionStatus: String, Equatable, Sendable {
    case notConnected
    case signedIn
    case connected
    case needsReconnect
    case temporarilyUnavailable
}

public protocol SlackAPIClient: Sendable {
    func postMessage(channel: String, text: String) async throws -> SlackPostResult
    func conversationsReplies(channel: String, ts: String, oldest: String, limit: Int) async throws -> SlackReadResult
    func conversationsHistory(channel: String, oldest: String, limit: Int) async throws -> SlackReadResult
    func conversationsHistory(channel: String, oldest: String, limit: Int, cursor: String?) async throws -> SlackReadResult
}

extension SlackAPIClient {
    public func conversationsHistory(channel: String, oldest: String, limit: Int, cursor: String?) async throws -> SlackReadResult {
        try await conversationsHistory(channel: channel, oldest: oldest, limit: limit)
    }
}

public enum SlackScopes: Sendable {
    public static func parse(_ raw: Any?) -> Set<String> {
        if let string = raw as? String {
            return Set(
                string
                    .replacingOccurrences(of: ",", with: " ")
                    .split(whereSeparator: \.isWhitespace)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            )
        }
        if let array = raw as? [Any] {
            return Set(array.compactMap { value in
                let text = String(describing: value).trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? nil : text
            })
        }
        return []
    }

    public static func hasReadScope(_ scopes: Set<String>, channelID: String) -> Bool {
        if channelID.hasPrefix("G") || channelID.hasPrefix("C") {
            return scopes.contains("groups:history") || scopes.contains("channels:history")
        }
        if channelID.hasPrefix("D") {
            return scopes.contains("im:history")
        }
        return scopes.contains("groups:history")
    }
}
