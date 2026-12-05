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

/// App-wide state: which Mac the phone is paired with, the REST client and live
/// socket that reach it, and whether it is reachable right now.
@Observable
final class AppModel {
    nonisolated enum ConnectionStatus: Equatable, Sendable {
        case connecting
        case connected
        /// `reason` is a short, user-facing explanation when one is known.
        case offline(reason: String?)
    }

    /// The paired Mac, or nil before pairing. Saved in the Keychain.
    private(set) var connection: HermesConnection?
    /// The candidate address in use (the most preferred one that answered).
    private(set) var activeBaseURL: URL?
    /// The Hermes version the Mac reported when it last answered.
    private(set) var hermesVersion: String?

    /// REST access to the paired Mac. Present whenever the phone is paired, even
    /// while offline, so screens can always attempt a load and show its error.
    private(set) var client: HermesClient?
    /// The live socket: streaming chat, approvals and change events.
    private(set) var socket: GatewaySocket?
    /// What the Mac announced when the socket came up: its skin and agent name.
    private(set) var gatewayReady: GatewayReady?
    /// True when the Mac refused this phone's token: only pairing again fixes it.
    private(set) var needsRepairing = false
    /// Set when the Keychain refused to save the pairing; the app still works
    /// until it is closed.
    private(set) var persistenceWarning: String?

    /// Drives the shared `ConnectionStatusBadge`.
    private(set) var connectionStatus: ConnectionStatus = .offline(reason: nil)
    var selectedTab: AppTab = .threads

    private var changeCounts: [ChangeTopic: Int] = [:]
    /// Moves whenever the client is replaced (new pairing or a different address),
    /// so screens holding data from the old one reload.
    private(set) var linkGeneration = 0

    @ObservationIgnored private let store: any ConnectionStore
    @ObservationIgnored private var linkTask: Task<Void, Never>?
    @ObservationIgnored private var eventsTask: Task<Void, Never>?
    @ObservationIgnored private var chats: [ChatSession] = []
    @ObservationIgnored private var backgroundedAt: Date?

    var isPaired: Bool { connection != nil }
    var isConnected: Bool { connectionStatus == .connected }

    /// The name the Mac's Hermes goes by, for titles and empty states.
    var agentName: String { gatewayReady?.agentName ?? "Hermes" }

    init(store: any ConnectionStore = KeychainConnectionStore()) {
        self.store = store
        #if DEBUG
        if let tab = DebugLaunchOptions.tab { selectedTab = tab }
        #endif
        if let saved = try? store.load().selected {
            connection = saved
            hermesVersion = UserDefaults.standard.string(forKey: Self.versionKey(saved))
            adopt(baseURL: Self.rememberedBaseURL(for: saved) ?? saved.baseURLs[0], for: saved)
            startLink()
        }
        #if DEBUG
        pairFromLaunchArgumentIfAsked()
        #endif
    }

    // MARK: Bots (profiles)

    /// Every bot (Hermes profile) on the paired Mac. Loaded when the link comes
    /// up; screens that list things across bots use it to decide whether a bot's
    /// name is worth showing.
    private(set) var profiles: [BotProfile] = []

    /// False for the common single-bot install, where naming the bot on every
    /// row would be noise.
    var hasMultipleProfiles: Bool { profiles.count > 1 }

    @discardableResult
    func refreshProfiles() async -> [BotProfile] {
        guard let client, let fresh = try? await client.profiles() else { return profiles }
        profiles = fresh
        return fresh
    }

    // MARK: Cross-tab navigation

    /// A thread another tab asked to open (a routine's run, a bot's latest chat).
    /// The Threads tab pushes it and then calls `consumeThreadToOpen()`.
    private(set) var threadToOpen: SessionSummary?

    /// Switches to the Threads tab and opens `session` there.
    func openThread(_ session: SessionSummary) {
        threadToOpen = session
        selectedTab = .threads
    }

    func consumeThreadToOpen() -> SessionSummary? {
        defer { threadToOpen = nil }
        return threadToOpen
    }

    // MARK: Pairing

    /// Adopts a connection the pairing flow has just verified.
    func completePairing(_ success: PairingProbe.Success) {
        tearDownLink()
        connection = success.connection
        hermesVersion = success.hermesVersion
        needsRepairing = false
        selectedTab = .threads
        do {
            try store.update { saved in
                saved.upsert(success.connection)
                saved.select(id: success.connection.id)
            }
            persistenceWarning = nil
        } catch {
            persistenceWarning = "This pairing couldn’t be saved to the Keychain, so you’ll need to scan again after closing the app."
        }
        UserDefaults.standard.set(success.hermesVersion, forKey: Self.versionKey(success.connection))
        adopt(baseURL: success.baseURL, for: success.connection)
        startLink()
    }

    /// Forgets the paired Mac and returns to the pairing flow.
    func unpair() {
        tearDownLink()
        if let connection {
            _ = try? store.update { $0.remove(id: connection.id) }
            UserDefaults.standard.removeObject(forKey: Self.addressKey(connection))
            UserDefaults.standard.removeObject(forKey: Self.versionKey(connection))
        }
        connection = nil
        activeBaseURL = nil
        hermesVersion = nil
        client = nil
        socket = nil
        gatewayReady = nil
        needsRepairing = false
        connectionStatus = .offline(reason: nil)
        selectedTab = .threads
        linkGeneration += 1
    }

    // MARK: Change notifications

    /// A counter that moves each time Hermes reports `topic` changed, the app
    /// returns to the foreground, or the link is replaced. Use it as a `.task(id:)`.
    func changes(_ topic: ChangeTopic) -> Int {
        (changeCounts[topic] ?? 0) &+ linkGeneration &* 1_000_003
    }

    private func bump(_ topic: ChangeTopic) {
        changeCounts[topic, default: 0] += 1
    }

    // MARK: Chat sessions

    /// The live controller for a stored thread. The same object comes back for the
    /// same thread, so a reply that is still streaming keeps going (and can still
    /// ask for approval) while the user looks at something else.
    func chat(for session: SessionSummary) -> ChatSession? {
        if let existing = chats.first(where: { $0.storedSessionID == session.id }) {
            touch(existing)
            return existing
        }
        guard let client, let socket else { return nil }
        let chat = ChatSession(
            client: client, transport: socket, storedSessionID: session.id, profile: session.profile,
            title: session.displayTitle, followLive: session.isActive)
        remember(chat)
        return chat
    }

    /// A controller for a brand-new thread; Hermes creates it on the first message.
    func newChat(profile: String? = nil) -> ChatSession? {
        guard let client, let socket else { return nil }
        let chat = ChatSession(client: client, transport: socket, storedSessionID: nil, profile: profile)
        remember(chat)
        return chat
    }

    /// Threads with a reply in progress or waiting on the user, for badges.
    var busyChatIDs: Set<String> {
        Set(chats.filter { $0.phase.isBusy }.compactMap(\.storedSessionID))
    }

    private func touch(_ chat: ChatSession) {
        chats.removeAll { $0 === chat }
        chats.append(chat)
    }

    private func remember(_ chat: ChatSession) {
        chats.append(chat)
        // Keep every busy thread; of the idle ones, only the most recent few.
        let idle = chats.filter { !$0.phase.isBusy }
        for stale in idle.dropLast(6) {
            chats.removeAll { $0 === stale }
            Task { await stale.detach() }
        }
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
        if needsRepairing { return }
        if let socket, linkTask != nil {
            Task { await socket.reconnect() }
        } else {
            startLink()
        }
        for topic in ChangeTopic.allCases { bump(topic) }
    }

    /// Tries again right now; for the "Try again" buttons on offline states.
    func retryConnection() {
        guard isPaired else { return }
        needsRepairing = false
        startLink()
    }

    // MARK: Link

    private func adopt(baseURL: URL, for connection: HermesConnection) {
        guard client == nil || activeBaseURL != baseURL else { return }
        eventsTask?.cancel()
        if let old = socket { Task { await old.disconnect() } }
        chats.removeAll()

        activeBaseURL = baseURL
        UserDefaults.standard.set(baseURL.absoluteString, forKey: Self.addressKey(connection))
        client = HermesClient(connection: connection, baseURL: baseURL)
        let socket = GatewaySocket(connection: connection, baseURL: baseURL)
        self.socket = socket
        linkGeneration += 1

        eventsTask = Task { [weak self] in
            for await event in socket.events() {
                guard let self else { return }
                if let topic = ChangeTopic(rawValue: event.type) { self.bump(topic) }
            }
        }
    }

    private func startLink() {
        linkTask?.cancel()
        guard let connection else { return }
        linkTask = Task { [weak self] in await self?.runLink(connection) }
    }

    private func tearDownLink() {
        linkTask?.cancel()
        linkTask = nil
        eventsTask?.cancel()
        eventsTask = nil
        if let socket { Task { await socket.disconnect() } }
        for chat in chats { Task { await chat.detach() } }
        chats.removeAll()
    }

    /// Finds an address that answers, keeps the socket up on it, and mirrors the
    /// socket's state into `connectionStatus`. Starts over if the Mac stops
    /// answering there (for example the phone left the network that address was on).
    private func runLink(_ connection: HermesConnection) async {
        var delay = Duration.seconds(2)
        while !Task.isCancelled {
            if connectionStatus != .connected { connectionStatus = .connecting }

            guard let baseURL = await HermesClient.firstReachableURL(for: connection) else {
                if Task.isCancelled { return }
                connectionStatus = .offline(reason: "Can’t reach \(connection.name). Check that Tailscale is on and the Mac is awake.")
                try? await Task.sleep(for: delay)
                delay = min(delay * 2, .seconds(30))
                continue
            }
            if Task.isCancelled { return }
            delay = .seconds(2)
            adopt(baseURL: baseURL, for: connection)
            guard let socket else { return }

            Task { try? await socket.connect() }
            var dropsInARow = 0
            watching: for await state in socket.stateUpdates() {
                if Task.isCancelled { return }
                switch state {
                case .idle:
                    break
                case .connecting:
                    if connectionStatus != .connected { connectionStatus = .connecting }
                case .connected(let ready):
                    dropsInARow = 0
                    gatewayReady = ready
                    needsRepairing = false
                    connectionStatus = .connected
                    await refreshVersion()
                    await refreshProfiles()
                case .reconnecting(let reason):
                    connectionStatus = .offline(reason: reason)
                    dropsInARow += 1
                    // The socket keeps retrying the same address by itself. After a
                    // few failures, check whether the Mac now answers elsewhere.
                    if dropsInARow >= 3, connection.baseURLs.count > 1 {
                        break watching
                    }
                case .failed(let error):
                    connectionStatus = .offline(reason: error.localizedDescription)
                    if error.needsRepairing {
                        needsRepairing = true
                        return
                    }
                }
            }
            if Task.isCancelled { return }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private func refreshVersion() async {
        guard let client, let connection, let health = try? await client.health() else { return }
        let version = health.displayVersion.isEmpty ? health.version : health.displayVersion
        guard !version.isEmpty else { return }
        hermesVersion = version
        UserDefaults.standard.set(version, forKey: Self.versionKey(connection))
    }

    // MARK: Remembered, non-secret details

    private static func addressKey(_ connection: HermesConnection) -> String { "connection.\(connection.id.uuidString).address" }
    private static func versionKey(_ connection: HermesConnection) -> String { "connection.\(connection.id.uuidString).version" }

    private static func rememberedBaseURL(for connection: HermesConnection) -> URL? {
        guard let text = UserDefaults.standard.string(forKey: addressKey(connection)), let url = URL(string: text),
              connection.baseURLs.contains(url)
        else { return nil }
        return url
    }
}

extension AppModel {
    /// An unpaired model frozen in a given status, for `#Preview`s. It never
    /// touches the Keychain or the network.
    static func preview(status: ConnectionStatus) -> AppModel {
        let model = AppModel(store: InMemoryConnectionStore())
        model.connectionStatus = status
        return model
    }
}

#if DEBUG
extension AppModel {
    /// `-debugPairingLink <link>`: verify and adopt a pairing link at launch, so
    /// simulator runs need no taps. Does nothing when already paired with it.
    fileprivate func pairFromLaunchArgumentIfAsked() {
        guard let text = DebugLaunchOptions.pairingLink, let parsed = try? PairingLink.parse(text) else { return }
        if let connection, connection.token == parsed.token, connection.baseURLs == parsed.baseURLs { return }
        Task {
            if case .success(let success) = await PairingProbe.live.verify(parsed) {
                let tab = selectedTab
                completePairing(success)
                selectedTab = tab
            }
        }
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
