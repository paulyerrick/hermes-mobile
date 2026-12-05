import HermesKit
import SwiftUI

/// Every channel Hermes knows how to answer on, for one bot: the ones that are
/// on first, then the ones that are ready but off, then the rest.
struct BotAllChannelsView: View {
    let botName: String

    @Environment(AppModel.self) private var app
    @Environment(BotsStore.self) private var store
    /// The channel opened from this list.
    @State private var opened: BotsRoute?

    var body: some View {
        LoaderView(store.channels(for: botName), loadingLabel: "Loading channels…", retry: reload) { list in
            if list.platforms.isEmpty {
                EmptyStateView(
                    symbol: "bubble.left.and.exclamationmark.bubble.right", title: "No channels",
                    message: "Hermes on your Mac didn’t list any channels. Messaging channels such as Telegram appear here once Hermes offers them.",
                    actionTitle: "Check again"
                ) { Task { await reload() } }
            } else {
                channelList(list)
            }
        }
        .hermesScreenBackground()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $opened) { BotsDestination(route: $0, store: store) }
        .task(id: app.changes(.platforms)) { await reload() }
        .task {
            guard let next = BotsLaunch.takeNext(from: .channels, bot: botName) else { return }
            await BotsLaunch.settle()
            opened = next
        }
    }

    /// Names the bot only when there is more than one to confuse it with.
    private var title: String {
        guard store.hasSeveralBots, let bot = store.bot(named: botName) else { return "All channels" }
        return "\(BotWording.name(bot, agentName: app.agentName)): channels"
    }

    private func channelList(_ list: MessagingPlatformList) -> some View {
        let groups = BotChannelGroups(list.platforms)
        return BotsLaunchScroll(screen: .channels) {
            List {
                section("Switched on", id: "on", groups.on)
                section("Set up, switched off", id: "ready", groups.ready)
                section(
                    "Not set up", id: "rest", groups.rest, showsDescription: true,
                    note: "A channel is set up in Hermes on your Mac, where its keys can be entered safely. After that it can be switched on and off from here.")
            }
            .hermesListStyle()
            .refreshable { await reload() }
        }
    }

    @ViewBuilder
    private func section(
        _ title: String, id: String, _ channels: [MessagingPlatform], showsDescription: Bool = false, note: String? = nil
    ) -> some View {
        if !channels.isEmpty {
            BotSection(title, count: channels.count, id: id) {
                if let note { BotFootnoteRow(note) }
                ForEach(channels) { channel in
                    BotOpenRow {
                        opened = .channel(bot: botName, id: channel.id)
                    } label: {
                        BotChannelRow(channel: channel, showsDescription: showsDescription)
                    }
                    .botListRow()
                }
            }
        }
    }

    private func reload() async {
        await store.reloadChannels(of: botName)
    }
}

/// Channels sorted into what a person wants to know first.
nonisolated struct BotChannelGroups: Sendable {
    /// Switched on, whatever state they are in.
    var on: [MessagingPlatform]
    /// Have their settings, but are switched off.
    var ready: [MessagingPlatform]
    /// Neither on nor set up.
    var rest: [MessagingPlatform]

    init(_ channels: [MessagingPlatform]) {
        on = channels.filter(\.enabled)
        ready = channels.filter { !$0.enabled && $0.configured }
        rest = channels.filter { !$0.enabled && !$0.configured }
    }
}

#if DEBUG
#Preview("All channels") {
    NavigationStack { BotAllChannelsView(botName: "default") }
        .environment(BotsSample.store(.several))
        .environment(AppModel.preview(status: .connected))
}
#endif
