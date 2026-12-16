//
//  StreamClient.swift
//  Streamnotify
//
//  The user signs in to Twitch with a device code (no secret, the droplet's
//  own public client ID), then Helix lists every channel they follow and
//  which of them are live.
//

import Foundation
import SwiftUI

/// Twitch's look and links.
enum Twitch {
    /// Twitch purple.
    static let purple = Color(red: 0x91 / 255, green: 0x46 / 255, blue: 0xFF / 255)

    static func channelURL(for login: String) -> URL? {
        URL(string: "https://www.twitch.tv/\(login)")
    }

    /// A login name, or the channel of a pasted or dropped twitch.tv link.
    /// Logins are lowercase letters, digits and `_`.
    static func login(from input: String) -> String? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for prefix in ["https://", "http://", "www.", "m.", "twitch.tv/", "@"] where text.hasPrefix(prefix) {
            text.removeFirst(prefix.count)
        }
        if text.hasPrefix("twitch.tv/") { text.removeFirst("twitch.tv/".count) }
        if let end = text.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) {
            text = String(text[..<end])
        }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789_")
        guard !text.isEmpty, text.count <= 25, text.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return text
    }
}

/// A channel the user follows, with what the list draws.
struct Channel: Codable, Hashable, Identifiable, Sendable {
    var login: String
    var displayName: String
    var avatarURL: URL?

    var id: String { login }
    var url: URL? { Twitch.channelURL(for: login) }
}

/// A stream that is on air right now.
struct LiveStream: Equatable, Identifiable, Sendable {
    var login: String
    var displayName: String
    var title: String
    var category: String?
    var startedAt: Date?
    var viewerCount: Int?

    var id: String { login }
    var url: URL? { Twitch.channelURL(for: login) }
}

/// The signed-in Twitch account and its tokens. Kept in the Keychain.
struct TwitchSession: Codable, Equatable, Sendable {
    var accessToken: String
    var refreshToken: String?
    var expires: Date
    var userID: String
    var login: String
    var displayName: String
    var avatarURL: URL?
}

/// What the user types on twitch.tv/activate.
struct DeviceCode: Equatable, Sendable {
    var deviceCode: String
    var userCode: String
    var verificationURL: URL
    var interval: Int
    var expires: Date
}

/// One Twitch check: who is live, and, when asked, everyone followed.
struct TwitchSnapshot: Sendable {
    var session: TwitchSession
    var follows: [Channel]?
    var live: [LiveStream]
}

enum StreamClientError: LocalizedError, Equatable {
    case signedOut
    case signInExpired
    case signInDenied
    case http(Int)
    case unreadable

    var errorDescription: String? {
        switch self {
        case .signedOut: String(dropletLocalized: "Twitch signed you out. Connect again.")
        case .signInExpired: String(dropletLocalized: "The code expired. Start again.")
        case .signInDenied: String(dropletLocalized: "The sign-in was declined on Twitch.")
        case .http(let code): String(format: String(dropletLocalized: "The server answered with error %lld."), code)
        case .unreadable: String(dropletLocalized: "The server's answer could not be read.")
        }
    }
}

/// Talks to Twitch off the main actor.
actor StreamClient {
    /// The droplet's own public Twitch app. A public client has no secret,
    /// so this ID is not one either.
    static let twitchClientID = "c0dm057frejyu7tnlo98t27qyd2odt"
    private static let twitchScopes = "user:read:follows"

    private let session: URLSession

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration)
    }

    // MARK: Twitch sign-in (device code)

    func startTwitchSignIn() async throws -> DeviceCode {
        struct Response: Decodable {
            let device_code: String
            let user_code: String
            let verification_uri: String
            let interval: Int?
            let expires_in: Double?
        }
        let data = try await postForm("https://id.twitch.tv/oauth2/device", [
            "client_id": Self.twitchClientID,
            "scopes": Self.twitchScopes,
        ])
        guard let response = try? JSONDecoder().decode(Response.self, from: data.body), data.status == 200 else {
            throw StreamClientError.http(data.status)
        }
        return DeviceCode(
            deviceCode: response.device_code,
            userCode: response.user_code,
            verificationURL: URL(string: response.verification_uri) ?? URL(string: "https://www.twitch.tv/activate")!,
            interval: max(response.interval ?? 5, 2),
            expires: .now.addingTimeInterval(response.expires_in ?? 1800)
        )
    }

    /// The session once the user confirmed on Twitch, nil while still waiting.
    func pollTwitchSignIn(_ code: DeviceCode) async throws -> TwitchSession? {
        let data = try await postForm("https://id.twitch.tv/oauth2/token", [
            "client_id": Self.twitchClientID,
            "scopes": Self.twitchScopes,
            "device_code": code.deviceCode,
            "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
        ])
        if data.status == 200 {
            let tokens = try decodeTokens(data.body)
            return try await makeSession(tokens)
        }
        let message = (String(data: data.body, encoding: .utf8) ?? "").lowercased()
        if message.contains("authorization_pending") || message.contains("slow_down") { return nil }
        if message.contains("denied") { throw StreamClientError.signInDenied }
        if message.contains("expired") || message.contains("invalid device code") { throw StreamClientError.signInExpired }
        throw StreamClientError.http(data.status)
    }

    // MARK: Twitch data

    /// Who of the followed channels is live, and everyone followed when
    /// `includeFollows` is set. Refreshes the token when it ran out.
    func twitchSnapshot(_ current: TwitchSession, includeFollows: Bool) async throws -> TwitchSnapshot {
        var session = current
        if session.expires < .now.addingTimeInterval(120) {
            session = try await refresh(session)
        }
        do {
            return try await snapshot(session, includeFollows: includeFollows)
        } catch StreamClientError.http(401) {
            session = try await refresh(session)
            return try await snapshot(session, includeFollows: includeFollows)
        }
    }

    private func snapshot(_ session: TwitchSession, includeFollows: Bool) async throws -> TwitchSnapshot {
        var live: [LiveStream] = []
        var cursor: String?
        repeat {
            var items = [URLQueryItem(name: "user_id", value: session.userID), URLQueryItem(name: "first", value: "100")]
            if let cursor { items.append(URLQueryItem(name: "after", value: cursor)) }
            let page: TwitchPage<TwitchStream> = try await helix("streams/followed", items, session)
            live += page.data.map(\.liveStream)
            cursor = page.pagination?.cursor
        } while cursor != nil && live.count < 1000

        var follows: [Channel]?
        if includeFollows {
            var found: [TwitchFollow] = []
            cursor = nil
            repeat {
                var items = [URLQueryItem(name: "user_id", value: session.userID), URLQueryItem(name: "first", value: "100")]
                if let cursor { items.append(URLQueryItem(name: "after", value: cursor)) }
                let page: TwitchPage<TwitchFollow> = try await helix("channels/followed", items, session)
                found += page.data
                cursor = page.pagination?.cursor
            } while cursor != nil && found.count < 2000

            let users = try await twitchUsers(ids: found.map(\.broadcaster_id), session)
            follows = found.map { follow in
                let user = users[follow.broadcaster_id]
                return Channel(
                    login: follow.broadcaster_login.lowercased(),
                    displayName: user?.display_name.nonEmpty ?? follow.broadcaster_name,
                    avatarURL: user.flatMap { URL(string: $0.profile_image_url) }
                )
            }
        }
        return TwitchSnapshot(session: session, follows: follows, live: live)
    }

    private func twitchUsers(ids: [String], _ session: TwitchSession) async throws -> [String: TwitchUser] {
        var result: [String: TwitchUser] = [:]
        for chunk in ids.chunked(into: 100) where !chunk.isEmpty {
            let page: TwitchPage<TwitchUser> = try await helix("users", chunk.map { URLQueryItem(name: "id", value: $0) }, session)
            for user in page.data { result[user.id] = user }
        }
        return result
    }

    private func refresh(_ session: TwitchSession) async throws -> TwitchSession {
        guard let refreshToken = session.refreshToken else { throw StreamClientError.signedOut }
        let data = try await postForm("https://id.twitch.tv/oauth2/token", [
            "client_id": Self.twitchClientID,
            "grant_type": "refresh_token",
            "refresh_token": refreshToken,
        ])
        if (400..<500).contains(data.status) { throw StreamClientError.signedOut }
        guard data.status == 200 else { throw StreamClientError.http(data.status) }
        let tokens = try decodeTokens(data.body)
        var next = session
        next.accessToken = tokens.access_token
        next.refreshToken = tokens.refresh_token ?? session.refreshToken
        next.expires = .now.addingTimeInterval(tokens.expires_in ?? 3600)
        return next
    }

    private struct Tokens: Decodable {
        let access_token: String
        let refresh_token: String?
        let expires_in: Double?
    }

    private func decodeTokens(_ data: Data) throws -> Tokens {
        guard let tokens = try? JSONDecoder().decode(Tokens.self, from: data) else { throw StreamClientError.unreadable }
        return tokens
    }

    private func makeSession(_ tokens: Tokens) async throws -> TwitchSession {
        var request = URLRequest(url: URL(string: "https://id.twitch.tv/oauth2/validate")!)
        request.setValue("OAuth \(tokens.access_token)", forHTTPHeaderField: "Authorization")
        struct Validation: Decodable { let user_id: String; let login: String }
        let validation: Validation = try await get(request)
        var session = TwitchSession(
            accessToken: tokens.access_token,
            refreshToken: tokens.refresh_token,
            expires: .now.addingTimeInterval(tokens.expires_in ?? 3600),
            userID: validation.user_id,
            login: validation.login,
            displayName: validation.login,
            avatarURL: nil
        )
        if let me = try? await twitchUsers(ids: [validation.user_id], session)[validation.user_id] {
            session.displayName = me.display_name.nonEmpty ?? validation.login
            session.avatarURL = URL(string: me.profile_image_url)
        }
        return session
    }

    private func helix<T: Decodable>(_ path: String, _ items: [URLQueryItem], _ session: TwitchSession) async throws -> T {
        var components = URLComponents(string: "https://api.twitch.tv/helix/\(path)")!
        components.queryItems = items
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(Self.twitchClientID, forHTTPHeaderField: "Client-Id")
        return try await get(request)
    }

    private struct TwitchPage<Item: Decodable>: Decodable {
        struct Pagination: Decodable { let cursor: String? }
        let data: [Item]
        let pagination: Pagination?
    }

    private struct TwitchFollow: Decodable {
        let broadcaster_id: String
        let broadcaster_login: String
        let broadcaster_name: String
    }

    private struct TwitchUser: Decodable {
        let id: String
        let login: String
        let display_name: String
        let profile_image_url: String
    }

    private struct TwitchStream: Decodable {
        let user_login: String
        let user_name: String?
        let game_name: String?
        let title: String?
        let viewer_count: Int?
        let started_at: String?

        var liveStream: LiveStream {
            LiveStream(
                login: user_login.lowercased(),
                displayName: user_name?.nonEmpty ?? user_login,
                title: title?.nonEmpty ?? "",
                category: game_name?.nonEmpty,
                startedAt: started_at.flatMap(StreamClient.parseDate),
                viewerCount: viewer_count
            )
        }
    }

    // MARK: Plumbing

    private func postForm(_ url: String, _ fields: [String: String]) async throws -> (status: Int, body: Data) {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        request.httpBody = Data(fields
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0.value)" }
            .joined(separator: "&")
            .utf8)
        let (data, response) = try await session.data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }

    private func get<T: Decodable>(_ request: URLRequest) async throws -> T {
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw StreamClientError.http(status) }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw StreamClientError.unreadable
        }
    }

    nonisolated static func parseDate(_ text: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return ISO8601DateFormatter().date(from: text) ?? withFraction.date(from: text)
    }
}

extension String {
    var nonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

extension Array {
    func chunked(into size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}
