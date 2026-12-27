import XCTest
@testable import SmokeOSCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class TokenRefreshTests: XCTestCase {
    func testImportedCredentialWithoutObtainedAtNeedsRefresh() throws {
        let json = """
        {"access_token":"xoxe.xoxp-imported","refresh_token":"xoxe-1-imported","expires_in":43200,"scopes":"chat:write,groups:history"}
        """.data(using: .utf8)!
        let credential = try CredentialFile.parse(json)
        XCTAssertNil(credential.obtainedAt)
        XCTAssertTrue(credential.needsRefresh(now: Date()))
    }

    func testFreshCredentialDoesNotNeedRefresh() {
        let now = Date()
        let credential = SlackCredential(
            accessToken: "xoxe.xoxp-fresh",
            refreshToken: "xoxe-1-fresh",
            expiresIn: 43_200,
            scopes: "chat:write,groups:history",
            obtainedAt: now
        )
        XCTAssertFalse(credential.needsRefresh(now: now.addingTimeInterval(60)))
        XCTAssertTrue(credential.needsRefresh(now: now.addingTimeInterval(43_200 - 60)))
    }

    func testWeeklyMaintenanceRefreshEvenIfAccessTokenWindowIsLong() {
        let obtained = Date(timeIntervalSince1970: 1_000)
        let credential = SlackCredential(
            accessToken: "xoxe.xoxp-week",
            refreshToken: "xoxe-1-week",
            expiresIn: 30 * 24 * 60 * 60,
            scopes: "chat:write,groups:history",
            obtainedAt: obtained
        )
        XCTAssertFalse(credential.needsRefresh(now: obtained.addingTimeInterval(6 * 24 * 60 * 60)))
        XCTAssertTrue(credential.needsRefresh(now: obtained.addingTimeInterval(7 * 24 * 60 * 60)))
    }

    func testRefreshSavesNewTokensAndDoesNotWritePhase1File() async throws {
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("slack-token-\(UUID().uuidString).json")
        let original = """
        {"access_token":"xoxe.xoxp-file","refresh_token":"xoxe-1-file","expires_in":43200}
        """
        try original.data(using: .utf8)!.write(to: fileURL)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        let imported = try CredentialFile.parse(Data(original.utf8))
        let store = MemoryTokenStore(credential: imported)
        let session = CredentialSession(
            store: store,
            refresher: { _ in
                SlackCredential(
                    accessToken: "xoxe.xoxp-renewed",
                    refreshToken: "xoxe-1-renewed",
                    expiresIn: 43_200,
                    scopes: "chat:write,groups:history",
                    obtainedAt: Date()
                )
            },
            lockURL: nil
        )

        try await session.refreshIfNeeded()
        let saved = try store.load()
        XCTAssertEqual(saved?.accessToken, "xoxe.xoxp-renewed")
        XCTAssertEqual(saved?.refreshToken, "xoxe-1-renewed")
        XCTAssertNotNil(saved?.obtainedAt)
        let fileCopy = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertEqual(fileCopy, original)
        let stale = await session.lastRefreshInvalidatedFileCopy
        XCTAssertTrue(stale)
    }

    func testConcurrentRefreshHappensOnce() async throws {
        let store = MemoryTokenStore(credential: importedCredential())
        let counter = RefreshCounter()
        let session = CredentialSession(
            store: store,
            refresher: { _ in
                await counter.increment()
                try await Task.sleep(nanoseconds: 80_000_000)
                return SlackCredential(
                    accessToken: "xoxe.xoxp-once",
                    refreshToken: "xoxe-1-once",
                    expiresIn: 43_200,
                    scopes: "chat:write,groups:history",
                    obtainedAt: Date()
                )
            },
            lockURL: nil
        )

        async let first = session.currentAccessToken()
        async let second = session.currentAccessToken()
        let tokens = try await [first, second]
        XCTAssertEqual(tokens, ["xoxe.xoxp-once", "xoxe.xoxp-once"])
        let count = await counter.value
        XCTAssertEqual(count, 1)
    }

    func testRefreshDoesNotOverwriteNewerSignIn() async throws {
        let store = MemoryTokenStore(credential: importedCredential())
        let session = CredentialSession(
            store: store,
            refresher: { _ in
                try store.save(
                    SlackCredential(
                        accessToken: "xoxe.xoxp-newer",
                        refreshToken: "xoxe-1-newer",
                        expiresIn: 43_200,
                        scopes: "chat:write,groups:history",
                        obtainedAt: Date()
                    )
                )
                return SlackCredential(
                    accessToken: "xoxe.xoxp-stale-refresh",
                    refreshToken: "xoxe-1-stale-refresh",
                    expiresIn: 43_200,
                    scopes: "chat:write,groups:history",
                    obtainedAt: Date()
                )
            },
            lockURL: nil
        )

        let token = try await session.currentAccessToken()
        XCTAssertEqual(token, "xoxe.xoxp-newer")
        XCTAssertEqual(try store.load()?.refreshToken, "xoxe-1-newer")
    }

    func testPermanentRefreshFailureRequiresReconnect() async {
        let store = MemoryTokenStore(credential: importedCredential())
        let session = CredentialSession(
            store: store,
            refresher: { _ in throw SlackOAuthError.slack("invalid_refresh_token") },
            lockURL: nil
        )
        do {
            _ = try await session.currentAccessToken()
            XCTFail("Expected reconnectRequired")
        } catch {
            XCTAssertEqual(error as? SlackTransportError, .reconnectRequired)
        }
        let health = await session.health
        XCTAssertEqual(health, .needsReconnect)
    }

    func testTemporaryRefreshFailureBacksOffThenRecovers() async throws {
        let clock = MutableClock(now: Date())
        let store = MemoryTokenStore(
            credential: SlackCredential(
                accessToken: "xoxe.xoxp-valid",
                refreshToken: "xoxe-1-valid",
                expiresIn: 43_200,
                scopes: "chat:write,groups:history",
                obtainedAt: clock.now.addingTimeInterval(-43_000)
            )
        )
        let counter = RefreshCounter()
        let session = CredentialSession(
            store: store,
            refresher: { _ in
                await counter.increment()
                if await counter.value == 1 {
                    throw SlackOAuthError.network("offline")
                }
                return SlackCredential(
                    accessToken: "xoxe.xoxp-recovered",
                    refreshToken: "xoxe-1-recovered",
                    expiresIn: 43_200,
                    scopes: "chat:write,groups:history",
                    obtainedAt: clock.now
                )
            },
            now: { clock.now },
            lockURL: nil
        )

        let first = try await session.currentAccessToken()
        XCTAssertEqual(first, "xoxe.xoxp-valid")
        let healthAfterFailure = await session.health
        XCTAssertEqual(healthAfterFailure, .temporarilyUnavailable)

        clock.now = clock.now.addingTimeInterval(5)
        let duringBackoff = try await session.currentAccessToken()
        XCTAssertEqual(duringBackoff, "xoxe.xoxp-valid")
        let attemptsDuringBackoff = await counter.value
        XCTAssertEqual(attemptsDuringBackoff, 1)

        clock.now = clock.now.addingTimeInterval(SmokeConfig.refreshRetryBase + 1)
        let recovered = try await session.currentAccessToken()
        XCTAssertEqual(recovered, "xoxe.xoxp-recovered")
        let healthAfterRecovery = await session.health
        XCTAssertEqual(healthAfterRecovery, .ready)
    }

    func testHTTPClientRetriesOnceWhenSlackReturnsTokenExpired() async throws {
        let protocolState = MockSlackProtocolState()
        protocolState.handler = { request in
            let auth = request.value(forHTTPHeaderField: "Authorization") ?? ""
            if auth.contains("xoxe.xoxp-expired") {
                return (200, ["ok": false, "error": "token_expired"])
            }
            return (200, ["ok": true, "channel": SmokeConfig.channelID, "ts": "1000.1"])
        }
        let store = MemoryTokenStore(
            credential: SlackCredential(
                accessToken: "xoxe.xoxp-expired",
                refreshToken: "xoxe-1-refresh",
                expiresIn: 43_200,
                scopes: "chat:write,groups:history",
                obtainedAt: Date()
            )
        )
        let session = CredentialSession(
            store: store,
            refresher: { _ in
                SlackCredential(
                    accessToken: "xoxe.xoxp-renewed",
                    refreshToken: "xoxe-1-renewed",
                    expiresIn: 43_200,
                    scopes: "chat:write,groups:history",
                    obtainedAt: Date()
                )
            },
            lockURL: nil
        )
        let client = SlackHTTPClient(tokenSession: session, session: protocolState.makeSession())
        let result = try await client.postMessage(channel: SmokeConfig.channelID, text: "hello")
        XCTAssertTrue(result.ok)
        XCTAssertEqual(protocolState.requestCount, 2)
        XCTAssertEqual(try store.load()?.accessToken, "xoxe.xoxp-renewed")
        XCTAssertEqual(try store.load()?.refreshToken, "xoxe-1-renewed")
    }

    func testHTTPClientDoesNotRetryNetworkErrors() async {
        let protocolState = MockSlackProtocolState()
        protocolState.handler = { _ in
            throw URLError(.notConnectedToInternet)
        }
        let store = MemoryTokenStore(
            credential: SlackCredential(
                accessToken: "xoxe.xoxp-valid",
                refreshToken: "xoxe-1-valid",
                expiresIn: 43_200,
                scopes: "chat:write,groups:history",
                obtainedAt: Date()
            )
        )
        let session = CredentialSession(store: store, refresher: { credential in credential }, lockURL: nil)
        let client = SlackHTTPClient(tokenSession: session, session: protocolState.makeSession())
        do {
            _ = try await client.postMessage(channel: SmokeConfig.channelID, text: "hello")
            XCTFail("Expected network error")
        } catch {
            guard case SlackTransportError.network = error else {
                return XCTFail("Unexpected error \(error)")
            }
        }
        XCTAssertEqual(protocolState.requestCount, 1)
    }

    func testHTTPClientDoesNotRetryTimeouts() async {
        let protocolState = MockSlackProtocolState()
        protocolState.handler = { _ in
            throw URLError(.timedOut)
        }
        let store = MemoryTokenStore(
            credential: SlackCredential(
                accessToken: "xoxe.xoxp-valid",
                refreshToken: "xoxe-1-valid",
                expiresIn: 43_200,
                scopes: "chat:write,groups:history",
                obtainedAt: Date()
            )
        )
        let session = CredentialSession(store: store, refresher: { credential in credential }, lockURL: nil)
        let client = SlackHTTPClient(tokenSession: session, session: protocolState.makeSession())
        do {
            _ = try await client.conversationsHistory(channel: SmokeConfig.channelID, oldest: "0", limit: 1)
            XCTFail("Expected timeout/network error")
        } catch {
            guard case SlackTransportError.network = error else {
                return XCTFail("Unexpected error \(error)")
            }
        }
        XCTAssertEqual(protocolState.requestCount, 1)
    }

    func testHTTPClientRecoversImportedExpiredCredentialOnHistoryRead() async throws {
        let protocolState = MockSlackProtocolState()
        protocolState.handler = { request in
            let auth = request.value(forHTTPHeaderField: "Authorization") ?? ""
            if auth.contains("xoxe.xoxp-imported") {
                return (200, ["ok": false, "error": "token_expired"])
            }
            return (200, ["ok": true, "messages": []])
        }
        let store = MemoryTokenStore(credential: importedCredential())
        let session = CredentialSession(
            store: store,
            refresher: { _ in
                SlackCredential(
                    accessToken: "xoxe.xoxp-renewed",
                    refreshToken: "xoxe-1-renewed",
                    expiresIn: 43_200,
                    scopes: "chat:write,groups:history",
                    obtainedAt: Date()
                )
            },
            lockURL: nil
        )
        let client = SlackHTTPClient(tokenSession: session, session: protocolState.makeSession())
        let result = try await client.conversationsHistory(channel: SmokeConfig.channelID, oldest: "0", limit: 1)
        XCTAssertTrue(result.ok)
        XCTAssertEqual(try store.load()?.refreshToken, "xoxe-1-renewed")
    }

    func testMockedOAuthRefreshUsesOfficialEndpoint() async throws {
        let protocolState = MockSlackProtocolState()
        protocolState.handler = { request in
            XCTAssertEqual(request.url?.path, "/api/oauth.v2.access")
            let body = String(data: bodyDataOfRequest(request), encoding: .utf8) ?? ""
            XCTAssertTrue(body.contains("grant_type=refresh_token"))
            XCTAssertFalse(body.contains("client_secret"))
            return (200, [
                "ok": true,
                "authed_user": [
                    "access_token": "xoxe.xoxp-from-slack",
                    "refresh_token": "xoxe-1-from-slack",
                    "expires_in": 43200,
                    "scope": "chat:write,groups:history",
                ],
            ])
        }
        let refreshed = try await SlackOAuth.refresh(importedCredential(), session: protocolState.makeSession())
        XCTAssertEqual(refreshed.accessToken, "xoxe.xoxp-from-slack")
        XCTAssertEqual(refreshed.refreshToken, "xoxe-1-from-slack")
        XCTAssertNotNil(refreshed.obtainedAt)
        XCTAssertEqual(protocolState.requestCount, 1)
    }

    func testBridgeSessionDoesNotTreatReconnectAsUncertainSend() async {
        let client = ScriptedSlackClient()
        await client.setPostError(.reconnectRequired)
        let session = BridgeSession(
            settings: AppSettings(liveSlackEnabled: true),
            liveClient: client,
            waiter: ReplyWaiter(timeout: 5, pollInterval: 2, clock: ManualWaitClock(), sleeper: ImmediateWaitSleeper(clock: ManualWaitClock()))
        )
        let result = await session.ask("Name one planet.")
        XCTAssertFalse(result.ok)
        XCTAssertFalse(result.sendUncertain)
        XCTAssertTrue(result.error?.contains("Reconnect Slack") == true)
        let posts = await client.postCount
        XCTAssertEqual(posts, 1)
    }

    func testSettingsDecodeKeepsLaunchAtLoginChoice() throws {
        let json = """
        {"liveSlackEnabled":true,"launchAtLogin":false,"launchAtLoginDefaultApplied":true,"slackReconnectNoticeShown":true}
        """.data(using: .utf8)!
        let settings = try JSONDecoder().decode(AppSettings.self, from: json)
        XCTAssertFalse(settings.launchAtLogin)
        XCTAssertTrue(settings.launchAtLoginDefaultApplied)
        XCTAssertTrue(settings.slackReconnectNoticeShown)
    }

    private func importedCredential() -> SlackCredential {
        SlackCredential(
            accessToken: "xoxe.xoxp-imported",
            refreshToken: "xoxe-1-imported",
            expiresIn: 43_200,
            scopes: "chat:write,groups:history",
            obtainedAt: nil
        )
    }
}

private actor RefreshCounter {
    private(set) var value = 0
    func increment() { value += 1 }
}

private final class MutableClock: @unchecked Sendable {
    var now: Date
    init(now: Date) { self.now = now }
}

private final class MockSlackProtocolState: @unchecked Sendable {
    var handler: ((URLRequest) throws -> (Int, [String: Any]))?
    private(set) var requestCount = 0
    private let lock = NSLock()

    func makeSession() -> URLSession {
        MockSlackURLProtocol.state = self
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockSlackURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    func recordRequest() {
        lock.lock()
        requestCount += 1
        lock.unlock()
    }
}

private final class MockSlackURLProtocol: URLProtocol {
    nonisolated(unsafe) static var state: MockSlackProtocolState?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let state = Self.state else {
            client?.urlProtocol(self, didFailWithError: URLError(.unknown))
            return
        }
        state.recordRequest()
        do {
            let (status, json) = try state.handler?(request) ?? (500, ["ok": false])
            let data = try JSONSerialization.data(withJSONObject: json)
            let response = HTTPURLResponse(
                url: request.url ?? URL(string: "https://slack.com/api/")!,
                statusCode: status,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

/// URLSession may hand a URLProtocol the body as a stream instead of httpBody.
private func bodyDataOfRequest(_ request: URLRequest) -> Data {
    if let body = request.httpBody { return body }
    guard let stream = request.httpBodyStream else { return Data() }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while stream.hasBytesAvailable {
        let n = stream.read(&buffer, maxLength: buffer.count)
        if n <= 0 { break }
        data.append(buffer, count: n)
    }
    return data
}
