import Foundation

public struct SlackCredential: Equatable, Sendable, Codable {
    public var accessToken: String
    public var refreshToken: String?
    public var expiresIn: Int?
    public var scopes: String
    public var teamID: String?
    public var obtainedAt: Date?

    public init(
        accessToken: String,
        refreshToken: String? = nil,
        expiresIn: Int? = nil,
        scopes: String = "",
        teamID: String? = nil,
        obtainedAt: Date? = nil
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresIn = expiresIn
        self.scopes = scopes
        self.teamID = teamID
        self.obtainedAt = obtainedAt
    }

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
        case scopes
        case teamID = "team_id"
        case obtainedAt = "obtained_at"
    }

    public var scopeSet: Set<String> {
        SlackScopes.parse(scopes)
    }

    public var isUserToken: Bool {
        accessToken.hasPrefix("xoxp-") || accessToken.hasPrefix("xoxe.xoxp-")
    }

    public func expiresAt() -> Date? {
        guard let obtainedAt, let expiresIn else { return nil }
        return obtainedAt.addingTimeInterval(TimeInterval(expiresIn))
    }

    /// Refresh a few minutes before the 12-hour expiry.
    public func needsRefresh(now: Date = Date(), skew: TimeInterval = 300) -> Bool {
        guard refreshToken != nil else { return false }
        // Imported Phase 1 files usually omit obtainedAt. Do not refresh those on sight:
        // a refresh would rotate the token and stale the untouched file copy.
        guard let expiresAt = expiresAt() else { return false }
        return now >= expiresAt.addingTimeInterval(-skew)
    }
}

public protocol TokenStore: Sendable {
    func load() throws -> SlackCredential?
    func save(_ credential: SlackCredential) throws
    func delete() throws
}

public enum CredentialFileError: Error, Equatable, Sendable {
    case missingFile
    case invalidJSON
    case missingAccessToken
    case notAUserToken
    case missingRequiredScopes
}

/// Reads the existing Phase 1 credential file. Never writes it unless the user explicitly asks.
public enum CredentialFile: Sendable {
    public static func load(from url: URL = SmokeConfig.credentialFileURL) throws -> SlackCredential {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw CredentialFileError.missingFile
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw CredentialFileError.invalidJSON
        }
        return try parse(data)
    }

    public static func parse(_ data: Data) throws -> SlackCredential {
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw CredentialFileError.invalidJSON
        }
        guard let dict = object as? [String: Any] else {
            throw CredentialFileError.invalidJSON
        }
        guard let token = dict["access_token"] as? String, !token.isEmpty else {
            throw CredentialFileError.missingAccessToken
        }
        let credential = SlackCredential(
            accessToken: token,
            refreshToken: dict["refresh_token"] as? String,
            expiresIn: intValue(dict["expires_in"]),
            scopes: scopeString(dict["scopes"] ?? dict["scope"]),
            teamID: dict["team_id"] as? String,
            obtainedAt: nil
        )
        guard credential.isUserToken else {
            throw CredentialFileError.notAUserToken
        }
        return credential
    }

    public static func validateForLiveUse(_ credential: SlackCredential) throws {
        guard credential.isUserToken else { throw CredentialFileError.notAUserToken }
        if !SmokeConfig.requiredUserScopes.isSubset(of: credential.scopeSet) && !credential.scopeSet.isEmpty {
            throw CredentialFileError.missingRequiredScopes
        }
    }

    /// Explicit user action only. Writes a 0600 file. Never called automatically after refresh.
    public static func writeExplicitly(_ credential: SlackCredential, to url: URL = SmokeConfig.credentialFileURL) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)

        var payload: [String: Any] = [
            "access_token": credential.accessToken,
            "scopes": credential.scopes,
        ]
        if let refresh = credential.refreshToken {
            payload["refresh_token"] = refresh
        }
        if let expires = credential.expiresIn {
            payload["expires_in"] = expires
        }
        if let team = credential.teamID {
            payload["team_id"] = team
        }
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
        let temp = directory.appendingPathComponent(".slack-token-\(UUID().uuidString)")
        try data.write(to: temp, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temp.path)
        if FileManager.default.fileExists(atPath: url.path) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
        } else {
            try FileManager.default.moveItem(at: temp, to: url)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let value = raw as? Int { return value }
        if let value = raw as? Double { return Int(value) }
        if let value = raw as? String { return Int(value) }
        return nil
    }

    private static func scopeString(_ raw: Any?) -> String {
        if let string = raw as? String { return string }
        if let array = raw as? [String] { return array.joined(separator: ",") }
        return ""
    }
}

/// In-memory store used by tests and demo mode.
public final class MemoryTokenStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var credential: SlackCredential?

    public init(credential: SlackCredential? = nil) {
        self.credential = credential
    }

    public func load() throws -> SlackCredential? {
        lock.lock()
        defer { lock.unlock() }
        return credential
    }

    public func save(_ credential: SlackCredential) throws {
        lock.lock()
        defer { lock.unlock() }
        self.credential = credential
    }

    public func delete() throws {
        lock.lock()
        defer { lock.unlock() }
        credential = nil
    }
}
