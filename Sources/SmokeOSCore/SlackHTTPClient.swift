import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Official Slack Web API client. Tokens are sent only in the Authorization header and never logged.
public actor SlackHTTPClient: SlackAPIClient {
    private let tokenProvider: @Sendable () async throws -> String
    private let session: URLSession
    private let baseURL: URL

    public init(
        tokenProvider: @escaping @Sendable () async throws -> String,
        session: URLSession = .shared,
        baseURL: URL = SmokeConfig.slackAPIBase
    ) {
        self.tokenProvider = tokenProvider
        self.session = session
        self.baseURL = baseURL
    }

    public func postMessage(channel: String, text: String) async throws -> SlackPostResult {
        let payload: [String: Any] = [
            "channel": channel,
            "text": text,
        ]
        let (status, json, retryAfter) = try await postJSON(method: "chat.postMessage", payload: payload)
        let messageDict = json["message"] as? [String: Any]
        return SlackPostResult(
            ok: (json["ok"] as? Bool) ?? false,
            error: json["error"] as? String,
            httpStatus: status,
            channel: json["channel"] as? String,
            ts: json["ts"] as? String,
            message: messageDict.map(Self.decodeMessage),
            retryAfter: retryAfter
        )
    }

    public func conversationsReplies(channel: String, ts: String, oldest: String, limit: Int) async throws -> SlackReadResult {
        try await getMessages(
            method: "conversations.replies",
            params: [
                "channel": channel,
                "ts": ts,
                "oldest": oldest,
                "limit": String(limit),
            ]
        )
    }

    public func conversationsHistory(channel: String, oldest: String, limit: Int) async throws -> SlackReadResult {
        try await conversationsHistory(channel: channel, oldest: oldest, limit: limit, cursor: nil)
    }

    public func conversationsHistory(channel: String, oldest: String, limit: Int, cursor: String?) async throws -> SlackReadResult {
        var params = [
            "channel": channel,
            "oldest": oldest,
            "limit": String(limit),
        ]
        if let cursor, !cursor.isEmpty {
            params["cursor"] = cursor
        }
        return try await getMessages(method: "conversations.history", params: params)
    }

    private func getMessages(method: String, params: [String: String]) async throws -> SlackReadResult {
        let (status, json, retryAfter) = try await getJSON(method: method, params: params)
        let rawMessages = json["messages"] as? [[String: Any]] ?? []
        let metadata = json["response_metadata"] as? [String: Any]
        let nextCursor = (metadata?["next_cursor"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return SlackReadResult(
            ok: (json["ok"] as? Bool) ?? false,
            error: json["error"] as? String,
            httpStatus: status,
            messages: rawMessages.map(Self.decodeMessage),
            retryAfter: retryAfter,
            nextCursor: nextCursor
        )
    }

    private func postJSON(method: String, payload: [String: Any]) async throws -> (Int, [String: Any], TimeInterval?) {
        let token = try await tokenProvider()
        var request = URLRequest(url: baseURL.appendingPathComponent(method))
        request.httpMethod = "POST"
        request.timeoutInterval = SmokeConfig.httpTimeout
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        return try await perform(request)
    }

    private func getJSON(method: String, params: [String: String]) async throws -> (Int, [String: Any], TimeInterval?) {
        let token = try await tokenProvider()
        var components = URLComponents(url: baseURL.appendingPathComponent(method), resolvingAgainstBaseURL: false)!
        components.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: components.url!)
        request.httpMethod = "GET"
        request.timeoutInterval = SmokeConfig.httpTimeout
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return try await perform(request)
    }

    private func perform(_ request: URLRequest) async throws -> (Int, [String: Any], TimeInterval?) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw SlackTransportError.network(Redaction.scrub(error.localizedDescription))
        }
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        let retryAfter = Self.retryAfter(from: http)
        if status == 429 {
            throw SlackTransportError.rateLimited(retryAfter ?? SmokeConfig.pollInterval)
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            if status >= 400 {
                throw SlackTransportError.http(status)
            }
            throw SlackTransportError.decoding
        }
        return (status, json, retryAfter)
    }

    private static func retryAfter(from response: HTTPURLResponse?) -> TimeInterval? {
        guard let raw = response?.value(forHTTPHeaderField: "Retry-After") else { return nil }
        return TimeInterval(raw)
    }

    static func decodeMessage(_ dict: [String: Any]) -> SlackMessage {
        SlackMessage(
            user: dict["user"] as? String,
            ts: dict["ts"] as? String,
            text: dict["text"] as? String,
            botID: dict["bot_id"] as? String,
            appID: dict["app_id"] as? String,
            subtype: dict["subtype"] as? String,
            threadTS: dict["thread_ts"] as? String
        )
    }
}

/// Supplies a live access token, refreshing through official OAuth when needed.
public actor CredentialSession {
    private let store: TokenStore
    private let refresher: @Sendable (SlackCredential) async throws -> SlackCredential
    public private(set) var lastRefreshInvalidatedFileCopy = false

    public init(
        store: TokenStore,
        refresher: @escaping @Sendable (SlackCredential) async throws -> SlackCredential = { credential in
            try await SlackOAuth.refresh(credential)
        }
    ) {
        self.store = store
        self.refresher = refresher
    }

    public func currentAccessToken() async throws -> String {
        guard var credential = try store.load() else {
            throw SlackTransportError.missingToken
        }
        if credential.needsRefresh() {
            credential = try await refreshNow(credential)
        }
        return credential.accessToken
    }

    public func refreshIfNeeded() async throws {
        guard let credential = try store.load() else { return }
        if credential.needsRefresh() {
            _ = try await refreshNow(credential)
        }
    }

    private func refreshNow(_ credential: SlackCredential) async throws -> SlackCredential {
        let refreshed = try await refresher(credential)
        try store.save(refreshed)
        // Rotating refresh tokens revoke the previous refresh token. The Phase 1 file is left untouched.
        lastRefreshInvalidatedFileCopy = credential.refreshToken != nil
        return refreshed
    }
}
