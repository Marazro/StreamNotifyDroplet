//
//  CredentialStore.swift
//  Streamnotify
//
//  Client IDs and secrets live in the Keychain, never in preferences
//  (GoodCitizen, "Secrets go in the Keychain").
//

import Foundation
import Security

enum CredentialStore {
    /// Named after the droplet id so it never meets another droplet's item.
    static let service = "droplet.streamnotify"

    static func credentials(for platform: StreamPlatform) -> ClientCredentials? {
        guard let id = read("\(platform.rawValue).clientID"),
              let secret = read("\(platform.rawValue).clientSecret") else { return nil }
        let credentials = ClientCredentials(clientID: id, clientSecret: secret)
        return credentials.isComplete ? credentials : nil
    }

    @discardableResult
    static func save(_ credentials: ClientCredentials, for platform: StreamPlatform) -> Bool {
        let id = credentials.clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = credentials.clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        return save(id, for: "\(platform.rawValue).clientID")
            && save(secret, for: "\(platform.rawValue).clientSecret")
    }

    static func remove(for platform: StreamPlatform) {
        delete("\(platform.rawValue).clientID")
        delete("\(platform.rawValue).clientSecret")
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
