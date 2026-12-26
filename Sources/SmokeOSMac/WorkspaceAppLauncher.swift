import AppKit
import Foundation
import SmokeOSCore

/// Opens an approved application bundle with NSWorkspace. Never uses a shell.
struct WorkspaceAppLauncher: AppLaunching {
    func launch(_ app: ApprovedApp) async -> AppLaunchOutcome {
        guard let url = Self.resolvedBundleURL(for: app) else {
            return .failed("Could not open \(app.displayName).")
        }
        guard Self.isApplicationBundle(url, matching: app.bundleIdentifier) else {
            return .failed("Could not open \(app.displayName).")
        }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        do {
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
            return .opened(app.displayName)
        } catch {
            return .failed("Could not open \(app.displayName).")
        }
    }

    static func resolvedBundleURL(for app: ApprovedApp) -> URL? {
        if let path = app.bundlePath, !path.isEmpty {
            let url = URL(fileURLWithPath: path)
            if FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleIdentifier)
    }

    static func isApplicationBundle(_ url: URL, matching bundleIdentifier: String) -> Bool {
        guard url.pathExtension == "app" else { return false }
        guard let bundle = Bundle(url: url), bundle.bundleIdentifier == bundleIdentifier else { return false }
        return true
    }
}

struct InstalledAppCatalog: AppCatalog {
    func installedApps() -> [InstalledApp] {
        var found: [String: InstalledApp] = [:]
        for directory in Self.searchDirectories() {
            guard let items = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { continue }
            for url in items where url.pathExtension == "app" {
                guard let app = Self.readApp(at: url) else { continue }
                found[app.bundleIdentifier] = app
            }
        }
        for bundleID in ApprovedAppDefaults.builtInBundleIDs {
            if found[bundleID] == nil, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
               let app = Self.readApp(at: url) {
                found[app.bundleIdentifier] = app
            }
        }
        return Array(found.values)
    }

    static func readApp(at url: URL) -> InstalledApp? {
        guard url.pathExtension == "app", let bundle = Bundle(url: url), let bundleID = bundle.bundleIdentifier else {
            return nil
        }
        let display = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        let aliases = AppAliasRegistry.aliases(displayName: display, bundleIdentifier: bundleID)
        return InstalledApp(
            displayName: display,
            bundleIdentifier: bundleID,
            bundlePath: url.path,
            aliases: aliases
        )
    }

    private static func searchDirectories() -> [URL] {
        var directories = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications/Utilities", isDirectory: true),
            URL(fileURLWithPath: "/System/Library/CoreServices", isDirectory: true),
        ]
        directories.append(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true))
        return directories
    }
}
