import Foundation

/// Shared constants for the verified Phase 1 Slack route and the TC002 simulator.
public enum SmokeConfig: Sendable {
    public static let appName = "smokeOS"
    public static let bundleIdentifier = "app.smokeos.smokeOS"
    public static let applicationSupportFolderName = "smokeOS"
    public static let cliName = "smoke"

    /// Private channel #smokeos-test. Root posts here wake Smoke via the user's automation.
    public static let channelID = "C0D0BLGA8QH"
    public static let channelName = "#smokeos-test"

    /// Smoke's Slack user id. Replies must be authored by this user.
    public static let smokeUserID = "U0D09EK1C4S"

    /// The signed-in owner's Slack user id observed on Phase 1 sends.
    public static let ownerUserID = "U0D09CHBGF4"

    /// Slack app registered as "Smoke Bridge Probe" (legacy API name). Public client id only; never a secret.
    public static let slackClientID = "13037978297728.13038075374016"
    public static let oauthRedirectURI = "http://localhost:8765/oauth/callback"
    public static let oauthCallbackPort: UInt16 = 8765
    public static let oauthCallbackPath = "/oauth/callback"
    public static let userScopes = "chat:write,groups:history"
    public static let requiredUserScopes: Set<String> = ["chat:write", "groups:history"]

    public static let slackAPIBase = URL(string: "https://slack.com/api/")!
    public static let slackAuthorizeURL = URL(string: "https://slack.com/oauth/v2/authorize")!

    public static let questionMaxLength = 500
    public static let displayTextMaxLength = 280
    public static let speakTextMaxLength = 280
    public static let notifyTextMaxLength = 280
    public static let timerMinMinutes = 1
    public static let timerMaxMinutes = 180

    public static let defaultReplyTimeout: TimeInterval = 90
    public static let minReplyTimeout: TimeInterval = 5
    public static let maxReplyTimeout: TimeInterval = 300
    public static let pollInterval: TimeInterval = 3
    public static let minPollInterval: TimeInterval = 2
    public static let updatePollInterval: TimeInterval = 6
    public static let updatePollMaxBackoff: TimeInterval = 60
    public static let updateLookbackSeconds: TimeInterval = 180
    public static let httpTimeout: TimeInterval = 15
    /// Refresh a few minutes before Slack's 12-hour access-token expiry.
    public static let accessTokenRefreshSkew: TimeInterval = 300
    /// PKCE refresh tokens expire after 30 days. Renew weekly even if the app is idle.
    public static let refreshTokenMaintenanceInterval: TimeInterval = 7 * 24 * 60 * 60
    public static let refreshRetryBase: TimeInterval = 15
    public static let refreshRetryMax: TimeInterval = 15 * 60
    public static let tokenMaintenanceMaxSleep: TimeInterval = 60 * 60

    public static let displayWidth = 52
    public static let displayHeight = 16
    public static let faceWidth = 16
    public static let recordingMaxSeconds: TimeInterval = 60
    public static let displayTickMilliseconds = 120

    public static let keychainService = "app.smokeos.smokeOS.slack"
    public static let keychainAccount = "user-oauth"

    public static var credentialFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/smokeos/slack-user-token.json")
    }

    public static var applicationSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent(applicationSupportFolderName, isDirectory: true)
    }

    public static var ipcSocketURL: URL {
        resolvedIPCSocketURL()
    }

    /// Short per-user fallback when Application Support would exceed `sun_path`.
    public static var fallbackIPCSocketURL: URL {
        URL(fileURLWithPath: "/tmp/smokeos-\(UnixSocket.currentUID())", isDirectory: true)
            .appendingPathComponent("ipc.sock")
    }

    /// Prefer Application Support. Fall back to a short per-user `/tmp` path if the
    /// home-directory path would exceed the Unix-domain `sun_path` limit.
    public static func resolvedIPCSocketURL(preferred: URL? = nil) -> URL {
        let preferred = preferred ?? applicationSupportDirectory.appendingPathComponent("ipc.sock")
        if UnixSocket.pathFits(preferred.path) {
            return preferred
        }
        return fallbackIPCSocketURL
    }

    public static var settingsFileURL: URL {
        applicationSupportDirectory.appendingPathComponent("settings.json")
    }

    public static var slackRefreshLockURL: URL {
        applicationSupportDirectory.appendingPathComponent("slack-refresh.lock")
    }

    public static var notificationStateURL: URL {
        applicationSupportDirectory.appendingPathComponent("notifications.json")
    }

    public static var recentAnswersURL: URL {
        applicationSupportDirectory.appendingPathComponent("recent-answers.json")
    }
}
