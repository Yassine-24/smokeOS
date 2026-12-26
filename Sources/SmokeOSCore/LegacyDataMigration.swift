import Foundation
#if os(macOS)
import Security
#endif

/// One-time moves from the pre-smokeOS rebrand storage locations.
public enum LegacyDataMigration: Sendable {
    public static let legacyApplicationSupportFolderName = "SmokeBridge"
    public static let legacyKeychainService = "app.smokeos.SmokeBridge.slack"
    public static let legacyBundleIdentifier = "app.smokeos.SmokeBridge"
    public static let legacyIPCFallbackDirectoryPrefix = "smokebridge-"

    public static func migrateIfNeeded(fileManager: FileManager = .default) {
        migrateApplicationSupport(fileManager: fileManager)
        #if os(macOS)
        migrateKeychainCredential()
        #endif
    }

    public static func migrateApplicationSupport(
        fileManager: FileManager = .default,
        applicationSupportBase: URL? = nil
    ) {
        let base = applicationSupportBase
            ?? fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let legacy = base.appendingPathComponent(legacyApplicationSupportFolderName, isDirectory: true)
        let modern = base.appendingPathComponent(SmokeConfig.applicationSupportFolderName, isDirectory: true)
        guard fileManager.fileExists(atPath: legacy.path) else { return }

        if !fileManager.fileExists(atPath: modern.path) {
            try? fileManager.createDirectory(at: base, withIntermediateDirectories: true)
            try? fileManager.moveItem(at: legacy, to: modern)
            return
        }

        guard let legacyItems = try? fileManager.contentsOfDirectory(at: legacy, includingPropertiesForKeys: nil) else {
            return
        }
        try? fileManager.createDirectory(at: modern, withIntermediateDirectories: true)
        for item in legacyItems {
            let destination = modern.appendingPathComponent(item.lastPathComponent)
            if fileManager.fileExists(atPath: destination.path) { continue }
            try? fileManager.moveItem(at: item, to: destination)
        }
    }

    #if os(macOS)
    public static func migrateKeychainCredential() {
        let legacy = LegacyKeychainMigration(service: legacyKeychainService, account: SmokeConfig.keychainAccount)
        let modern = LegacyKeychainMigration(service: SmokeConfig.keychainService, account: SmokeConfig.keychainAccount)
        guard let credential = try? legacy.load(), (try? modern.load()) == nil else { return }
        try? modern.save(credential)
    }
    #endif
}

#if os(macOS)
private struct LegacyKeychainMigration {
    let service: String
    let account: String

    func load() throws -> SlackCredential? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return try JSONDecoder().decode(SlackCredential.self, from: data)
    }

    func save(_ credential: SlackCredential) throws {
        let data = try JSONEncoder().encode(credential)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let update = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if update == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { return }
            return
        }
    }
}
#endif