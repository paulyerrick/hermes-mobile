import HermesKit
import SwiftUI

/// A bot's Bot Chat, inside the Bots tab: its one permanent conversation.
///
/// Opening it looks the chat up on the Mac by its title, every time, the way
/// Hermes Desktop does; only when a lookup has succeeded and found none is it
/// made. A lookup that fails says so and offers to try again: it never makes a
/// second chat. Once found it is an ordinary thread on screen, except that it
/// cannot be renamed or archived from here and `/new` compacts it instead of
/// starting over.
struct BotChatScreen: View {
    let botName: String

    @Environment(AppModel.self) private var app
    @Environment(BotsStore.self) private var store
    @State private var phase: Phase = .opening
    /// Registry rows this screen has already sent the introduction into.
    @State private var introduced: Set<String> = []

    enum Phase {
        case opening
        case ready(ChatSession, SessionSummary)
        case failed(String)
    }

    private var displayName: String {
        store.bot(named: botName).map { BotWording.name($0, agentName: app.agentName) } ?? botName
    }

    private var isNew: Bool { store.rosterEntry(for: botName).map { $0.canonicalChat == nil } ?? false }

    var body: some View {
        Group {
            switch phase {
            case .opening:
                LoadingView(isNew ? "Setting up \(displayName)’s Bot Chat…" : "Opening \(displayName)’s Bot Chat…")
                    .navigationTitle(displayName)
                    .navigationBarTitleDisplayMode(.inline)
            case .failed(let message):
                ErrorStateView(message, title: "Couldn’t open the Bot Chat") { Task { await open() } }
                    .navigationTitle(displayName)
                    .navigationBarTitleDisplayMode(.inline)
            case .ready(let chat, let summary):
                ChatView(
                    chat: chat, summary: summary,
                    options: ChatViewOptions(
                        title: displayName, agentName: displayName, isForeverChat: true, isSample: store.backend?.isSample ?? false))
                    .task { await followLaunchRoute(chat) }
            }
        }
        .hermesScreenBackground()
        .task {
            if case .ready = phase { return }
            await open()
        }
    }

    private func open() async {
        phase = .opening
        do {
            let handle = try await store.openBotChat(botName)
            let summary = store.botChatSummary(handle, for: botName)
            guard let backend = store.backend, let chat = backend.chatSession(for: summary, app: app) else {
                phase = .failed(HermesError.notConnected.localizedDescription)
                return
            }
            chat.keepsOneConversation = true
            phase = .ready(chat, summary)
            if handle.needsKickoff, !introduced.contains(handle.registryID) {
                // A bot made a moment ago introduces itself, so its owner sees it answer.
                introduced.insert(handle.registryID)
                await chat.load()
                await chat.send(BotChat.kickoff)
            }
        } catch {
            phase = .failed(HermesError.wrap(error).localizedDescription)
        }
    }

    private func followLaunchRoute(_ chat: ChatSession) async {
        guard BotsLaunch.take([.runCompact], on: .chat) != nil else { return }
        await BotsLaunch.settle()
        await chat.send("/new")
    }
}

/// A new side chat with a bot. Unlike the Bot Chat it is an ordinary thread:
/// Hermes makes it on the first message, and it shows in the Threads tab.
struct BotSideChatScreen: View {
    let botName: String
    let id: UUID

    @Environment(AppModel.self) private var app
    @Environment(BotsStore.self) private var store

    private var displayName: String {
        store.bot(named: botName).map { BotWording.name($0, agentName: app.agentName) } ?? botName
    }

    var body: some View {
        if let chat = store.sideChat(id, bot: botName, app: app) {
            ChatView(chat: chat, options: ChatViewOptions(agentName: displayName, isSample: store.backend?.isSample ?? false))
        } else {
            EmptyStateView(
                symbol: "wifi.slash", title: "Not connected",
                message: "A new chat needs your Mac. It will be possible again once the app reconnects.")
                .hermesScreenBackground()
                .navigationTitle("New chat")
                .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// One of a bot's other conversations, opened from its screen.
struct BotThreadScreen: View {
    let botName: String
    let session: SessionSummary

    @Environment(AppModel.self) private var app
    @Environment(BotsStore.self) private var store

    private var displayName: String {
        store.bot(named: botName).map { BotWording.name($0, agentName: app.agentName) } ?? botName
    }

    var body: some View {
        if let chat = store.backend?.chatSession(for: session, app: app) {
            ChatView(chat: chat, summary: session, options: ChatViewOptions(agentName: displayName, isSample: store.backend?.isSample ?? false))
        } else {
            EmptyStateView(
                symbol: "wifi.slash", title: "Not connected",
                message: "This thread is on your Mac. It will open once the app reconnects.")
                .hermesScreenBackground()
                .navigationTitle(session.displayTitle)
                .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// The way into a bot's Bot Chat at the top of its screen: a big button and
/// the last thing said in it.
struct BotChatCallout: View {
    let botName: String
    let displayName: String
    let openChat: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Button(action: openChat) {
                Label("Chat with \(displayName)", systemImage: "bubble.left.and.text.bubble.right.fill")
            }
            .buttonStyle(.hermesPrimary(fullWidth: true))
            BotChatLine(botName: botName, previewLines: 3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#if DEBUG
#Preview("Bot Chat") {
    NavigationStack { BotChatScreen(botName: "workshop") }
        .environment(BotsSample.store(.several))
        .environment(AppModel.preview(status: .connected))
}

#Preview("Bot Chat, made on opening") {
    NavigationStack { BotChatScreen(botName: "family-helper") }
        .environment(BotsSample.store(.several))
        .environment(AppModel.preview(status: .connected))
}
#endif
