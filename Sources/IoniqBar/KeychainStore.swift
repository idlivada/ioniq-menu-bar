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

/// Bluelink credentials live in a single generic-password item (JSON body)
/// so the app touches the Keychain once per load and macOS asks for access
/// once, not three times. Earlier builds stored one item per field; those
/// are read and folded into the single item on first load.
enum KeychainStore {
    static let service = "com.pawandeshpande.ioniqbar"
    static let account = "credentials"

    private struct Payload: Codable {
        var username: String
        var password: String
        var pin: String
    }

    static func loadCredentials() -> BluelinkCredentials? {
        if let data = readData(account: account),
           let payload = try? JSONDecoder().decode(Payload.self, from: data) {
            return credentials(from: payload)
        }
        return migrateLegacyItems()
    }

    /// The saved username only, for pre-filling the sign-in form.
    static var savedUsername: String? { loadCredentials()?.username }

    static func save(_ credentials: BluelinkCredentials) throws {
        let payload = Payload(username: credentials.username, password: credentials.password, pin: credentials.pin)
        let data = try JSONEncoder().encode(payload)
        try write(data, account: account, label: "Ioniq Bar – Bluelink credentials")
        LegacyAccount.allCases.forEach { delete(account: $0.rawValue) }
    }

    static func clearCredentials() {
        delete(account: account)
        LegacyAccount.allCases.forEach { delete(account: $0.rawValue) }
    }

    // MARK: - Legacy (one item per field)

    private enum LegacyAccount: String, CaseIterable {
        case username, password, pin
    }

    private static func migrateLegacyItems() -> BluelinkCredentials? {
        func readString(_ legacy: LegacyAccount) -> String? {
            readData(account: legacy.rawValue).flatMap { String(data: $0, encoding: .utf8) }
        }
        guard let username = readString(.username), let password = readString(.password), let pin = readString(.pin) else {
            return nil
        }
        let credentials = BluelinkCredentials(username: username, password: password, pin: pin)
        // Best effort: if the write fails the legacy items stay and we try again next launch.
        try? save(credentials)
        return self.credentials(from: Payload(username: username, password: password, pin: pin))
    }

    // MARK: - Primitives

    private static func credentials(from payload: Payload) -> BluelinkCredentials? {
        guard !payload.username.isEmpty, !payload.password.isEmpty, !payload.pin.isEmpty else { return nil }
        return BluelinkCredentials(username: payload.username, password: payload.password, pin: payload.pin)
    }

    private static func readData(account: String) -> Data? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return nil }
        return result as? Data
    }

    private static func write(_ data: Data, account: String, label: String) throws {
        let query = baseQuery(account: account)
        let update: [String: Any] = [kSecValueData as String: data]
        var status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var insert = query
            insert[kSecValueData as String] = data
            insert[kSecAttrLabel as String] = label
            status = SecItemAdd(insert as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    private static func delete(account: String) {
        SecItemDelete(baseQuery(account: account) as CFDictionary)
    }

    private static func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}
