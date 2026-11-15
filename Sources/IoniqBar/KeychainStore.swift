import Foundation
import IoniqCore
import Security

struct KeychainError: LocalizedError {
    let status: OSStatus
    var errorDescription: String? {
        let message = SecCopyErrorMessageString(status, nil) as String? ?? "OSStatus \(status)"
        return "Keychain error: \(message)"
    }
}

/// Generic-password items under one service; one item per field.
enum KeychainStore {
    static let service = "com.pawandeshpande.ioniqbar"

    enum Account: String, CaseIterable {
        case username
        case password
        case pin
    }

    static func read(_ account: Account) -> String? {
        var query = baseQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ value: String, for account: Account) throws {
        let data = Data(value.utf8)
        let query = baseQuery(account)
        let update: [String: Any] = [kSecValueData as String: data]
        var status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var insert = query
            insert[kSecValueData as String] = data
            insert[kSecAttrLabel as String] = "Ioniq Bar – Bluelink \(account.rawValue)"
            status = SecItemAdd(insert as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    static func delete(_ account: Account) {
        SecItemDelete(baseQuery(account) as CFDictionary)
    }

    static func loadCredentials() -> BluelinkCredentials? {
        guard let username = read(.username), !username.isEmpty,
              let password = read(.password), !password.isEmpty,
              let pin = read(.pin), !pin.isEmpty else { return nil }
        return BluelinkCredentials(username: username, password: password, pin: pin)
    }

    static func save(_ credentials: BluelinkCredentials) throws {
        try write(credentials.username, for: .username)
        try write(credentials.password, for: .password)
        try write(credentials.pin, for: .pin)
    }

    static func clearCredentials() {
        Account.allCases.forEach(delete)
    }

    private static func baseQuery(_ account: Account) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account.rawValue,
        ]
    }
}
