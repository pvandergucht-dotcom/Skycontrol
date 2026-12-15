import Foundation
import Security

/// Generic-password Keychain storage for API keys and passwords (openAIP key,
/// autorouter password). Values never touch the settings JSON.
nonisolated final class KeychainService: Sendable {
    /// Well-known accounts used by SkyControl.
    nonisolated enum Account {
        static let openAIPAPIKey = "openaip.apikey"
        static let autorouterPassword = "autorouter.password"
    }

    /// Keychain errors.
    nonisolated enum KeychainError: Error, LocalizedError {
        case unexpectedStatus(OSStatus)
        case invalidData

        var errorDescription: String? {
            switch self {
            case .unexpectedStatus(let status):
                let message = SecCopyErrorMessageString(status, nil) as String?
                return message ?? "Keychain error \(status)"
            case .invalidData:
                return "The Keychain item could not be decoded."
            }
        }
    }

    /// `kSecAttrService` of every item.
    let service: String

    init(service: String = "be.skycontrol.efb") {
        self.service = service
    }

    // MARK: Data

    /// The stored data for `account`, or nil when there is none.
    func data(for account: String) throws -> Data? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data else { throw KeychainError.invalidData }
            return data
        case errSecItemNotFound:
            return nil
        default:
            throw KeychainError.unexpectedStatus(status)
        }
    }

    /// Stores (adds or replaces) data for `account`.
    func set(_ data: Data, for account: String) throws {
        let query = baseQuery(account: account)
        let attributes: [String: Any] = [kSecValueData as String: data]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        switch updateStatus {
        case errSecSuccess:
            return
        case errSecItemNotFound:
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(add as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw KeychainError.unexpectedStatus(addStatus) }
        default:
            throw KeychainError.unexpectedStatus(updateStatus)
        }
    }

    /// Deletes the item for `account` (no error when absent).
    func delete(_ account: String) throws {
        let status = SecItemDelete(baseQuery(account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }

    // MARK: Strings

    /// The stored UTF-8 string for `account`, or nil.
    func string(for account: String) -> String? {
        guard let stored = try? self.data(for: account) else { return nil }
        return String(data: stored, encoding: .utf8)
    }

    /// Stores a string; an empty or nil value deletes the item.
    func setString(_ value: String?, for account: String) throws {
        guard let value, !value.isEmpty else {
            try delete(account)
            return
        }
        try set(Data(value.utf8), for: account)
    }

    /// Whether an item exists for `account`.
    func contains(_ account: String) -> Bool {
        (try? self.data(for: account)) != nil
    }

    private func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}
