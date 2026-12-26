import AppKit
import Foundation
@preconcurrency import Network
import SmokeOSCore

enum OAuthFlowError: Error, LocalizedError {
    case listenerFailed
    case timeout
    case stateMismatch
    case denied(String)
    case missingCode

    var errorDescription: String? {
        switch self {
        case .listenerFailed:
            return "Could not start the local OAuth callback on localhost."
        case .timeout:
            return "Slack authorization timed out. Start sign-in again."
        case .stateMismatch:
            return "OAuth state did not match. Start sign-in again."
        case .denied(let reason):
            return "Slack authorization did not complete (\(reason))."
        case .missingCode:
            return "Slack returned no authorization code."
        }
    }
}

/// Official Slack PKCE sign-in. The callback listener binds only to localhost and only during sign-in.
@MainActor
final class OAuthFlow {
    func signIn() async throws -> SlackCredential {
        let pkce = PKCE.makePair()
        let state = PKCE.makeState()
        let callback = try await waitForCallback(expectedState: state, authorizeURL: SlackOAuth.authorizeURL(pkce: pkce, state: state))
        let result = try await SlackOAuth.exchangeCode(callback, verifier: pkce.verifier)
        return result.credential
    }

    private func waitForCallback(expectedState: String, authorizeURL: URL) async throws -> String {
        let server = LocalOAuthServer(expectedState: expectedState)
        try server.start()
        defer { server.stop() }
        async let code = server.waitForCode(timeout: 300)
        NSWorkspace.shared.open(authorizeURL)
        return try await code
    }
}

final class LocalOAuthServer: @unchecked Sendable {
    private let expectedState: String
    private var listener: NWListener?
    private var continuation: CheckedContinuation<String, Error>?
    private var pendingResult: Result<String, Error>?
    private let lock = NSLock()

    init(expectedState: String) {
        self.expectedState = expectedState
    }

    func start() throws {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        guard let listener = try? NWListener(using: parameters, on: NWEndpoint.Port(rawValue: SmokeConfig.oauthCallbackPort)!) else {
            throw OAuthFlowError.listenerFailed
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection)
        }
        listener.start(queue: .global(qos: .userInitiated))
        self.listener = listener
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    func waitForCode(timeout: TimeInterval) async throws -> String {
        try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask {
                try await withCheckedThrowingContinuation { continuation in
                    self.attach(continuation)
                }
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                throw OAuthFlowError.timeout
            }
            let value = try await group.next()!
            group.cancelAll()
            return value
        }
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: .global(qos: .userInitiated))
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, _, _ in
            guard let self, let data, let request = String(data: data, encoding: .utf8) else {
                connection.cancel()
                return
            }
            let result = self.parse(request)
            let body: String
            let status: String
            switch result {
            case .success:
                status = "200 OK"
                body = "Slack authorization received. You can close this tab and return to smokeOS."
            case .failure:
                status = "400 Bad Request"
                body = "Slack authorization did not complete. Return to smokeOS."
            }
            let response = """
            HTTP/1.1 \(status)\r
            Content-Type: text/plain; charset=utf-8\r
            Content-Length: \(body.utf8.count)\r
            Connection: close\r
            \r
            \(body)
            """
            connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
                connection.cancel()
            })
            self.finish(result)
        }
    }

    private func parse(_ request: String) -> Result<String, Error> {
        guard let line = request.split(separator: "\r\n").first else {
            return .failure(OAuthFlowError.missingCode)
        }
        let parts = line.split(separator: " ")
        guard parts.count >= 2 else { return .failure(OAuthFlowError.missingCode) }
        let path = String(parts[1])
        guard let components = URLComponents(string: "http://localhost\(path)") else {
            return .failure(OAuthFlowError.missingCode)
        }
        let items = components.queryItems ?? []
        let state = items.first(where: { $0.name == "state" })?.value ?? ""
        if state != expectedState {
            return .failure(OAuthFlowError.stateMismatch)
        }
        if let error = items.first(where: { $0.name == "error" })?.value {
            return .failure(OAuthFlowError.denied(error))
        }
        guard let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
            return .failure(OAuthFlowError.missingCode)
        }
        return .success(code)
    }

    private func attach(_ continuation: CheckedContinuation<String, Error>) {
        let pending: Result<String, Error>? = lock.withLock {
            if let pendingResult {
                self.pendingResult = nil
                return pendingResult
            }
            self.continuation = continuation
            return nil
        }
        if let pending {
            continuation.resume(with: pending)
        }
    }

    private func finish(_ result: Result<String, Error>) {
        let continuation: CheckedContinuation<String, Error>? = lock.withLock {
            if let continuation = self.continuation {
                self.continuation = nil
                return continuation
            }
            pendingResult = result
            return nil
        }
        continuation?.resume(with: result)
    }
}
