//
//  StreamClient.swift
//  Streamnotify
//
//  Asks Twitch (Helix) and Kick (public API v1) which of the user's
//  streamers are live. Both need an app access token from the
//  client-credentials grant, so the user registers a free developer app on
//  each platform and enters its client ID and secret in Settings.
//

import Foundation
import SwiftUI

/// The two platforms the droplet watches.
enum StreamPlatform: String, Codable, CaseIterable, Sendable, Identifiable {
    case twitch
    case kick

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .twitch: "Twitch"
        case .kick: "Kick"
        }
    }

    /// The page a click on a notification opens.
    func channelURL(for login: String) -> URL? {
        switch self {
        case .twitch: URL(string: "https://www.twitch.tv/\(login)")
        case .kick: URL(string: "https://kick.com/\(login)")
        }
    }

    /// The platform's own colour: Twitch purple, Kick green.
    var brandColor: Color {
        switch self {
        case .twitch: Color(red: 0x91 / 255, green: 0x46 / 255, blue: 0xFF / 255)
        case .kick: Color(red: 0x53 / 255, green: 0xFC / 255, blue: 0x18 / 255)
        }
    }

    /// The colour of a glyph drawn on `brandColor`.
    var onBrandColor: Color {
        switch self {
        case .twitch: .white
        case .kick: .black
        }
    }

    /// Where the user creates the developer app.
    var developerConsoleURL: URL {
        switch self {
        case .twitch: URL(string: "https://dev.twitch.tv/console/apps")!
        case .kick: URL(string: "https://kick.com/settings/developer")!
        }
    }

    /// Login names on both platforms are lowercase letters, digits, `_` and `-`.
    static func normalize(_ input: String) -> String? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // Accept a pasted channel link too.
        for prefix in ["https://", "http://", "www.", "m.", "twitch.tv/", "kick.com/", "@"] where text.hasPrefix(prefix) {
            text.removeFirst(prefix.count)
        }
        for prefix in ["twitch.tv/", "kick.com/"] where text.hasPrefix(prefix) {
            text.removeFirst(prefix.count)
        }
        if let slash = text.firstIndex(where: { $0 == "/" || $0 == "?" }) {
            text = String(text[..<slash])
        }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789_-")
        guard !text.isEmpty, text.count <= 25,
              text.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return text
    }
}

/// One streamer the user follows.
struct Streamer: Codable, Hashable, Identifiable, Sendable {
    var platform: StreamPlatform
    var login: String

    var id: String { "\(platform.rawValue):\(login)" }
}

/// A stream that is on air right now.
struct LiveStream: Equatable, Identifiable, Sendable {
    var streamer: Streamer
    var displayName: String
    var title: String
    var category: String?
    var startedAt: Date?
    var viewerCount: Int?

    var id: String { streamer.id }
    var url: URL? { streamer.platform.channelURL(for: streamer.login) }
}

/// A developer app's client ID and secret.
struct ClientCredentials: Equatable, Sendable {
    var clientID: String
    var clientSecret: String

    var isComplete: Bool {
        !clientID.trimmingCharacters(in: .whitespaces).isEmpty
            && !clientSecret.trimmingCharacters(in: .whitespaces).isEmpty
    }
}

enum StreamClientError: LocalizedError, Equatable {
    case missingCredentials
    case badCredentials
    case http(Int)
    case unreadable

    var errorDescription: String? {
        switch self {
        case .missingCredentials: String(dropletLocalized: "Client ID and secret are missing.")
        case .badCredentials: String(dropletLocalized: "Client ID or secret was rejected.")
        case .http(let code): String(format: String(dropletLocalized: "The server answered with error %lld."), code)
        case .unreadable: String(dropletLocalized: "The server's answer could not be read.")
        }
    }
}

/// Talks to both APIs off the main actor and keeps each app token until it
/// expires or is rejected.
actor StreamClient {
    private struct Token {
        var value: String
        var expires: Date
        var credentials: ClientCredentials
    }

    private var tokens: [StreamPlatform: Token] = [:]
    private let session: URLSession

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration)
    }

    func forgetToken(for platform: StreamPlatform) {
        tokens[platform] = nil
    }

    /// Fetches an app token, which proves the client ID and secret work.
    func verify(_ platform: StreamPlatform, credentials: ClientCredentials) async throws {
        guard credentials.isComplete else { throw StreamClientError.missingCredentials }
        _ = try await token(for: platform, credentials: credentials)
    }

    /// The live streams among `logins` on `platform`.
    func liveStreams(on platform: StreamPlatform, logins: [String], credentials: ClientCredentials?) async throws -> [LiveStream] {
        guard !logins.isEmpty else { return [] }
        guard let credentials, credentials.isComplete else { throw StreamClientError.missingCredentials }
        do {
            return try await fetch(platform, logins: logins, credentials: credentials)
        } catch StreamClientError.http(401) {
            // The token was revoked or expired early: get a new one, once.
            tokens[platform] = nil
            do {
                return try await fetch(platform, logins: logins, credentials: credentials)
            } catch StreamClientError.http(401) {
                throw StreamClientError.badCredentials
            }
        }
    }

    private func fetch(_ platform: StreamPlatform, logins: [String], credentials: ClientCredentials) async throws -> [LiveStream] {
        let token = try await token(for: platform, credentials: credentials)
        switch platform {
        case .twitch:
            var result: [LiveStream] = []
            for chunk in logins.chunked(into: 100) {
                result += try await twitchStreams(chunk, token: token, clientID: credentials.clientID)
            }
            return result
        case .kick:
            var result: [LiveStream] = []
            for chunk in logins.chunked(into: 50) {
                result += try await kickChannels(chunk, token: token)
            }
            return result
        }
    }

    // MARK: Tokens

    private func token(for platform: StreamPlatform, credentials: ClientCredentials) async throws -> String {
        if let token = tokens[platform], token.credentials == credentials, token.expires > .now.addingTimeInterval(60) {
            return token.value
        }
        let url: URL = switch platform {
        case .twitch: URL(string: "https://id.twitch.tv/oauth2/token")!
        case .kick: URL(string: "https://id.kick.com/oauth/token")!
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = [
            URLQueryItem(name: "grant_type", value: "client_credentials"),
            URLQueryItem(name: "client_id", value: credentials.clientID.trimmingCharacters(in: .whitespacesAndNewlines)),
            URLQueryItem(name: "client_secret", value: credentials.clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)),
        ]
        request.httpBody = Data((form.percentEncodedQuery ?? "").utf8)

        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if (400..<500).contains(status) { throw StreamClientError.badCredentials }
        guard status == 200 else { throw StreamClientError.http(status) }

        struct TokenResponse: Decodable {
            let access_token: String
            let expires_in: Double?
        }
        guard let decoded = try? JSONDecoder().decode(TokenResponse.self, from: data) else {
            throw StreamClientError.unreadable
        }
        // Kick does not document the lifetime; assume an hour when it is missing.
        let lifetime = decoded.expires_in ?? 3600
        tokens[platform] = Token(value: decoded.access_token, expires: .now.addingTimeInterval(lifetime), credentials: credentials)
        return decoded.access_token
    }

    // MARK: Twitch

    private func twitchStreams(_ logins: [String], token: String, clientID: String) async throws -> [LiveStream] {
        var components = URLComponents(string: "https://api.twitch.tv/helix/streams")!
        components.queryItems = logins.map { URLQueryItem(name: "user_login", value: $0) }
            + [URLQueryItem(name: "type", value: "live"), URLQueryItem(name: "first", value: "100")]
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(clientID.trimmingCharacters(in: .whitespaces), forHTTPHeaderField: "Client-Id")

        struct Response: Decodable {
            struct Stream: Decodable {
                let user_login: String
                let user_name: String?
                let game_name: String?
                let title: String?
                let type: String?
                let viewer_count: Int?
                let started_at: String?
            }
            let data: [Stream]
        }
        let response: Response = try await get(request)
        return response.data
            .filter { ($0.type ?? "live") == "live" }
            .map { stream in
                LiveStream(
                    streamer: Streamer(platform: .twitch, login: stream.user_login.lowercased()),
                    displayName: stream.user_name?.nonEmpty ?? stream.user_login,
                    title: stream.title?.nonEmpty ?? "",
                    category: stream.game_name?.nonEmpty,
                    startedAt: stream.started_at.flatMap(Self.parseDate),
                    viewerCount: stream.viewer_count
                )
            }
    }

    // MARK: Kick

    private func kickChannels(_ slugs: [String], token: String) async throws -> [LiveStream] {
        var components = URLComponents(string: "https://api.kick.com/public/v1/channels")!
        components.queryItems = slugs.map { URLQueryItem(name: "slug", value: $0) }
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        struct Response: Decodable {
            struct Channel: Decodable {
                struct Category: Decodable { let name: String? }
                struct Stream: Decodable {
                    let is_live: Bool?
                    let start_time: String?
                    let viewer_count: Int?
                }
                let slug: String
                let stream_title: String?
                let category: Category?
                let stream: Stream?
            }
            let data: [Channel]
        }
        let response: Response = try await get(request)
        return response.data
            .filter { $0.stream?.is_live == true }
            .map { channel in
                LiveStream(
                    streamer: Streamer(platform: .kick, login: channel.slug.lowercased()),
                    displayName: channel.slug,
                    title: channel.stream_title?.nonEmpty ?? "",
                    category: channel.category?.name?.nonEmpty,
                    startedAt: channel.stream?.start_time.flatMap(Self.parseDate),
                    viewerCount: channel.stream?.viewer_count
                )
            }
    }

    // MARK: Plumbing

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

    private static func parseDate(_ text: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return ISO8601DateFormatter().date(from: text) ?? withFraction.date(from: text)
    }
}

private extension String {
    var nonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

private extension Array {
    func chunked(into size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}
