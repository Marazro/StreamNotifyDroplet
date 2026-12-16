//
//  StreamnotifyDroplet.swift
//  Streamnotify
//
//  Lists every channel the user follows on Twitch (after a sign-in with a
//  code) and the Kick channels they added, live ones first. A bell on a
//  channel turns on a card in the notch the moment it goes live, with the
//  stream's title and category. A click opens the stream.
//

import Combine
import DroppyKit
import SwiftUI
import UniformTypeIdentifiers

/// The class Droppy's loader instantiates, named in the bundle's
/// `NSPrincipalClass`. Keep it empty: it runs before the host is ready.
@objc(StreamnotifyPrincipal)
public final class StreamnotifyPrincipal: NSObject, DropletPrincipal {
    public override init() { super.init() }

    @MainActor public func makeDroplet() -> AnyObject { StreamnotifyDroplet() }
}

/// Stream Notify.
@MainActor
public final class StreamnotifyDroplet: NSObject, ObservableObject, Droplet {
    /// Must equal `DroppyDropletID` in the bundle's Info.plist and `id` in
    /// droplet.json. The loader refuses the bundle if the three disagree.
    public nonisolated static let id: DropletID = "streamnotify"

    /// Sample channels instead of real ones, for the harness's screenshots.
    /// Only the harness target sets it; inside Droppy it stays false.
    public static var showsSampleStreams = false

    /// What one platform's last check said.
    enum PlatformStatus: Equatable {
        case notConfigured
        case idle
        case connected
        case ok(Date)
        case failed(String)
    }

    /// The Twitch sign-in while it runs.
    enum SignInState: Equatable {
        case starting
        case waiting(DeviceCode)
        case failed(String)
    }

    /// How a stream going live is announced.
    enum AlertStyle: String, CaseIterable, Identifiable {
        /// A card in the notch, in the platform's colour, with a Watch button.
        case colouredCard
        /// A row in Droppy's notification banner stack.
        case banner

        var id: String { rawValue }
    }

    /// Which way the notch list scrolls.
    enum ScrollDirection: String, CaseIterable, Identifiable {
        case vertical
        case horizontal

        var id: String { rawValue }
    }

    /// One line of the list: a channel, its stream when live, its bell.
    struct Row: Identifiable, Equatable {
        var channel: Channel
        var stream: LiveStream?
        var alertsOn: Bool
        var avatar: NSImage?

        var id: String { channel.id }
        var isLive: Bool { stream != nil }
    }

    private enum Keys {
        static let alertStyle = "alertStyle"
        static let legacyStreamers = "streamers"
        static let kickChannels = "kickChannels"
        static let twitchFollows = "twitchFollows"
        static let alerts = "alerts"
        static let interval = "checkIntervalMinutes"
        static let notifyAlreadyLive = "notifyAlreadyLive"
        static let scrollDirection = "scrollDirection"
    }

    /// How often the full follow list is fetched again (live state is
    /// fetched every check).
    private static let followsRefresh: TimeInterval = 30 * 60

    private var host: DropletHost?
    private let client = StreamClient()
    private var pollTask: Task<Void, Never>?
    private var signInTask: Task<Void, Never>?
    private var eventsSubscription: AnyCancellable?
    private var followsFetched: Date?

    /// Notification id to the page it opens.
    private var notificationURLs: [String: URL] = [:]
    /// Platforms that have answered once since activation. The first answer
    /// only learns who is already live, unless the user asked otherwise.
    private var platformsSeen: Set<StreamPlatform> = []

    // MARK: State the settings pane and the widget show

    @Published private(set) var twitchSession: TwitchSession?
    @Published private(set) var twitchFollows: [Channel] = [] { didSet { rebuildRows() } }
    @Published private(set) var kickChannels: [Channel] = [] { didSet { rebuildRows() } }
    @Published private(set) var alerts: Set<String> = [] { didSet { rebuildRows() } }
    @Published private(set) var live: [LiveStream] = [] { didSet { rebuildRows() } }
    @Published private(set) var status: [StreamPlatform: PlatformStatus] = [:]
    @Published private(set) var kickCredentials: ClientCredentials?
    @Published private(set) var signIn: SignInState?
    @Published private(set) var isChecking = false
    /// Profile pictures by channel id ("me" for the signed-in account),
    /// downloaded once and kept in the droplet's cache folder.
    @Published private(set) var avatars: [String: NSImage] = [:] { didSet { rebuildRows() } }
    /// The list, sorted once per change instead of on every redraw.
    @Published private(set) var rows: [Row] = []
    private var rowsFrozen = false
    private var avatarLoads: Set<String> = []

    @Published var checkIntervalMinutes: Double = 2 {
        didSet {
            guard oldValue != checkIntervalMinutes, host != nil else { return }
            host?.preferences.setValue(checkIntervalMinutes, forKey: Keys.interval)
            restartPolling(checkNow: false)
        }
    }

    @Published var scrollDirection: ScrollDirection = .vertical {
        didSet { host?.preferences.setValue(scrollDirection.rawValue, forKey: Keys.scrollDirection) }
    }

    @Published var alertStyle: AlertStyle = .colouredCard {
        didSet { host?.preferences.setValue(alertStyle.rawValue, forKey: Keys.alertStyle) }
    }

    @Published var notifyAlreadyLive = false {
        didSet {
            guard oldValue != notifyAlreadyLive, host != nil else { return }
            host?.preferences.setValue(notifyAlreadyLive, forKey: Keys.notifyAlreadyLive)
            // Turned on: announce the belled streams that are live right now
            // and were only noted quietly so far.
            if notifyAlreadyLive, !Self.showsSampleStreams {
                for stream in live where alerts.contains(stream.id) && notificationURLs[notificationID(for: stream.streamer)] == nil {
                    notify(stream)
                }
            }
        }
    }

    /// Every channel, live first (most viewers first), then the rest by name.
    private func rebuildRows() {
        guard !rowsFrozen else { return }
        let next = makeRows()
        if next != rows { rows = next }
    }

    private func makeRows() -> [Row] {
        let streams = Dictionary(live.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        let channels = (twitchFollows + kickChannels).filter { seen.insert($0.id).inserted }
        return channels
            .map { Row(channel: $0, stream: streams[$0.id], alertsOn: alerts.contains($0.id), avatar: avatars[$0.id]) }
            .sorted { a, b in
                switch (a.stream, b.stream) {
                case let (x?, y?): return (x.viewerCount ?? 0) > (y.viewerCount ?? 0)
                case (.some, nil): return true
                case (nil, .some): return false
                case (nil, nil):
                    return a.channel.displayName.localizedCaseInsensitiveCompare(b.channel.displayName) == .orderedAscending
                }
            }
    }

    var hasAnySource: Bool { twitchSession != nil || !kickChannels.isEmpty }

    // MARK: Lifecycle

    public func activate(host: DropletHost) throws {
        // Read everything before storing the host, so the didSets above do
        // not write the values straight back.
        rowsFrozen = true
        defer { rowsFrozen = false; rebuildRows() }
        scrollDirection = ScrollDirection(rawValue: host.preferences.value(forKey: Keys.scrollDirection, default: ScrollDirection.vertical.rawValue)) ?? .vertical
        checkIntervalMinutes = min(max(host.preferences.value(forKey: Keys.interval, default: 2.0), 1), 15)
        notifyAlreadyLive = host.preferences.value(forKey: Keys.notifyAlreadyLive, default: false)
        alertStyle = AlertStyle(rawValue: host.preferences.value(forKey: Keys.alertStyle, default: AlertStyle.colouredCard.rawValue)) ?? .colouredCard
        twitchFollows = host.preferences.value(forKey: Keys.twitchFollows, default: [Channel]())
        kickChannels = host.preferences.value(forKey: Keys.kickChannels, default: [Channel]())
        alerts = Set(host.preferences.value(forKey: Keys.alerts, default: [String]()))
        migrateLegacyStreamers(host)
        self.host = host
        if Self.showsSampleStreams {
            loadSampleStreams()
            return
        }
        twitchSession = CredentialStore.twitchSession()
        kickCredentials = CredentialStore.credentials(for: .kick)
        if twitchSession == nil { twitchFollows = [] }
        refreshStatusPlaceholders()
        loadAvatars()

        eventsSubscription = host.notifications.events.sink { [weak self] event in
            self?.handle(event)
        }
        restartPolling(checkNow: true)
        host.log.info("Stream Notify activated: \(twitchFollows.count) Twitch follows, \(kickChannels.count) Kick channels")
    }

    public func deactivate() {
        pollTask?.cancel()
        pollTask = nil
        signInTask?.cancel()
        signInTask = nil
        signIn = nil
        eventsSubscription = nil
        host?.notifications.withdrawAll()
        for id in notificationURLs.keys { host?.hud.dismiss(id: id) }
        notificationURLs = [:]
        platformsSeen = []
        followsFetched = nil
        live = []
        host = nil
    }

    /// Version 1.0 kept a hand-made list of channels. Kick ones move to the
    /// Kick list; every old channel keeps its alerts on.
    private func migrateLegacyStreamers(_ host: DropletHost) {
        let legacy = host.preferences.value(forKey: Keys.legacyStreamers, default: [Streamer]())
        guard !legacy.isEmpty else { return }
        for streamer in legacy {
            alerts.insert(streamer.id)
            if streamer.platform == .kick, !kickChannels.contains(where: { $0.login == streamer.login }) {
                kickChannels.append(Channel(platform: .kick, login: streamer.login, displayName: streamer.login))
            }
        }
        host.preferences.setValue([Streamer](), forKey: Keys.legacyStreamers)
        host.preferences.setValue(kickChannels, forKey: Keys.kickChannels)
        host.preferences.setValue(Array(alerts), forKey: Keys.alerts)
    }

    // MARK: Bells

    func setAlerts(_ on: Bool, for channel: Channel) {
        if on { alerts.insert(channel.id) } else { alerts.remove(channel.id) }
        host?.preferences.setValue(Array(alerts), forKey: Keys.alerts)
        if !on {
            let id = notificationID(for: channel.streamer)
            host?.notifications.withdraw(id: id)
            host?.hud.dismiss(id: id)
        }
    }

    func setAllAlerts(_ on: Bool) {
        let ids = rows.map(\.id)
        if on { alerts.formUnion(ids) } else { alerts.subtract(ids) }
        host?.preferences.setValue(Array(alerts), forKey: Keys.alerts)
    }

    // MARK: Twitch account

    func connectTwitch() {
        signInTask?.cancel()
        signIn = .starting
        signInTask = Task { [weak self] in
            guard let self else { return }
            do {
                let code = try await client.startTwitchSignIn()
                guard !Task.isCancelled else { return }
                signIn = .waiting(code)
                let interval = code.interval
                while !Task.isCancelled, Date.now < code.expires {
                    try await Task.sleep(for: .seconds(interval))
                    if let session = try await client.pollTwitchSignIn(code) {
                        guard !Task.isCancelled else { return }
                        finishSignIn(session)
                        return
                    }
                }
                if !Task.isCancelled { signIn = .failed(StreamClientError.signInExpired.localizedDescription) }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                signIn = .failed(error.localizedDescription)
            }
        }
    }

    func cancelTwitchSignIn() {
        signInTask?.cancel()
        signInTask = nil
        signIn = nil
    }

    func openActivationPage() {
        guard case .waiting(let code) = signIn else { return }
        host?.workspace.open(code.verificationURL)
    }

    func copyActivationCode() {
        guard case .waiting(let code) = signIn else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(code.userCode, forType: .string)
    }

    private func finishSignIn(_ session: TwitchSession) {
        CredentialStore.saveTwitchSession(session)
        twitchSession = session
        signIn = nil
        loadAvatars()
        signInTask = nil
        followsFetched = nil
        platformsSeen.remove(.twitch)
        status[.twitch] = .idle
        restartPolling(checkNow: true)
    }

    func disconnectTwitch() {
        CredentialStore.removeTwitchSession()
        twitchSession = nil
        dropChannels(of: .twitch)
        twitchFollows = []
        host?.preferences.setValue([Channel](), forKey: Keys.twitchFollows)
        refreshStatusPlaceholders()
        restartPolling(checkNow: false)
    }

    // MARK: Kick channels

    /// Adds a Kick channel by name or link. Returns false for input that is
    /// not a channel name or a channel already on the list.
    @discardableResult
    func addKickChannel(_ input: String) -> Bool {
        guard let login = StreamPlatform.normalize(input),
              !kickChannels.contains(where: { $0.login == login }) else { return false }
        let channel = Channel(platform: .kick, login: login, displayName: login)
        kickChannels.append(channel)
        alerts.insert(channel.id)
        host?.preferences.setValue(kickChannels, forKey: Keys.kickChannels)
        host?.preferences.setValue(Array(alerts), forKey: Keys.alerts)
        restartPolling(checkNow: true)
        return true
    }

    func removeKickChannel(_ channel: Channel) {
        kickChannels.removeAll { $0.id == channel.id }
        live.removeAll { $0.id == channel.id }
        alerts.remove(channel.id)
        let id = notificationID(for: channel.streamer)
        host?.notifications.withdraw(id: id)
        host?.hud.dismiss(id: id)
        notificationURLs[id] = nil
        host?.preferences.setValue(kickChannels, forKey: Keys.kickChannels)
        host?.preferences.setValue(Array(alerts), forKey: Keys.alerts)
    }

    /// A channel link dropped on the widget: a Kick channel is added, a
    /// Twitch channel the user follows gets its bell on.
    @discardableResult
    func accept(link text: String) -> Bool {
        guard let (platform, login) = StreamPlatform.channel(fromLink: text) else { return false }
        switch platform {
        case .kick:
            if let existing = kickChannels.first(where: { $0.login == login }) {
                setAlerts(true, for: existing)
                return true
            }
            return addKickChannel(login)
        case .twitch:
            guard let channel = twitchFollows.first(where: { $0.login == login }) else { return false }
            setAlerts(true, for: channel)
            return true
        }
    }

    // MARK: Kick credentials

    func saveKickCredentials(_ new: ClientCredentials) -> Bool {
        let new = ClientCredentials(
            clientID: new.clientID.trimmingCharacters(in: .whitespacesAndNewlines),
            clientSecret: new.clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        guard new.isComplete, CredentialStore.save(new, for: .kick) else { return false }
        kickCredentials = new
        status[.kick] = .idle
        platformsSeen.remove(.kick)
        Task { await client.forgetKickToken() }
        restartPolling(checkNow: true)
        return true
    }

    func removeKickCredentials() {
        CredentialStore.remove(for: .kick)
        kickCredentials = nil
        Task { await client.forgetKickToken() }
        dropChannels(of: .kick)
        refreshStatusPlaceholders()
        restartPolling(checkNow: false)
    }

    private func dropChannels(of platform: StreamPlatform) {
        for stream in live where stream.streamer.platform == platform {
            let id = notificationID(for: stream.streamer)
            host?.notifications.withdraw(id: id)
            host?.hud.dismiss(id: id)
            notificationURLs[id] = nil
        }
        live.removeAll { $0.streamer.platform == platform }
        platformsSeen.remove(platform)
    }

    // MARK: Opening streams

    func open(_ channel: Channel) {
        guard let url = channel.url else { return }
        host?.workspace.open(url)
    }

    func openSettings() {
        host?.workspace.openSettings()
    }

    func openKickDeveloperConsole() {
        host?.workspace.open(StreamPlatform.kickDeveloperConsoleURL)
    }

    private func handle(_ event: DropletNotificationEvent) {
        switch event {
        case .opened(let id), .action(let id, "watch"):
            if let url = notificationURLs[id] { host?.workspace.open(url) }
            host?.notifications.withdraw(id: id)
        default:
            break
        }
    }

    // MARK: Polling

    func restartPolling(checkNow: Bool) {
        pollTask?.cancel()
        pollTask = nil
        refreshStatusPlaceholders()
        guard host != nil, !Self.showsSampleStreams, hasWorkToDo else { return }
        let base = checkIntervalMinutes * 60
        pollTask = Task { [weak self] in
            // Low Power Mode doubles the wait; the tolerance lets macOS fold
            // the wake-up into others, which saves battery.
            func pause() async {
                let interval = ProcessInfo.processInfo.isLowPowerModeEnabled ? base * 2 : base
                try? await Task.sleep(for: .seconds(interval), tolerance: .seconds(interval * 0.15))
            }
            if !checkNow { await pause() }
            while !Task.isCancelled {
                await self?.checkOnce()
                await pause()
            }
        }
    }

    func checkNow() {
        followsFetched = nil
        restartPolling(checkNow: true)
    }

    private var hasWorkToDo: Bool {
        twitchSession != nil || kickCredentials != nil
    }

    private func checkOnce() async {
        isChecking = true
        defer { isChecking = false }
        await checkTwitch()
        await checkKick()
    }

    private func checkTwitch() async {
        guard let session = twitchSession else { return }
        let includeFollows = followsFetched.map { Date.now.timeIntervalSince($0) > Self.followsRefresh } ?? true
        do {
            let snapshot = try await client.twitchSnapshot(session, includeFollows: includeFollows)
            guard !Task.isCancelled, host != nil, twitchSession != nil else { return }
            if snapshot.session != session {
                CredentialStore.saveTwitchSession(snapshot.session)
                twitchSession = snapshot.session
                loadAvatars()
            }
            if let follows = snapshot.follows {
                followsFetched = .now
                if follows != twitchFollows { twitchFollows = follows }
                loadAvatars()
                host?.preferences.setValue(follows, forKey: Keys.twitchFollows)
            }
            apply(snapshot.live, on: .twitch)
            status[.twitch] = .ok(.now)
        } catch is CancellationError {
            return
        } catch let error as URLError where error.code == .cancelled {
            return
        } catch StreamClientError.signedOut {
            guard !Task.isCancelled else { return }
            disconnectTwitch()
            status[.twitch] = .failed(StreamClientError.signedOut.localizedDescription)
        } catch {
            guard !Task.isCancelled else { return }
            status[.twitch] = .failed(error.localizedDescription)
            host?.log.error("Twitch check failed: \(error.localizedDescription)")
        }
    }

    private func checkKick() async {
        guard let credentials = kickCredentials else { return }
        let slugs = kickChannels.map(\.login)
        do {
            if slugs.isEmpty {
                try await client.verifyKick(credentials)
                guard !Task.isCancelled, host != nil else { return }
                status[.kick] = .connected
                return
            }
            let snapshot = try await client.kickSnapshot(slugs: slugs, credentials: credentials)
            guard !Task.isCancelled, host != nil else { return }
            // Keep the user's order; fill in names and pictures.
            let found = Dictionary(snapshot.channels.map { ($0.login, $0) }, uniquingKeysWith: { first, _ in first })
            let updated = kickChannels.map { found[$0.login] ?? $0 }
            if updated != kickChannels {
                kickChannels = updated
                loadAvatars()
                host?.preferences.setValue(updated, forKey: Keys.kickChannels)
            }
            apply(snapshot.live, on: .kick)
            status[.kick] = .ok(.now)
        } catch is CancellationError {
            return
        } catch let error as URLError where error.code == .cancelled {
            return
        } catch {
            guard !Task.isCancelled else { return }
            status[.kick] = .failed(error.localizedDescription)
            host?.log.error("Kick check failed: \(error.localizedDescription)")
        }
    }

    private func apply(_ streams: [LiveStream], on platform: StreamPlatform) {
        let previous = live.filter { $0.streamer.platform == platform }
        let previousIDs = Set(previous.map(\.id))
        let currentIDs = Set(streams.map(\.id))
        let firstAnswer = !platformsSeen.contains(platform)
        platformsSeen.insert(platform)

        if !firstAnswer || notifyAlreadyLive {
            for stream in streams where !previousIDs.contains(stream.id) && alerts.contains(stream.id) {
                notify(stream)
            }
        }
        for stream in previous where !currentIDs.contains(stream.id) {
            let id = notificationID(for: stream.streamer)
            host?.notifications.withdraw(id: id)
            host?.hud.dismiss(id: id)
            notificationURLs[id] = nil
        }
        let next = live.filter { $0.streamer.platform != platform } + streams
        if next != live { live = next }
    }

    // MARK: Profile pictures

    nonisolated private static let avatarFolder: URL = {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent("droplet.streamnotify/avatars", isDirectory: true)
    }()

    private func avatarURL(for id: String) -> URL? {
        if id == "me" { return twitchSession?.avatarURL }
        return (twitchFollows + kickChannels).first { $0.id == id }?.avatarURL
    }

    /// Twitch serves 300 px pictures by default; 150 px is plenty here.
    nonisolated private static func smaller(_ url: URL) -> URL {
        let text = url.absoluteString
        guard text.contains("static-cdn.jtvnw.net"), text.contains("300x300") else { return url }
        return URL(string: text.replacingOccurrences(of: "300x300", with: "150x150")) ?? url
    }

    nonisolated private static func cacheFile(id: String, url: URL) -> URL {
        let safeID = id.replacingOccurrences(of: ":", with: "-")
        // The picture's own file name changes when the streamer uploads a
        // new one, so a new picture never hides behind an old cached file.
        var hash: UInt64 = 1469598103934665603
        for byte in url.absoluteString.utf8 { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
        return avatarFolder.appendingPathComponent("\(safeID)-\(String(hash, radix: 36))")
    }

    /// Every channel's picture: from the cache folder at once, the rest
    /// downloaded a few at a time.
    func loadAvatars() {
        guard !Self.showsSampleStreams else { return }
        var wanted: [(id: String, url: URL)] = []
        if let me = twitchSession?.avatarURL { wanted.append(("me", me)) }
        for channel in twitchFollows + kickChannels {
            if let url = channel.avatarURL { wanted.append((channel.id, url)) }
        }
        var missing: [(id: String, url: URL)] = []
        var fromDisk: [String: NSImage] = [:]
        for item in wanted where avatars[item.id] == nil && !avatarLoads.contains(item.id) {
            let url = Self.smaller(item.url)
            if let data = try? Data(contentsOf: Self.cacheFile(id: item.id, url: url)), let image = Self.thumbnail(data) {
                fromDisk[item.id] = image
            } else {
                missing.append((item.id, item.url))
            }
        }
        // One update for all of them, not one redraw per picture.
        if !fromDisk.isEmpty { avatars.merge(fromDisk) { _, new in new } }
        guard !missing.isEmpty else { return }
        for item in missing { avatarLoads.insert(item.id) }
        Task { [weak self] in
            for batch in missing.chunked(into: 12) {
                let loaded = await withTaskGroup(of: (String, NSImage?).self) { group in
                    for item in batch {
                        group.addTask { (item.id, await Self.download(id: item.id, url: item.url)) }
                    }
                    var found: [String: NSImage] = [:]
                    for await (id, image) in group { if let image { found[id] = image } }
                    return found
                }
                guard let self else { return }
                for item in batch { avatarLoads.remove(item.id) }
                if !loaded.isEmpty { avatars.merge(loaded) { _, new in new } }
            }
        }
    }

    /// Pictures are drawn at most 44 pt wide; keeping them at 96 px saves
    /// memory and drawing time.
    nonisolated private static func thumbnail(_ data: Data) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: 96,
                  kCGImageSourceCreateThumbnailWithTransform: true,
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: 48, height: 48))
    }

    /// Downloads one picture into the cache folder, off the main thread.
    nonisolated private static func download(id: String, url original: URL) async -> NSImage? {
        let url = smaller(original)
        let file = cacheFile(id: id, url: url)
        if let data = try? Data(contentsOf: file), let image = thumbnail(data) { return image }
        guard let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let image = thumbnail(data) else { return nil }
        try? FileManager.default.createDirectory(at: avatarFolder, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        return image
    }

    func loadAvatar(id: String, url original: URL) async {
        guard avatars[id] == nil, !avatarLoads.contains(id) else { return }
        avatarLoads.insert(id)
        defer { avatarLoads.remove(id) }
        if let image = await Self.download(id: id, url: original) { avatars[id] = image }
    }

    // MARK: Alerts

    private func notify(_ stream: LiveStream) {
        let id = notificationID(for: stream.streamer)
        notificationURLs[id] = stream.url
        // The card shows the streamer's picture: fetch it first when it is
        // not in the cache yet (a Kick channel added a moment ago).
        if avatars[stream.id] == nil, let url = avatarURL(for: stream.id) {
            Task { [weak self] in
                await self?.loadAvatar(id: stream.id, url: url)
                self?.deliver(stream, id: id)
            }
            return
        }
        deliver(stream, id: id)
    }

    private func deliver(_ stream: LiveStream, id: String) {

        // The coloured card first; when Droppy refuses it (the shelf is
        // open, too many HUDs this minute) the banner still gets through.
        if alertStyle == .colouredCard, presentCard(for: stream, id: id) { return }
        postBanner(for: stream, id: id)
    }

    /// The category first, so a long title never pushes it out of the card.
    private func cardMessage(for stream: LiveStream) -> String {
        [stream.category ?? "", stream.title]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    /// A HUD card in Twitch purple or Kick green: the platform's colour on
    /// the leading tile and the symbol, the category and title under the name.
    private func presentCard(for stream: LiveStream, id: String) -> Bool {
        guard let host else { return false }
        let platform = stream.streamer.platform
        let title = String(format: String(dropletLocalized: "%@ is live"), stream.displayName)
        let message = cardMessage(for: stream)
        let url = stream.url
        let avatar = avatars[stream.id]
        let card = DropletHUDCard(
            title: title,
            message: message.isEmpty ? platform.displayName : message,
            art: DropletHUDArt {
                if let avatar {
                    AvatarTile(image: avatar, platform: platform)
                } else {
                    PlatformTile(platform: platform)
                }
            },
            tint: platform.brandColor,
            trailingText: nil,
            actions: [
                DropletHUDAction(id: "watch", title: String(dropletLocalized: "Watch"), isPrimary: true) { [weak self] in
                    if let url { self?.host?.workspace.open(url) }
                    self?.host?.hud.dismiss(id: id)
                }
            ]
        )
        return host.hud.present(DropletHUDRequest(
            id: id,
            duration: 10,
            accessibilityLabel: "\(title). \(message)",
            card: card,
            isExpanded: true
        ) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .foregroundStyle(platform.brandColor)
        } trailing: {
            Text(verbatim: stream.displayName)
                .foregroundStyle(.white)
        })
    }

    private func postBanner(for stream: LiveStream, id: String) {
        let title = String(
            format: String(dropletLocalized: "%1$@ is live on %2$@"),
            stream.displayName,
            stream.streamer.platform.displayName
        )
        var lines: [String] = []
        if let category = stream.category {
            lines.append(String(format: String(dropletLocalized: "Category: %@"), category))
        }
        if !stream.title.isEmpty { lines.append(stream.title) }
        let posted = host?.notifications.post(DropletNotification(
            id: id,
            title: title,
            body: lines.isEmpty ? nil : lines.joined(separator: "\n"),
            systemImage: "dot.radiowaves.left.and.right",
            actions: [DropletNotificationAction(id: "watch", title: String(dropletLocalized: "Watch"))]
        )) ?? false
        if !posted {
            host?.log.info("Notification for \(stream.streamer.id) was not shown (refused by Droppy)")
        }
    }

    /// Fills the list and presents one card with made-up channels, so the
    /// harness can draw every surface the way a user sees it.
    private func loadSampleStreams() {
        func channel(_ platform: StreamPlatform, _ name: String) -> Channel {
            Channel(platform: platform, login: name.lowercased(), displayName: name)
        }
        let samples = [
            LiveStream(streamer: Streamer(platform: .twitch, login: "pixelharbor"), displayName: "PixelHarbor",
                       title: "Speedrun practice, any% route", category: "Celeste", startedAt: .now, viewerCount: 18_400),
            LiveStream(streamer: Streamer(platform: .kick, login: "nightowlcooks"), displayName: "nightowlcooks",
                       title: "Late night ramen from scratch", category: "Food & Drink", startedAt: .now, viewerCount: 5_120),
            LiveStream(streamer: Streamer(platform: .twitch, login: "lunadraws"), displayName: "LunaDraws",
                       title: "Painting commissions, come say hi", category: "Art", startedAt: .now, viewerCount: 233),
        ]
        twitchSession = TwitchSession(accessToken: "", refreshToken: nil, expires: .distantFuture,
                                      userID: "0", login: "you", displayName: "You", avatarURL: nil)
        twitchFollows = [channel(.twitch, "PixelHarbor"), channel(.twitch, "LunaDraws"),
                         channel(.twitch, "QuietQuasar"), channel(.twitch, "RetroRaccoon")]
        kickChannels = [channel(.kick, "nightowlcooks"), channel(.kick, "trailrunner")]
        alerts = ["twitch:pixelharbor", "kick:nightowlcooks", "twitch:quietquasar"]
        kickCredentials = ClientCredentials(clientID: "sample", clientSecret: "sample")
        status = [.twitch: .ok(.now), .kick: .ok(.now)]
        live = samples
        let card = ProcessInfo.processInfo.environment["STREAMNOTIFY_SAMPLE_CARD"] == "kick" ? samples[1] : samples[0]
        _ = presentCard(for: card, id: notificationID(for: card.streamer))
    }

    private func notificationID(for streamer: Streamer) -> String {
        "live-\(streamer.platform.rawValue)-\(streamer.login)"
    }

    private func refreshStatusPlaceholders() {
        let configured: [StreamPlatform: Bool] = [.twitch: twitchSession != nil, .kick: kickCredentials != nil]
        for platform in StreamPlatform.allCases {
            if configured[platform] != true {
                if case .failed = status[platform] { continue }
                status[platform] = .notConfigured
            } else if status[platform] == nil || status[platform] == .notConfigured {
                status[platform] = .idle
            }
        }
    }
}

// MARK: - Shelf widget

extension StreamnotifyDroplet: ShelfWidgetCompositionProviding {
    public var widgetDescriptors: [ShelfWidgetDescriptor] {
        [
            ShelfWidgetDescriptor(
                id: "streamnotify",
                title: "Stream Notify",
                systemImage: "dot.radiowaves.left.and.right",
                layoutTraits: ShelfWidgetLayoutTraits(
                    single: ShelfWidgetModeSize(width: 420, height: .content(236)),
                    split: ShelfWidgetModeSize(width: 210, height: .fitting(range: 112...172)),
                    header: .standard
                )
            )
        ]
    }

    public func makeWidgetContent(_ id: ShelfWidgetID, layout: ShelfWidgetLayout) -> AnyView {
        AnyView(StreamnotifyWidget(droplet: self))
    }

    public func makeWidgetSettingsPopover(_ id: ShelfWidgetID) -> AnyView? {
        AnyView(ScrollDirectionPicker(droplet: self).padding(DroppySpacing.md))
    }
}

/// Everyone the user follows, live first with a red ring, the rest greyed.
/// A click on a row opens the channel; the bell turns its alerts on or off.
/// A Kick or Twitch link dropped on the widget is taken in too.
private struct StreamnotifyWidget: View {
    @ObservedObject var droplet: StreamnotifyDroplet
    @State private var isDropTargeted = false

    var body: some View {
        DropletWidgetComposition {
            ShelfWidgetScaffold("Stream Notify", systemImage: "dot.radiowaves.left.and.right") {
                checkButton
            } content: {
                content()
            }
        } split: {
            ShelfWidgetScaffold("Stream Notify", systemImage: "dot.radiowaves.left.and.right") {
                checkButton
            } content: {
                content()
            }
        }
        .onDrop(of: [.url, .plainText], isTargeted: $isDropTargeted) { providers in
            accept(providers)
        }
        // Droppy's drop outline shows all the time, which looks like a
        // frame around the list; show it only while a link is dragged over.
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: DroppyRadius.medium, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder
    private func content() -> some View {
        let rows = droplet.rows
        if !droplet.hasAnySource {
            ShelfWidgetEmptyState(
                "Connect Twitch",
                systemImage: "person.crop.circle.badge.plus",
                message: "See everyone you follow and who is live.",
                action: .init("Open Settings", systemImage: "gearshape") { droplet.openSettings() }
            )
        } else if rows.isEmpty {
            ShelfWidgetEmptyState(
                "Nobody here yet",
                systemImage: "person.2",
                message: "Follow channels on Twitch, or drop a Kick link here."
            )
        } else if droplet.scrollDirection == .horizontal {
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: DroppySpacing.sm) {
                    ForEach(rows) { row in
                        ChannelTile(row: row) {
                            droplet.open(row.channel)
                        } toggleBell: {
                            droplet.setAlerts(!row.alertsOn, for: row.channel)
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollIndicators(.never)
            .droppyScrollEdgeFade(.horizontal)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(rows) { row in
                        ChannelRow(row: row) {
                            droplet.open(row.channel)
                        } toggleBell: {
                            droplet.setAlerts(!row.alertsOn, for: row.channel)
                        }
                    }
                }
                .padding(.bottom, 4)
            }
            .scrollIndicators(.never)
            .defaultScrollAnchor(.top)
            .droppyScrollEdgeFade(.vertical)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var checkButton: some View {
        Button(String(dropletLocalized: "Check now"), systemImage: "arrow.clockwise") {
            droplet.checkNow()
        }
        .labelStyle(.iconOnly)
        .disabled(droplet.isChecking)
        .help(String(dropletLocalized: "Check now"))
    }

    private func accept(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        if provider.canLoadObject(ofClass: URL.self) {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let text = url?.absoluteString else { return }
                Task { @MainActor in droplet.accept(link: text) }
            }
            return true
        }
        if provider.canLoadObject(ofClass: String.self) {
            _ = provider.loadObject(ofClass: String.self) { text, _ in
                guard let text else { return }
                Task { @MainActor in droplet.accept(link: text) }
            }
            return true
        }
        return false
    }
}

/// One channel on the shelf: the avatar (red ring when live, greyed when
/// not), the name, the category or "Offline", and the bell.
private struct ChannelRow: View {
    let row: StreamnotifyDroplet.Row
    let open: () -> Void
    let toggleBell: () -> Void

    var body: some View {
        HStack(spacing: DroppySpacing.xsm) {
            Button(action: open) {
                HStack(spacing: DroppySpacing.xsm) {
                    ChannelAvatar(channel: row.channel, image: row.avatar, isLive: row.isLive, size: 22)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: row.channel.displayName)
                            .droppyWidgetText(.body)
                            .lineLimit(1)
                        Text(verbatim: row.stream.map { $0.category ?? row.channel.platform.displayName } ?? L("Offline"))
                            .droppyWidgetText(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: DroppySpacing.xsm)
                    if let viewers = row.stream?.viewerCount {
                        Text(verbatim: viewers.formatted(.number.notation(.compactName)))
                            .droppyWidgetText(.secondary)
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
                .opacity(row.isLive ? 1 : 0.5)
            }
            .buttonStyle(.plain)
            .help(row.stream?.title ?? row.channel.displayName)

            Button(action: toggleBell) {
                Image(systemName: row.alertsOn ? "bell.fill" : "bell.slash")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(row.alertsOn ? ChannelAvatar.bellYellow : Color.white.opacity(0.3))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(row.alertsOn ? L("Alerts on") : L("Alerts off"))
            .accessibilityLabel(row.alertsOn ? L("Alerts on") : L("Alerts off"))
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
    }
}

/// One channel in the sideways list: the picture with the bell on its
/// corner, the name under it.
private struct ChannelTile: View {
    let row: StreamnotifyDroplet.Row
    let open: () -> Void
    let toggleBell: () -> Void

    var body: some View {
        VStack(spacing: 3) {
            Button(action: open) {
                ChannelAvatar(channel: row.channel, image: row.avatar, isLive: row.isLive, size: 38)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .overlay(alignment: .topTrailing) {
                Button(action: toggleBell) {
                    Image(systemName: row.alertsOn ? "bell.fill" : "bell.slash")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(row.alertsOn ? ChannelAvatar.bellYellow : Color.white.opacity(0.45))
                        .frame(width: 17, height: 17)
                        .background(Circle().fill(.black))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .offset(x: 4, y: -3)
                .help(row.alertsOn ? L("Alerts on") : L("Alerts off"))
                .accessibilityLabel(row.alertsOn ? L("Alerts on") : L("Alerts off"))
            }
            Text(verbatim: row.channel.displayName)
                .droppyWidgetText(.caption)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: 54)
        }
        .opacity(row.isLive ? 1 : 0.55)
        .help(row.stream.map { "\(row.channel.displayName): \($0.title)" } ?? row.channel.displayName)
    }
}

/// Vertical or sideways, from the widget's own settings and the pane.
struct ScrollDirectionPicker: View {
    @ObservedObject var droplet: StreamnotifyDroplet

    var body: some View {
        Picker(L("Scroll direction"), selection: $droplet.scrollDirection) {
            Text(verbatim: L("Vertical")).tag(StreamnotifyDroplet.ScrollDirection.vertical)
            Text(verbatim: L("Horizontal")).tag(StreamnotifyDroplet.ScrollDirection.horizontal)
        }
        .pickerStyle(.segmented)
    }
}

/// A channel's picture in a circle. Live: a red ring. Offline: grey.
struct ChannelAvatar: View {
    let channel: Channel
    let image: NSImage?
    let isLive: Bool
    let size: CGFloat

    static let liveRed = Color(red: 1, green: 0.23, blue: 0.27)
    static let bellYellow = Color(red: 1, green: 0.8, blue: 0.2)

    var body: some View {
        ZStack {
            Circle().fill(channel.platform.brandColor.opacity(0.35))
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(Circle())
            } else {
                Text(verbatim: String(channel.displayName.prefix(1)).uppercased())
                    .font(.system(size: size * 0.45, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .saturation(isLive ? 1 : 0)
        .padding(2)
        .overlay {
            if isLive {
                Circle().strokeBorder(Self.liveRed, lineWidth: 2)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The art of a live card with the streamer's picture: the picture on
/// Droppy's rounded tile, a small badge in the platform's colour.
struct AvatarTile: View {
    let image: NSImage
    let platform: StreamPlatform

    var body: some View {
        Image(nsImage: image)
            .resizable()
            .scaledToFill()
            .clipShape(RoundedRectangle(cornerRadius: DroppyRadius.small, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                Circle()
                    .fill(platform.brandColor)
                    .overlay {
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .font(.system(size: 6, weight: .bold))
                            .foregroundStyle(platform.onBrandColor)
                    }
                    .frame(width: 13, height: 13)
                    .overlay { Circle().strokeBorder(.black, lineWidth: 1.5) }
                    .offset(x: 3, y: 3)
            }
            .aspectRatio(1, contentMode: .fit)
            .accessibilityHidden(true)
    }
}

/// The art of a live card: the platform's colour on Droppy's rounded tile,
/// with the droplet's own broadcast glyph (never the platform's logo).
struct PlatformTile: View {
    let platform: StreamPlatform

    var body: some View {
        RoundedRectangle(cornerRadius: DroppyRadius.small, style: .continuous)
            .fill(platform.brandColor)
            .overlay {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(platform.onBrandColor)
            }
            .aspectRatio(1, contentMode: .fit)
            .accessibilityHidden(true)
    }
}
