import Foundation
import Security

public enum Credentials {
    private static func lookup(_ provider: Provider) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "local.filebot.native.providers",
            kSecAttrAccount as String: provider.rawValue,
        ]
    }

    public static func key(_ provider: Provider) throws -> String {
        var query = lookup(provider)
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data, let key = String(data: data, encoding: .utf8),
            !key.isEmpty
        else {
            throw MediaError("Add a \(provider.rawValue) key in Settings or choose a keyless provider.")
        }
        return key
    }

    public static func save(_ key: String, for provider: Provider) throws {
        let query = lookup(provider)
        let value = [kSecValueData as String: Data(key.trimmed.utf8)]
        var status: OSStatus
        if key.trimmed.isEmpty {
            status = SecItemDelete(query as CFDictionary)
            if status == errSecItemNotFound { return }
        } else {
            status = SecItemUpdate(query as CFDictionary, value as CFDictionary)
            if status == errSecItemNotFound {
                status = SecItemAdd(query.merging(value) { _, new in new } as CFDictionary, nil)
            }
        }
        guard status == errSecSuccess else { throw MediaError("Keychain error \(status).") }
    }
}
