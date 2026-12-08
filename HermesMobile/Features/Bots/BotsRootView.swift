import HermesKit
import SwiftUI

/// Root of the Bots tab: who is waiting to be let in, the bots on this Mac,
/// the channels they answer on, and the helpers they spin up.
///
/// In one stack, with one bot (the usual install), its status and its Start /
/// Stop / Restart are right here and its full detail is one tap away. With
/// several, each is a row that opens its detail.
///
/// With two columns this list is the way around and the column beside it shows
/// what was opened, so nothing is said twice: an only bot's status and controls
/// move to its overview there (`BotsDetailPlaceholder`), and this list keeps a
/// row for the bot, one for its persona, and its channels.
struct BotsRootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.showsDetailColumn) private var showsDetailColumn
    @State private var store: BotsStore
    /// The screen opened from this list: pushed over it in one stack, filling
    /// the column beside it in two. It is the same state either way, so what is
    /// open stays open when the device opens or closes.
    @State private var selection: BotsRoute?
    @State private var openedLaunchRoute = false
    @State private var isCreating = false
    /// What the new-bot form starts with (a launch route fills it in).
    @State private var createDraft = BotDraft()
    @State private var createsAtOnce = false

    init() {
        _store = State(initialValue: BotsStore())
    }

    /// For previews: a store that already has its (canned) backend.
    init(store: BotsStore) {
        _store = State(initialValue: store)
    }

    var body: some View {
        LoaderView(store.bots, loadingLabel: "Loading agents…", retry: reload) { bots in
            if bots.isEmpty {
                EmptyStateView(
                    symbol: "cpu", title: "No agents yet",
                    message: "Agents you set up in Hermes on your machine show up here, with the channels they answer on.",
                    actionTitle: "Check again"
                ) { Task { await reload() } }
            } else {
                list(bots)
            }
        }
        .hermesScreenBackground()
        .navigationTitle("Agents")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    createDraft = BotDraft()
                    createsAtOnce = false
                    isCreating = true
                } label: {
                    Label("New agent", systemImage: "plus")
                }
                .disabled(store.backend == nil)
            }
        }
        .sheet(isPresented: $isCreating) {
            BotCreateSheet(draft: createDraft, submitsAtOnce: createsAtOnce) { created in
                isCreating = false
                selection = .botChat(created.name)
            }
            .environment(store)
        }
        .navigationDestination(item: $selection) { BotsDestination(route: $0, store: store) }
        .environment(store)
        .onAppear {
            BotsHandoff.shared.offer(store)
            BotsLaunch.startTurning()
        }
        // This list is on screen in both layouts, so it can always say when they change.
        .onChange(of: showsDetailColumn) { BotsLayoutChange.shared.note() }
        .task(id: app.changes(.platforms)) { await reload() }
        .task(id: app.changes(.pairing)) {
            // The first load is the task above; this one is for later changes.
            if store.requests.loadedAt != nil { await store.reloadRequests() }
        }
        .task(id: app.isConnected) {
            // The helpers and the roster come over the live socket, which can connect after the first load.
            if app.isConnected {
                async let helpers: Void = store.reloadHelpers()
                async let roster: Void = store.reloadRoster()
                _ = await (helpers, roster)
            }
        }
        .task(id: app.changes(.sessions)) {
            // Bot Chat previews and activity move with the sessions.
            if store.roster.loadedAt != nil { await store.reloadRoster() }
        }
        .task(id: app.changes(.cron)) {
            if store.routines.loadedAt != nil { await store.reloadRoutines() }
        }
    }

    private func list(_ bots: [BotProfile]) -> some View {
        BotsLaunchScroll(screen: .root) {
            ScrollViewReader { proxy in
                rows(bots)
                    // What an action adds under an only bot's controls (its
                    // progress, its outcome, a second choice) must not land
                    // below the fold of a short screen: bring the row into view.
                    .onChange(of: bots.count == 1 ? store.service(for: bots[0].name).phase : nil) { _, phase in
                        guard let phase, phase != .idle else { return }
                        Task {
                            // Once the row has grown to its new height.
                            try? await Task.sleep(for: .milliseconds(200))
                            withAnimation { proxy.scrollTo(Self.serviceRow) }
                        }
                    }
            }
        }
    }

    private func rows(_ bots: [BotProfile]) -> some View {
        List {
            requestsSection
            if bots.count == 1 {
                onlyBotSection(bots[0])
            } else {
                BotSection("On \(app.connection?.name ?? "your Mac")", count: bots.count, id: "bots") {
                    ForEach(bots) { bot in
                        BotRosterRow(
                            bot: bot, displayName: BotWording.name(bot, agentName: app.agentName),
                            isOpen: isOpen(bot, isOnly: false) == true,
                            openBot: { selection = .bot(bot.name) },
                            openChat: { selection = .botChat(bot.name) })
                        .botListRow()
                    }
                }
            }
            ForEach(bots) { bot in
                channelsSection(bot, named: bots.count > 1)
            }
            helpersSection
        }
        .hermesListStyle()
        .refreshable { await reload() }
    }

    /// True when the requests section is on screen above the bots.
    private var showsRequests: Bool {
        !(store.requests.value ?? []).isEmpty || store.requestsNotice != nil
    }

    /// Whether `bot`'s row is the one to mark: its screen is open, or its
    /// persona where that has no row of its own. An only bot's row is also
    /// marked while nothing has been opened, because its overview is what the
    /// column beside the list shows then.
    private func isOpen(_ bot: BotProfile, isOnly: Bool) -> Bool {
        switch selection {
        case nil: isOnly
        case .bot(let name): name == bot.name
        case .persona(let name): !isOnly && name == bot.name
        // An only bot's chats have a row of their own; several bots' are marked on the bot.
        case .botChat(let name): !isOnly && name == bot.name
        case .newChat(let name, _), .thread(let name, _): name == bot.name
        case .allChannels, .channel: false
        }
    }

    // MARK: One bot

    private func onlyBotSection(_ bot: BotProfile) -> some View {
        BotSection("Your bot", id: "bots", isShown: showsRequests) {
            BotOpenRow(isOpen: isOpen(bot, isOnly: true)) {
                selection = .bot(bot.name)
            } label: {
                if showsDetailColumn {
                    BotRow(bot: bot, isOnly: true)
                } else {
                    HStack(alignment: .top, spacing: Spacing.md) {
                        BotAvatar(bot: bot, size: 48)
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            BotIdentityBlock(bot: bot, isLarge: true, descriptionLineLimit: 2)
                            Text("Persona, model and \(BotWording.skills(count: bot.skillCount).lowercased())")
                                .font(.hermesFootnote)
                                .foregroundStyle(.hermesAccent)
                                .padding(.top, Spacing.xxs)
                        }
                    }
                }
            }
            .botListRow()
            .listRowSeparator(.hidden, edges: .top)
            // Which rows follow is a matter of where the bot's overview is:
            // beside this list, or one tap away. None of them keeps state of
            // its own (a question being asked lives in the service controller),
            // so swapping them when the device opens or closes loses nothing.
            if showsDetailColumn {
                botChatRow(bot)
                personaRow(bot)
            } else {
                BotChatCallout(
                    botName: bot.name, displayName: BotWording.name(bot, agentName: app.agentName),
                    openChat: { selection = .botChat(bot.name) })
                    .botListRow()
                BotServiceSection(bot: bot, screen: .root)
                    .botListRow()
                    .id(Self.serviceRow)
            }
        }
    }

    private static let serviceRow = "service"

    /// The way to an only bot's Bot Chat when its overview is beside the list.
    private func botChatRow(_ bot: BotProfile) -> some View {
        BotOpenRow(isOpen: selection == .botChat(bot.name)) {
            selection = .botChat(bot.name)
        } label: {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Label("Bot Chat", systemImage: "bubble.left.and.text.bubble.right.fill")
                    .font(.hermesBody)
                    .foregroundStyle(.hermesInk)
                BotChatLine(botName: bot.name)
            }
        }
        .botListRow()
    }

    /// The way to the persona when the overview beside the list leaves it out.
    private func personaRow(_ bot: BotProfile) -> some View {
        let persona = store.persona(for: bot.name)
        return BotOpenRow(isOpen: selection == .persona(bot: bot.name)) {
            selection = .persona(bot: bot.name)
        } label: {
            BotTitleNoteLabel(
                title: "Persona",
                note: persona.value.map { $0.exists && BotWording.clean($0.content) != nil ? "Read or edit" : "Not written yet" })
        }
        .botListRow()
        .task {
            if persona.value == nil, !persona.isLoading { await store.reloadPersona(of: bot.name) }
        }
    }

    // MARK: Access requests

    @ViewBuilder private var requestsSection: some View {
        let waiting = store.requests.value ?? []
        if showsRequests {
            BotSection("Access requests", count: waiting.isEmpty ? nil : waiting.count) {
                if let notice = store.requestsNotice {
                    BotNoticeBanner(notice: notice) { store.clearRequestsNotice() }
                        .botListRow()
                        .listRowSeparator(.hidden)
                }
                ForEach(waiting) { request in
                    BotAccessRequestRow(
                        request: request,
                        channelName: channelName(request),
                        botName: store.hasSeveralBots ? botName(request.bot) : nil,
                        isBusy: store.busyRequests.contains(request.id),
                        approveQuestion: { approveQuestion(request) },
                        dismissQuestion: { dismissQuestion(request) })
                        .botListRow()
                }
            }
        } else if store.requests.value == nil, let error = store.requests.error {
            Section {
                InlineBanner(
                    .warning, "Couldn’t check for access requests", message: error.localizedDescription, actionTitle: "Try again"
                ) { Task { await store.reloadRequests() } }
                    .botListRow()
                    .listRowSeparator(.hidden)
            }
        }
    }

    private func approveQuestion(_ request: BotAccessRequest) -> BotConfirmation {
        let bot = botName(request.bot)
        return BotConfirmation(
            title: "Let \(request.who) message \(bot)?",
            message: "They asked on \(channelName(request)). Once approved they can talk to \(bot) there whenever they like. To take that back later, remove them in Hermes on your Mac.",
            confirmTitle: "Approve"
        ) { Task { await store.approve(request) } }
    }

    /// Hermes can only turn away everyone waiting on a bot at once, so with
    /// more than one waiting the question says exactly that.
    private func dismissQuestion(_ request: BotAccessRequest) -> BotConfirmation {
        let together = (store.requests.value ?? []).filter { $0.bot == request.bot }
        guard together.count > 1 else {
            return BotConfirmation(
                title: "Dismiss \(request.who)’s request?",
                message: "They won’t be let in. They can ask again by messaging the bot.",
                confirmTitle: "Dismiss request", isDestructive: true
            ) { Task { await store.dismissRequests(for: request.bot) } }
        }
        return BotConfirmation(
            title: "Dismiss all \(together.count) requests?",
            message: "Hermes can only dismiss everyone waiting on \(botName(request.bot)) at once: \(BotWording.list(together.map(\.who))). Approve anyone you want to let in first. They can ask again by messaging the bot.",
            confirmTitle: "Dismiss all \(together.count)", isDestructive: true
        ) { Task { await store.dismissRequests(for: request.bot) } }
    }

    private func botName(_ name: String) -> String {
        store.bot(named: name).map { BotWording.name($0, agentName: app.agentName) } ?? name
    }

    /// The channel's name as the Channels list shows it, else a readable form of its id.
    private func channelName(_ request: BotAccessRequest) -> String {
        store.channel(request.request.platform, of: request.bot)?.name ?? ThreadSource(request.request.platform).title
    }

    // MARK: Channels

    private func channelsSection(_ bot: BotProfile, named: Bool) -> some View {
        let loader = store.channels(for: bot.name)
        let name = BotWording.name(bot, agentName: app.agentName)
        return BotSection(
            named ? "\(name): channels" : "Channels",
            count: loader.value.map { BotWording.leadingChannels(in: $0).count }, id: "channels:\(bot.name)"
        ) {
            BotSectionLoad(
                loader: loader, loadingLabel: "Checking channels…", failureTitle: "Couldn’t load channels",
                retry: { await store.reloadChannels(of: bot.name) }
            ) { list in
                BotChannelRows(botName: bot.name, displayName: name, list: list, isOpen: { $0 == selection }) { selection = $0 }
            }
        }
    }

    // MARK: Helpers

    private var helpersSection: some View {
        BotSection("Helpers", id: "helpers") {
            if let notice = store.helpersNotice {
                BotNoticeBanner(notice: notice) { store.clearHelpersNotice() }
                    .botListRow()
                    .listRowSeparator(.hidden)
            }
            BotSectionLoad(
                loader: store.helpers, loadingLabel: "Checking helpers…", failureTitle: "Couldn’t check on helpers",
                retry: { await store.reloadHelpers() }
            ) { helpers in
                BotHelpersRow(
                    helpers: helpers, isBusy: store.helpersBusy,
                    pauseQuestion: { pauseQuestion(working: helpers.workingCount) },
                    resume: { Task { await store.setHelpersPaused(false) } })
                    .botListRow()
            }
        }
    }

    private func pauseQuestion(working: Int) -> BotConfirmation {
        let carryOn: String
        switch working {
        case 0: carryOn = ""
        case 1: carryOn = " The 1 working now carries on until it finishes."
        default: carryOn = " The \(working) working now carry on until they finish."
        }
        return BotConfirmation(
            title: "Pause new helpers?",
            message: "Hermes won’t start new sub-agents until you switch this off, so jobs that split their work up will go slower or say they can’t.\(carryOn)",
            confirmTitle: "Pause helpers"
        ) { Task { await store.setHelpersPaused(true) } }
    }

    // MARK: Loading

    private func reload() async {
        #if DEBUG
        if let sample = BotsLaunch.current.sample {
            if store.backend == nil {
                let canned = BotsSampleBackend(BotsSampleBackend.Scenario(rawValue: sample) ?? .several)
                canned.refusesChanges = BotsLaunch.current.refusesChanges
                canned.failsChatLookup = BotsLaunch.current.failsChatLookup
                store.use(canned)
            }
            await store.reloadEverything()
            followLaunchRoute()
            return
        }
        if store.backend is BotsSampleBackend {
            await store.reloadEverything()
            return
        }
        #endif
        store.use(app.client.map { LiveBotsBackend(client: $0, socket: app.socket) })
        await store.reloadEverything()
        followLaunchRoute()
    }

    /// Opens the screen a launch route asked for. Once.
    private func followLaunchRoute() {
        guard !openedLaunchRoute, let bots = store.bots.value else { return }
        openedLaunchRoute = true
        if let route = BotsLaunch.current.route(bots: bots.map(\.name)) { selection = route }
        #if DEBUG
        if let action = BotsLaunch.take([.create, .runCreate], on: .root) {
            Task {
                await BotsLaunch.settle()
                createDraft = action == .runCreate ? BotsSample.newBotDraft : BotDraft()
                createsAtOnce = action == .runCreate
                isCreating = true
            }
        }
        #endif
    }
}

/// A bot's channels as list rows: the ones worth leading with, then the way to the rest.
struct BotChannelRows: View {
    let botName: String
    let displayName: String
    let list: MessagingPlatformList
    /// In the root list: whether a route's screen is the one open now, so its
    /// row can be marked. Nil inside an opened screen, whose rows always push.
    var isOpen: ((BotsRoute) -> Bool)?
    let open: (BotsRoute) -> Void

    var body: some View {
        let leading = BotWording.leadingChannels(in: list)
        if leading.isEmpty {
            Text("No channels are switched on, so \(displayName) can only be reached from this app and on your Mac.")
                .font(.hermesSubheadline)
                .foregroundStyle(.hermesInkSecondary)
                .botListRow()
        }
        ForEach(leading) { channel in
            row(.channel(bot: botName, id: channel.id)) {
                BotChannelRow(channel: channel)
            }
        }
        row(.allChannels(bot: botName)) {
            BotTitleNoteLabel(title: "All channels", note: rest(leading.count))
        }
    }

    private func row<Label: View>(_ route: BotsRoute, @ViewBuilder label: () -> Label) -> some View {
        BotOpenRow(isOpen: isOpen?(route), open: { open(route) }, label: label)
            .botListRow()
    }

    private func rest(_ shown: Int) -> String {
        let others = list.platforms.count - shown
        switch others {
        case ...0: return "\(list.platforms.count) in all"
        case 1: return "1 more, off"
        default: return "\(others) more, off"
        }
    }
}

#if DEBUG
#Preview("One bot") {
    NavigationStack { BotsRootView(store: BotsSample.store(.single)) }
        .environment(AppModel.preview(status: .connected))
}

#Preview("Several bots, people waiting") {
    NavigationStack { BotsRootView(store: BotsSample.store(.several)) }
        .environment(AppModel.preview(status: .connected))
}

#Preview("No bots") {
    NavigationStack { BotsRootView(store: BotsSample.store(.empty)) }
        .environment(AppModel.preview(status: .connected))
}

#Preview("Mac not answering") {
    NavigationStack { BotsRootView(store: BotsSample.store(.failing)) }
        .environment(AppModel.preview(status: .offline(reason: nil)))
}
#endif
