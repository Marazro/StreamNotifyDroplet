//
//  StreamnotifySettings.swift
//  Streamnotify
//
//  The droplet's page in Droppy's Settings: the Twitch account, every
//  followed channel with its bell, the Kick channels and Kick's developer
//  app, and how often to check.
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
            SettingsSearchEntry(title: "Kick", keywords: ["kick", "channel", "client id", "secret", "api"]),
            SettingsSearchEntry(title: "Check every", keywords: ["interval", "refresh"]),
        ]
    }
}

private struct StreamnotifySettings: View {
    @ObservedObject var droplet: StreamnotifyDroplet

    @State private var filter = ""

    var body: some View {
        DropletSettingsPane {
            TwitchAccountSection(droplet: droplet)
            followingSection
            KickSection(droplet: droplet)
            checkingSection
        }
    }

    // MARK: Following

    private var filteredRows: [StreamnotifyDroplet.Row] {
        let rows = droplet.rows
        let query = filter.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return rows }
        return rows.filter {
            $0.channel.displayName.localizedCaseInsensitiveContains(query)
                || $0.channel.login.localizedCaseInsensitiveContains(query)
        }
    }

    private var followingSection: some View {
        DropletSettingsSection {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader(LocalizedStringKey(L("Following")))
                Text(verbatim: L("Turn on the bell for a channel to get a card in the notch the moment it goes live."))
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
        } content: {
            DropletSettingsCard {
                if droplet.rows.isEmpty {
                    DropletControlRow(title: droplet.hasAnySource ? L("Nobody here yet") : L("Connect Twitch to see everyone you follow.")) {
                        EmptyView()
                    }
                } else {
                    DropletStackedRow(title: L("Search")) {
                        TextField("", text: $filter, prompt: Text(verbatim: L("Channel name")))
                            .labelsHidden()
                            .textFieldStyle(.plain)
                            .autocorrectionDisabled()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .dropletGlassTextField()
                    }
                    DropletControlRow(title: L("All bells")) {
                        HStack(spacing: 8) {
                            Button(L("All on")) { droplet.setAllAlerts(true) }
                            Button(L("All off")) { droplet.setAllAlerts(false) }
                        }
                    }
                    ForEach(filteredRows) { row in
                        FollowingRow(droplet: droplet, row: row)
                    }
                }
            }
        }
    }

    // MARK: Checking

    private var checkingSection: some View {
        DropletSettingsSection {
            settingsSectionHeader(LocalizedStringKey(L("Checking")))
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
                        icon: style == .colouredCard ? "paintpalette" : "bell.badge",
                        title: style == .colouredCard ? L("Coloured card") : L("Notification"),
                        isSelected: selected,
                        isEnabled: enabled
                    )
                }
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
                DropletSliderRow(
                    title: L("Check every"),
                    value: String(format: L("%lld min"), Int(droplet.checkIntervalMinutes)),
                    binding: $droplet.checkIntervalMinutes,
                    range: 1...15
                )
                DropletToggleRow(
                    title: L("Notify about streams already live"),
                    subtitle: L("Also notify for streams that were live before Droppy started."),
                    isOn: $droplet.notifyAlreadyLive
                )
                DropletControlRow(title: L("Check now")) {
                    Button(L("Check")) { droplet.checkNow() }
                        .disabled(droplet.isChecking)
                }
            }
        }
    }
}

/// One followed channel: avatar, name, live state, bell; Kick ones can be
/// removed.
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
            Spacer(minLength: 8)
            if row.channel.platform == .kick {
                Button {
                    droplet.removeKickChannel(row.channel)
                } label: {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless)
                .help(L("Remove"))
                .accessibilityLabel(L("Remove"))
            }
            Button {
                droplet.setAlerts(!row.alertsOn, for: row.channel)
            } label: {
                Image(systemName: row.alertsOn ? "bell.fill" : "bell.slash")
                    .foregroundStyle(row.alertsOn ? Color.accentColor : Color.secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help(row.alertsOn ? L("Alerts on") : L("Alerts off"))
            .accessibilityLabel(row.alertsOn ? L("Alerts on") : L("Alerts off"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .opacity(row.isLive ? 1 : 0.7)
    }

    private var subtitle: String {
        let platform = row.channel.platform.displayName
        guard let stream = row.stream else { return "\(platform) · \(L("Offline"))" }
        var parts = ["\(L("Live")) · \(platform)"]
        if let category = stream.category { parts.append(category) }
        if let viewers = stream.viewerCount {
            parts.append(String(format: L("%@ watching"), viewers.formatted(.number.notation(.compactName))))
        }
        return parts.joined(separator: " · ")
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
                if let session = droplet.twitchSession {
                    DropletControlRow(title: session.displayName) {
                        HStack(spacing: 8) {
                            if let me = droplet.avatars["me"] {
                                Image(nsImage: me)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 24, height: 24)
                                    .clipShape(Circle())
                                    .accessibilityHidden(true)
                            }
                            DropletValuePill(text: statusText)
                            Button(L("Disconnect"), role: .destructive) { droplet.disconnectTwitch() }
                        }
                    }
                } else {
                    switch droplet.signIn {
                    case .none:
                        DropletControlRow(title: L("Not connected")) {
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

    private var statusText: String {
        statusDescription(droplet.status[.twitch] ?? .notConfigured)
    }
}

/// Kick: channels by name or link, and the user's own developer app.
private struct KickSection: View {
    @ObservedObject var droplet: StreamnotifyDroplet

    @State private var newName = ""
    @State private var addFailed = false
    @State private var clientID = ""
    @State private var clientSecret = ""
    @State private var saveFailed = false
    @State private var loaded = false
    @FocusState private var focus: CredentialField.Field?

    private var saved: ClientCredentials? { droplet.kickCredentials }

    var body: some View {
        DropletSettingsSection {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader(LocalizedStringKey(L("Kick")))
                Text(verbatim: L("Kick does not share who you follow, so add Kick channels here, or drop a kick.com link on the widget."))
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
        } content: {
            DropletSettingsCard {
                DropletStackedRow(title: L("Add a Kick channel")) {
                    VStack(alignment: .leading, spacing: 4) {
                        DropletActionTextField(
                            L("Channel name or link"),
                            text: $newName,
                            actionIcon: "plus",
                            actionHelp: L("Add"),
                            canSubmit: !newName.trimmingCharacters(in: .whitespaces).isEmpty
                        ) {
                            add()
                        }
                        if addFailed {
                            Text(verbatim: L("That is not a channel name, or it is already on the list."))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                DropletControlRow(title: L("Status")) {
                    DropletValuePill(text: statusDescription(droplet.status[.kick] ?? .notConfigured))
                }
                DropletStackedRow(title: L("Client ID")) {
                    VStack(alignment: .leading, spacing: 4) {
                        CredentialField(placeholder: L("Client ID"), text: $clientID, focus: $focus, field: .clientID) {
                            if canSave { save() }
                        }
                        if idLooksWrong {
                            Text(verbatim: L("This does not look like a Kick client ID. It has 26 capital letters and digits, for example 01ABC…"))
                                .font(.callout)
                                .foregroundStyle(.orange)
                        }
                    }
                }
                DropletStackedRow(title: L("Client secret")) {
                    CredentialField(
                        placeholder: saved == nil ? L("Client secret") : L("Saved in the Keychain"),
                        text: $clientSecret,
                        focus: $focus,
                        field: .clientSecret
                    ) {
                        if canSave { save() }
                    }
                    if secretLooksWrong {
                        Text(verbatim: L("This is the client ID, not the secret. On kick.com, click the eye or copy button next to Client Secret."))
                            .font(.callout)
                            .foregroundStyle(.orange)
                    }
                }
                DropletControlRow(title: L("Kick developer app")) {
                    HStack(spacing: 8) {
                        Button(L("Open")) { droplet.openKickDeveloperConsole() }
                        if saved != nil {
                            Button(L("Remove"), role: .destructive) {
                                droplet.removeKickCredentials()
                                clientID = ""
                                clientSecret = ""
                            }
                        }
                        Button(L("Save")) { save() }
                            .disabled(!canSave)
                    }
                }
                if saveFailed {
                    DropletControlRow(title: L("The credentials could not be saved.")) { EmptyView() }
                }
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            clientID = saved?.clientID ?? ""
        }
    }

    private var idLooksWrong: Bool {
        let id = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        return !id.isEmpty && !ClientCredentials.looksLikeKickClientID(id)
    }

    /// The client ID pasted into the secret field (it happened): Kick's
    /// secrets are long hex strings, never a 26-character ID.
    private var secretLooksWrong: Bool {
        let secret = clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        return !secret.isEmpty && (ClientCredentials.looksLikeKickClientID(secret)
            || secret == clientID.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private var canSave: Bool {
        let id = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, !secretLooksWrong else { return false }
        // A new secret, or a new ID for the secret already saved.
        return !clientSecret.isEmpty || (saved != nil && id != saved?.clientID)
    }

    private func add() {
        if droplet.addKickChannel(newName) {
            newName = ""
            addFailed = false
        } else {
            addFailed = true
        }
    }

    private func save() {
        let secret = clientSecret.isEmpty ? (saved?.clientSecret ?? "") : clientSecret
        saveFailed = !droplet.saveKickCredentials(ClientCredentials(clientID: clientID, clientSecret: secret))
        if !saveFailed {
            clientSecret = ""
            clientID = saved?.clientID ?? clientID
            focus = nil
        }
    }
}

private func statusDescription(_ status: StreamnotifyDroplet.PlatformStatus) -> String {
    switch status {
    case .notConfigured:
        return L("Not set up")
    case .idle:
        return L("Checking…")
    case .connected:
        return L("Connected. Add a channel to start checking.")
    case .ok(let date):
        return String(format: L("Checked at %@"), date.formatted(date: .omitted, time: .shortened))
    case .failed(let message):
        return message
    }
}

/// A plain one-line field in Droppy's glass capsule. The caret starts at the
/// leading edge and a click anywhere on the capsule focuses it. The secret
/// is a plain field on purpose: a secure field makes macOS offer its
/// password manager, and the secret is not a password. It is cleared as
/// soon as it is saved.
private struct CredentialField: View {
    enum Field: Hashable { case clientID, clientSecret }

    let placeholder: String
    @Binding var text: String
    var focus: FocusState<Field?>.Binding
    let field: Field
    let onSubmit: () -> Void

    var body: some View {
        TextField("", text: $text, prompt: Text(verbatim: placeholder))
            .labelsHidden()
            .textFieldStyle(.plain)
            .multilineTextAlignment(.leading)
            .autocorrectionDisabled()
            .textContentType(nil)
            .focused(focus, equals: field)
            .onSubmit(onSubmit)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dropletGlassTextField()
            .contentShape(Capsule(style: .continuous))
            .onTapGesture { focus.wrappedValue = field }
    }
}
