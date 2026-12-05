import Foundation
import HermesKit
import Observation

/// One paired Hermes instance (one Mac) and the live link to it: the REST client
/// and socket that reach it, whether it answers right now, and what it reported
/// last time it did. Each instance keeps its own link up on its own; `AppModel`
/// owns them all and says which one is active.
@Observable
final class HermesInstance: Identifiable {
    typealias ConnectionStatus = AppModel.ConnectionStatus

    /// The pairing: name, candidate addresses and token. Saved in the Keychain.
    private(set) var connection: HermesConnection
    /// The candidate address in use (the most preferred one that answered).
    private(set) var activeBaseURL: URL?
    /// The Hermes version the Mac reported when it last answered.
    private(set) var hermesVersion: String?
    /// Present whenever the instance is paired, even while offline, so screens
    /// can always attempt a load and show its error.
    private(set) var client: HermesClient?
    /// The live socket: streaming chat, approvals and change events.
    private(set) var socket: GatewaySocket?
    /// What the Mac announced when the socket came up: its skin and agent name.
    private(set) var gatewayReady: GatewayReady?
    /// True when the Mac refused this phone's token: only pairing again fixes it.
    private(set) var needsRepairing = false
    private(set) var connectionStatus: ConnectionStatus = .offline(reason: nil)
    /// Every bot (Hermes profile) on this Mac, loaded when the link comes up.
    private(set) var profiles: [BotProfile] = []

    var id: UUID { connection.id }
    var isConnected: Bool { connectionStatus == .connected }
    /// The name this Mac's Hermes goes by.
    var agentName: String { gatewayReady?.agentName ?? "Hermes" }

    /// A change event arrived on this instance's socket.
    @ObservationIgnored var onEvent: ((ChangeTopic) -> Void)?
    /// The client and socket were replaced (a different address answered).
    @ObservationIgnored var onLinkReplaced: (() -> Void)?
    /// The socket came up (again).
    @ObservationIgnored var onConnected: (() -> Void)?
    /// The Mac reported its install id.
    @ObservationIgnored var onInstallID: ((String) -> Void)?

    @ObservationIgnored private var linkTask: Task<Void, Never>?
    @ObservationIgnored private var eventsTask: Task<Void, Never>?
    /// True for a made-up instance (debug sample routes): it never touches the network.
    @ObservationIgnored private let isSample: Bool

    init(connection: HermesConnection) {
        self.connection = connection
        isSample = false
        hermesVersion = UserDefaults.standard.string(forKey: Self.versionKey(connection))
    }

    /// Brings the link up on the address that answered last time (or the first
    /// one), then keeps it up.
    func start() {
        guard !isSample else { return }
        adopt(baseURL: Self.rememberedBaseURL(for: connection) ?? connection.baseURLs[0])
        startLink()
    }

    /// Starts on an address the pairing flow has just verified.
    func start(verifiedAt baseURL: URL, version: String?) {
        guard !isSample else { return }
        if let version {
            hermesVersion = version
            UserDefaults.standard.set(version, forKey: Self.versionKey(connection))
        }
        needsRepairing = false
        adopt(baseURL: baseURL)
        startLink()
    }

    /// Takes a new pairing of the same Mac (a new token, other addresses) and
    /// reconnects with it.
    func replace(with connection: HermesConnection, verifiedAt baseURL: URL, version: String?) {
        stop()
        self.connection = connection
        client = nil
        socket = nil
        activeBaseURL = nil
        start(verifiedAt: baseURL, version: version)
    }

    /// Takes a change that keeps the link as it is (an install id learned).
    func updateSaved(_ connection: HermesConnection) {
        guard connection.token == self.connection.token, connection.baseURLs == self.connection.baseURLs else { return }
        self.connection = connection
    }

    /// Takes the link down for good (the instance is being forgotten).
    func stop() {
        linkTask?.cancel()
        linkTask = nil
        eventsTask?.cancel()
        eventsTask = nil
        if let socket { Task { await socket.disconnect() } }
        connectionStatus = .offline(reason: nil)
    }

    /// Forgets the non-secret details remembered for this Mac.
    func forgetRememberedDetails() {
        UserDefaults.standard.removeObject(forKey: Self.addressKey(connection))
        UserDefaults.standard.removeObject(forKey: Self.versionKey(connection))
    }

    /// Tries again right now; for the "Try again" buttons on offline states.
    func retry() {
        guard !isSample else { return }
        needsRepairing = false
        startLink()
    }

    /// After a real absence in the background: reconnect at once instead of
    /// waiting for the heartbeat to notice.
    func reconnectAfterBackground() {
        guard !isSample, !needsRepairing else { return }
        if let socket, linkTask != nil {
            Task { await socket.reconnect() }
        } else {
            startLink()
        }
    }

    @discardableResult
    func refreshProfiles() async -> [BotProfile] {
        guard let client, let fresh = try? await client.profiles() else { return profiles }
        profiles = fresh
        return fresh
    }

    // MARK: Link

    private func adopt(baseURL: URL) {
        guard client == nil || activeBaseURL != baseURL else { return }
        eventsTask?.cancel()
        if let old = socket { Task { await old.disconnect() } }

        activeBaseURL = baseURL
        UserDefaults.standard.set(baseURL.absoluteString, forKey: Self.addressKey(connection))
        client = HermesClient(connection: connection, baseURL: baseURL)
        let socket = GatewaySocket(connection: connection, baseURL: baseURL)
        self.socket = socket
        onLinkReplaced?()

        eventsTask = Task { [weak self] in
            for await event in socket.events() {
                guard let self else { return }
                if let topic = ChangeTopic(rawValue: event.type) { self.onEvent?(topic) }
            }
        }
    }

    private func startLink() {
        linkTask?.cancel()
        let connection = connection
        linkTask = Task { [weak self] in await self?.runLink(connection) }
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
            adopt(baseURL: baseURL)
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
                    onConnected?()
                    await refreshVersion()
                    await refreshProfiles()
                    await refreshInstallID()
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
        guard let client, let health = try? await client.health() else { return }
        let version = health.displayVersion.isEmpty ? health.version : health.displayVersion
        guard !version.isEmpty else { return }
        hermesVersion = version
        UserDefaults.standard.set(version, forKey: Self.versionKey(connection))
    }

    private func refreshInstallID() async {
        guard connection.installID == nil, let client, let installID = try? await client.status().installID else { return }
        connection.installID = installID
        onInstallID?(installID)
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

    #if DEBUG
    /// A made-up instance frozen in one state, for sample routes and previews. It
    /// has no client or socket and never touches the network.
    init(sample connection: HermesConnection, status: ConnectionStatus, version: String?, profiles: [BotProfile] = []) {
        self.connection = connection
        isSample = true
        connectionStatus = status
        hermesVersion = version
        activeBaseURL = connection.baseURLs.first
        self.profiles = profiles
    }

    /// Sets the status of a made-up instance (previews of the badge).
    func setSampleStatus(_ status: ConnectionStatus) {
        guard isSample else { return }
        connectionStatus = status
    }
    #endif
}
