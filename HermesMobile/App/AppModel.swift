import Foundation
import HermesKit
import Observation

/// The five top-level destinations, in tab order.
nonisolated enum AppTab: String, Hashable, Sendable, CaseIterable {
    case threads, bots, automations, brain, system
}

/// Server-side collections that can change behind the app's back.
///
/// Hermes announces each one with an empty broadcast event; screens reload when
/// the matching counter on `AppModel` moves (`.task(id: app.changes(.sessions))`).
nonisolated enum ChangeTopic: String, Hashable, Sendable, CaseIterable {
    case sessions = "sessions.changed"
    case cron = "cron.changed"
    case platforms = "platforms.changed"
    case skills = "skills.changed"
    case pairing = "pairing.changed"
}

/// App-wide state: the paired Hermes instances (one per Mac), which of them is
/// active, and the live link to each.
///
/// Every paired Mac keeps its own link up (`HermesInstance`). One of them is
/// **active**: the properties below that describe "the Mac" (`connection`,
/// `client`, `socket`, `connectionStatus`, `profiles`, …) are the active one's,
/// so a screen that works with one Mac at a time needs nothing else. Screens that
/// span every Mac (the thread list) read `instances`.
@Observable
final class AppModel {
    nonisolated enum ConnectionStatus: Equatable, Sendable {
        case connecting
        case connected
        /// `reason` is a short, user-facing explanation when one is known.
        case offline(reason: String?)
    }

    /// Every paired Mac, in the order they were paired. Saved in the Keychain.
    private(set) var instances: [HermesInstance] = []
    /// The Mac in use; saved as the Keychain's `selectedID`.
    private(set) var activeInstanceID: UUID?

    /// Set when the Keychain refused to save the pairing; the app still works
    /// until it is closed.
    private(set) var persistenceWarning: String?
    var selectedTab: AppTab = .threads

    private var changeCounts: [ChangeTopic: Int] = [:]
    /// Moves whenever a client is replaced (new pairing, a different address, a
    /// Mac added or forgotten) or another Mac is made active, so screens holding
    /// data from the old one reload.
    private(set) var linkGeneration = 0
    /// Pins `connectionStatus` for previews.
    private var previewStatus: ConnectionStatus?

    @ObservationIgnored private let store: any ConnectionStore
    @ObservationIgnored private var chats: [RememberedChat] = []
    @ObservationIgnored private var backgroundedAt: Date?
    /// False while a debug sample route shows made-up Macs: nothing is saved then.
    @ObservationIgnored private var savesPairings = true

    // MARK: The active Mac

    /// The active instance: the selected one, else the first.
    var activeInstance: HermesInstance? {
        instances.first { $0.id == activeInstanceID } ?? instances.first
    }

    /// The active Mac's pairing, or nil before pairing.
    var connection: HermesConnection? { activeInstance?.connection }
    /// The candidate address in use on the active Mac.
    var activeBaseURL: URL? { activeInstance?.activeBaseURL }
    /// The Hermes version the active Mac reported when it last answered.
    var hermesVersion: String? { activeInstance?.hermesVersion }
    /// REST access to the active Mac. Present whenever the phone is paired, even
    /// while offline, so screens can always attempt a load and show its error.
    var client: HermesClient? { activeInstance?.client }
    /// The active Mac's live socket: streaming chat, approvals and change events.
    var socket: GatewaySocket? { activeInstance?.socket }
    /// What the active Mac announced when its socket came up.
    var gatewayReady: GatewayReady? { activeInstance?.gatewayReady }
    /// True when the active Mac refused this phone's token: only pairing again fixes it.
    var needsRepairing: Bool { activeInstance?.needsRepairing ?? false }
    /// Drives the shared `ConnectionStatusBadge`.
    var connectionStatus: ConnectionStatus { previewStatus ?? activeInstance?.connectionStatus ?? .offline(reason: nil) }

    var isPaired: Bool { !instances.isEmpty }
    var isConnected: Bool { connectionStatus == .connected }

    /// The name the active Mac's Hermes goes by, for titles and empty states.
    var agentName: String { gatewayReady?.agentName ?? "Hermes" }

    // MARK: Every Mac

    /// True once more than one Mac is paired; screens then say which Mac things are on.
    var hasMultipleInstances: Bool { instances.count > 1 }

    /// The instance with `id`, or the active one for nil.
    func instance(_ id: UUID?) -> HermesInstance? {
        guard let id else { return activeInstance }
        return instances.first { $0.id == id }
    }

    /// What to call a Mac on screen. Two Macs paired under the same name are told
    /// apart by their address.
    func displayName(of id: UUID?) -> String {
        guard let instance = instance(id) else { return "Your Mac" }
        return HermesConnection.distinctNames(for: instances.map(\.connection))[instance.id] ?? instance.connection.name
    }

    /// The Macs in the order screens list them: the active one first.
    var instancesActiveFirst: [HermesInstance] {
        guard let active = activeInstance else { return instances }
        return [active] + instances.filter { $0.id != active.id }
    }

    /// Makes another paired Mac the active one. Every screen reloads.
    func activate(_ id: UUID) {
        guard instances.contains(where: { $0.id == id }), id != activeInstance?.id else { return }
        activeInstanceID = id
        persist { $0.select(id: id) }
        linkGeneration += 1
    }

    /// Forgets one paired Mac. Hermes keeps running there; using it again from this
    /// phone takes a new pairing code. If it was the active one another Mac becomes
    /// active; if it was the last, the app returns to pairing.
    func forget(_ id: UUID) {
        guard let instance = instances.first(where: { $0.id == id }) else { return }
        let wasActive = instance.id == activeInstance?.id
        dropChats(of: id, detaching: true)
        instance.stop()
        instance.forgetRememberedDetails()
        instances.removeAll { $0.id == id }
        persist { $0.remove(id: id) }
        if wasActive {
            // Prefer a Mac that answers right now.
            activeInstanceID = (instances.first(where: \.isConnected) ?? instances.first)?.id
            if let next = activeInstanceID { persist { $0.select(id: next) } }
        }
        if instances.isEmpty { selectedTab = .threads }
        linkGeneration += 1
    }

    init(store: any ConnectionStore = KeychainConnectionStore()) {
        self.store = store
        #if DEBUG
        if let tab = DebugLaunchOptions.tab { selectedTab = tab }
        if DebugInstances.isOn {
            useSampleInstances()
            return
        }
        #endif
        if let saved = try? store.load() {
            for connection in saved.connections {
                let instance = makeInstance(connection)
                instances.append(instance)
                instance.start()
            }
            activeInstanceID = saved.selected?.id
        }
        #if DEBUG
        pairFromLaunchArgumentIfAsked()
        #endif
    }

    // MARK: Bots (profiles)

    /// Every bot (Hermes profile) on the active Mac. Loaded when the link comes
    /// up; screens that list things across bots use it to decide whether a bot's
    /// name is worth showing.
    var profiles: [BotProfile] { activeInstance?.profiles ?? [] }

    /// False for the common single-bot install, where naming the bot on every
    /// row would be noise.
    var hasMultipleProfiles: Bool { profiles.count > 1 }

    @discardableResult
    func refreshProfiles() async -> [BotProfile] {
        await activeInstance?.refreshProfiles() ?? []
    }

    // MARK: Cross-tab navigation

    /// A thread another tab asked to open (a routine's run, a bot's latest chat),
    /// marked with the Mac it is on. The Threads tab pushes it and then calls
    /// `consumeThreadToOpen()`.
    private(set) var threadToOpen: SessionSummary?

    /// Switches to the Threads tab and opens `session` there. It is on the Mac
    /// `instanceID` names, else the one the row is marked with, else the active one.
    func openThread(_ session: SessionSummary, instanceID: UUID? = nil) {
        threadToOpen = session.from(instance: instanceID ?? session.instanceID ?? activeInstance?.id)
        selectedTab = .threads
    }

    func consumeThreadToOpen() -> SessionSummary? {
        defer { threadToOpen = nil }
        return threadToOpen
    }

    // MARK: Pairing

    /// Adopts a connection the pairing flow has just verified. A Mac already
    /// paired (an address in common, or the same install) takes the new pairing;
    /// any other Mac is added beside those already paired. Either way it becomes
    /// the active one, since it has just answered.
    func completePairing(_ success: PairingProbe.Success) {
        let wasPaired = isPaired
        var local = SavedConnections(connections: instances.map(\.connection), selectedID: activeInstanceID)
        let id = local.upsert(success.connection)
        guard let connection = local.connections.first(where: { $0.id == id }) else { return }

        if let existing = instances.first(where: { $0.id == id }) {
            dropChats(of: id, detaching: true)
            existing.replace(with: connection, verifiedAt: success.baseURL, version: success.hermesVersion)
        } else {
            let instance = makeInstance(connection)
            instances.append(instance)
            instance.start(verifiedAt: success.baseURL, version: success.hermesVersion)
        }
        if savesPairings {
            do {
                try store.update { saved in
                    saved.upsert(connection)
                    saved.select(id: id)
                }
                persistenceWarning = nil
            } catch {
                persistenceWarning = "This pairing couldn’t be saved to the Keychain, so you’ll need to scan again after closing the app."
            }
        }
        activeInstanceID = id
        linkGeneration += 1
        if !wasPaired { selectedTab = .threads }
    }

    /// The name of the paired Mac that `connection` is a new pairing of (an
    /// address in common, or the same install), or nil for a Mac not paired yet.
    func pairedMacName(matching connection: HermesConnection) -> String? {
        SavedConnections(connections: instances.map(\.connection)).existing(matching: connection).map { displayName(of: $0.id) }
    }

    /// Forgets the active Mac. If other Macs are paired one of them becomes
    /// active; otherwise the app returns to the pairing flow.
    func unpair() {
        guard let active = activeInstance else { return }
        forget(active.id)
    }

    // MARK: Change notifications

    /// A counter that moves each time Hermes reports `topic` changed, the app
    /// returns to the foreground, or the link is replaced. Use it as a `.task(id:)`.
    ///
    /// Every topic counts events from the active Mac; `sessions` also counts the
    /// other Macs' (and moves when one of them comes online), because the thread
    /// list shows threads from all of them.
    func changes(_ topic: ChangeTopic) -> Int {
        (changeCounts[topic] ?? 0) &+ linkGeneration &* 1_000_003
    }

    private func bump(_ topic: ChangeTopic) {
        changeCounts[topic, default: 0] += 1
    }

    private func receive(_ topic: ChangeTopic, from id: UUID) {
        if id == activeInstance?.id || topic == .sessions { bump(topic) }
    }

    // MARK: Chat sessions

    /// The live controller for a stored thread. The same object comes back for the
    /// same thread, so a reply that is still streaming keeps going (and can still
    /// ask for approval) while the user looks at something else.
    ///
    /// The thread is on the Mac `instanceID` names, else the one the row is marked
    /// with, else the active one.
    func chat(for session: SessionSummary, instanceID: UUID? = nil) -> ChatSession? {
        guard let instance = instance(instanceID ?? session.instanceID) else { return nil }
        if let existing = chats.first(where: { $0.instanceID == instance.id && $0.chat.storedSessionID == session.id }) {
            touch(existing.chat)
            return existing.chat
        }
        guard let client = instance.client, let socket = instance.socket else { return nil }
        let chat = ChatSession(
            client: client, transport: socket, storedSessionID: session.id, profile: session.profile,
            title: session.displayTitle, followLive: session.isActive)
        remember(chat, on: instance.id)
        return chat
    }

    /// A controller for a brand-new thread on the Mac `instanceID` names (the
    /// active one by default); Hermes creates it on the first message.
    func newChat(profile: String? = nil, instanceID: UUID? = nil) -> ChatSession? {
        guard let instance = instance(instanceID), let client = instance.client, let socket = instance.socket else { return nil }
        let chat = ChatSession(client: client, transport: socket, storedSessionID: nil, profile: profile)
        remember(chat, on: instance.id)
        return chat
    }

    /// The Mac a controller from `chat(for:)` or `newChat(profile:)` talks to.
    func instanceID(of chat: ChatSession) -> UUID? {
        chats.first { $0.chat === chat }?.instanceID
    }

    /// Threads with a reply in progress or waiting on the user, for badges.
    var busyChatIDs: Set<String> {
        Set(chats.filter { $0.chat.phase.isBusy }.compactMap(\.chat.storedSessionID))
    }

    private func touch(_ chat: ChatSession) {
        guard let index = chats.firstIndex(where: { $0.chat === chat }) else { return }
        chats.append(chats.remove(at: index))
    }

    private func remember(_ chat: ChatSession, on instanceID: UUID) {
        chats.append(RememberedChat(instanceID: instanceID, chat: chat))
        // Keep every busy thread; of the idle ones, only the most recent few.
        let idle = chats.filter { !$0.chat.phase.isBusy }
        for stale in idle.dropLast(6) {
            chats.removeAll { $0.chat === stale.chat }
            Task { await stale.chat.detach() }
        }
    }

    private func dropChats(of instanceID: UUID, detaching: Bool) {
        let dropped = chats.filter { $0.instanceID == instanceID }
        chats.removeAll { $0.instanceID == instanceID }
        if detaching {
            for remembered in dropped { Task { await remembered.chat.detach() } }
        }
    }

    private struct RememberedChat {
        let instanceID: UUID
        let chat: ChatSession
    }

    // MARK: App lifecycle

    func sceneDidEnterBackground() {
        backgroundedAt = Date()
    }

    /// iOS suspends sockets in the background. After a real absence, reconnect at
    /// once instead of waiting for the heartbeat to notice, and refresh the lists.
    func sceneDidBecomeActive() {
        guard isPaired else { return }
        let away = backgroundedAt.map { Date().timeIntervalSince($0) } ?? 0
        backgroundedAt = nil
        guard away > 20 else { return }
        for instance in instances { instance.reconnectAfterBackground() }
        for topic in ChangeTopic.allCases { bump(topic) }
    }

    /// Tries again right now; for the "Try again" buttons on offline states.
    /// Every Mac that is not answering tries again, the active one first.
    func retryConnection() {
        guard isPaired else { return }
        for instance in instancesActiveFirst where !instance.isConnected { instance.retry() }
    }

    // MARK: Instances

    private func makeInstance(_ connection: HermesConnection) -> HermesInstance {
        let instance = HermesInstance(connection: connection)
        let id = connection.id
        instance.onEvent = { [weak self] topic in self?.receive(topic, from: id) }
        instance.onLinkReplaced = { [weak self] in
            guard let self else { return }
            // The old client and socket are gone, and so are the threads using them.
            self.dropChats(of: id, detaching: false)
            self.linkGeneration += 1
        }
        instance.onConnected = { [weak self] in
            guard let self, id != self.activeInstance?.id else { return }
            // Another Mac came online: the thread list now has its threads to show.
            self.bump(.sessions)
        }
        instance.onInstallID = { [weak self] installID in self?.learned(installID: installID, for: id) }
        return instance
    }

    /// A Mac reported its install id. Another pairing of the same install (made
    /// under addresses with nothing in common) is the same Mac listed twice, so
    /// one of the two is forgotten: the active one stays, else the one that just
    /// answered.
    private func learned(installID: String, for id: UUID) {
        persist { $0.recordInstallID(installID, for: id) }
        let twins = instances.filter { $0.id != id && $0.connection.installID == installID }
        guard !twins.isEmpty else { return }
        let all = [id] + twins.map(\.id)
        let keep = all.first { $0 == activeInstance?.id } ?? id
        for other in all where other != keep { forget(other) }
    }

    private func persist(_ change: (inout SavedConnections) -> Void) {
        guard savesPairings else { return }
        _ = try? store.update(change)
    }
}

extension AppModel {
    /// An unpaired model frozen in a given status, for `#Preview`s. It never
    /// touches the Keychain or the network.
    static func preview(status: ConnectionStatus) -> AppModel {
        let model = AppModel(store: InMemoryConnectionStore())
        model.previewStatus = status
        return model
    }
}

#if DEBUG
extension AppModel {
    /// `-debugPairingLink <link>`: verify and adopt a pairing link at launch, so
    /// simulator runs need no taps. Does nothing when already paired with it.
    fileprivate func pairFromLaunchArgumentIfAsked() {
        guard let text = DebugLaunchOptions.pairingLink, let parsed = try? PairingLink.parse(text) else { return }
        if instances.contains(where: { $0.connection.token == parsed.token && $0.connection.baseURLs == parsed.baseURLs }) { return }
        Task {
            if case .success(let success) = await PairingProbe.live.verify(parsed) {
                let tab = selectedTab
                completePairing(success)
                selectedTab = tab
            }
        }
    }

    /// `-debugInstances sample`: made-up Macs in place of the paired ones (see
    /// `DebugInstances`). Nothing is loaded from or saved to the Keychain.
    fileprivate func useSampleInstances() {
        savesPairings = false
        instances = DebugInstances.makeInstances()
        activeInstanceID = instances.first?.id
    }

    /// A model with made-up Macs, for `#Preview`s.
    static func previewWithInstances() -> AppModel {
        let model = AppModel(store: InMemoryConnectionStore())
        model.useSampleInstances()
        return model
    }
}
#endif

extension ChatSession.Phase {
    /// A reply is being produced, or Hermes is waiting on the user to continue it.
    var isBusy: Bool {
        switch self {
        case .streaming, .waitingForApproval: true
        case .idle, .loading, .failed: false
        }
    }
}
