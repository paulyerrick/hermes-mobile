import HermesKit
import SwiftUI

/// One bot in full: who it is, its service with Start / Stop / Restart, what
/// it runs on, its persona, its channels, and the way to its threads and jobs.
///
/// With two columns the root list is on screen beside this one, so whatever
/// that list already offers (the bot's channels; an only bot's persona) is
/// left out here instead of being shown twice, and the bot's name is left to
/// the bar's title rather than set as a second large heading next to its row.
struct BotDetailView: View {
    let botName: String
    /// True when this is what the detail column shows for an only bot before
    /// anything has been opened (see `BotsDetailPlaceholder`), rather than a
    /// screen opened from the list. The list has then loaded the bot already,
    /// and leaves the bot's service controls, and launch routes for them, to
    /// this screen.
    var isOverviewBesideList = false

    @Environment(AppModel.self) private var app
    @Environment(BotsStore.self) private var store
    @Environment(\.showsDetailColumn) private var showsDetailColumn
    /// In one stack the bar repeats the bot's name only once the heading has scrolled away.
    @State private var headingIsOffscreen = false
    /// The screen opened from inside this one.
    @State private var opened: BotsRoute?
    @State private var isEditing = false
    /// What a launch route asked the edit form to do once it is up.
    @State private var editLaunch: BotsLaunch.Action?

    private var displayName: String {
        store.bot(named: botName).map { BotWording.name($0, agentName: app.agentName) } ?? "Bot"
    }

    /// The root list has a row for an only bot's persona when it is beside this screen.
    private var showsPersona: Bool { !showsDetailColumn || store.hasSeveralBots }

    /// In one stack the screen opens with the bot's name as a heading. Beside
    /// the list, the bot's row there and the bar's title already say it.
    private var showsHeading: Bool { !showsDetailColumn }

    var body: some View {
        Group {
            if let bot = store.bot(named: botName) {
                content(bot)
            } else if store.bots.isLoading, store.bots.value == nil {
                LoadingView("Loading bot…")
            } else {
                EmptyStateView(
                    symbol: "person.slash", title: "This bot is gone",
                    message: "It is no longer on your Mac. It may have been renamed or removed there.")
            }
        }
        .hermesScreenBackground()
        .navigationTitle(displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Edit") {
                    editLaunch = nil
                    isEditing = true
                }
                .disabled(store.bot(named: botName) == nil)
            }
            // Stands in for the bar's title while the heading is in view.
            // Without a heading the bar keeps its own title, placed by the system.
            if showsHeading {
                ToolbarItem(placement: .principal) {
                    Text(displayName)
                        .font(.hermesHeadline)
                        .foregroundStyle(.hermesInk)
                        .lineLimit(1)
                        .opacity(headingIsOffscreen ? 1 : 0)
                        .animation(.easeOut(duration: 0.15), value: headingIsOffscreen)
                        .accessibilityHidden(true)
                }
            }
        }
        .navigationDestination(item: $opened) { BotsDestination(route: $0, store: store) }
        .sheet(isPresented: $isEditing) {
            BotEditSheet(botName: botName, launch: editLaunch)
                .environment(store)
        }
        .task(id: app.changes(.platforms)) { await reload(everything: !isOverviewBesideList) }
        .task(id: app.changes(.sessions)) { await store.reloadRecentChats(of: botName) }
        .task {
            if store.routines.value == nil, !store.routines.isLoading { await store.reloadRoutines() }
        }
        .task(id: app.isConnected) {
            // The skills breakdown comes over the live socket, which can connect after the first load.
            if app.isConnected, store.setup(for: botName).value == nil { await store.reloadSetup(of: botName) }
        }
        .task {
            guard !isOverviewBesideList else { return }
            if let action = BotsLaunch.take([.edit, .models, .skills, .tools, .confirmModel, .runSave], on: .detail) {
                await BotsLaunch.settle()
                editLaunch = action
                isEditing = true
                return
            }
            guard let next = BotsLaunch.takeNext(from: .detail, bot: botName) else { return }
            await BotsLaunch.settle()
            opened = next
        }
    }

    private func content(_ bot: BotProfile) -> some View {
        BotsLaunchScroll(screen: .detail) {
            List {
                Section {
                    if showsHeading || BotIdentityBlock.hasWords(about: bot, amongSeveral: store.hasSeveralBots) {
                        HStack(alignment: .top, spacing: Spacing.md) {
                            if showsHeading { BotAvatar(bot: bot, size: 56) }
                            BotIdentityBlock(bot: bot, isLarge: true, showsName: showsHeading, showsModel: false)
                        }
                        .botListRow()
                        .listRowSeparator(.hidden)
                    }
                    // The bot's own conversation leads: talking to it is what
                    // the screen is most often opened for. Beside the list an
                    // only bot's Bot Chat has a row of its own there.
                    if !isOverviewBesideList {
                        BotChatCallout(
                            botName: botName, displayName: BotWording.name(bot, agentName: app.agentName),
                            openChat: { opened = .botChat(botName) })
                            .botListRow()
                            .listRowSeparator(.hidden)
                            .id("chat")
                    }
                    // State and controls come first: on a short screen they
                    // must not wait below the details of the model.
                    BotServiceSection(bot: bot, screen: isOverviewBesideList ? .root : .detail)
                        .botListRow()
                        .listRowSeparator(.hidden, edges: .top)
                        .id("service")
                }
                runsOn(bot)
                otherChats(bot)
                routinesSection
                if showsPersona { personaSection(bot) }
                if !showsDetailColumn { channelsSection(bot) }
                shortcuts
            }
            .hermesListStyle()
            .refreshable { await reload() }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > Layout.minTapTarget
            } action: { _, isOffscreen in
                headingIsOffscreen = isOffscreen
            }
        }
    }

    // MARK: Model and skills

    private func runsOn(_ bot: BotProfile) -> some View {
        let setup = store.setup(for: botName).value
        return BotSection("Runs on", id: "runs-on") {
            KeyValueRow("Model", value: BotWording.clean(setup?.model) ?? BotWording.clean(bot.model) ?? "Not set")
                .botListRow()
            KeyValueRow("Provider", value: BotWording.clean(setup?.provider) ?? BotWording.clean(bot.provider) ?? "Not set")
                .botListRow()
            KeyValueRow("Skills", value: setup.map { BotWording.skills(on: $0.skillsOn, installed: $0.skillsInstalled) }
                ?? BotWording.skills(count: bot.skillCount))
                .botListRow()
            if BotWording.name(bot, agentName: app.agentName) != bot.name {
                KeyValueRow("Name on the Mac", value: bot.name, monospaced: true)
                    .botListRow()
            }
            BotFootnoteRow("Change the model, skills and tools with Edit.")
        }
    }

    // MARK: Other chats

    /// A new side chat, and the bot's latest conversations besides its Bot Chat.
    private func otherChats(_ bot: BotProfile) -> some View {
        let name = BotWording.name(bot, agentName: app.agentName)
        let recent = store.recentChats(for: botName)
        return BotSection("Other chats", id: "recent") {
            Button {
                opened = .newChat(bot: botName, id: UUID())
            } label: {
                BotShortcutRow(title: "New chat with \(name)", detail: "A separate thread. The Bot Chat stays as it is.", symbol: "square.and.pencil")
            }
            .buttonStyle(.plain)
            .botListRow()
            if let sessions = recent.value {
                ForEach(sessions) { session in
                    BotOpenRow {
                        opened = .thread(bot: botName, session: session)
                    } label: {
                        BotRecentChatRow(session: session)
                    }
                    .botListRow()
                }
            } else if let error = recent.error {
                InlineBanner(.warning, "Couldn’t load its chats", message: error.localizedDescription, actionTitle: "Try again") {
                    Task { await store.reloadRecentChats(of: botName) }
                }
                .botListRow()
                .listRowSeparator(.hidden)
            }
        }
    }

    // MARK: Routines

    @ViewBuilder private var routinesSection: some View {
        let jobs = store.routines(for: botName)
        BotSection("Routines", count: jobs?.count, id: "routines") {
            BotSectionLoad(
                loader: store.routines, loadingLabel: "Checking routines…", failureTitle: "Couldn’t load routines",
                retry: { await store.reloadRoutines() }
            ) { all in
                let mine = BotRoutines.jobs(for: botName, in: all)
                if mine.isEmpty {
                    Text("No scheduled jobs run as this bot.")
                        .font(.hermesSubheadline)
                        .foregroundStyle(.hermesInkSecondary)
                        .botListRow()
                }
                ForEach(mine.prefix(Self.routinesShown)) { job in
                    BotRoutineRow(job: job)
                        .botListRow()
                }
                Button {
                    app.selectedTab = .automations
                } label: {
                    BotShortcutRow(
                        title: mine.count > Self.routinesShown ? "All \(mine.count) in Automations" : "Open Automations",
                        detail: "Pause, run, create or delete them there", symbol: "arrow.up.forward")
                }
                .buttonStyle(.plain)
                .botListRow()
            }
        }
    }

    private static let routinesShown = 6

    // MARK: Persona

    private func personaSection(_ bot: BotProfile) -> some View {
        BotSection("Persona", id: "persona") {
            BotSectionLoad(
                loader: store.persona(for: botName), loadingLabel: "Loading persona…",
                failureTitle: "Couldn’t load the persona", retry: { await store.reloadPersona(of: botName) }
            ) { persona in
                BotOpenRow {
                    opened = .persona(bot: botName)
                } label: {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        if let text = BotWording.clean(persona.content), persona.exists {
                            Text(BotPersonaText.preview(of: text))
                                .font(.hermesSubheadline)
                                .foregroundStyle(.hermesInkSecondary)
                                .lineLimit(4)
                            Text("Read or edit")
                                .font(.hermesFootnote)
                                .foregroundStyle(.hermesAccent)
                                .padding(.top, Spacing.xxs)
                        } else {
                            Text("No persona yet")
                                .font(.hermesBody)
                                .foregroundStyle(.hermesInk)
                            Text("Without one this bot uses Hermes’s built-in character. Write one to shape how it talks and what it cares about.")
                                .font(.hermesFootnote)
                                .foregroundStyle(.hermesInkSecondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .botListRow()
            }
        }
    }

    // MARK: Channels

    private func channelsSection(_ bot: BotProfile) -> some View {
        BotSection(
            "Channels", count: store.channels(for: botName).value.map { BotWording.leadingChannels(in: $0).count },
            id: "channels"
        ) {
            BotSectionLoad(
                loader: store.channels(for: botName), loadingLabel: "Checking channels…",
                failureTitle: "Couldn’t load channels", retry: { await store.reloadChannels(of: botName) }
            ) { list in
                BotChannelRows(botName: botName, displayName: BotWording.name(bot, agentName: app.agentName), list: list) {
                    opened = $0
                }
            }
        }
    }

    // MARK: Shortcuts

    private var shortcuts: some View {
        BotSection("Shortcuts", id: "shortcuts") {
            Button {
                app.selectedTab = .threads
            } label: {
                BotShortcutRow(title: "Open threads", detail: "In the Threads tab", symbol: "arrow.up.forward")
            }
            .buttonStyle(.plain)
            .botListRow()
            Button {
                app.selectedTab = .automations
            } label: {
                BotShortcutRow(title: "Scheduled jobs", detail: "In the Automations tab", symbol: "arrow.up.forward")
            }
            .buttonStyle(.plain)
            .botListRow()
        }
    }

    // MARK: Loading

    /// - Parameter everything: false leaves out what the root list has just
    ///   loaded for itself: the bot, its service and its channels.
    private func reload(everything: Bool = true) async {
        async let setup: Void = store.reloadSetup(of: botName)
        async let persona: Void = showsPersona ? store.reloadPersona(of: botName) : ()
        async let recent: Void = store.reloadRecentChats(of: botName)
        if everything { await store.reloadBot(botName) }
        _ = await (setup, persona, recent)
    }
}

/// Plain-text handling of a persona document.
nonisolated enum BotPersonaText {
    /// The opening of a persona as running text, so a few lines say something:
    /// headings and blank lines are skipped and list and emphasis markers dropped.
    static func preview(of markdown: String) -> String {
        let lines = markdown
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let body = lines.filter { !$0.hasPrefix("#") }
        return (body.isEmpty ? lines : body)
            .prefix(6)
            .map { line in
                line.trimmingPrefix(/#{1,6}\s+|[-*+]\s+|>\s+/)
                    .replacingOccurrences(of: "**", with: "")
                    .replacingOccurrences(of: "`", with: "")
            }
            .joined(separator: " ")
    }
}

#if DEBUG
#Preview("Bot detail") {
    NavigationStack { BotDetailView(botName: "workshop") }
        .environment(BotsSample.store(.several))
        .environment(AppModel.preview(status: .connected))
}

#Preview("Bot detail: stopped, no persona") {
    NavigationStack { BotDetailView(botName: "family-helper") }
        .environment(BotsSample.store(.several))
        .environment(AppModel.preview(status: .connected))
}
#endif
