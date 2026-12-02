import Foundation
import Security

/// Маленькая обёртка над Keychain для хранения входа в аккаунт.
enum KeychainStore {
    private static let service = "CoupleApp"

    static func data(for key: String) -> Data? {
        var query = baseQuery(key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let found = result as? Data {
            return found
        }
        // Запасное хранилище (см. set): на Mac Keychain может не пускать приложение без платной подписи.
        return UserDefaults.standard.data(forKey: fallbackKey(key))
    }

    static func set(_ data: Data?, for key: String) {
        SecItemDelete(baseQuery(key) as CFDictionary)
        UserDefaults.standard.removeObject(forKey: fallbackKey(key))
        guard let data else { return }
        var query = baseQuery(key)
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(query as CFDictionary, nil)
        // Если Keychain не принял запись (так бывает в Mac-версии), токен входа иначе пропадал бы
        // при перезапуске и синхронизация молча останавливалась. Держим его в папке приложения.
        if status != errSecSuccess {
            UserDefaults.standard.set(data, forKey: fallbackKey(key))
        }
    }

    private static func fallbackKey(_ key: String) -> String { "keychain.fallback.\(key)" }

    private static func baseQuery(_ key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
    }
}
