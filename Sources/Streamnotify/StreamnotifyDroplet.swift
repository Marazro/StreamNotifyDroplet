//
//  StreamnotifyDroplet.swift
//  Streamnotify
//
//  Watches the user's favourite Twitch and Kick channels and posts a
//  notification into Droppy's banner stack when one goes live, with the
//  stream's title and category. A click on the banner opens the stream.
//

import Combine
import DroppyKit
import SwiftUI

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

    /// Sample streams instead of real ones, for the harness's screenshots.
    /// Only the harness target sets it; inside Droppy it stays false.
    public static var showsSampleStreams = false

    /// What one platform's last check said.
    enum PlatformStatus: Equatable {
        case notConfigured
        case idle
        /// The client ID and secret work, but no channel of this platform
        /// is on the list yet.
        case connected
        case ok(Date)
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

    private enum Keys {
        static let alertStyle = "alertStyle"
        static let streamers = "streamers"
        static let interval = "checkIntervalMinutes"
        static let notifyAlreadyLive = "notifyAlreadyLive"
    }

    private var host: DropletHost?
    private let client = StreamClient()
    private var pollTask: Task<Void, Never>?
    private var eventsSubscription: AnyCancellable?

    /// Notification id to the page it opens.
    private var notificationURLs: [String: URL] = [:]
    /// Platforms that have answered once since activation. The first answer
    /// only learns who is already live, unless the user asked otherwise.
    private var platformsSeen: Set<StreamPlatform> = []

    // MARK: State the settings pane and the widget show

    @Published private(set) var streamers: [Streamer] = []
    @Published private(set) var live: [LiveStream] = []
    @Published private(set) var status: [StreamPlatform: PlatformStatus] = [:]
    @Published private(set) var credentials: [StreamPlatform: ClientCredentials] = [:]
    @Published private(set) var isChecking = false

    @Published var checkIntervalMinutes: Double = 2 {
        didSet {
            guard oldValue != checkIntervalMinutes, host != nil else { return }
            host?.preferences.setValue(checkIntervalMinutes, forKey: Keys.interval)
            restartPolling(checkNow: false)
        }
    }

    @Published var alertStyle: AlertStyle = .colouredCard {
        didSet { host?.preferences.setValue(alertStyle.rawValue, forKey: Keys.alertStyle) }
    }

    @Published var notifyAlreadyLive = false {
        didSet {
            guard oldValue != notifyAlreadyLive, host != nil else { return }
            host?.preferences.setValue(notifyAlreadyLive, forKey: Keys.notifyAlreadyLive)
            // Turned on: announce the streams that are live right now and
            // were only noted quietly so far.
            if notifyAlreadyLive, !Self.showsSampleStreams {
                for stream in live where notificationURLs[notificationID(for: stream.streamer)] == nil {
                    notify(stream)
                }
            }
        }
    }

    // MARK: Lifecycle

    public func activate(host: DropletHost) throws {
        // Read everything before storing the host, so the didSets above do
        // not write the values straight back.
        streamers = host.preferences.value(forKey: Keys.streamers, default: [Streamer]())
        checkIntervalMinutes = min(max(host.preferences.value(forKey: Keys.interval, default: 2.0), 1), 15)
        notifyAlreadyLive = host.preferences.value(forKey: Keys.notifyAlreadyLive, default: false)
        alertStyle = AlertStyle(rawValue: host.preferences.value(forKey: Keys.alertStyle, default: AlertStyle.colouredCard.rawValue)) ?? .colouredCard
        for platform in StreamPlatform.allCases {
            credentials[platform] = CredentialStore.credentials(for: platform)
        }
        self.host = host
        if Self.showsSampleStreams {
            loadSampleStreams()
            return
        }
        refreshStatusPlaceholders()

        eventsSubscription = host.notifications.events.sink { [weak self] event in
            self?.handle(event)
        }
        restartPolling(checkNow: true)
        host.log.info("Stream Notify activated with \(streamers.count) streamers")
    }

    public func deactivate() {
        pollTask?.cancel()
        pollTask = nil
        eventsSubscription = nil
        host?.notifications.withdrawAll()
        for id in notificationURLs.keys { host?.hud.dismiss(id: id) }
        notificationURLs = [:]
        platformsSeen = []
        live = []
        host = nil
    }

    // MARK: Streamers

    /// Adds a channel by name or link. Returns false for input that is not
    /// a channel name or a channel already on the list.
    @discardableResult
    func addStreamer(_ input: String, on platform: StreamPlatform) -> Bool {
        guard let login = StreamPlatform.normalize(input) else { return false }
        let streamer = Streamer(platform: platform, login: login)
        guard !streamers.contains(streamer) else { return false }
        streamers.append(streamer)
        saveStreamers()
        restartPolling(checkNow: true)
        return true
    }

    func removeStreamer(_ streamer: Streamer) {
        streamers.removeAll { $0 == streamer }
        live.removeAll { $0.streamer == streamer }
        let id = notificationID(for: streamer)
        host?.notifications.withdraw(id: id)
        host?.hud.dismiss(id: id)
        notificationURLs[id] = nil
        saveStreamers()
        restartPolling(checkNow: false)
    }

    func isLive(_ streamer: Streamer) -> Bool {
        live.contains { $0.streamer == streamer }
    }

    private func saveStreamers() {
        host?.preferences.setValue(streamers, forKey: Keys.streamers)
    }

    // MARK: Credentials

    func saveCredentials(_ new: ClientCredentials, for platform: StreamPlatform) -> Bool {
        let new = ClientCredentials(
            clientID: new.clientID.trimmingCharacters(in: .whitespacesAndNewlines),
            clientSecret: new.clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        guard new.isComplete, CredentialStore.save(new, for: platform) else { return false }
        credentials[platform] = new
        status[platform] = .idle
        platformsSeen.remove(platform)
        Task { await client.forgetToken(for: platform) }
        restartPolling(checkNow: true)
        return true
    }

    func removeCredentials(for platform: StreamPlatform) {
        CredentialStore.remove(for: platform)
        credentials[platform] = nil
        Task { await client.forgetToken(for: platform) }
        for stream in live where stream.streamer.platform == platform {
            let id = notificationID(for: stream.streamer)
            host?.notifications.withdraw(id: id)
            host?.hud.dismiss(id: id)
            notificationURLs[id] = nil
        }
        live.removeAll { $0.streamer.platform == platform }
        platformsSeen.remove(platform)
        refreshStatusPlaceholders()
        restartPolling(checkNow: false)
    }

    // MARK: Opening streams

    func open(_ stream: LiveStream) {
        guard let url = stream.url else { return }
        host?.workspace.open(url)
    }

    func openSettings() {
        host?.workspace.openSettings()
    }

    func openDeveloperConsole(for platform: StreamPlatform) {
        host?.workspace.open(platform.developerConsoleURL)
    }

    private func handle(_ event: DropletNotificationEvent) {
        switch event {
        case .opened(let id), .action(let id, "watch"):
            if let url = notificationURLs[id] { host?.workspace.open(url) }
        default:
            break
        }
    }

    // MARK: Polling

    /// Checks now (when asked) and then every `checkIntervalMinutes`, only
    /// while there is something to watch with credentials to watch it.
    func restartPolling(checkNow: Bool) {
        pollTask?.cancel()
        pollTask = nil
        refreshStatusPlaceholders()
        guard host != nil, hasWorkToDo else { return }
        let interval = checkIntervalMinutes * 60
        pollTask = Task { [weak self] in
            if !checkNow {
                try? await Task.sleep(for: .seconds(interval))
            }
            while !Task.isCancelled {
                await self?.checkOnce()
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    func checkNow() {
        restartPolling(checkNow: true)
    }

    /// Something to check: a platform with credentials. One without any
    /// channel on the list only has its credentials tested.
    private var hasWorkToDo: Bool {
        StreamPlatform.allCases.contains { credentials[$0] != nil }
    }

    private func checkOnce() async {
        isChecking = true
        defer { isChecking = false }

        for platform in StreamPlatform.allCases {
            let logins = streamers.filter { $0.platform == platform }.map(\.login)
            guard let credentials = credentials[platform] else { continue }
            do {
                if logins.isEmpty {
                    try await client.verify(platform, credentials: credentials)
                    guard !Task.isCancelled, host != nil else { return }
                    status[platform] = .connected
                    continue
                }
                let streams = try await client.liveStreams(on: platform, logins: logins, credentials: credentials)
                guard !Task.isCancelled, host != nil else { return }
                apply(streams, on: platform)
                status[platform] = .ok(.now)
            } catch is CancellationError {
                return
            } catch let error as URLError where error.code == .cancelled {
                return
            } catch {
                guard !Task.isCancelled else { return }
                status[platform] = .failed(error.localizedDescription)
                host?.log.error("\(platform.displayName) check failed: \(error.localizedDescription)")
            }
        }
    }

    private func apply(_ streams: [LiveStream], on platform: StreamPlatform) {
        // Only the channels still on the list (the user may have removed one
        // while the request was out).
        let watched = Set(streamers.filter { $0.platform == platform })
        let current = streams.filter { watched.contains($0.streamer) }
        let previous = live.filter { $0.streamer.platform == platform }
        let previousIDs = Set(previous.map(\.id))
        let currentIDs = Set(current.map(\.id))
        let firstAnswer = !platformsSeen.contains(platform)
        platformsSeen.insert(platform)

        if !firstAnswer || notifyAlreadyLive {
            for stream in current where !previousIDs.contains(stream.id) {
                notify(stream)
            }
        }
        for stream in previous where !currentIDs.contains(stream.id) {
            let id = notificationID(for: stream.streamer)
            host?.notifications.withdraw(id: id)
            host?.hud.dismiss(id: id)
            notificationURLs[id] = nil
        }

        var order: [Streamer: Int] = [:]
        for (index, streamer) in streamers.enumerated() { order[streamer] = index }
        live = (live.filter { $0.streamer.platform != platform } + current)
            .sorted { (order[$0.streamer] ?? .max) < (order[$1.streamer] ?? .max) }
    }

    private func notify(_ stream: LiveStream) {
        let id = notificationID(for: stream.streamer)
        notificationURLs[id] = stream.url

        // The coloured card first; when Droppy refuses it (the shelf is
        // open, too many HUDs this minute) the banner still gets through.
        if alertStyle == .colouredCard, presentCard(for: stream, id: id) { return }
        postBanner(for: stream, id: id)
    }

    /// A HUD card in Twitch purple or Kick green: the platform's colour on
    /// the leading tile and the symbol, the stream title under the name.
    private func presentCard(for stream: LiveStream, id: String) -> Bool {
        guard let host else { return false }
        let platform = stream.streamer.platform
        let title = String(format: String(dropletLocalized: "%@ is live"), stream.displayName)
        let message = [stream.title, stream.category ?? ""]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
        let url = stream.url
        let card = DropletHUDCard(
            title: title,
            message: message.isEmpty ? platform.displayName : message,
            art: DropletHUDArt {
                PlatformTile(platform: platform)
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
        if !stream.title.isEmpty { lines.append(stream.title) }
        if let category = stream.category {
            lines.append(String(format: String(dropletLocalized: "Category: %@"), category))
        }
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

    /// Fills the widget and presents one card with made-up channels, so the
    /// harness can draw every surface the way a user sees it.
    private func loadSampleStreams() {
        let samples = [
            LiveStream(streamer: Streamer(platform: .twitch, login: "pixelharbor"), displayName: "PixelHarbor",
                       title: "Speedrun practice, any% route", category: "Celeste", startedAt: .now, viewerCount: 1840),
            LiveStream(streamer: Streamer(platform: .kick, login: "nightowlcooks"), displayName: "nightowlcooks",
                       title: "Late night ramen from scratch", category: "Food & Drink", startedAt: .now, viewerCount: 512),
            LiveStream(streamer: Streamer(platform: .twitch, login: "lunadraws"), displayName: "LunaDraws",
                       title: "Painting commissions, come say hi", category: "Art", startedAt: .now, viewerCount: 233),
        ]
        streamers = samples.map(\.streamer) + [Streamer(platform: .kick, login: "trailrunner")]
        for platform in StreamPlatform.allCases {
            credentials[platform] = ClientCredentials(clientID: "sample", clientSecret: "sample")
            status[platform] = .ok(.now)
        }
        live = samples
        let card = ProcessInfo.processInfo.environment["STREAMNOTIFY_SAMPLE_CARD"] == "kick" ? samples[1] : samples[0]
        _ = presentCard(for: card, id: notificationID(for: card.streamer))
    }

    private func notificationID(for streamer: Streamer) -> String {
        "live-\(streamer.platform.rawValue)-\(streamer.login)"
    }

    private func refreshStatusPlaceholders() {
        for platform in StreamPlatform.allCases {
            if credentials[platform] == nil {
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
                    single: ShelfWidgetModeSize(width: 420, height: .fitting(range: 132...220)),
                    split: ShelfWidgetModeSize(width: 210, height: .fitting(range: 112...160)),
                    header: .standard
                )
            )
        ]
    }

    public func makeWidgetContent(_ id: ShelfWidgetID, layout: ShelfWidgetLayout) -> AnyView {
        AnyView(StreamnotifyWidget(droplet: self))
    }

    public func makeWidgetSettingsPopover(_ id: ShelfWidgetID) -> AnyView? { nil }
}

/// Who is live right now; a click on a row opens the stream.
private struct StreamnotifyWidget: View {
    @ObservedObject var droplet: StreamnotifyDroplet

    var body: some View {
        DropletWidgetComposition {
            ShelfWidgetScaffold("Stream Notify", systemImage: "dot.radiowaves.left.and.right") {
                checkButton
            } content: {
                content(maximumRows: 5)
            }
        } split: {
            ShelfWidgetScaffold("Stream Notify", systemImage: "dot.radiowaves.left.and.right") {
                checkButton
            } content: {
                content(maximumRows: 3)
            }
        }
    }

    @ViewBuilder
    private func content(maximumRows: Int) -> some View {
        if droplet.streamers.isEmpty || droplet.credentials.isEmpty {
            ShelfWidgetEmptyState(
                "Set up Stream Notify",
                systemImage: "person.crop.circle.badge.plus",
                message: "Add your streamers and API keys in Settings.",
                action: .init("Open Settings", systemImage: "gearshape") { droplet.openSettings() }
            )
        } else if droplet.live.isEmpty {
            ShelfWidgetEmptyState(
                "Nobody is live",
                systemImage: "moon.zzz",
                message: "You get a notification when someone goes live."
            )
        } else {
            ShelfWidgetRows(droplet.live, id: \.id, maximumRows: maximumRows) { stream in
                Button {
                    droplet.open(stream)
                } label: {
                    LiveRow(stream: stream)
                }
                .buttonStyle(.plain)
                .help(stream.title)
            }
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
}

/// One live stream on the shelf: a dot in the platform's colour, the name,
/// and the category at the trailing edge.
private struct LiveRow: View {
    let stream: LiveStream

    var body: some View {
        HStack(spacing: DroppySpacing.xsm) {
            Circle()
                .fill(stream.streamer.platform.brandColor)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text(verbatim: stream.displayName)
                .droppyWidgetText(.body)
                .lineLimit(1)
            Spacer(minLength: DroppySpacing.md)
            Text(verbatim: stream.category ?? stream.streamer.platform.displayName)
                .droppyWidgetText(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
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
