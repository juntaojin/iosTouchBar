import Foundation
import Security

/// 每台电脑的配对码存在钥匙串里
struct KeychainStore: CodeStore {
    private func query(_ computer: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "pairing-code", kSecAttrAccount: computer]
    }

    func code(for computer: String) -> String? {
        var q = query(computer)
        q[kSecReturnData] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(decoding: d, as: UTF8.self)
    }

    func save(_ code: String?, for computer: String) {
        SecItemDelete(query(computer) as CFDictionary)
        guard let code else { return }
        var q = query(computer)
        q[kSecValueData] = Data(code.utf8)
        q[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
}
