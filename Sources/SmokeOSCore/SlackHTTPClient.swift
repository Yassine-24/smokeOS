import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public protocol SlackTokenSession: Sendable {
    func currentAccessToken() async throws -> String
    func accessTokenAfterExpiry(failedToken: String) async throws -> String
}

/// Official Slack Web API client. Tokens are sent only in the Authorization header and never logged.
public actor SlackHTTPClient: SlackAPIClient {
    private let tokenSession: any SlackTokenSession
    private let session: URLSession
    private let baseURL: URL

    public init(
        tokenSession: any SlackTokenSession,
        session: URLSession = .shared,
        baseURL: URL = SmokeConfig.slackAPIBase
    ) {
        self.tokenSession = tokenSession
        self.session = session
        self.baseURL = baseURL
    }

    public init(
        tokenProvider: @escaping @Sendable () async throws -> String,
        session: URLSession = .shared,
        baseURL: URL = SmokeConfig.slackAPIBase
    ) {
        self.tokenSession = ClosureTokenSession(provider: tokenProvider)
        self.session = session
        self.baseURL = baseURL
    }

    public func verifyClockAccess(team: String?) async throws -> String {
        let (_, json, _) = try await postJSON(method: "auth.test", payload: [:])
        guard (json["ok"] as? Bool) == true, (json["user_id"] as? String) == SmokeConfig.ownerUserID,
              let workspace = json["team_id"] as? String, team == nil || team == workspace else {
            throw SlackTransportError.reconnectRequired
        }
        let page = try await conversationsHistory(channel: SmokeConfig.channelID, oldest: "0", limit: 1)
        guard page.ok else { throw SlackTransportError.readFailed("Channel unavailable") }
        return workspace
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
        try await authorizedRequest { token in
            var request = URLRequest(url: baseURL.appendingPathComponent(method))
            request.httpMethod = "POST"
            request.timeoutInterval = SmokeConfig.httpTimeout
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)
            return request
        }
    }

    private func getJSON(method: String, params: [String: String]) async throws -> (Int, [String: Any], TimeInterval?) {
        try await authorizedRequest { token in
            var components = URLComponents(url: baseURL.appendingPathComponent(method), resolvingAgainstBaseURL: false)!
            components.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }
            var request = URLRequest(url: components.url!)
            request.httpMethod = "GET"
            request.timeoutInterval = SmokeConfig.httpTimeout
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            return request
        }
    }

    /// Slack rejected the access token. Refresh once and retry that request. Other failures are not retried here.
    private func authorizedRequest(
        makeRequest: (String) throws -> URLRequest
    ) async throws -> (Int, [String: Any], TimeInterval?) {
        let token = try await tokenSession.currentAccessToken()
        let first = try await perform(try makeRequest(token))
        guard Self.isTokenExpired(first.1) else {
            return first
        }
        let renewed = try await tokenSession.accessTokenAfterExpiry(failedToken: token)
        return try await perform(try makeRequest(renewed))
    }

    private static func isTokenExpired(_ json: [String: Any]) -> Bool {
        (json["ok"] as? Bool) != true && (json["error"] as? String) == "token_expired"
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

private struct ClosureTokenSession: SlackTokenSession {
    let provider: @Sendable () async throws -> String

    func currentAccessToken() async throws -> String {
        try await provider()
    }

    func accessTokenAfterExpiry(failedToken: String) async throws -> String {
        try await provider()
    }
}

public enum SlackCredentialHealth: Equatable, Sendable {
    case missing
    case ready
    case needsReconnect
    case temporarilyUnavailable
}

/// Supplies a live access token, refreshing through official OAuth when needed.
public actor CredentialSession: SlackTokenSession {
    private let store: TokenStore
    private let refresher: @Sendable (SlackCredential) async throws -> SlackCredential
    private let now: @Sendable () -> Date
    private let lockURL: URL?
    public private(set) var lastRefreshInvalidatedFileCopy = false
    public private(set) var health: SlackCredentialHealth = .missing

    private var inFlight: Task<SlackCredential, Error>?
    private var permanentFailure = false
    private var failedRefreshToken: String?
    private var temporaryFailures = 0
    private var nextRetryAt: Date?

    public init(
        store: TokenStore,
        refresher: @escaping @Sendable (SlackCredential) async throws -> SlackCredential = { credential in
            try await SlackOAuth.refresh(credential)
        },
        now: @escaping @Sendable () -> Date = { Date() },
        lockURL: URL? = SmokeConfig.slackRefreshLockURL
    ) {
        self.store = store
        self.refresher = refresher
        self.now = now
        self.lockURL = lockURL
    }

    public func currentAccessToken() async throws -> String {
        let credential = try requireCredential()
        try throwIfPermanentlyFailed(credential)
        if credential.needsRefresh(now: now()) {
            do {
                return try await refreshCoalesced(force: false, failedAccessToken: nil).accessToken
            } catch {
                if SlackRefreshFailure.isPermanent(error) || error as? SlackTransportError == .reconnectRequired {
                    throw SlackTransportError.reconnectRequired
                }
                if !credential.accessTokenExpired(now: now()) && credential.obtainedAt != nil {
                    health = .temporarilyUnavailable
                    return credential.accessToken
                }
                throw SlackTransportError.refreshTemporarilyUnavailable
            }
        }
        health = .ready
        return credential.accessToken
    }

    public func accessTokenAfterExpiry(failedToken: String) async throws -> String {
        let credential = try requireCredential()
        try throwIfPermanentlyFailed(credential)
        if credential.accessToken != failedToken {
            health = .ready
            return credential.accessToken
        }
        do {
            return try await refreshCoalesced(force: true, failedAccessToken: failedToken).accessToken
        } catch {
            if SlackRefreshFailure.isPermanent(error) || error as? SlackTransportError == .reconnectRequired {
                throw SlackTransportError.reconnectRequired
            }
            throw SlackTransportError.refreshTemporarilyUnavailable
        }
    }

    public func refreshIfNeeded() async throws {
        guard let credential = try store.load() else {
            health = .missing
            return
        }
        try throwIfPermanentlyFailed(credential)
        if credential.needsRefresh(now: now()) {
            _ = try await refreshCoalesced(force: false, failedAccessToken: nil)
        } else {
            health = .ready
        }
    }

    public func noteCredentialReplaced() {
        permanentFailure = false
        failedRefreshToken = nil
        temporaryFailures = 0
        nextRetryAt = nil
        health = ((try? store.load()) != nil) ? .ready : .missing
    }

    public func secondsUntilMaintenance() -> TimeInterval {
        let current = now()
        if permanentFailure {
            return SmokeConfig.tokenMaintenanceMaxSleep
        }
        if let nextRetryAt, nextRetryAt > current {
            return min(nextRetryAt.timeIntervalSince(current), SmokeConfig.tokenMaintenanceMaxSleep)
        }
        guard let credential = try? store.load() else {
            return SmokeConfig.tokenMaintenanceMaxSleep
        }
        let due = credential.secondsUntilRefresh(now: current)
        if due <= 0 {
            return SmokeConfig.refreshRetryBase
        }
        return min(max(due, 60), SmokeConfig.tokenMaintenanceMaxSleep)
    }

    private func requireCredential() throws -> SlackCredential {
        guard let credential = try store.load() else {
            health = .missing
            throw SlackTransportError.missingToken
        }
        return credential
    }

    private func throwIfPermanentlyFailed(_ credential: SlackCredential) throws {
        if permanentFailure {
            if credential.refreshToken != failedRefreshToken {
                permanentFailure = false
                failedRefreshToken = nil
            } else {
                health = .needsReconnect
                throw SlackTransportError.reconnectRequired
            }
        }
    }

    private func refreshCoalesced(force: Bool, failedAccessToken: String?) async throws -> SlackCredential {
        if let inFlight {
            return try await inFlight.value
        }
        let task = Task {
            try await self.performRefresh(force: force, failedAccessToken: failedAccessToken)
        }
        inFlight = task
        defer { inFlight = nil }
        return try await task.value
    }

    private func performRefresh(force: Bool, failedAccessToken: String?) async throws -> SlackCredential {
        let lock = try RefreshFileLock.acquire(at: lockURL)
        defer { lock?.release() }
        return try await refreshUnderLock(force: force, failedAccessToken: failedAccessToken)
    }

    private func refreshUnderLock(force: Bool, failedAccessToken: String?) async throws -> SlackCredential {
        let credential = try requireCredential()
        try throwIfPermanentlyFailed(credential)

        if let failedAccessToken, credential.accessToken != failedAccessToken {
            health = .ready
            return credential
        }
        if !force && !credential.needsRefresh(now: now()) {
            health = .ready
            return credential
        }
        if !force, let nextRetryAt, nextRetryAt > now() {
            health = .temporarilyUnavailable
            if !credential.accessTokenExpired(now: now()), credential.obtainedAt != nil {
                return credential
            }
            throw SlackTransportError.refreshTemporarilyUnavailable
        }

        do {
            let refreshed = try await refresher(credential)
            let latest = try store.load()
            if latest == nil {
                health = .missing
                throw SlackTransportError.missingToken
            }
            if let latest, credentialWasReplaced(original: credential, latest: latest) {
                health = .ready
                permanentFailure = false
                temporaryFailures = 0
                nextRetryAt = nil
                return latest
            }
            var saved = refreshed
            if saved.obtainedAt == nil {
                saved.obtainedAt = now()
            }
            try store.save(saved)
            lastRefreshInvalidatedFileCopy = credential.refreshToken != nil
            permanentFailure = false
            failedRefreshToken = nil
            temporaryFailures = 0
            nextRetryAt = nil
            health = .ready
            return saved
        } catch {
            if let latest = try? store.load(), credentialWasReplaced(original: credential, latest: latest) {
                health = .ready
                permanentFailure = false
                temporaryFailures = 0
                nextRetryAt = nil
                return latest
            }
            if SlackRefreshFailure.isPermanent(error) {
                permanentFailure = true
                failedRefreshToken = credential.refreshToken
                health = .needsReconnect
                throw SlackTransportError.reconnectRequired
            }
            temporaryFailures += 1
            let delay = min(
                SmokeConfig.refreshRetryBase * pow(2.0, Double(min(temporaryFailures - 1, 6))),
                SmokeConfig.refreshRetryMax
            )
            nextRetryAt = now().addingTimeInterval(delay)
            health = .temporarilyUnavailable
            throw error
        }
    }

    private func credentialWasReplaced(original: SlackCredential, latest: SlackCredential?) -> Bool {
        guard let latest else { return true }
        return latest.accessToken != original.accessToken || latest.refreshToken != original.refreshToken
    }
}
