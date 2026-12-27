import Foundation

public struct AppSettings: Equatable, Sendable, Codable {
    public var liveSlackEnabled: Bool
    public var speakAnswers: Bool
    public var launchAtLogin: Bool
    public var replyTimeout: TimeInterval
    public var textPresentation: TextPresentation
    public var importedCredentialNoticeShown: Bool
    public var approvedApps: [ApprovedApp]
    public var approvedAppsSeeded: Bool
    public var volume: Double
    public var brightness: Int
    public var launchAtLoginDefaultApplied: Bool
    public var slackReconnectNoticeShown: Bool

    public init(
        liveSlackEnabled: Bool = false,
        speakAnswers: Bool = false,
        launchAtLogin: Bool = false,
        replyTimeout: TimeInterval = SmokeConfig.defaultReplyTimeout,
        textPresentation: TextPresentation = .scroll,
        importedCredentialNoticeShown: Bool = false,
        approvedApps: [ApprovedApp] = [],
        approvedAppsSeeded: Bool = false,
        volume: Double = 1,
        brightness: Int = 255,
        launchAtLoginDefaultApplied: Bool = false,
        slackReconnectNoticeShown: Bool = false
    ) {
        self.liveSlackEnabled = liveSlackEnabled
        self.speakAnswers = speakAnswers
        self.launchAtLogin = launchAtLogin
        self.replyTimeout = replyTimeout
        self.textPresentation = textPresentation
        self.importedCredentialNoticeShown = importedCredentialNoticeShown
        self.approvedApps = approvedApps
        self.approvedAppsSeeded = approvedAppsSeeded
        self.volume = DeviceControlRouter.clampVolume(volume)
        self.brightness = DeviceControlRouter.clampAwtrixBrightness(brightness)
        self.launchAtLoginDefaultApplied = launchAtLoginDefaultApplied
        self.slackReconnectNoticeShown = slackReconnectNoticeShown
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        liveSlackEnabled = try container.decodeIfPresent(Bool.self, forKey: .liveSlackEnabled) ?? false
        speakAnswers = try container.decodeIfPresent(Bool.self, forKey: .speakAnswers) ?? false
        launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
        replyTimeout = try container.decodeIfPresent(TimeInterval.self, forKey: .replyTimeout) ?? SmokeConfig.defaultReplyTimeout
        textPresentation = try container.decodeIfPresent(TextPresentation.self, forKey: .textPresentation) ?? .scroll
        importedCredentialNoticeShown = try container.decodeIfPresent(Bool.self, forKey: .importedCredentialNoticeShown) ?? false
        approvedApps = try container.decodeIfPresent([ApprovedApp].self, forKey: .approvedApps) ?? []
        approvedAppsSeeded = try container.decodeIfPresent(Bool.self, forKey: .approvedAppsSeeded) ?? false
        volume = DeviceControlRouter.clampVolume(try container.decodeIfPresent(Double.self, forKey: .volume) ?? 1)
        brightness = DeviceControlRouter.clampAwtrixBrightness(try container.decodeIfPresent(Int.self, forKey: .brightness) ?? 255)
        launchAtLoginDefaultApplied = try container.decodeIfPresent(Bool.self, forKey: .launchAtLoginDefaultApplied) ?? false
        slackReconnectNoticeShown = try container.decodeIfPresent(Bool.self, forKey: .slackReconnectNoticeShown) ?? false
    }

    public static func load(from url: URL = SmokeConfig.settingsFileURL) -> AppSettings {
        guard let data = try? Data(contentsOf: url),
              let settings = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        return settings
    }

    public func save(to url: URL = SmokeConfig.settingsFileURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(self)
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
