import Foundation
import Security

/// Små hemmeligheter (Bridge-nøkkel, synk-nøkkel) lagres i iOS-nøkkelringen, bare på denne enheten.
/// Appen og widgetene deler nøkkelen via en felles nøkkelring-gruppe når signeringen tillater det.
/// Går det ikke (f.eks. gratis Apple-ID), brukes appens egen nøkkelring – da ber widgetene deg åpne appen.
enum Keychain {
    static var group: String? {
        guard let g = Bundle.main.object(forInfoDictionaryKey: "GlowKeychainGroup") as? String,
              g.contains("."), !g.hasPrefix(".") else { return nil }
        return g
    }

    private static func base(_ key: String, group: String?) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: "no.hildrehyn.glowstudio",
                                kSecAttrAccount as String: key]
        if let group { q[kSecAttrAccessGroup as String] = group }
        return q
    }

    static func set(_ data: Data?, for key: String) {
        for g in [group, nil] { SecItemDelete(base(key, group: g) as CFDictionary) }
        guard let data else { return }
        for g in [group, nil] {
            var add = base(key, group: g)
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            if SecItemAdd(add as CFDictionary, nil) == errSecSuccess { return }
        }
    }

    static func get(_ key: String) -> Data? {
        for g in [group, nil] {
            var q = base(key, group: g)
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var out: CFTypeRef?
            if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data { return d }
        }
        return nil
    }

    static func setCodable<T: Encodable>(_ value: T?, for key: String) {
        set(value.flatMap { try? JSONEncoder().encode($0) }, for: key)
    }

    static func codable<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        get(key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
}
