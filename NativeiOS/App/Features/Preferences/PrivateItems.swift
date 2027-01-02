// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Security

enum NativePreferenceError: LocalizedError {
    case reason(String)
    var errorDescription: String? { switch self { case .reason(let message): return message } }
}

enum PrivateItems {
    static let service = (Bundle.main.bundleIdentifier ?? "MonoDash") + ".preferences"
    static func query(_ key: String, service: String, group: String?) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                 kSecAttrService as String: service, kSecAttrAccount as String: key]
        if let group { q[kSecAttrAccessGroup as String] = group }; return q
    }
    static func read(_ key: String, service: String = service, group: String? = nil) throws -> Data? {
        var q = query(key, service: service, group: group)
        q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw NativePreferenceError.reason("钥匙串暂不可用（\(status)）") }
        return data
    }
    static func put(_ data: Data?, key: String, service: String = service, group: String? = nil) throws {
        let q = query(key, service: service, group: group)
        let status: OSStatus
        if let data {
            let fields: [String: Any] = [kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
            var result = SecItemUpdate(q as CFDictionary, fields as CFDictionary)
            if result == errSecItemNotFound { result = SecItemAdd(q.merging(fields) { _, v in v } as CFDictionary, nil) }
            status = result
        } else { status = SecItemDelete(q as CFDictionary) }
        guard status == errSecSuccess || (data == nil && status == errSecItemNotFound) else {
            throw NativePreferenceError.reason("无法保存到钥匙串（\(status)）")
        }
    }
}
