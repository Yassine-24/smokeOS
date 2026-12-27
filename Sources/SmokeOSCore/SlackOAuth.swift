import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct SlackOAuthResult: Equatable, Sendable {
    public var credential: SlackCredential
    public var userID: String?
}

public enum SlackOAuthError: Error, Equatable, Sendable {
    case stateMismatch
    case missingCode
    case slack(String)
    case missingUserToken
    case missingScopes
    case network(String)
    case timeout
}

public enum SlackRefreshFailure: Sendable {
    public static let permanentCodes: Set<String> = [
        "invalid_refresh_token",
        "invalid_grant",
        "token_revoked",
        "token_expired",
        "invalid_token",
        "missing_refresh_token",
        "invalid_client_id",
        "invalid_client",
        "bad_client_secret",
        "access_denied",
        "invalid_auth",
        "invalid_code",
    ]

    public static func isPermanent(_ error: Error) -> Bool {
        guard let oauth = error as? SlackOAuthError else { return false }
        switch oauth {
        case .slack(let code):
            return permanentCodes.contains(code)
        case .missingUserToken, .missingScopes:
            return true
        case .network, .timeout, .stateMismatch, .missingCode:
            return false
        }
    }
}

public enum SlackOAuth: Sendable {
    public static func authorizeURL(pkce: PKCEPair, state: String) -> URL {
        var components = URLComponents(url: SmokeConfig.slackAuthorizeURL, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: SmokeConfig.slackClientID),
            URLQueryItem(name: "user_scope", value: SmokeConfig.userScopes),
            URLQueryItem(name: "redirect_uri", value: SmokeConfig.oauthRedirectURI),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: pkce.method),
        ]
        return components.url!
    }

    public static func exchangeCode(
        _ code: String,
        verifier: String,
        session: URLSession = .shared
    ) async throws -> SlackOAuthResult {
        let body = [
            "client_id": SmokeConfig.slackClientID,
            "code": code,
            "redirect_uri": SmokeConfig.oauthRedirectURI,
            "code_verifier": verifier,
        ]
        let json = try await postForm(body, session: session)
        return try parseTokenResponse(json, obtainedAt: Date())
    }

    /// Official rotating-token refresh. PKCE public clients send client_id and no client_secret.
    public static func refresh(
        _ credential: SlackCredential,
        session: URLSession = .shared
    ) async throws -> SlackCredential {
        guard let refreshToken = credential.refreshToken, !refreshToken.isEmpty else {
            throw SlackOAuthError.slack("missing_refresh_token")
        }
        let body = [
            "client_id": SmokeConfig.slackClientID,
            "grant_type": "refresh_token",
            "refresh_token": refreshToken,
        ]
        let json = try await postForm(body, session: session)
        let parsed = try parseTokenResponse(json, obtainedAt: Date(), fallbackScopes: credential.scopes, fallbackTeam: credential.teamID)
        return parsed.credential
    }

    public static func parseTokenResponse(
        _ json: [String: Any],
        obtainedAt: Date,
        fallbackScopes: String = "",
        fallbackTeam: String? = nil
    ) throws -> SlackOAuthResult {
        guard (json["ok"] as? Bool) == true else {
            throw SlackOAuthError.slack((json["error"] as? String) ?? "unknown_error")
        }

        let user = json["authed_user"] as? [String: Any]
        let token = (user?["access_token"] as? String)
            ?? (json["access_token"] as? String)
        guard let token, token.hasPrefix("xoxp-") || token.hasPrefix("xoxe.xoxp-") else {
            throw SlackOAuthError.missingUserToken
        }

        let scopes = (user?["scope"] as? String)
            ?? (json["scope"] as? String)
            ?? fallbackScopes
        let granted = SlackScopes.parse(scopes)
        if !granted.isEmpty && !SmokeConfig.requiredUserScopes.isSubset(of: granted) {
            throw SlackOAuthError.missingScopes
        }

        let refresh = (user?["refresh_token"] as? String) ?? (json["refresh_token"] as? String)
        let expires = intValue(user?["expires_in"]) ?? intValue(json["expires_in"])
        let teamID = ((json["team"] as? [String: Any])?["id"] as? String) ?? fallbackTeam
        let userID = (user?["id"] as? String) ?? (json["user_id"] as? String)

        let credential = SlackCredential(
            accessToken: token,
            refreshToken: refresh,
            expiresIn: expires,
            scopes: scopes,
            teamID: teamID,
            obtainedAt: obtainedAt
        )
        return SlackOAuthResult(credential: credential, userID: userID)
    }

    private static func postForm(_ values: [String: String], session: URLSession) async throws -> [String: Any] {
        var request = URLRequest(url: SmokeConfig.slackAPIBase.appendingPathComponent("oauth.v2.access"))
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = formEncode(values).data(using: .utf8)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw SlackOAuthError.network(Redaction.scrub(error.localizedDescription))
        }
        _ = response
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SlackOAuthError.slack("invalid_json")
        }
        return json
    }

    public static func formEncode(_ values: [String: String]) -> String {
        values
            .map { key, value in
                "\(urlEncode(key))=\(urlEncode(value))"
            }
            .sorted()
            .joined(separator: "&")
    }

    private static func urlEncode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let value = raw as? Int { return value }
        if let value = raw as? Double { return Int(value) }
        if let value = raw as? String { return Int(value) }
        return nil
    }
}
