//
//  CredentialStore.swift
//  Streamnotify
//
//  The Twitch sign-in lives in the Keychain, never in preferences
//  (GoodCitizen, "Secrets go in the Keychain").
//

import Foundation
import Security

enum CredentialStore {
    /// Named after the droplet id so it never meets another droplet's item.
    static let service = "droplet.streamnotify"

    /// Version 1.x kept app keys here (Twitch and Kick). The droplet no
    /// longer uses them, so they leave the Keychain.
    static func removeLegacyKeys() {
        for account in ["twitch.clientID", "twitch.clientSecret", "kick.clientID", "kick.clientSecret"] {
            delete(account)
        }
    }

    // MARK: Twitch account

    static func twitchSession() -> TwitchSession? {
        guard let text = read("twitch.session") else { return nil }
        return try? JSONDecoder().decode(TwitchSession.self, from: Data(text.utf8))
    }

    @discardableResult
    static func saveTwitchSession(_ session: TwitchSession) -> Bool {
        guard let data = try? JSONEncoder().encode(session) else { return false }
        return save(String(decoding: data, as: UTF8.self), for: "twitch.session")
    }

    static func removeTwitchSession() {
        delete("twitch.session")
    }

    // MARK: Keychain

    private static func save(_ value: String, for account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = Data(value.utf8)
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    private static func read(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    private static func delete(_ account: String) {
        SecItemDelete([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ] as CFDictionary)
    }
}
