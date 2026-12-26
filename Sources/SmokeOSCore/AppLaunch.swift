import Foundation

public struct ApprovedApp: Equatable, Sendable, Codable, Identifiable {
    public var id: String { bundleIdentifier }
    public var displayName: String
    public var bundleIdentifier: String
    public var bundlePath: String?
    public var aliases: [String]

    public init(
        displayName: String,
        bundleIdentifier: String,
        bundlePath: String? = nil,
        aliases: [String] = []
    ) {
        self.displayName = displayName
        self.bundleIdentifier = bundleIdentifier
        self.bundlePath = bundlePath
        self.aliases = aliases
    }

    public var matchNames: [String] {
        ([displayName] + aliases).map(AppLaunchParser.normalizeName)
    }
}

public struct InstalledApp: Equatable, Sendable {
    public var displayName: String
    public var bundleIdentifier: String
    public var bundlePath: String?
    public var aliases: [String]

    public init(displayName: String, bundleIdentifier: String, bundlePath: String? = nil, aliases: [String] = []) {
        self.displayName = displayName
        self.bundleIdentifier = bundleIdentifier
        self.bundlePath = bundlePath
        self.aliases = aliases
    }

    public var matchNames: [String] {
        ([displayName] + aliases).map(AppLaunchParser.normalizeName)
    }
}

public struct AppLaunchRequest: Equatable, Sendable {
    public var requestedName: String

    public init(requestedName: String) {
        self.requestedName = requestedName
    }
}

public enum AppLaunchResolution: Equatable, Sendable {
    case approved(ApprovedApp)
    case notApproved(String)
    case notFound(String)
    case ambiguous([String])
}

public enum AppLaunchOutcome: Equatable, Sendable {
    case opened(String)
    case failed(String)
}

public protocol AppLaunching: Sendable {
    func launch(_ app: ApprovedApp) async -> AppLaunchOutcome
}

public protocol AppCatalog: Sendable {
    func installedApps() -> [InstalledApp]
}

public struct EmptyAppCatalog: AppCatalog {
    public init() {}
    public func installedApps() -> [InstalledApp] { [] }
}

public struct UnavailableAppLauncher: AppLaunching {
    public init() {}
    public func launch(_ app: ApprovedApp) async -> AppLaunchOutcome {
        .failed("Could not open \(app.displayName).")
    }
}

public enum AppLaunchParser: Sendable {
    private static let leadingPhrases = [
        "hey smoke ",
        "smoke ",
        "please ",
        "can you ",
        "could you ",
        "would you ",
        "will you ",
    ]
    private static let trailingPhrases = [
        " please",
        " for me",
        " now",
        " thanks",
        " thank you",
    ]
    private static let rejectedTargets: Set<String> = [
        "a new topic",
        "new topic",
        "a topic",
        "topic",
        "a question",
        "question",
        "a conversation",
        "conversation",
        "a thread",
        "thread",
    ]

    /// Direct local launch commands only. Questions that merely mention opening an app return nil.
    public static func parse(_ raw: String) -> AppLaunchRequest? {
        var text = normalize(raw)
        guard !text.isEmpty else { return nil }
        var changed = true
        while changed {
            changed = false
            for phrase in leadingPhrases where text.hasPrefix(phrase) {
                text = String(text.dropFirst(phrase.count)).trimmingCharacters(in: .whitespaces)
                changed = true
            }
            for phrase in trailingPhrases where text.hasSuffix(phrase) {
                text = String(text.dropLast(phrase.count)).trimmingCharacters(in: .whitespaces)
                changed = true
            }
        }

        let verbs = ["open ", "launch ", "start "]
        guard let verb = verbs.first(where: { text.hasPrefix($0) }) else { return nil }
        var target = String(text.dropFirst(verb.count)).trimmingCharacters(in: .whitespaces)
        if target.hasPrefix("the ") {
            target = String(target.dropFirst(4)).trimmingCharacters(in: .whitespaces)
        }
        guard isPlausibleAppName(target) else { return nil }
        return AppLaunchRequest(requestedName: target)
    }

    public static func normalize(_ raw: String) -> String {
        let stripped = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "?", with: "")
            .replacingOccurrences(of: "!", with: "")
            .replacingOccurrences(of: ".", with: "")
            .replacingOccurrences(of: ",", with: "")
        return stripped.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    public static func normalizeName(_ raw: String) -> String {
        normalize(raw)
    }

    private static func isPlausibleAppName(_ target: String) -> Bool {
        guard !target.isEmpty else { return false }
        if target.hasPrefix("a ") || target.hasPrefix("an ") { return false }
        if rejectedTargets.contains(target) { return false }
        if target.contains("/") || target.contains("~") || target.contains("http") || target.hasSuffix(".app") {
            return false
        }
        let words = target.split(separator: " ")
        if words.count > 5 { return false }
        let blocked = ["topic", "question", "conversation", "thread", "discussion"]
        if words.contains(where: { blocked.contains(String($0)) }) { return false }
        return true
    }
}

public enum AppAliasRegistry: Sendable {
    public static func aliases(displayName: String, bundleIdentifier: String) -> [String] {
        let name = AppLaunchParser.normalizeName(displayName)
        switch bundleIdentifier {
        case "com.apple.Safari":
            return ["safari"]
        case "com.apple.Notes":
            return ["notes"]
        case "com.apple.iCal":
            return ["calendar"]
        case "com.apple.Music":
            return ["music", "apple music"]
        case "com.apple.mail":
            return ["mail"]
        case "com.apple.MobileSMS":
            return ["messages"]
        case "com.apple.finder":
            return ["finder"]
        case "com.apple.systempreferences":
            return ["system settings", "settings", "system preferences"]
        case "com.google.Chrome":
            return ["chrome", "google chrome"]
        case "com.microsoft.VSCode":
            return ["vs code", "vscode", "code", "visual studio code"]
        case "com.spotify.client":
            return ["spotify"]
        default:
            if name == "google chrome" { return ["chrome", "google chrome"] }
            if name == "visual studio code" { return ["vs code", "vscode", "code", "visual studio code"] }
            if name == "system settings" { return ["system settings", "settings", "system preferences"] }
            return []
        }
    }
}

public enum ApprovedAppDefaults: Sendable {
    public static let builtInBundleIDs = [
        "com.apple.Safari",
        "com.apple.Notes",
        "com.apple.iCal",
        "com.apple.Music",
        "com.apple.mail",
        "com.apple.MobileSMS",
        "com.apple.finder",
        "com.apple.systempreferences",
    ]

    public static func seed(from catalog: AppCatalog) -> [ApprovedApp] {
        let installed = catalog.installedApps()
        return builtInBundleIDs.compactMap { bundleID in
            guard let app = installed.first(where: { $0.bundleIdentifier == bundleID }) else { return nil }
            let aliases = AppAliasRegistry.aliases(displayName: app.displayName, bundleIdentifier: app.bundleIdentifier)
            return ApprovedApp(
                displayName: app.displayName,
                bundleIdentifier: app.bundleIdentifier,
                bundlePath: app.bundlePath,
                aliases: aliases
            )
        }
    }

    public static func seedIfNeeded(_ settings: inout AppSettings, catalog: AppCatalog) -> Bool {
        guard !settings.approvedAppsSeeded else { return false }
        settings.approvedApps = seed(from: catalog)
        settings.approvedAppsSeeded = true
        return true
    }
}

public enum AppLaunchResolver: Sendable {
    public static func resolve(
        _ requestedName: String,
        approved: [ApprovedApp],
        installed: [InstalledApp]
    ) -> AppLaunchResolution {
        let needle = AppLaunchParser.normalizeName(requestedName)
        let approvedMatches = approved.filter { $0.matchNames.contains(needle) }
        if approvedMatches.count == 1 {
            return .approved(approvedMatches[0])
        }
        if approvedMatches.count > 1 {
            return .ambiguous(approvedMatches.map(\.displayName))
        }

        let installedMatches = installed.filter { app in
            let aliases = app.aliases + AppAliasRegistry.aliases(displayName: app.displayName, bundleIdentifier: app.bundleIdentifier)
            let names = ([app.displayName] + aliases).map(AppLaunchParser.normalizeName)
            return names.contains(needle)
        }
        if installedMatches.count == 1 {
            return .notApproved(installedMatches[0].displayName)
        }
        if installedMatches.count > 1 {
            return .ambiguous(installedMatches.map(\.displayName))
        }
        return .notFound(requestedName)
    }

    public static func message(for resolution: AppLaunchResolution) -> String {
        switch resolution {
        case .approved(let app):
            return "Opened \(app.displayName)."
        case .notApproved(let name):
            return "\(name) is installed but not approved. Add it in Settings."
        case .notFound(let name):
            return "Could not find an app named \(name)."
        case .ambiguous(let names):
            return "That app name is ambiguous: \(names.joined(separator: ", "))."
        }
    }
}

/// Test double. Records launches and never opens a real application.
public actor MockAppLauncher: AppLaunching {
    public private(set) var launched: [ApprovedApp] = []
    public var outcome: AppLaunchOutcome?

    public init(outcome: AppLaunchOutcome? = nil) {
        self.outcome = outcome
    }

    public func launch(_ app: ApprovedApp) async -> AppLaunchOutcome {
        launched.append(app)
        return outcome ?? .opened(app.displayName)
    }
}

public struct MockAppCatalog: AppCatalog {
    public var apps: [InstalledApp]

    public init(apps: [InstalledApp]) {
        self.apps = apps
    }

    public func installedApps() -> [InstalledApp] { apps }
}
