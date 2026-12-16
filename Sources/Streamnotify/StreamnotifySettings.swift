//
//  StreamnotifySettings.swift
//  Streamnotify
//
//  The droplet's page in Droppy's Settings: the streamers to watch, how
//  often to check, and each platform's developer app credentials.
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
            SettingsSearchEntry(title: "Streamers", keywords: ["twitch", "kick", "channel", "live", "stream"]),
            SettingsSearchEntry(title: "Check every", keywords: ["interval", "refresh"]),
            SettingsSearchEntry(title: "Client ID", keywords: ["api", "key", "secret", "twitch", "kick"]),
        ]
    }
}

private struct StreamnotifySettings: View {
    @ObservedObject var droplet: StreamnotifyDroplet

    @State private var newPlatform: StreamPlatform = .twitch
    @State private var newName = ""
    @State private var addFailed = false

    var body: some View {
        DropletSettingsPane {
            streamersSection
            notificationsSection
            ForEach(StreamPlatform.allCases) { platform in
                CredentialsSection(droplet: droplet, platform: platform)
            }
        }
    }

    // MARK: Streamers

    private var streamersSection: some View {
        DropletSettingsSection {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader(LocalizedStringKey(L("Streamers")))
                Text(verbatim: L("You get a notification when one of them goes live."))
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
        } content: {
            DropletSettingsCard {
                settingsUnifiedPickerRow(
                    title: L("Platform"),
                    subtitle: L("Where the channel streams."),
                    options: StreamPlatform.allCases,
                    groupPosition: .only,
                    isSelected: { $0 == newPlatform },
                    action: { newPlatform = $0 }
                ) { platform, selected, enabled in
                    settingsUnifiedSegmentLabel(
                        icon: platform == .twitch ? "play.tv" : "play.rectangle",
                        title: platform.displayName,
                        isSelected: selected,
                        isEnabled: enabled
                    )
                }
                DropletStackedRow(title: L("Add a channel")) {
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
                if droplet.streamers.isEmpty {
                    DropletControlRow(title: L("No streamers yet")) { EmptyView() }
                } else {
                    ForEach(droplet.streamers) { streamer in
                        DropletControlRow(title: streamer.login) {
                            HStack(spacing: 8) {
                                DropletValuePill(text: pillText(for: streamer))
                                Button {
                                    droplet.removeStreamer(streamer)
                                } label: {
                                    Image(systemName: "minus.circle")
                                }
                                .buttonStyle(.borderless)
                                .help(L("Remove"))
                                .accessibilityLabel(L("Remove"))
                            }
                        }
                    }
                }
            }
        }
    }

    private func pillText(for streamer: Streamer) -> String {
        let state = droplet.isLive(streamer) ? L("Live") : L("Offline")
        return "\(streamer.platform.displayName) · \(state)"
    }

    private func add() {
        if droplet.addStreamer(newName, on: newPlatform) {
            newName = ""
            addFailed = false
        } else {
            addFailed = true
        }
    }

    // MARK: Notifications

    private var notificationsSection: some View {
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

/// One platform's developer app: client ID and secret, kept in the Keychain.
private struct CredentialsSection: View {
    @ObservedObject var droplet: StreamnotifyDroplet
    let platform: StreamPlatform

    @State private var clientID = ""
    @State private var clientSecret = ""
    @State private var saveFailed = false
    @State private var loaded = false
    @FocusState private var focus: CredentialField.Field?

    private var saved: ClientCredentials? { droplet.credentials[platform] }

    var body: some View {
        DropletSettingsSection {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader(LocalizedStringKey(String(format: L("%@ access"), platform.displayName)))
                Text(verbatim: String(format: L("Create a free app in the %@ developer console and paste its client ID and secret."), platform.displayName))
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
        } content: {
            DropletSettingsCard {
                DropletControlRow(title: L("Status")) {
                    DropletValuePill(text: statusText)
                }
                DropletStackedRow(title: L("Client ID")) {
                    CredentialField(placeholder: L("Client ID"), text: $clientID, focus: $focus, field: .clientID) {
                        if canSave { save() }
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
                }
                DropletControlRow(title: L("Developer console")) {
                    HStack(spacing: 8) {
                        Button(L("Open")) { droplet.openDeveloperConsole(for: platform) }
                        if saved != nil {
                            Button(L("Remove"), role: .destructive) {
                                droplet.removeCredentials(for: platform)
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

    private var canSave: Bool {
        let id = clientID.trimmingCharacters(in: .whitespaces)
        guard !id.isEmpty else { return false }
        // A new secret, or a new ID for the secret already saved.
        return !clientSecret.isEmpty || (saved != nil && id != saved?.clientID)
    }

    private func save() {
        let secret = clientSecret.isEmpty ? (saved?.clientSecret ?? "") : clientSecret
        saveFailed = !droplet.saveCredentials(ClientCredentials(clientID: clientID, clientSecret: secret), for: platform)
        if !saveFailed {
            clientSecret = ""
            clientID = saved?.clientID ?? clientID
            focus = nil
        }
    }

    private var statusText: String {
        switch droplet.status[platform] ?? .notConfigured {
        case .notConfigured:
            return L("Not set up")
        case .idle:
            return L("Waiting for the first check")
        case .connected:
            return L("Connected. Add a channel to start checking.")
        case .ok(let date):
            return String(format: L("Checked at %@"), date.formatted(date: .omitted, time: .shortened))
        case .failed(let message):
            return message
        }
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
