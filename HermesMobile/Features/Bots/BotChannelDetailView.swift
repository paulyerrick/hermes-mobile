import HermesKit
import SwiftUI

/// One channel of one bot: its state in words, where it delivers, the switch
/// that turns it on or off, and which of its settings are filled in.
///
/// Settings hold keys and passwords, so this screen only ever says whether
/// each is set. It never shows, reveals or edits one.
struct BotChannelDetailView: View {
    let botName: String
    let channelID: String

    @Environment(AppModel.self) private var app
    @Environment(BotsStore.self) private var store
    @State private var confirmation: BotConfirmation?

    private var bot: BotProfile? { store.bot(named: botName) }
    private var botDisplayName: String { bot.map { BotWording.name($0, agentName: app.agentName) } ?? botName }

    var body: some View {
        Group {
            if let channel = store.channel(channelID, of: botName) {
                content(channel)
            } else {
                LoaderView(store.channels(for: botName), loadingLabel: "Loading channel…", retry: reload) { _ in
                    EmptyStateView(
                        symbol: "bubble.left.and.exclamationmark.bubble.right", title: "This channel is gone",
                        message: "Hermes on your Mac no longer lists it for \(botDisplayName).")
                }
            }
        }
        .hermesScreenBackground()
        .navigationTitle(store.channel(channelID, of: botName)?.name ?? "Channel")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: app.changes(.platforms)) {
            await reload()
            await applyLaunchAction()
        }
    }

    private func content(_ channel: MessagingPlatform) -> some View {
        BotsLaunchScroll(screen: .channel) { list(channel) }
    }

    private func list(_ channel: MessagingPlatform) -> some View {
        List {
            Section {
                state(channel)
                    .botListRow()
                    .listRowSeparator(.hidden, edges: .top)
                if let changed = channel.updatedAt {
                    KeyValueRow("Last changed") {
                        RelativeTimeText(changed, style: .long)
                            .font(.hermesSubheadline)
                            .foregroundStyle(.hermesInk)
                    }
                    .botListRow()
                }
                KeyValueRow("Home chat", value: BotWording.homeChat(of: channel) ?? "None set")
                    .botListRow()
                BotFootnoteRow("The home chat is where \(botDisplayName) sends things on its own: the results of scheduled jobs, and notices.")
            }
            switchSection(channel)
            settingsSection(channel)
            if let guide = channel.docsURL {
                BotSection("Help", id: "help") {
                    Link(destination: guide) {
                        BotShortcutRow(title: "Setup guide", detail: guide.host(), symbol: "arrow.up.right")
                    }
                    .botListRow()
                    .accessibilityHint("Opens in your browser")
                }
            }
        }
        .hermesListStyle()
        .refreshable { await reload() }
    }

    // MARK: State

    private func state(_ channel: MessagingPlatform) -> some View {
        let words = BotChannelWords(channel)
        return VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                StatusDot(words.dot)
                Text(words.word)
                    .font(.hermesHeadline)
                    .foregroundStyle(.hermesInk)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("State: \(words.word)")
            if let explanation = words.explanation {
                Text(explanation)
                    .font(.hermesSubheadline)
                    .foregroundStyle(.hermesInkSecondary)
                    .textSelection(.enabled)
            }
            if let description = BotWording.clean(channel.description) {
                Text(description)
                    .font(.hermesFootnote)
                    .foregroundStyle(.hermesInkTertiary)
                    .padding(.top, Spacing.xxs)
            }
            if channel.disabledByRelay {
                Text("Hermes Relay has switched this channel off for this bot.")
                    .font(.hermesFootnote)
                    .foregroundStyle(.hermesInkSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: On and off

    private func switchSection(_ channel: MessagingPlatform) -> some View {
        BotSection("On or off", id: "switch") {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Toggle(isOn: Binding(get: { channel.enabled }, set: { askToSwitch(channel, on: $0) })) {
                    Text("Use \(channel.name)")
                        .font(.hermesBody)
                        .foregroundStyle(.hermesInk)
                }
                .tint(.hermesAccentFill)
                .disabled(store.isChannelBusy(channelID, bot: botName))
                .botSwitchConfirmation($confirmation)
                Text("Hermes applies a change straight away when it can. When it can’t, the change waits for the next restart of \(botDisplayName)’s service, which you can do here.")
                    .font(.hermesFootnote)
                    .foregroundStyle(.hermesInkTertiary)
            }
            .botListRow()
            if let notice = store.channelNotice(channelID, bot: botName) {
                BotNoticeBanner(notice: notice) { store.clearChannelNotice(channelID, bot: botName) }
                    .botListRow()
                    .listRowSeparator(.hidden)
            }
            if let bot {
                BotServiceSection(bot: bot, screen: .channel, style: .restartOnly)
                    .botListRow()
            }
        }
    }

    private func askToSwitch(_ channel: MessagingPlatform, on: Bool) {
        guard on != channel.enabled else { return }
        let bot = botDisplayName
        if on {
            let needsSetup = channel.configured ? "" : " It still needs its settings entered on your Mac before it can connect."
            confirmation = BotConfirmation(
                title: "Switch on \(channel.name)?",
                message: "\(bot) starts answering on \(channel.name).\(needsSetup) If Hermes can’t connect it straight away, it connects the next time \(bot)’s service restarts.",
                confirmTitle: "Switch on"
            ) { Task { await store.setChannel(channelID, of: botName, enabled: true) } }
        } else {
            confirmation = BotConfirmation(
                title: "Switch off \(channel.name)?",
                message: "\(bot) stops answering on \(channel.name) until you switch it back on. Its settings are kept. If Hermes can’t apply this straight away, it takes effect the next time \(bot)’s service restarts.",
                confirmTitle: "Switch off", isDestructive: true
            ) { Task { await store.setChannel(channelID, of: botName, enabled: false) } }
        }
    }

    // MARK: Settings

    @ViewBuilder private func settingsSection(_ channel: MessagingPlatform) -> some View {
        let main = channel.settings.filter { !$0.advanced }
        let advanced = channel.settings.filter(\.advanced)
        if channel.settings.isEmpty {
            BotSection("Settings", id: "settings") {
                Text("This channel has no settings of its own.")
                    .font(.hermesSubheadline)
                    .foregroundStyle(.hermesInkSecondary)
                    .botListRow()
            }
        } else {
            BotSection("Settings", count: main.count, id: "settings") {
                ForEach(main) { BotChannelSettingRow(setting: $0).botListRow() }
                if advanced.isEmpty { BotFootnoteRow(Self.settingsNote) }
            }
            if !advanced.isEmpty {
                BotSection("Advanced settings", count: advanced.count, id: "advanced") {
                    ForEach(advanced) { BotChannelSettingRow(setting: $0).botListRow() }
                    BotFootnoteRow(Self.settingsNote)
                }
            }
        }
    }

    private static let settingsNote = "Settings hold keys and passwords, so they are entered in Hermes on your Mac. This phone only sees whether each one is set."

    // MARK: Loading and launch routes

    private func reload() async {
        async let channels: Void = store.reloadChannels(of: botName)
        async let service: Void = store.reloadServiceStatus(of: botName)
        _ = await (channels, service)
    }

    private func applyLaunchAction() async {
        guard let action = BotsLaunch.take([.confirmToggle, .saved, .runToggle], on: .channel),
              let channel = store.channel(channelID, of: botName)
        else { return }
        await BotsLaunch.settle()
        switch action {
        case .confirmToggle: askToSwitch(channel, on: !channel.enabled)
        // Handed out only with canned data: see `BotsLaunch.take`.
        case .runToggle: await store.setChannel(channelID, of: botName, enabled: !channel.enabled)
        #if DEBUG
        case .saved: store.debugShowChannelNotice(BotsSample.restartNotice, for: channelID, bot: botName)
        #endif
        default: break
        }
    }
}

/// One setting of a channel: its name, what it is for, and whether it is filled in.
struct BotChannelSettingRow: View {
    let setting: PlatformSetting

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.xs))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Spacing.md))
        layout {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(setting.key)
                    .font(.hermesMonoSmall)
                    .foregroundStyle(.hermesInk)
                if let description = BotWording.clean(setting.description) {
                    Text(description)
                        .font(.hermesFootnote)
                        .foregroundStyle(.hermesInkSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: dynamicTypeSize.isAccessibilitySize ? .leading : .trailing, spacing: Spacing.xs) {
                StatusDot(dot, label: word)
                if setting.isSet, let masked = setting.redactedValue.map(BotWording.masked), !masked.isEmpty {
                    Text(masked)
                        .font(.hermesMonoSmall)
                        .foregroundStyle(.hermesInkTertiary)
                        .accessibilityLabel("Masked value \(masked)")
                }
            }
            .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: false)
        }
        .accessibilityElement(children: .combine)
    }

    private var dot: StatusDot.Status {
        if setting.isSet { return .ok }
        return setting.required ? .warn : .idle
    }

    private var word: String {
        if setting.isSet { return "Set" }
        return setting.required ? "Not set, needed" : "Not set"
    }
}

#if DEBUG
#Preview("Channel: connected") {
    NavigationStack { BotChannelDetailView(botName: "default", channelID: "telegram") }
        .environment(BotsSample.store(.several))
        .environment(AppModel.preview(status: .connected))
}

#Preview("Channel: needs attention") {
    NavigationStack { BotChannelDetailView(botName: "default", channelID: "discord") }
        .environment(BotsSample.store(.several))
        .environment(AppModel.preview(status: .connected))
}

#Preview("Channel: off") {
    NavigationStack { BotChannelDetailView(botName: "default", channelID: "whatsapp") }
        .environment(BotsSample.store(.several))
        .environment(AppModel.preview(status: .connected))
}
#endif
