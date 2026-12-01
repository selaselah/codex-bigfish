import Foundation
import Security
import ProxyCore

/// The approval is privileged control data: do not keep it in a same-user
/// writable JSON file. Data-protection Keychain uses the signed helper's own
/// access group; CoFish receives no direct access to this item.
enum SecurePairingStore {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: Bundle.main.bundleIdentifier! + ".control-pairing",
         kSecAttrAccessGroup as String: Bundle.main.object(forInfoDictionaryKey: "CoFishPairingAccessGroup") as? String ?? "invalid.missing-signing-group",
         kSecAttrAccount as String: "CoFish",
         kSecUseDataProtectionKeychain as String: true]
    }
    static func load() throws -> ProcessIdentity? {
        var q = query; q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?; let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw failure(status) }
        return try JSONDecoder().decode(ProcessIdentity.self, from: data)
    }
    static func save(_ identity: ProcessIdentity) throws {
        let data = try JSONEncoder().encode(identity)
        let update = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw failure(update) }
        var q = query; q[kSecValueData as String] = data; q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(q as CFDictionary, nil)
        guard status == errSecSuccess else { throw failure(status) }
    }
    static func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw failure(status) }
    }
    private static func failure(_ status: OSStatus) -> Error {
        ProxyFailure.invalid("无法访问帮助程序的安全配对存储（\(status)）。请检查签名及 Keychain 权限。")
    }
}
