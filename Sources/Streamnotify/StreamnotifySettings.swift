//
//  StreamnotifySettings.swift
//  Streamnotify
//
//  The droplet's page in Droppy's Settings: the Twitch account, every
//  followed channel with its bell, the notch list and how often to check.
//

import DroppyKit
import SwiftUI

/// The droplet's own words, in Droppy's language when the catalog has it.
func L(_ key: String) -> String { String(dropletLocalized: key) }

extension StreamnotifyDroplet: SettingsPaneProviding {
    public func makeSettingsPane(context: SettingsPaneContext) -> AnyView {
        AnyView(StreamnotifySettings(droplet: self))
    }

    public var settingsSearchEntries: [SettingsSearchEntry] {
        [
            SettingsSearchEntry(title: "Twitch account", keywords: ["twitch", "login", "sign in", "connect", "follow"]),
            SettingsSearchEntry(title: "Following", keywords: ["streamer", "channel", "bell", "live", "alert"]),
            SettingsSearchEntry(title: "In the notch", keywords: ["scroll", "horizontal", "vertical", "offline", "widget"]),
            SettingsSearchEntry(title: "Live alerts", keywords: ["card", "notification", "interval", "check", "watch"]),
            SettingsSearchEntry(title: "Games", keywords: ["game", "category", "switch", "change"]),
            SettingsSearchEntry(title: "Quiet hours", keywords: ["night", "sleep", "focus", "quiet"]),
        ]
    }
}

private struct StreamnotifySettings: View {
    @ObservedObject var droplet: StreamnotifyDroplet

    var body: some View {
        DropletSettingsPane {
            TwitchAccountSection(droplet: droplet)
            if droplet.session != nil {
                FollowingSection(droplet: droplet)
            }
            notchSection
            alertsSection
            gamesSection
            quietHoursSection
        }
    }

    // MARK: In the notch

    private var notchSection: some View {
        DropletSettingsSection {
            settingsSectionHeader(LocalizedStringKey(L("In the notch")))
        } content: {
            DropletSettingsCard {
                settingsUnifiedPickerRow(
                    title: L("Scroll direction"),
                    subtitle: L("How the list in the notch scrolls."),
                    options: StreamnotifyDroplet.ScrollDirection.allCases,
                    groupPosition: .only,
                    isSelected: { $0 == droplet.scrollDirection },
                    action: { droplet.scrollDirection = $0 }
                ) { direction, selected, enabled in
                    settingsUnifiedSegmentLabel(
                        icon: direction == .vertical ? "arrow.up.arrow.down" : "arrow.left.arrow.right",
                        title: direction == .vertical ? L("Vertical") : L("Horizontal"),
                        isSelected: selected,
                        isEnabled: enabled
                    )
                }
                DropletToggleRow(
                    title: L("Show offline channels"),
                    subtitle: L("Off: only channels that are live right now."),
                    isOn: $droplet.showsOffline
                )
                DropletToggleRow(
                    title: L("Live count in the Command Center"),
                    subtitle: L("A tile under Droppy's menu bar icon shows how many are live and opens the list."),
                    isOn: $droplet.menuBarCount
                )
            }
        }
    }

    /// "30 s", "1 min", "1.5 min".
    private var intervalText: String {
        let minutes = droplet.checkIntervalMinutes
        if minutes < 1 { return String(format: L("%lld s"), Int(minutes * 60)) }
        if minutes == minutes.rounded() { return String(format: L("%lld min"), Int(minutes)) }
        return "\(minutes.formatted(.number.precision(.fractionLength(1)))) min"
    }

    // MARK: Alerts

    private var alertsSection: some View {
        DropletSettingsSection {
            settingsSectionHeader(LocalizedStringKey(L("Live alerts")))
        } content: {
            DropletSettingsCard {
                settingsUnifiedPickerRow(
                    title: L("Alert style"),
                    subtitle: L("How a stream going live is shown."),
                    options: StreamnotifyDroplet.AlertStyle.allCases,
                    groupPosition: .only,
                    isSelected: { $0 == droplet.alertStyle },
                    action: { droplet.alertStyle = $0 }
                ) { style, selected, enabled in
                    settingsUnifiedSegmentLabel(
                        icon: style == .colouredCard ? "rectangle.inset.filled" : "bell.badge",
                        title: style == .colouredCard ? L("Card") : L("Notification"),
                        isSelected: selected,
                        isEnabled: enabled
                    )
                }
                DropletSliderRow(
                    title: L("Check every"),
                    value: intervalText,
                    binding: $droplet.checkIntervalMinutes,
                    range: 0.5...15,
                    step: 0.5
                )
                DropletToggleRow(
                    title: L("Bell on for new follows"),
                    subtitle: L("Channels you follow from now on get alerts right away."),
                    isOn: $droplet.newFollowsRing
                )
                DropletToggleRow(
                    title: L("Notify about streams already live"),
                    subtitle: L("Also notify for streams that were live before Droppy started."),
                    isOn: $droplet.notifyAlreadyLive
                )
                watchPicker
            }
        }
    }

    // MARK: Games

    private var gamesSection: some View {
        DropletSettingsSection {
            settingsSectionHeader(LocalizedStringKey(L("Games")))
        } content: {
            DropletSettingsCard {
                DropletToggleRow(
                    title: L("Alert when the game changes"),
                    subtitle: L("Get another card when a live channel switches to a different game, for example from Fortnite to Just Chatting."),
                    isOn: $droplet.gameChangeAlerts
                )
                DropletToggleRow(
                    title: L("Only alert for certain games"),
                    subtitle: L("Skip streams in any other game. The notch still shows everyone who is live."),
                    isOn: $droplet.categoryFilterOn
                )
                if droplet.categoryFilterOn {
                    DropletStackedRow(title: L("Games")) {
                        VStack(alignment: .leading, spacing: 6) {
                            TextField("", text: $droplet.categories, prompt: Text(verbatim: L("Fortnite, Just Chatting, Minecraft")))
                                .labelsHidden()
                                .textFieldStyle(.plain)
                                .autocorrectionDisabled()
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .dropletGlassTextField()
                            Text(verbatim: L("Separate with commas. A part of the name is enough."))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    // MARK: Quiet hours

    private var quietHoursSection: some View {
        DropletSettingsSection {
            settingsSectionHeader(LocalizedStringKey(L("Quiet hours")))
        } content: {
            DropletSettingsCard {
                DropletToggleRow(
                    title: L("Pause alerts at night"),
                    subtitle: L("No cards during these hours. The notch still shows who is live."),
                    isOn: $droplet.quietHoursOn
                )
                if droplet.quietHoursOn {
                    DropletControlRow(title: L("From")) {
                        TimePicker(minutes: $droplet.quietFrom)
                    }
                    DropletControlRow(title: L("Until")) {
                        TimePicker(minutes: $droplet.quietTo)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var watchPicker: some View {
        if droplet.hasTwitchApp {
            settingsUnifiedPickerRow(
                title: L("Watch opens"),
                subtitle: L("Where a stream opens from a card or the list."),
                options: StreamnotifyDroplet.WatchTarget.allCases,
                groupPosition: .only,
                isSelected: { $0 == droplet.watchTarget },
                action: { droplet.watchTarget = $0 }
            ) { target, selected, enabled in
                settingsUnifiedSegmentLabel(
                    icon: target == .browser ? "safari" : "app",
                    title: target == .browser ? L("Browser") : L("Twitch app"),
                    isSelected: selected,
                    isEnabled: enabled
                )
            }
        }
    }
}

/// Sign in with Twitch: a code to confirm on twitch.tv/activate.
private struct TwitchAccountSection: View {
    @ObservedObject var droplet: StreamnotifyDroplet

    var body: some View {
        DropletSettingsSection {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader(LocalizedStringKey(L("Twitch account")))
                Text(verbatim: L("Connect once and every channel you follow shows up here and in the notch."))
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
        } content: {
            DropletSettingsCard {
                if let session = droplet.session {
                    HStack(spacing: 10) {
                        AccountPicture(image: droplet.avatars["me"], name: session.displayName)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: session.displayName)
                                .font(.body.weight(.semibold))
                            Text(verbatim: statusText)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        Button(L("Check now")) { droplet.checkNow() }
                            .disabled(droplet.isChecking)
                        Button(L("Disconnect"), role: .destructive) { droplet.disconnectTwitch() }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                } else {
                    switch droplet.signIn {
                    case .none:
                        DropletControlRow(title: notConnectedText) {
                            Button(L("Connect Twitch")) { droplet.connectTwitch() }
                        }
                    case .starting:
                        DropletControlRow(title: L("Asking Twitch for a code…")) {
                            ProgressView().controlSize(.small)
                        }
                    case .waiting(let code):
                        DropletStackedRow(title: L("Enter this code on twitch.tv/activate")) {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(verbatim: code.userCode)
                                    .font(.system(size: 26, weight: .bold, design: .monospaced))
                                    .textSelection(.enabled)
                                Text(verbatim: L("Waiting for you to confirm on Twitch…"))
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        DropletControlRow(title: L("Twitch")) {
                            HStack(spacing: 8) {
                                Button(L("Cancel")) { droplet.cancelTwitchSignIn() }
                                Button(L("Copy code")) { droplet.copyActivationCode() }
                                Button(L("Open Twitch")) { droplet.openActivationPage() }
                            }
                        }
                    case .failed(let message):
                        DropletControlRow(title: message) {
                            Button(L("Try again")) { droplet.connectTwitch() }
                        }
                    }
                }
            }
        }
    }

    private var notConnectedText: String {
        if case .failed(let message) = droplet.status { return message }
        return L("Not connected")
    }

    private var statusText: String {
        switch droplet.status {
        case .signedOut: return L("Not connected")
        case .checking: return L("Checking…")
        case .ok(let date):
            let checked = String(format: L("Checked at %@"), date.formatted(date: .omitted, time: .shortened))
            return "\(String(format: L("%lld follows"), droplet.follows.count)) · \(checked)"
        case .failed(let message): return message
        }
    }
}

/// The signed-in account's picture, or its initial.
private struct AccountPicture: View {
    let image: NSImage?
    let name: String

    var body: some View {
        ZStack {
            Circle().fill(Twitch.purple)
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Text(verbatim: String(name.prefix(1)).uppercased())
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: 34, height: 34)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

/// Every followed channel with its bell: a filter, a search and a list that
/// only builds the rows on screen.
private struct FollowingSection: View {
    @ObservedObject var droplet: StreamnotifyDroplet
    @State private var query = ""
    @State private var filter: StreamnotifyDroplet.ListFilter = .all

    private var shown: [StreamnotifyDroplet.Row] {
        let text = query.trimmingCharacters(in: .whitespaces)
        return droplet.rows.filter { row in
            switch filter {
            case .all: break
            case .live: if !row.isLive { return false }
            case .bells: if !row.alertsOn { return false }
            }
            return text.isEmpty
                || row.channel.displayName.localizedCaseInsensitiveContains(text)
                || row.channel.login.localizedCaseInsensitiveContains(text)
        }
    }

    var body: some View {
        DropletSettingsSection {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader(LocalizedStringKey(L("Following")))
                Text(verbatim: L("Turn on the bell for a channel to get a card in the notch the moment it goes live."))
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
        } content: {
            DropletSettingsCard {
                settingsUnifiedPickerRow(
                    title: L("Show"),
                    subtitle: L("Which channels the list shows."),
                    options: StreamnotifyDroplet.ListFilter.allCases,
                    groupPosition: .only,
                    isSelected: { $0 == filter },
                    action: { filter = $0 }
                ) { option, selected, enabled in
                    settingsUnifiedSegmentLabel(
                        icon: icon(option),
                        title: title(option),
                        isSelected: selected,
                        isEnabled: enabled
                    )
                }
                DropletStackedRow(title: L("Search")) {
                    TextField("", text: $query, prompt: Text(verbatim: L("Channel name")))
                        .labelsHidden()
                        .textFieldStyle(.plain)
                        .autocorrectionDisabled()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .dropletGlassTextField()
                }
                DropletControlRow(title: String(format: L("%lld of %lld bells on"), droplet.alerts.count, droplet.follows.count)) {
                    HStack(spacing: 8) {
                        Button(L("All on")) { droplet.setAllAlerts(true) }
                        Button(L("All off")) { droplet.setAllAlerts(false) }
                    }
                }
                list
            }
        }
    }

    @ViewBuilder
    private var list: some View {
        let rows = shown
        if rows.isEmpty {
            Text(verbatim: droplet.follows.isEmpty ? L("Nobody here yet") : L("No channel matches."))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 18)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { row in
                        FollowingRow(droplet: droplet, row: row)
                    }
                }
            }
            .frame(height: min(CGFloat(rows.count) * 46, 368))
        }
    }

    private func icon(_ option: StreamnotifyDroplet.ListFilter) -> String {
        switch option {
        case .all: "person.2"
        case .live: "dot.radiowaves.left.and.right"
        case .bells: "bell"
        }
    }

    private func title(_ option: StreamnotifyDroplet.ListFilter) -> String {
        switch option {
        case .all: String(format: L("All (%lld)"), droplet.follows.count)
        case .live: String(format: L("Live (%lld)"), droplet.liveCount)
        case .bells: L("Bells on")
        }
    }
}

/// One followed channel: picture, name, live state, bell.
private struct FollowingRow: View {
    @ObservedObject var droplet: StreamnotifyDroplet
    let row: StreamnotifyDroplet.Row

    var body: some View {
        HStack(spacing: 10) {
            ChannelAvatar(channel: row.channel, image: row.avatar, isLive: row.isLive, size: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: row.channel.displayName)
                    .lineLimit(1)
                Text(verbatim: subtitle)
                    .font(.callout)
                    .foregroundStyle(row.isLive ? ChannelAvatar.liveRed : .secondary)
                    .lineLimit(1)
            }
            .opacity(row.isLive ? 1 : 0.75)
            Spacer(minLength: 8)
            Button {
                droplet.open(row.channel)
            } label: {
                Image(systemName: "arrow.up.right.square")
            }
            .buttonStyle(.borderless)
            .help(L("Open on Twitch"))
            .accessibilityLabel(L("Open on Twitch"))
            Button {
                droplet.setAlerts(!row.alertsOn, for: row.channel)
            } label: {
                Image(systemName: row.alertsOn ? "bell.fill" : "bell.slash")
                    .foregroundStyle(row.alertsOn ? ChannelAvatar.bellYellow : Color.secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help(row.alertsOn ? L("Alerts on") : L("Alerts off"))
            .accessibilityLabel(row.alertsOn ? L("Alerts on") : L("Alerts off"))
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
    }

    private var subtitle: String {
        guard let stream = row.stream else { return L("Offline") }
        var parts = [L("Live")]
        if let category = stream.category { parts.append(category) }
        if let time = uptime(since: stream.startedAt) { parts.append(time) }
        if let viewers = stream.viewerCount {
            parts.append(String(format: L("%@ watching"), viewers.formatted(.number.notation(.compactName))))
        }
        return parts.joined(separator: " · ")
    }
}

/// A time of day as minutes after midnight, edited with the system picker.
private struct TimePicker: View {
    @Binding var minutes: Int

    var body: some View {
        DatePicker("", selection: Binding(
            get: { Calendar.current.startOfDay(for: .now).addingTimeInterval(TimeInterval(minutes * 60)) },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            }
        ), displayedComponents: .hourAndMinute)
        .labelsHidden()
        .datePickerStyle(.field)
        .fixedSize()
    }
}
