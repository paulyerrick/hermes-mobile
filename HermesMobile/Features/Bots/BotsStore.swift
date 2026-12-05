import Foundation
import HermesKit
import Observation

/// What the Bots tab has loaded, shared by all of its screens.
///
/// The root owns one and passes it down through the environment. Because the
/// root, a bot's detail and a channel's detail all read the same loaders, a
/// change made on one screen (a channel switched off, a service restarted) is
/// already on screen when the owner goes back.
@Observable
final class BotsStore {
    /// Where answers come from: the paired Mac, or canned data in a preview.
    private(set) var backend: (any BotsBackend)?

    let bots = Loader<[BotProfile]>()
    let requests = Loader<[BotAccessRequest]>()
    let helpers = Loader<BotHelpersStatus>()
    /// Bot Mode's view of the bots (Bot Chat previews, workers). Socket only:
    /// while it is down the rows show what the REST list has.
    let roster = Loader<BotRoster>()
    /// Every scheduled job; each bot's screen picks its own out.
    let routines = Loader<[CronJob]>()
    let models = Loader<BotModelCatalog>()

    // Per-bot state, keyed by the bot's name. The dictionaries are not observed
    // (the loaders inside them are), so reading one from a view body can create
    // it without counting as a state change during an update.
    @ObservationIgnored private var channelLoaders: [String: Loader<MessagingPlatformList>] = [:]
    @ObservationIgnored private var statusLoaders: [String: Loader<BotServiceStatus>] = [:]
    @ObservationIgnored private var setupLoaders: [String: Loader<BotSetup>] = [:]
    @ObservationIgnored private var personaLoaders: [String: Loader<SoulDocument>] = [:]
    @ObservationIgnored private var services: [String: BotServiceController] = [:]
    @ObservationIgnored private var avatarLoaders: [String: Loader<Data>] = [:]
    @ObservationIgnored private var recentLoaders: [String: Loader<[SessionSummary]>] = [:]
    @ObservationIgnored private var describeLoaders: [String: Loader<BotDescription>] = [:]
    /// Bot Chat lookups under way, so two taps never make two chats.
    @ObservationIgnored private var chatOpenings: [String: Task<BotChatHandle, any Error>] = [:]
    /// Bots just created here, whose Bot Chat should open with their introduction.
    @ObservationIgnored private var pendingIntroductions: Set<String> = []
    /// The Bot Chats found lately. A screen that is rebuilt (the device opened or
    /// closed) reuses its answer instead of looking the chat up again.
    @ObservationIgnored private var foundChats: [String: (handle: BotChatHandle, at: Date)] = [:]
    /// Side chats opened from a bot's screen, kept while their screen may come back.
    @ObservationIgnored private var sideChats: [UUID: ChatSession] = [:]

    // What is in flight, and what the last action on each section came to.
    private(set) var busyRequests: Set<String> = []
    private(set) var requestsNotice: BotNotice?
    private(set) var helpersBusy = false
    private(set) var helpersNotice: BotNotice?
    private(set) var busyChannels: Set<String> = []
    private(set) var channelNotices: [String: BotNotice] = [:]

    init(backend: (any BotsBackend)? = nil) {
        self.backend = backend
    }

    /// Points the store at a (new) backend. Loaded values stay on screen until
    /// the next reload replaces them.
    func use(_ backend: (any BotsBackend)?) {
        self.backend = backend
    }

    // MARK: Lookups

    var hasSeveralBots: Bool { (bots.value?.count ?? 0) > 1 }

    func bot(named name: String) -> BotProfile? {
        bots.value?.first { $0.name == name }
    }

    /// What to send to the Mac as the bot: its name when there are several,
    /// nil (the bot the Mac serves by default) when it is the only one.
    func target(for name: String) -> String? {
        hasSeveralBots ? name : nil
    }

    func channels(for bot: String) -> Loader<MessagingPlatformList> {
        loader(in: &channelLoaders, for: bot)
    }

    func serviceStatus(for bot: String) -> Loader<BotServiceStatus> {
        loader(in: &statusLoaders, for: bot)
    }

    func setup(for bot: String) -> Loader<BotSetup> {
        loader(in: &setupLoaders, for: bot)
    }

    func persona(for bot: String) -> Loader<SoulDocument> {
        loader(in: &personaLoaders, for: bot)
    }

    func rosterEntry(for bot: String) -> BotRosterEntry? {
        roster.value?.entry(named: bot)
    }

    func avatar(for bot: String) -> Loader<Data> {
        loader(in: &avatarLoaders, for: bot)
    }

    func recentChats(for bot: String) -> Loader<[SessionSummary]> {
        loader(in: &recentLoaders, for: bot)
    }

    func description(for bot: String) -> Loader<BotDescription> {
        loader(in: &describeLoaders, for: bot)
    }

    /// The bot's scheduled jobs, once the jobs have loaded.
    func routines(for bot: String) -> [CronJob]? {
        routines.value.map { BotRoutines.jobs(for: bot, in: $0) }
    }

    /// Something about the bot that wants the owner's eye: a channel in
    /// trouble, or a service that failed to start. Nil when all is well.
    func attention(for bot: String) -> BotAttention? {
        if let status = serviceStatus(for: bot).value, status.state == "startup_failed" || status.state == "degraded" {
            return BotAttention(title: status.state == "degraded" ? "Its service is having trouble" : "Its service failed to start")
        }
        let troubled = (channels(for: bot).value?.platforms ?? []).filter { $0.enabled && $0.hasProblem }
        guard let first = troubled.first else { return nil }
        return BotAttention(title: troubled.count == 1 ? "\(first.name) has a problem" : "\(troubled.count) channels have problems")
    }

    func channel(_ id: String, of bot: String) -> MessagingPlatform? {
        channels(for: bot).value?.platforms.first { $0.id == id }
    }

    func service(for bot: String) -> BotServiceController {
        if let existing = services[bot] { return existing }
        let controller = BotServiceController(
            botName: bot,
            backend: { [weak self] in self?.backend },
            target: { [weak self] in self?.target(for: bot) },
            refresh: { [weak self] in await self?.refreshRunning(bot) },
            reloadAfter: { [weak self] in await self?.reloadBot(bot) })
        services[bot] = controller
        return controller
    }

    private func loader<Value>(in loaders: inout [String: Loader<Value>], for bot: String) -> Loader<Value> {
        if let existing = loaders[bot] { return existing }
        let fresh = Loader<Value>()
        loaders[bot] = fresh
        return fresh
    }

    private func channelKey(_ id: String, bot: String) -> String { "\(bot)|\(id)" }

    func isChannelBusy(_ id: String, bot: String) -> Bool { busyChannels.contains(channelKey(id, bot: bot)) }
    func channelNotice(_ id: String, bot: String) -> BotNotice? { channelNotices[channelKey(id, bot: bot)] }
    func clearChannelNotice(_ id: String, bot: String) { channelNotices[channelKey(id, bot: bot)] = nil }
    func clearRequestsNotice() { requestsNotice = nil }
    func clearHelpersNotice() { helpersNotice = nil }

    // MARK: Loading

    /// Runs a load to its end even if the screen that asked for it goes away.
    ///
    /// Every screen shows the same loaders, and the newest load of one wins.
    /// A screen's own task is cancelled when it is covered or closed; were its
    /// load cancelled with it, a load it had just started could take the place
    /// of another screen's and then give up, leaving that screen on "Loading"
    /// for good. So no load is tied to the screen that started it.
    private func run<Value>(_ loader: Loader<Value>, _ operation: @escaping () async throws -> Value) async {
        await Task { await loader.load(operation) }.value
    }

    /// Everything the root shows: the bots, then each bot's channels and
    /// service, the people waiting, and the helpers.
    func reloadEverything() async {
        guard let backend else { return }
        await run(bots) { try await backend.bots() }
        let names = (bots.value ?? []).map(\.name)
        await withTaskGroup(of: Void.self) { group in
            for name in names {
                group.addTask { await self.reloadChannels(of: name) }
                group.addTask { await self.reloadServiceStatus(of: name) }
            }
            group.addTask { await self.reloadRequests() }
            group.addTask { await self.reloadHelpers() }
            group.addTask { await self.reloadRoster() }
            group.addTask { await self.reloadRoutines() }
        }
    }

    /// Bot Mode's roster. It comes over the live socket, which may be down; the
    /// rows then do without previews.
    func reloadRoster() async {
        guard let backend else { return }
        await run(roster) { try await backend.roster() }
    }

    func reloadRoutines() async {
        guard let backend else { return }
        await run(routines) { try await backend.routines() }
    }

    func reloadRecentChats(of bot: String) async {
        guard let backend else { return }
        await run(recentChats(for: bot)) { try await backend.recentChats(bot: bot) }
    }

    func reloadDescription(of bot: String) async {
        guard let backend else { return }
        await run(description(for: bot)) { try await backend.describe(bot: bot) }
    }

    func reloadModels() async {
        guard let backend else { return }
        await run(models) { try await backend.modelCatalog() }
    }

    /// Fetches the bot's picture once, when the roster says it has one.
    func loadAvatarIfNeeded(of bot: String) async {
        guard let backend, rosterEntry(for: bot)?.hasAvatar == true else { return }
        let loader = avatar(for: bot)
        guard loader.value == nil, !loader.isLoading, loader.error == nil else { return }
        await run(loader) { try await backend.avatar(bot: bot) ?? Data() }
    }

    // MARK: Chats

    /// Opens the bot's Bot Chat: finds it, or makes it when a lookup has
    /// certainly found none. One lookup per bot at a time, so two taps (or a
    /// screen that appears twice) never make two chats.
    func openBotChat(_ bot: String) async throws -> BotChatHandle {
        guard let backend else { throw HermesError.notConnected }
        if let running = chatOpenings[bot] { return try await running.value }
        if let found = foundChats[bot], Date().timeIntervalSince(found.at) < 60 {
            var handle = found.handle
            handle.needsKickoff = false
            return handle
        }
        let introduces = pendingIntroductions.remove(bot) != nil
        let task = Task { try await backend.botChat(bot: bot, kickoff: introduces) }
        chatOpenings[bot] = task
        defer { chatOpenings[bot] = nil }
        do {
            let handle = try await task.value
            foundChats[bot] = (handle, Date())
            Task { await self.reloadRoster() }
            return handle
        } catch {
            // Not made: the next open may still introduce the bot.
            if introduces { pendingIntroductions.insert(bot) }
            throw error
        }
    }

    /// The thread row to open a Bot Chat by.
    func botChatSummary(_ handle: BotChatHandle, for name: String) -> SessionSummary {
        SessionSummary(
            id: handle.openID, title: BotChat.title, preview: handle.preview?.preview, profile: name,
            isDefaultProfile: bot(named: name)?.isDefault ?? (name == "default"), startedAt: handle.preview?.startedAt,
            lastActive: handle.preview?.lastActive, messageCount: handle.preview?.messageCount ?? 0, hidden: true,
            // Attach on open, so a reply already being written shows as it streams.
            isActive: true)
    }

    /// The controller for a side chat opened from a bot's screen. The same one
    /// comes back for the same screen.
    func sideChat(_ id: UUID, bot: String, app: AppModel) -> ChatSession? {
        if let existing = sideChats[id] { return existing }
        guard let made = backend?.newChatSession(bot: bot, app: app) else { return nil }
        sideChats[id] = made
        return made
    }

    /// One bot's own picture: whether it is running, its service and its channels.
    func reloadBot(_ name: String) async {
        guard let backend else { return }
        async let list: Void = run(bots) { try await backend.bots() }
        async let service: Void = reloadServiceStatus(of: name)
        async let channels: Void = reloadChannels(of: name)
        async let roster: Void = reloadRoster()
        _ = await (list, service, channels, roster)
    }

    func reloadChannels(of bot: String) async {
        guard let backend else { return }
        let target = target(for: bot)
        await run(channels(for: bot)) { try await backend.channels(bot: target) }
    }

    func reloadServiceStatus(of bot: String) async {
        guard let backend else { return }
        let target = target(for: bot)
        await run(serviceStatus(for: bot)) { try await backend.serviceStatus(bot: target) }
    }

    func reloadSetup(of bot: String) async {
        guard let backend else { return }
        await run(setup(for: bot)) { try await backend.setup(bot: bot) }
    }

    func reloadPersona(of bot: String) async {
        guard let backend else { return }
        await run(persona(for: bot)) { try await backend.persona(bot: bot) }
    }

    func reloadRequests() async {
        guard let backend else { return }
        let names = (bots.value ?? []).map(\.name)
        let several = names.count > 1
        await run(requests) {
            let asked = Date()
            var waiting: [BotAccessRequest] = []
            for name in names {
                let pending = try await backend.accessRequests(bot: several ? name : nil)
                waiting += pending.map {
                    BotAccessRequest(request: $0, bot: name, requestedAt: asked.addingTimeInterval(-Double($0.ageMinutes) * 60))
                }
            }
            return waiting.sorted { $0.requestedAt < $1.requestedAt }
        }
    }

    func reloadHelpers() async {
        guard let backend else { return }
        await run(helpers) { try await backend.helpers() }
    }

    /// A light check the service controller polls with: is this bot's service running now?
    private func refreshRunning(_ name: String) async -> Bool? {
        guard let backend else { return nil }
        await run(bots) { try await backend.bots() }
        guard bots.error == nil else { return nil }
        return bot(named: name)?.gatewayRunning
    }

    // MARK: Actions (each is called only after the owner has confirmed)

    /// Lets someone in. The row leaves at once and comes back if the Mac refuses.
    func approve(_ request: BotAccessRequest) async {
        guard let backend, !busyRequests.contains(request.id) else { return }
        busyRequests.insert(request.id)
        defer { busyRequests.remove(request.id) }
        let before = requests.value
        requests.update { $0.removeAll { $0.id == request.id } }
        do {
            try await backend.approve(request.request, bot: target(for: request.bot))
            requestsNotice = BotNotice(tone: .success, title: "\(request.who) can message your bot now")
            await reloadRequests()
        } catch {
            if let before { requests.set(before) }
            requestsNotice = BotNotice(
                tone: .error, title: "Couldn’t approve \(request.who)", message: HermesError.wrap(error).localizedDescription)
        }
    }

    /// Turns away everyone waiting on `bot`: Hermes cannot dismiss one request on its own.
    func dismissRequests(for bot: String) async {
        guard let backend else { return }
        let affected = (requests.value ?? []).filter { $0.bot == bot }
        guard !affected.isEmpty, busyRequests.isDisjoint(with: affected.map(\.id)) else { return }
        busyRequests.formUnion(affected.map(\.id))
        defer { busyRequests.subtract(affected.map(\.id)) }
        let before = requests.value
        requests.update { $0.removeAll { $0.bot == bot } }
        do {
            try await backend.dismissAccessRequests(bot: target(for: bot))
            requestsNotice = BotNotice(
                tone: .info, title: affected.count == 1 ? "Request dismissed" : "\(affected.count) requests dismissed")
            await reloadRequests()
        } catch {
            if let before { requests.set(before) }
            requestsNotice = BotNotice(
                tone: .error, title: "Couldn’t dismiss", message: HermesError.wrap(error).localizedDescription)
        }
    }

    /// Pauses or resumes new helpers. The switch moves at once and moves back if the Mac refuses.
    func setHelpersPaused(_ paused: Bool) async {
        guard let backend, !helpersBusy, let before = helpers.value else { return }
        helpersBusy = true
        defer { helpersBusy = false }
        helpersNotice = nil
        helpers.update { $0.isPaused = paused }
        do {
            let now = try await backend.setHelpersPaused(paused)
            helpers.update { $0.isPaused = now }
        } catch {
            helpers.set(before)
            helpersNotice = BotNotice(
                tone: .error, title: paused ? "Couldn’t pause helpers" : "Couldn’t resume helpers",
                message: HermesError.wrap(error).localizedDescription)
        }
    }

    /// Switches a channel on or off, then says honestly whether it has taken effect yet.
    func setChannel(_ id: String, of bot: String, enabled: Bool) async {
        let key = channelKey(id, bot: bot)
        guard let backend, !busyChannels.contains(key), let before = channels(for: bot).value,
              let channel = before.platforms.first(where: { $0.id == id })
        else { return }
        busyChannels.insert(key)
        defer { busyChannels.remove(key) }
        channelNotices[key] = nil

        updateChannel(id, of: bot) { $0.enabled = enabled; $0.state = enabled ? ($0.configured ? "connecting" : "not_configured") : "disabled" }
        do {
            let change = try await backend.setChannel(id, enabled: enabled, bot: target(for: bot))
            updateChannel(id, of: bot) { $0.state = Self.state(after: change, enabled: enabled, configured: channel.configured) }
            channelNotices[key] = Self.notice(for: change, channel: channel.name, enabled: enabled)
            await reloadChannels(of: bot)
        } catch {
            channels(for: bot).set(before)
            channelNotices[key] = BotNotice(
                tone: .error, title: "Couldn’t switch \(channel.name) \(enabled ? "on" : "off")",
                message: HermesError.wrap(error).localizedDescription)
        }
    }

    private func updateChannel(_ id: String, of bot: String, _ change: (inout MessagingPlatform) -> Void) {
        channels(for: bot).update { list in
            guard let index = list.platforms.firstIndex(where: { $0.id == id }) else { return }
            change(&list.platforms[index])
        }
    }

    /// What to show until the next status read, from the Mac's own answer.
    private nonisolated static func state(after change: BotChannelChange, enabled: Bool, configured: Bool) -> String {
        if !enabled { return "disabled" }
        if !configured || change.state == "not_configured" { return "not_configured" }
        return change.appliedNow ? (change.state ?? "connecting") : "pending_restart"
    }

    private nonisolated static func notice(for change: BotChannelChange, channel: String, enabled: Bool) -> BotNotice {
        if enabled, change.state == "not_configured" {
            return BotNotice(
                tone: .warning, title: "\(channel) is on, but not set up",
                message: "It is missing settings it needs\(change.detail.map { " (\($0))" } ?? ""). Finish setting it up on your Mac; a restart won’t help until then.")
        }
        if change.appliedNow {
            return BotNotice(
                tone: .success, title: enabled ? "\(channel) is on" : "\(channel) is off",
                message: enabled ? "The bot picked it up without a restart." : "The bot dropped it without a restart.")
        }
        return BotNotice(
            tone: .warning, title: "Saved. Restart to apply",
            message: "\(channel) will be \(enabled ? "on" : "off") the next time the bot’s service restarts\(change.detail.map { " (\($0))" } ?? "").")
    }

    // MARK: Editing and creating bots

    /// Saves what the edit form changed: the title in Bot Mode's metadata, the
    /// rest in one `profiles.configure`. A model Hermes warns about is held
    /// back and comes back as a question; everything else is saved.
    func saveEdits(of bot: String, title: String??, change: BotConfiguration) async throws -> BotEditOutcome {
        guard let backend else { throw HermesError.notConnected }
        var failed: [String] = []
        if let title {
            if try await !backend.setTitle(title, bot: bot) { failed.append("title") }
        }
        var confirmMessage: String?
        if !change.isEmpty {
            let result = try await backend.configure(bot: bot, change)
            failed += result.failedSections.map(BotEditOutcome.sectionName)
            if result.confirmRequired, change.model != nil {
                confirmMessage = result.confirmMessage ?? "Hermes asks you to confirm this model before it is used."
            }
        }
        await afterEditing(bot)
        if let confirmMessage {
            var model = BotConfiguration()
            model.model = change.model
            model.confirmsExpensiveModel = true
            return .confirmModel(message: confirmMessage, change: model, failed: failed)
        }
        return failed.isEmpty ? .saved : .partly(failed: failed)
    }

    /// Pins the model the owner confirmed after Hermes warned about it.
    func confirmModel(of bot: String, _ change: BotConfiguration) async throws -> Bool {
        guard let backend else { throw HermesError.notConnected }
        let result = try await backend.configure(bot: bot, change)
        await afterEditing(bot)
        return result.applied["model"] ?? false
    }

    private func afterEditing(_ bot: String) async {
        async let list: Void = reloadBot(bot)
        async let setup: Void = reloadSetup(of: bot)
        async let described: Void = reloadDescription(of: bot)
        _ = await (list, setup, described)
    }

    /// Makes a new bot. Its Bot Chat is made when it is first opened, with its
    /// introduction when it has a model to answer with.
    func create(_ draft: BotDraft) async throws -> BotCreation {
        guard let backend else { throw HermesError.notConnected }
        let creation = try await backend.create(draft)
        if !creation.needsModel { pendingIntroductions.insert(creation.name) }
        await reloadEverything()
        return creation
    }

    /// Saves the persona, refusing to overwrite one that changed since `original` was read.
    func savePersona(of bot: String, content: String, original: SoulDocument) async throws {
        guard let backend else { throw HermesError.notConnected }
        let current = try await backend.persona(bot: bot)
        guard current.content == original.content else {
            persona(for: bot).set(current)
            throw BotPersonaConflict()
        }
        try await backend.savePersona(bot: bot, content: content)
        persona(for: bot).set(SoulDocument(content: content, exists: true))
    }
}

/// How the detail column's placeholder reaches the tab's store.
///
/// The shell builds the placeholder beside the root list, not under it, so the
/// placeholder cannot take the store from the root's environment. The root
/// leaves its store here when it appears.
@Observable
final class BotsHandoff {
    static let shared = BotsHandoff()

    private(set) var store: BotsStore?

    func offer(_ store: BotsStore) {
        if self.store !== store { self.store = store }
    }
}

#if DEBUG
extension BotsStore {
    /// Shows a notice on a channel without anything having happened, for launch routes.
    func debugShowChannelNotice(_ notice: BotNotice, for id: String, bot: String) {
        channelNotices[channelKey(id, bot: bot)] = notice
    }
}
#endif

/// What came of saving a bot's edits.
nonisolated enum BotEditOutcome: Sendable, Hashable {
    case saved
    /// Hermes refused these sections; the rest were saved.
    case partly(failed: [String])
    /// Everything but the model was saved (bar `failed`); Hermes wants the
    /// owner to confirm the model first. `change` pins it once they do.
    case confirmModel(message: String, change: BotConfiguration, failed: [String])

    /// The words for a section of `profiles.configure`.
    static func sectionName(_ key: String) -> String {
        switch key {
        case "ui_meta", "title": "title"
        case "description": "description"
        case "model": "model"
        case "skills": "skills"
        case "toolsets": "tools"
        default: key
        }
    }
}

/// The persona on the Mac is no longer the one the editor started from.
nonisolated struct BotPersonaConflict: LocalizedError {
    var errorDescription: String? {
        "The persona was changed somewhere else while you were editing, so nothing was saved. Copy your text, close this editor and open it again to start from the newer version."
    }
}
