import Foundation
import Security
import SmokeOSCore

enum KeychainTokenStoreError: Error {
    case unexpectedStatus(OSStatus)
    case invalidData
}

/// Stores the Slack user credential in the macOS login Keychain.
final class KeychainTokenStore: TokenStore, @unchecked Sendable {
    private let service: String
    private let account: String

    init(service: String = SmokeConfig.keychainService, account: String = SmokeConfig.keychainAccount) {
        self.service = service
        self.account = account
    }

    func load() throws -> SlackCredential? {
        guard let data = try loadData() else { return nil }
        return try JSONDecoder().decode(SlackCredential.self, from: data)
    }

    func loadData() throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw KeychainTokenStoreError.unexpectedStatus(status)
        }
        guard let data = item as? Data else {
            throw KeychainTokenStoreError.invalidData
        }
        return data
    }

    func save(_ credential: SlackCredential) throws {
        try saveData(JSONEncoder().encode(credential))
    }

    func saveData(_ data: Data) throws {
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
            let status = SecItemAdd(add as CFDictionary, nil)
            guard status == errSecSuccess else {
                throw KeychainTokenStoreError.unexpectedStatus(status)
            }
            return
        }
        guard update == errSecSuccess else {
            throw KeychainTokenStoreError.unexpectedStatus(update)
        }
    }

    func delete() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound {
            throw KeychainTokenStoreError.unexpectedStatus(status)
        }
    }
}
