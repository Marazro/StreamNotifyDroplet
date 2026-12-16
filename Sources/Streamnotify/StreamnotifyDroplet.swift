//
//  StreamnotifyDroplet.swift
//  Streamnotify
//
//  Lists every Twitch channel the user follows (after a sign-in with a
//  code), live ones first. A bell on a channel turns on a card in the notch
//  the moment it goes live, with the stream's category and title. A click
//  opens the stream.
//

import AppKit
import Combine
import DroppyKit
import ImageIO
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
    static let widgetID: ShelfWidgetID = "streamnotify"

    /// Sample channels instead of real ones, for the harness's screenshots.
    /// Only the harness target sets it; inside Droppy it stays false.
    public static var showsSampleStreams = false

    /// What the last check said.
    enum Status: Equatable {
        case signedOut
        case checking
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
        /// A card in the notch with the streamer's picture and a Watch button.
        case colouredCard
        /// A row in Droppy's notification banner stack.
        case banner

        var id: String { rawValue }
    }

    /// Which way the notch list runs.
    enum ScrollDirection: String, CaseIterable, Identifiable {
        case horizontal
        case vertical

        var id: String { rawValue }
    }

    /// Where Watch opens a stream.
    enum WatchTarget: String, CaseIterable, Identifiable {
        case browser
        case app

        var id: String { rawValue }
    }

    /// Which channels the settings list shows.
    enum ListFilter: String, CaseIterable, Identifiable {
        case all, live, bells

        var id: String { rawValue }
    }

    /// One channel of the list: the channel, its stream when live, its bell.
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
        static let follows = "twitchFollows"
        static let alerts = "alerts"
        static let interval = "checkIntervalMinutes"
        static let notifyAlreadyLive = "notifyAlreadyLive"
        static let scrollDirection = "scrollDirection2"
        static let showsOffline = "showsOffline"
        static let newFollowsRing = "newFollowsRing"
        static let categoryFilterOn = "categoryFilterOn"
        static let gameChangeAlerts = "gameChangeAlerts"
        static let categories = "categories"
        static let quietHoursOn = "quietHoursOn"
        static let quietFrom = "quietFromMinutes"
        static let quietTo = "quietToMinutes"
        static let watchTarget = "watchTarget"
        static let menuBarCount = "menuBarCount"
        static let schema = "schema"
        // Version 1.x, cleaned up on the first start of 2.0.
        static let legacy = ["streamers", "kickChannels", "scrollDirection"]
    }

    /// How often the full follow list is fetched again (live state is
    /// fetched every check).
    private static let followsRefresh: TimeInterval = 30 * 60

    private var host: DropletHost?
    private let client = StreamClient()
    private var pollTask: Task<Void, Never>?
    private var signInTask: Task<Void, Never>?
    private var subscriptions: Set<AnyCancellable> = []
    private var followsFetched: Date?
    private var screensAsleep = false

    /// Notification id to the page it opens.
    private var notificationURLs: [String: URL] = [:]
    /// A card's own title, by notification id, in place of "%@ is live"
    /// (a channel that switched game).
    private var cardTitles: [String: String] = [:]
    /// Notification id to the channel it opens.
    private var notificationLogins: [String: String] = [:]
    /// Whether the first answer since activation came in. That one only
    /// learns who is already live, unless the user asked otherwise.
    private var seenFirstAnswer = false

    // MARK: State the settings pane and the widget show

    @Published private(set) var session: TwitchSession?
    @Published private(set) var follows: [Channel] = [] { didSet { rebuildRows() } }
    @Published private(set) var alerts: Set<String> = [] { didSet { rebuildRows() } }
    @Published private(set) var live: [LiveStream] = [] { didSet { rebuildRows() } }
    @Published private(set) var status: Status = .signedOut
    @Published private(set) var signIn: SignInState?
    @Published private(set) var isChecking = false
    /// Profile pictures by login ("me" for the signed-in account), kept in
    /// the droplet's cache folder.
    @Published private(set) var avatars: [String: NSImage] = [:] { didSet { rebuildRows() } }
    private var avatarsLoadedAt = Date()
    /// The list, sorted once per change instead of on every redraw.
    @Published private(set) var rows: [Row] = []
    private var avatarLoads: Set<String> = []
    private var rowsFrozen = false

    @Published var checkIntervalMinutes: Double = 1 {
        didSet {
            guard oldValue != checkIntervalMinutes, host != nil else { return }
            host?.preferences.setValue(checkIntervalMinutes, forKey: Keys.interval)
            restartPolling(checkNow: false)
        }
    }

    @Published var alertStyle: AlertStyle = .colouredCard {
        didSet { host?.preferences.setValue(alertStyle.rawValue, forKey: Keys.alertStyle) }
    }

    @Published var scrollDirection: ScrollDirection = .horizontal {
        didSet {
            guard oldValue != scrollDirection else { return }
            host?.preferences.setValue(scrollDirection.rawValue, forKey: Keys.scrollDirection)
            host?.shelf.invalidateLayout(for: Self.widgetID)
        }
    }

    @Published var showsOffline = true {
        didSet {
            guard oldValue != showsOffline else { return }
            host?.preferences.setValue(showsOffline, forKey: Keys.showsOffline)
            host?.shelf.invalidateLayout(for: Self.widgetID)
        }
    }

    /// New follows start with their bell on.
    @Published var newFollowsRing = false {
        didSet { host?.preferences.setValue(newFollowsRing, forKey: Keys.newFollowsRing) }
    }

    /// Another card when a live channel with its bell on switches game.
    @Published var gameChangeAlerts = false {
        didSet { host?.preferences.setValue(gameChangeAlerts, forKey: Keys.gameChangeAlerts) }
    }

    /// Only announce streams in one of `categories`.
    @Published var categoryFilterOn = false {
        didSet { host?.preferences.setValue(categoryFilterOn, forKey: Keys.categoryFilterOn) }
    }

    /// Games or categories, comma separated, as the user typed them.
    @Published var categories = "" {
        didSet { host?.preferences.setValue(categories, forKey: Keys.categories) }
    }

    /// No cards between `quietFrom` and `quietTo` (minutes after midnight).
    @Published var quietHoursOn = false {
        didSet { host?.preferences.setValue(quietHoursOn, forKey: Keys.quietHoursOn) }
    }

    @Published var quietFrom = 23 * 60 {
        didSet { host?.preferences.setValue(quietFrom, forKey: Keys.quietFrom) }
    }

    @Published var quietTo = 8 * 60 {
        didSet { host?.preferences.setValue(quietTo, forKey: Keys.quietTo) }
    }

    @Published var watchTarget: WatchTarget = .browser {
        didSet { host?.preferences.setValue(watchTarget.rawValue, forKey: Keys.watchTarget) }
    }

    /// The live count on a tile in Droppy's Command Center.
    @Published var menuBarCount = true {
        didSet {
            guard oldValue != menuBarCount else { return }
            host?.preferences.setValue(menuBarCount, forKey: Keys.menuBarCount)
            updatePolling()
        }
    }

    /// Whether a Twitch app that opens twitch:// links is installed.
    var hasTwitchApp: Bool {
        guard let url = URL(string: "twitch://stream/twitch") else { return false }
        return NSWorkspace.shared.urlForApplication(toOpen: url) != nil
    }

    /// How many widgets of this droplet are on screen right now.
    private var visibleWidgets = 0

    @Published var notifyAlreadyLive = false {
        didSet {
            guard oldValue != notifyAlreadyLive, host != nil else { return }
            host?.preferences.setValue(notifyAlreadyLive, forKey: Keys.notifyAlreadyLive)
            // Turned on: announce the belled streams that are live right now
            // and were only noted quietly so far.
            if notifyAlreadyLive, !Self.showsSampleStreams {
                announce(live.filter { alerts.contains($0.id) && notificationURLs[notificationID(for: $0.login)] == nil })
            } else if !notifyAlreadyLive {
                // Turned off again: the cards still waiting are not wanted.
                cancelPendingCards()
            }
        }
    }

    var liveCount: Int { rows.lazy.filter(\.isLive).count }

    /// What the notch shows: everyone, or the live channels only.
    var widgetRows: [Row] { showsOffline ? rows : rows.filter(\.isLive) }

    private func rebuildRows() {
        guard !rowsFrozen else { return }
        let next = makeRows()
        if next != rows { rows = next }
    }

    /// Every channel, live first (most viewers first), then the rest by name.
    private func makeRows() -> [Row] {
        let streams = Dictionary(live.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return follows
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

    // MARK: Lifecycle

    public func activate(host: DropletHost) throws {
        // Read everything before storing the host, so the didSets above do
        // not write the values straight back.
        rowsFrozen = true
        defer { rowsFrozen = false; rebuildRows() }
        migrate(host)
        checkIntervalMinutes = min(max(host.preferences.value(forKey: Keys.interval, default: 1.0), 0.5), 15)
        notifyAlreadyLive = host.preferences.value(forKey: Keys.notifyAlreadyLive, default: false)
        alertStyle = AlertStyle(rawValue: host.preferences.value(forKey: Keys.alertStyle, default: AlertStyle.colouredCard.rawValue)) ?? .colouredCard
        scrollDirection = ScrollDirection(rawValue: host.preferences.value(forKey: Keys.scrollDirection, default: ScrollDirection.horizontal.rawValue)) ?? .horizontal
        showsOffline = host.preferences.value(forKey: Keys.showsOffline, default: true)
        newFollowsRing = host.preferences.value(forKey: Keys.newFollowsRing, default: false)
        categoryFilterOn = host.preferences.value(forKey: Keys.categoryFilterOn, default: false)
        gameChangeAlerts = host.preferences.value(forKey: Keys.gameChangeAlerts, default: false)
        categories = host.preferences.value(forKey: Keys.categories, default: "")
        quietHoursOn = host.preferences.value(forKey: Keys.quietHoursOn, default: false)
        quietFrom = host.preferences.value(forKey: Keys.quietFrom, default: 23 * 60)
        quietTo = host.preferences.value(forKey: Keys.quietTo, default: 8 * 60)
        watchTarget = WatchTarget(rawValue: host.preferences.value(forKey: Keys.watchTarget, default: WatchTarget.browser.rawValue)) ?? .browser
        menuBarCount = host.preferences.value(forKey: Keys.menuBarCount, default: true)
        follows = host.preferences.value(forKey: Keys.follows, default: [Channel]())
        alerts = Set(host.preferences.value(forKey: Keys.alerts, default: [String]()))
        self.host = host
        if Self.showsSampleStreams {
            loadSampleStreams()
            return
        }
        session = CredentialStore.twitchSession()
        if session == nil { follows = [] }
        status = session == nil ? .signedOut : .checking
        loadAvatars()

        host.notifications.events
            .sink { [weak self] event in self?.handle(event) }
            .store(in: &subscriptions)
        // No checks while the screens sleep: nobody sees a card then, and
        // the Mac stays asleep longer. One check right after waking.
        let center = NSWorkspace.shared.notificationCenter
        center.publisher(for: NSWorkspace.screensDidSleepNotification)
            .sink { [weak self] _ in self?.screensDidSleep() }
            .store(in: &subscriptions)
        center.publisher(for: NSWorkspace.screensDidWakeNotification)
            .sink { [weak self] _ in self?.screensDidWake() }
            .store(in: &subscriptions)

        restartPolling(checkNow: true)
        host.log.info("Stream Notify activated: \(follows.count) follows, \(alerts.count) bells")
        Task.detached(priority: .utility) { Self.pruneAvatarCache() }
    }

    public func deactivate() {
        pollTask?.cancel()
        pollTask = nil
        signInTask?.cancel()
        signInTask = nil
        signIn = nil
        cancelPendingCards()
        cardTitles = [:]
        visibleWidgets = 0
        notificationLogins = [:]
        subscriptions = []
        host?.notifications.withdrawAll()
        for id in notificationURLs.keys { host?.hud.dismiss(id: id) }
        host?.hud.dismiss(id: Self.summaryID)
        notificationURLs = [:]
        seenFirstAnswer = false
        followsFetched = nil
        live = []
        host = nil
    }

    /// Version 1.x watched Kick too and stored ids as "platform:login".
    /// Twitch bells keep their state; everything of Kick goes.
    private func migrate(_ host: DropletHost) {
        let schema = host.preferences.value(forKey: Keys.schema, default: 1)
        // 2.1: checks every minute instead of two; an untouched default moves along.
        if schema < 3, host.preferences.value(forKey: Keys.interval, default: 1.0) as Double == 2 {
            host.preferences.setValue(1.0, forKey: Keys.interval)
        }
        guard schema < 2 else {
            host.preferences.setValue(3, forKey: Keys.schema)
            return
        }
        let old = host.preferences.value(forKey: Keys.alerts, default: [String]())
        let kept = old.compactMap { id -> String? in
            if id.hasPrefix("twitch:") { return String(id.dropFirst("twitch:".count)) }
            if id.contains(":") { return nil }
            return id
        }
        host.preferences.setValue(kept, forKey: Keys.alerts)
        for key in Keys.legacy { host.preferences.setValue(String?.none, forKey: key) }
        CredentialStore.removeLegacyKeys()
        host.preferences.setValue(3, forKey: Keys.schema)
    }

    private func screensDidSleep() {
        screensAsleep = true
        pollTask?.cancel()
        pollTask = nil
    }

    private func screensDidWake() {
        guard screensAsleep else { return }
        screensAsleep = false
        restartPolling(checkNow: true)
    }

    // MARK: Bells

    func setAlerts(_ on: Bool, for channel: Channel) {
        if on { alerts.insert(channel.id) } else { alerts.remove(channel.id) }
        host?.preferences.setValue(Array(alerts), forKey: Keys.alerts)
        updatePolling()
        if !on {
            let id = notificationID(for: channel.login)
            host?.notifications.withdraw(id: id)
            host?.hud.dismiss(id: id)
        }
    }

    func setAllAlerts(_ on: Bool) {
        if on { alerts = Set(follows.map(\.id)) } else { alerts = [] }
        host?.preferences.setValue(Array(alerts), forKey: Keys.alerts)
        updatePolling()
    }

    /// A twitch.tv link dropped on the widget rings that channel's bell.
    @discardableResult
    func accept(link text: String) -> Bool {
        guard text.lowercased().contains("twitch.tv"), let login = Twitch.login(from: text),
              let channel = follows.first(where: { $0.login == login }) else { return false }
        setAlerts(true, for: channel)
        return true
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
                // Open the page right away; the code is already filled in.
                host?.workspace.open(code.verificationURL)
                while !Task.isCancelled, Date.now < code.expires {
                    try await Task.sleep(for: .seconds(code.interval))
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

    private func finishSignIn(_ new: TwitchSession) {
        CredentialStore.saveTwitchSession(new)
        session = new
        signIn = nil
        signInTask = nil
        followsFetched = nil
        seenFirstAnswer = false
        status = .checking
        loadAvatars()
        restartPolling(checkNow: true)
    }

    func disconnectTwitch() {
        CredentialStore.removeTwitchSession()
        session = nil
        for stream in live {
            let id = notificationID(for: stream.login)
            host?.notifications.withdraw(id: id)
            host?.hud.dismiss(id: id)
        }
        notificationURLs = [:]
        live = []
        follows = []
        avatars = [:]
        Task.detached(priority: .utility) { Self.pruneAvatarCache(all: true) }
        seenFirstAnswer = false
        host?.preferences.setValue([Channel](), forKey: Keys.follows)
        status = .signedOut
        restartPolling(checkNow: false)
    }

    // MARK: Opening streams

    func open(_ channel: Channel) {
        openStream(login: channel.login)
    }

    /// Opens a channel in the browser, or in the Twitch app when the user
    /// picked it and one is installed.
    func openStream(login: String) {
        if watchTarget == .app, hasTwitchApp, let app = URL(string: "twitch://stream/\(login)") {
            NSWorkspace.shared.open(app)
            return
        }
        if let url = Twitch.channelURL(for: login) { host?.workspace.open(url) }
    }

    func openSettings() {
        host?.workspace.openSettings()
    }

    private func handle(_ event: DropletNotificationEvent) {
        switch event {
        case .opened(let id), .action(let id, "watch"):
            if let login = notificationLogins[id] { openStream(login: login) }
            host?.notifications.withdraw(id: id)
        default:
            break
        }
    }

    // MARK: Polling

    func restartPolling(checkNow: Bool) {
        pollTask?.cancel()
        pollTask = nil
        guard host != nil, !Self.showsSampleStreams, session != nil, !screensAsleep, needsPolling else { return }
        let base = checkIntervalMinutes * 60
        pollTask = Task { [weak self] in
            // Low Power Mode doubles the wait; the tolerance lets macOS fold
            // the wake-up into others, which saves battery.
            func pause() async {
                let interval = ProcessInfo.processInfo.isLowPowerModeEnabled ? base * 2 : base
                try? await Task.sleep(for: .seconds(interval), tolerance: .seconds(min(interval * 0.05, 5)))
            }
            if !checkNow { await pause() }
            while !Task.isCancelled {
                await self?.checkOnce()
                await pause()
            }
        }
    }

    /// Nothing to check for: no bell on, no live count in the Command
    /// Center and no widget on screen. Then Stream Notify stays asleep.
    private var needsPolling: Bool {
        !alerts.isEmpty || menuBarCount || visibleWidgets > 0
    }

    /// Starts or stops the checks when `needsPolling` changed.
    func updatePolling() {
        if needsPolling, pollTask == nil {
            restartPolling(checkNow: true)
        } else if !needsPolling, pollTask != nil {
            pollTask?.cancel()
            pollTask = nil
        }
    }

    func widgetAppeared() {
        visibleWidgets += 1
        // Fresh numbers when the list comes into view after a quiet spell.
        if visibleWidgets == 1 { updatePolling() }
    }

    func widgetDisappeared() {
        visibleWidgets = max(0, visibleWidgets - 1)
        if visibleWidgets == 0 { updatePolling() }
    }

    func checkNow() {
        followsFetched = nil
        restartPolling(checkNow: true)
    }

    private func checkOnce() async {
        guard let current = session else { return }
        isChecking = true
        defer { isChecking = false }
        let includeFollows = followsFetched.map { Date.now.timeIntervalSince($0) > Self.followsRefresh } ?? true
        do {
            var snapshot = try await client.twitchSnapshot(current, includeFollows: includeFollows)
            guard !Task.isCancelled, host != nil, session != nil else { return }
            // Someone live who is not on the list yet (followed a moment
            // ago): fetch the list now, so the card has their picture.
            let known = Set(follows.map(\.id))
            if snapshot.follows == nil, snapshot.live.contains(where: { !known.contains($0.id) }) {
                snapshot = try await client.twitchSnapshot(snapshot.session, includeFollows: true)
                guard !Task.isCancelled, host != nil, session != nil else { return }
            }
            if snapshot.session != current {
                CredentialStore.saveTwitchSession(snapshot.session)
                session = snapshot.session
            }
            if let fetched = snapshot.follows {
                followsFetched = .now
                applyFollows(fetched)
            }
            apply(snapshot.live)
            status = .ok(.now)
        } catch is CancellationError {
            return
        } catch let error as URLError where error.code == .cancelled {
            return
        } catch StreamClientError.signedOut {
            guard !Task.isCancelled else { return }
            disconnectTwitch()
            status = .failed(StreamClientError.signedOut.localizedDescription)
        } catch {
            guard !Task.isCancelled else { return }
            status = .failed(error.localizedDescription)
            host?.log.error("Twitch check failed: \(error.localizedDescription)")
        }
    }

    private func applyFollows(_ fetched: [Channel]) {
        let known = Set(follows.map(\.id))
        if newFollowsRing, !known.isEmpty {
            let added = fetched.map(\.id).filter { !known.contains($0) }
            if !added.isEmpty {
                alerts.formUnion(added)
                host?.preferences.setValue(Array(alerts), forKey: Keys.alerts)
            }
        }
        if fetched != follows {
            follows = fetched
            host?.preferences.setValue(fetched, forKey: Keys.follows)
        }
        loadAvatars()
    }

    private func apply(_ streams: [LiveStream]) {
        let previousIDs = Set(live.map(\.id))
        let currentIDs = Set(streams.map(\.id))
        let firstAnswer = !seenFirstAnswer
        seenFirstAnswer = true

        if !firstAnswer || notifyAlreadyLive {
            announce(streams.filter { !previousIDs.contains($0.id) && alerts.contains($0.id) })
        }
        if !firstAnswer, gameChangeAlerts, !isQuietNow() {
            let before = Dictionary(live.map { ($0.id, $0.category) }, uniquingKeysWith: { first, _ in first })
            for stream in streams where alerts.contains(stream.id) && matchesCategories(stream) {
                guard let old = before[stream.id] ?? nil, let new = stream.category,
                      !old.isEmpty, !new.isEmpty, old != new else { continue }
                let id = notificationID(for: stream.login)
                cardTitles[id] = String(format: String(dropletLocalized: "%@ switched to %@"), stream.displayName, new)
                notify(stream)
            }
        }
        for stream in live where !currentIDs.contains(stream.id) {
            let id = notificationID(for: stream.login)
            host?.notifications.withdraw(id: id)
            host?.hud.dismiss(id: id)
            notificationURLs[id] = nil
            cardTitles[id] = nil
        }
        if streams != live { live = streams }
    }

    // MARK: Profile pictures

    nonisolated private static let avatarFolder: URL = {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent("droplet.streamnotify/avatars", isDirectory: true)
    }()

    private func avatarURL(for id: String) -> URL? {
        if id == "me" { return session?.avatarURL }
        return follows.first { $0.id == id }?.avatarURL
    }

    /// Twitch serves 300 px pictures by default; 150 px is plenty here.
    nonisolated private static func smaller(_ url: URL) -> URL {
        let text = url.absoluteString
        guard text.contains("static-cdn.jtvnw.net"), text.contains("300x300") else { return url }
        return URL(string: text.replacingOccurrences(of: "300x300", with: "150x150")) ?? url
    }

    nonisolated private static func cacheFile(id: String, url: URL) -> URL {
        // The picture's file name changes when the streamer uploads a new
        // one, so a new picture never hides behind an old cached file.
        var hash: UInt64 = 1469598103934665603
        for byte in url.absoluteString.utf8 { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
        return avatarFolder.appendingPathComponent("twitch-\(id)-\(String(hash, radix: 36))")
    }

    /// Every channel's picture: from the cache folder at once, the rest
    /// downloaded a dozen at a time, published once per batch.
    func loadAvatars() {
        guard !Self.showsSampleStreams else { return }
        // Pictures held in memory follow the same 24-hour rule as the disk.
        if Date().timeIntervalSince(avatarsLoadedAt) >= Self.cacheLifetime {
            avatarsLoadedAt = Date()
            if !avatars.isEmpty { avatars = [:] }
        }
        var wanted: [(id: String, url: URL)] = []
        if let me = session?.avatarURL { wanted.append(("me", me)) }
        for channel in follows {
            if let url = channel.avatarURL { wanted.append((channel.id, url)) }
        }
        var missing: [(id: String, url: URL)] = []
        var fromDisk: [String: NSImage] = [:]
        for item in wanted where avatars[item.id] == nil && !avatarLoads.contains(item.id) {
            let file = Self.cacheFile(id: item.id, url: Self.smaller(item.url))
            if let data = Self.freshCache(file), let image = Self.thumbnail(data) {
                fromDisk[item.id] = image
            } else {
                missing.append(item)
            }
        }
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

    private func loadAvatar(id: String) async {
        guard avatars[id] == nil, !avatarLoads.contains(id), let url = avatarURL(for: id) else { return }
        avatarLoads.insert(id)
        defer { avatarLoads.remove(id) }
        if let image = await Self.download(id: id, url: url) { avatars[id] = image }
    }

    /// Twitch allows keeping its content for 24 hours: an older picture is
    /// downloaded again.
    nonisolated private static let cacheLifetime: TimeInterval = 24 * 60 * 60

    nonisolated private static func freshCache(_ file: URL) -> Data? {
        guard let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
              Date().timeIntervalSince(modified) < cacheLifetime else { return nil }
        return try? Data(contentsOf: file)
    }

    /// Deletes pictures older than 24 hours, or all of them.
    nonisolated static func pruneAvatarCache(all: Bool = false) {
        let manager = FileManager.default
        guard let files = try? manager.contentsOfDirectory(at: avatarFolder, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        for file in files {
            let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if all || Date().timeIntervalSince(modified) >= cacheLifetime {
                try? manager.removeItem(at: file)
            }
        }
    }

    /// Pictures are drawn at most 44 pt wide; 96 px saves memory and time.
    nonisolated private static func thumbnail(_ data: Data) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: 96,
                  kCGImageSourceCreateThumbnailWithTransform: true,
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: 48, height: 48))
    }

    /// One picture, from the cache folder or downloaded into it.
    nonisolated private static func download(id: String, url original: URL) async -> NSImage? {
        let url = smaller(original)
        let file = cacheFile(id: id, url: url)
        if let data = freshCache(file), let image = thumbnail(data) { return image }
        guard let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let image = thumbnail(data) else { return nil }
        try? FileManager.default.createDirectory(at: avatarFolder, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        return image
    }

    // MARK: Alerts

    /// Streams that just went live, after the quiet hours and the category
    /// filter: one card each, or one card for all when three or more start
    /// together (Droppy shows only a few cards a minute).
    private func announce(_ streams: [LiveStream]) {
        guard !streams.isEmpty, !isQuietNow() else { return }
        let wanted = streams.filter(matchesCategories)
        guard !wanted.isEmpty else { return }
        if wanted.count >= 3, alertStyle == .colouredCard {
            let sorted = wanted.sorted { ($0.viewerCount ?? 0) > ($1.viewerCount ?? 0) }
            for stream in sorted {
                notificationURLs[notificationID(for: stream.login)] = stream.url
            }
            Task { [weak self] in
                for stream in sorted.prefix(3) { await self?.loadAvatar(id: stream.id) }
                self?.deliverSummary(sorted)
            }
            return
        }
        for stream in wanted { notify(stream) }
    }

    /// Within the quiet hours, which may run past midnight.
    func isQuietNow(_ now: Date = .now) -> Bool {
        guard quietHoursOn, quietFrom != quietTo else { return false }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: now)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        return quietFrom < quietTo
            ? (minute >= quietFrom && minute < quietTo)
            : (minute >= quietFrom || minute < quietTo)
    }

    /// The category filter's words, lowercased.
    private var categoryWords: [String] {
        categories.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
    }

    private func matchesCategories(_ stream: LiveStream) -> Bool {
        let words = categoryWords
        guard categoryFilterOn, !words.isEmpty else { return true }
        let category = (stream.category ?? "").lowercased()
        return words.contains { category.contains($0) }
    }

    private func notify(_ stream: LiveStream) {
        let id = notificationID(for: stream.login)
        notificationURLs[id] = stream.url
        notificationLogins[id] = stream.login
        // The card shows the streamer's picture: fetch it first when it is
        // not in the cache yet (a channel followed a moment ago).
        if avatars[stream.id] == nil, avatarURL(for: stream.id) != nil {
            Task { [weak self] in
                await self?.loadAvatar(id: stream.id)
                self?.deliver(stream, id: id)
            }
            return
        }
        deliver(stream, id: id)
    }

    private func deliver(_ stream: LiveStream, id: String) {
        guard alertStyle == .colouredCard else {
            postBanner(for: stream, id: id)
            return
        }
        if presentCard(for: stream, id: id) { return }
        // Droppy refuses a card while the shelf is open or after a handful
        // of cards in a minute. The banner has no room for a picture, so the
        // card waits and tries again until Droppy takes it; only a stream
        // that waited two minutes falls back to the banner.
        pendingCards[id] = stream
        retryPendingCards()
    }

    private static let summaryID = "live-twitch-summary"

    /// One card for several streams: their pictures side by side, the names
    /// under the title, Watch opens the one with the most viewers.
    private func deliverSummary(_ streams: [LiveStream]) {
        let still = streams.filter { stream in live.contains { $0.id == stream.id } || !seenFirstAnswer }
        guard let top = still.first ?? streams.first else { return }
        notificationLogins[Self.summaryID] = top.login
        if presentSummary(streams) { return }
        // Refused: the single cards queue up instead, each with its picture.
        for stream in streams { notify(stream) }
    }

    private func presentSummary(_ streams: [LiveStream]) -> Bool {
        guard let host, let top = streams.first else { return false }
        let title = String(format: String(dropletLocalized: "%lld channels are live"), streams.count)
        let names = streams.map(\.displayName)
        let message = names.count > 3
            ? String(format: String(dropletLocalized: "%@ and %lld more"), names.prefix(3).joined(separator: ", "), names.count - 3)
            : names.joined(separator: ", ")
        let pictures = streams.prefix(3).compactMap { avatars[$0.id] }
        let card = DropletHUDCard(
            title: title,
            message: message,
            art: DropletHUDArt {
                if pictures.isEmpty {
                    PlatformTile()
                } else {
                    AvatarStack(images: pictures)
                }
            },
            tint: Twitch.purple,
            trailingText: nil,
            actions: [
                DropletHUDAction(id: "watch", title: String(format: String(dropletLocalized: "Watch %@"), top.displayName), isPrimary: true) { [weak self] in
                    self?.openStream(login: top.login)
                    self?.host?.hud.dismiss(id: Self.summaryID)
                }
            ]
        )
        return host.hud.present(DropletHUDRequest(
            id: Self.summaryID,
            duration: 12,
            accessibilityLabel: "\(title). \(message)",
            card: card,
            isExpanded: true
        ) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .foregroundStyle(Twitch.purple)
        } trailing: {
            Text(verbatim: "\(streams.count)")
                .foregroundStyle(.white)
        })
    }

    private func cancelPendingCards() {
        pendingCardsTask?.cancel()
        pendingCardsTask = nil
        pendingCards = [:]
    }

    /// Cards Droppy refused, by notification id, tried again every few seconds.
    private var pendingCards: [String: LiveStream] = [:]
    private var pendingCardsTask: Task<Void, Never>?

    private func retryPendingCards() {
        guard pendingCardsTask == nil else { return }
        pendingCardsTask = Task { [weak self] in
            let started = Date.now
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard let self, !Task.isCancelled else { return }
                let giveUp = Date.now.timeIntervalSince(started) > 120
                for (id, stream) in pendingCards.sorted(by: { $0.key < $1.key }) {
                    // Gone offline or the bell turned off meanwhile.
                    guard live.contains(where: { $0.id == stream.id }), alerts.contains(stream.id), !isQuietNow() else {
                        pendingCards[id] = nil
                        continue
                    }
                    if presentCard(for: stream, id: id) {
                        pendingCards[id] = nil
                    } else if giveUp {
                        pendingCards[id] = nil
                        postBanner(for: stream, id: id)
                    }
                }
                if pendingCards.isEmpty {
                    pendingCardsTask = nil
                    return
                }
            }
        }
    }

    /// The category first, so a long title never pushes it out of the card.
    private func cardMessage(for stream: LiveStream) -> String {
        [stream.category ?? "", stream.title]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    /// A HUD card in Twitch purple with the streamer's picture, the category
    /// and title under the name, and a Watch button.
    private func presentCard(for stream: LiveStream, id: String) -> Bool {
        guard let host else { return false }
        let title = cardTitles[id] ?? String(format: String(dropletLocalized: "%@ is live"), stream.displayName)
        let message = cardMessage(for: stream)
        let avatar = avatars[stream.id]
        let card = DropletHUDCard(
            title: title,
            message: message.isEmpty ? "Twitch" : message,
            art: DropletHUDArt {
                if let avatar {
                    AvatarTile(image: avatar)
                } else {
                    PlatformTile()
                }
            },
            tint: Twitch.purple,
            trailingText: stream.viewerCount.map { $0.formatted(.number.notation(.compactName)) },
            actions: [
                DropletHUDAction(id: "watch", title: String(dropletLocalized: "Watch"), isPrimary: true) { [weak self] in
                    self?.openStream(login: stream.login)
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
                .foregroundStyle(Twitch.purple)
        } trailing: {
            Text(verbatim: stream.displayName)
                .foregroundStyle(.white)
        })
    }

    private func postBanner(for stream: LiveStream, id: String) {
        let title = cardTitles[id] ?? String(format: String(dropletLocalized: "%@ is live"), stream.displayName)
        let posted = host?.notifications.post(DropletNotification(
            id: id,
            title: title,
            body: cardMessage(for: stream).nonEmpty,
            systemImage: "dot.radiowaves.left.and.right",
            actions: [DropletNotificationAction(id: "watch", title: String(dropletLocalized: "Watch"))]
        )) ?? false
        if !posted {
            host?.log.info("Notification for \(stream.login) was not shown (refused by Droppy)")
        }
    }

    /// Fills the list and presents one card with made-up channels, so the
    /// harness can draw every surface the way a user sees it.
    private func loadSampleStreams() {
        func channel(_ name: String) -> Channel {
            Channel(login: name.lowercased(), displayName: name)
        }
        let samples = [
            LiveStream(login: "pixelharbor", displayName: "PixelHarbor", title: "Speedrun practice, any% route",
                       category: "Celeste", startedAt: .now.addingTimeInterval(-8_100), viewerCount: 18_400),
            LiveStream(login: "nightowlcooks", displayName: "NightOwlCooks", title: "Late night ramen from scratch",
                       category: "Food & Drink", startedAt: .now.addingTimeInterval(-2_700), viewerCount: 5_120),
            LiveStream(login: "lunadraws", displayName: "LunaDraws", title: "Painting commissions, come say hi",
                       category: "Art", startedAt: .now.addingTimeInterval(-600), viewerCount: 233),
        ]
        session = TwitchSession(accessToken: "", refreshToken: nil, expires: .distantFuture,
                                userID: "0", login: "you", displayName: "You", avatarURL: nil)
        follows = ["PixelHarbor", "NightOwlCooks", "LunaDraws", "QuietQuasar", "RetroRaccoon", "TrailRunner", "MossyMelody"].map(channel)
        alerts = ["pixelharbor", "nightowlcooks", "quietquasar"]
        avatars = Dictionary(uniqueKeysWithValues: follows.enumerated().map { index, channel in
            (channel.id, Self.sampleAvatar(channel.displayName, hue: Double(index) / Double(follows.count)))
        })
        status = .ok(.now)
        live = samples
        if ProcessInfo.processInfo.environment["STREAMNOTIFY_SAMPLE_VERTICAL"] != nil { scrollDirection = .vertical }
        _ = presentCard(for: samples[0], id: notificationID(for: samples[0].login))
    }

    /// A coloured disc with an initial, standing in for a real picture.
    private static func sampleAvatar(_ name: String, hue: Double) -> NSImage {
        let size = NSSize(width: 96, height: 96)
        return NSImage(size: size, flipped: false) { rect in
            NSColor(hue: hue, saturation: 0.55, brightness: 0.85, alpha: 1).setFill()
            NSBezierPath(rect: rect).fill()
            let text = NSAttributedString(string: String(name.prefix(1)), attributes: [
                .font: NSFont.systemFont(ofSize: 46, weight: .heavy),
                .foregroundColor: NSColor.white,
            ])
            let bounds = text.size()
            text.draw(at: NSPoint(x: (rect.width - bounds.width) / 2, y: (rect.height - bounds.height) / 2))
            return true
        }
    }

    private func notificationID(for login: String) -> String {
        "live-twitch-\(login)"
    }
}

// MARK: - Command Center tile

extension StreamnotifyDroplet: MenuBarExtraProviding {
    public func makeMenuBarExtra() -> MenuBarExtraDescriptor? {
        guard menuBarCount, session != nil else { return nil }
        let count = liveCount
        return MenuBarExtraDescriptor(
            title: count > 0 ? String(format: L("%lld live"), count) : "Stream Notify",
            systemImage: count > 0 ? "dot.radiowaves.left.and.right" : "antenna.radiowaves.left.and.right.slash"
        ) { [weak self] in
            guard let self else { return AnyView(EmptyView()) }
            return AnyView(LiveList(droplet: self))
        }
    }
}

/// Who is live, opened from the Command Center tile.
private struct LiveList: View {
    @ObservedObject var droplet: StreamnotifyDroplet

    var body: some View {
        let rows = droplet.rows.filter(\.isLive)
        if rows.isEmpty {
            Text(verbatim: L("Nobody is live"))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(rows) { row in
                        ChannelRow(row: row) {
                            droplet.open(row.channel)
                        } toggleBell: {
                            droplet.setAlerts(!row.alertsOn, for: row.channel)
                        }
                    }
                }
                .padding(DroppySpacing.sm)
            }
            .frame(height: min(CGFloat(rows.count) * 40 + 16, 320))
        }
    }
}

// MARK: - Shelf widget

extension StreamnotifyDroplet: ShelfWidgetCompositionProviding {
    public var widgetDescriptors: [ShelfWidgetDescriptor] {
        // Sideways, one row of pictures needs little height; the vertical
        // list grows with its rows up to the shelf's room.
        let single: ShelfWidgetModeHeight = scrollDirection == .horizontal ? .content(108) : .content(236)
        let split: ShelfWidgetModeHeight = scrollDirection == .horizontal ? .content(108) : .content(172)
        return [
            ShelfWidgetDescriptor(
                id: Self.widgetID,
                title: "Stream Notify",
                systemImage: "dot.radiowaves.left.and.right",
                layoutTraits: ShelfWidgetLayoutTraits(
                    single: ShelfWidgetModeSize(width: 420, height: single),
                    split: ShelfWidgetModeSize(width: 210, height: split),
                    header: .standard
                )
            )
        ]
    }

    public func makeWidgetContent(_ id: ShelfWidgetID, layout: ShelfWidgetLayout) -> AnyView {
        AnyView(StreamnotifyWidget(droplet: self))
    }

    public func makeWidgetSettingsPopover(_ id: ShelfWidgetID) -> AnyView? {
        AnyView(WidgetOptions(droplet: self).padding(DroppySpacing.md))
    }
}

/// Everyone the user follows, live first with a red ring, the rest greyed.
/// A click opens the channel; the bell turns its alerts on or off. A
/// twitch.tv link dropped on the widget rings that channel's bell.
private struct StreamnotifyWidget: View {
    @ObservedObject var droplet: StreamnotifyDroplet
    @State private var isDropTargeted = false

    var body: some View {
        DropletWidgetComposition {
            scaffold(compact: false)
        } split: {
            scaffold(compact: true)
        }
        .onAppear { droplet.widgetAppeared() }
        .onDisappear { droplet.widgetDisappeared() }
        .onDrop(of: [.url, .plainText], isTargeted: $isDropTargeted) { providers in
            accept(providers)
        }
        // Droppy's drop outline would show all the time, like a frame
        // around the list; tint the widget only while a link is over it.
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: DroppyRadius.medium, style: .continuous)
                    .fill(Twitch.purple.opacity(0.18))
                    .allowsHitTesting(false)
            }
        }
    }

    /// Half width, beside another widget: the header keeps a short title
    /// and the live count only, so nothing gets cut off.
    private func scaffold(compact: Bool) -> some View {
        ShelfWidgetScaffold(compact ? "Live" : "Stream Notify", systemImage: "dot.radiowaves.left.and.right") {
            HStack(spacing: DroppySpacing.xsm) {
                if droplet.liveCount > 0 {
                    LiveBadge(count: droplet.liveCount, compact: compact)
                }
                if !compact { checkButton }
            }
        } content: {
            content
        }
    }

    @ViewBuilder
    private var content: some View {
        let rows = droplet.widgetRows
        if droplet.session == nil {
            ShelfWidgetEmptyState(
                "Connect Twitch",
                systemImage: "person.crop.circle.badge.plus",
                message: "See everyone you follow and who is live.",
                action: .init("Open Settings", systemImage: "gearshape") { droplet.openSettings() }
            )
        } else if rows.isEmpty {
            if droplet.follows.isEmpty {
                ShelfWidgetEmptyState(
                    "Nobody here yet",
                    systemImage: "person.2",
                    message: "Follow channels on Twitch and they show up here."
                )
            } else {
                ShelfWidgetEmptyState(
                    "Nobody is live",
                    systemImage: "moon.zzz",
                    message: "You get a card when someone with a bell goes live."
                )
            }
        } else if droplet.scrollDirection == .horizontal {
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 4) {
                    ForEach(rows) { row in
                        ChannelTile(row: row) {
                            droplet.open(row.channel)
                        } toggleBell: {
                            droplet.setAlerts(!row.alertsOn, for: row.channel)
                        }
                    }
                }
            }
            .scrollIndicators(.never)
            .droppyScrollEdgeFade(.horizontal)
            .frame(maxWidth: .infinity, alignment: .topLeading)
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

/// "3 live" in the widget's header: a red dot and the count.
private struct LiveBadge: View {
    let count: Int
    var compact = false

    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(ChannelAvatar.liveRed).frame(width: 6, height: 6)
            Text(verbatim: compact ? "\(count)" : String(format: L("%lld live"), count))
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.85))
        }
        .padding(.horizontal, compact ? 6 : 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(.white.opacity(0.1)))
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(String(format: L("%lld live"), count))
    }
}

/// How long a stream has been on, "2h 15m" or "45m".
func uptime(since start: Date?, now: Date = .now) -> String? {
    guard let start else { return nil }
    let minutes = max(0, Int(now.timeIntervalSince(start) / 60))
    return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
}

/// One channel in the vertical list: the picture (red ring when live,
/// greyed when not), the name, the category and uptime, viewers, the bell.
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
                        Text(verbatim: subtitle)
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

            BellButton(isOn: row.alertsOn, size: 12, action: toggleBell)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
    }

    private var subtitle: String {
        guard let stream = row.stream else { return L("Offline") }
        return [stream.category, uptime(since: stream.startedAt)].compactMap { $0 }.joined(separator: " · ")
    }
}

/// One channel in the sideways list: the picture with the bell on its
/// corner, the name under it.
private struct ChannelTile: View {
    let row: StreamnotifyDroplet.Row
    let open: () -> Void
    let toggleBell: () -> Void

    var body: some View {
        VStack(spacing: 4) {
            Button(action: open) {
                ChannelAvatar(channel: row.channel, image: row.avatar, isLive: row.isLive, size: 40)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .overlay(alignment: .topTrailing) {
                BellButton(isOn: row.alertsOn, size: 10, badge: true, action: toggleBell)
                    .offset(x: 7, y: -6)
            }
            Text(verbatim: row.channel.displayName)
                .font(.system(size: 10, weight: row.isLive ? .semibold : .regular))
                .foregroundStyle(.white.opacity(row.isLive ? 0.95 : 0.5))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: 58)
        }
        .frame(width: 62)
        .help(row.stream.map { "\(row.channel.displayName): \([$0.category, $0.title.nonEmpty].compactMap { $0 }.joined(separator: " · "))" } ?? row.channel.displayName)
    }
}

/// The bell: yellow and filled when on, struck through and pale when off.
private struct BellButton: View {
    let isOn: Bool
    let size: CGFloat
    var badge = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isOn ? "bell.fill" : "bell.slash")
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(isOn ? ChannelAvatar.bellYellow : Color.white.opacity(badge ? 0.55 : 0.3))
                .frame(width: badge ? 21 : 24, height: badge ? 21 : 24)
                .background {
                    if badge { Circle().fill(.black) }
                }
                // A larger target than the drawn badge, easy to hit.
                .padding(badge ? 4 : 0)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(isOn ? L("Alerts on") : L("Alerts off"))
        .accessibilityLabel(isOn ? L("Alerts on") : L("Alerts off"))
    }
}

/// The widget's own options: direction and whether offline channels show.
struct WidgetOptions: View {
    @ObservedObject var droplet: StreamnotifyDroplet

    var body: some View {
        VStack(alignment: .leading, spacing: DroppySpacing.sm) {
            Picker(L("Scroll direction"), selection: $droplet.scrollDirection) {
                Text(verbatim: L("Horizontal")).tag(StreamnotifyDroplet.ScrollDirection.horizontal)
                Text(verbatim: L("Vertical")).tag(StreamnotifyDroplet.ScrollDirection.vertical)
            }
            .pickerStyle(.segmented)
            Toggle(L("Show offline channels"), isOn: $droplet.showsOffline)
        }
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
            Circle().fill(Twitch.purple.opacity(0.35))
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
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
        .opacity(isLive ? 1 : 0.6)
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
/// Droppy's rounded tile, a small purple live badge on its corner.
struct AvatarTile: View {
    let image: NSImage

    var body: some View {
        Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .scaledToFill()
            .clipShape(RoundedRectangle(cornerRadius: DroppyRadius.small, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                Circle()
                    .fill(ChannelAvatar.liveRed)
                    .frame(width: 11, height: 11)
                    .overlay { Circle().strokeBorder(.black, lineWidth: 2) }
                    .offset(x: 3, y: 3)
            }
            .aspectRatio(1, contentMode: .fit)
            .accessibilityHidden(true)
    }
}

/// The art of a card for several streams: up to three pictures overlapping.
struct AvatarStack: View {
    let images: [NSImage]

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size.width
            // Two or three pictures overlap in a row, the first on top.
            let side = images.count > 1 ? size * 0.62 : size
            let step = images.count > 1 ? (size - side) / CGFloat(images.count - 1) : 0
            ZStack(alignment: .leading) {
                ForEach(Array(images.enumerated()).reversed(), id: \.offset) { index, image in
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                        .frame(width: side, height: side)
                        .clipShape(Circle())
                        .overlay { Circle().strokeBorder(.black.opacity(0.85), lineWidth: 1.5) }
                        .offset(x: CGFloat(index) * step)
                }
            }
            .frame(width: size, height: proxy.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// The art of a live card without a picture: Twitch purple on Droppy's
/// rounded tile with the droplet's own broadcast glyph.
struct PlatformTile: View {
    var body: some View {
        RoundedRectangle(cornerRadius: DroppyRadius.small, style: .continuous)
            .fill(Twitch.purple)
            .overlay {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .aspectRatio(1, contentMode: .fit)
            .accessibilityHidden(true)
    }
}
