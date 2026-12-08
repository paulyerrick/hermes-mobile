import Foundation
import HermesKit

/// One paired Mac, as the Threads tab sees it.
struct ThreadsMac: Identifiable {
    /// Nil only for a made-up install (the showcase set).
    let id: UUID?
    let name: String
    let client: HermesClient?
    let status: AppModel.ConnectionStatus
    let needsRepairing: Bool
    let isActive: Bool
    /// Its bots, for naming them on rows and in the new-thread menu.
    let profiles: [BotProfile]

    /// True when the list asks it for threads: it is the Mac in use (whose errors
    /// the list shows, as it always has), or it answers right now. A Mac that does
    /// not answer is not waited for.
    var isAsked: Bool { client != nil && (isActive || status == .connected) }

    /// True when its threads are listed: the Mac in use always, another Mac while
    /// it answers. An unreachable Mac contributes nothing but a line saying so.
    var showsThreads: Bool { isActive || status == .connected }

    /// True when a new thread can start there: it is in use, or it answers.
    var canStartThreads: Bool { isActive || status == .connected }

    var source: ThreadsSource? { client.map { ThreadsSource(id: id, client: $0) } }
}

/// Where the Threads tab gets what it shows. In the app that is every paired Mac.
/// A debug build launched on a showcase route (see `ThreadsShowcase`) gets a
/// made-up install instead, and then nothing on these screens comes from a Mac
/// or is sent to one.
extension AppModel {
    /// The name Hermes goes by on the Threads screens.
    var threadsAgentName: String {
        #if DEBUG
        if ThreadsShowcase.isActive { return ThreadsShowcase.agentName }
        #endif
        return agentName
    }

    /// Every paired Mac, the active one first.
    var threadsMacs: [ThreadsMac] {
        #if DEBUG
        if ThreadsShowcase.isActive {
            return [
                ThreadsMac(
                    id: nil, name: "Studio", client: ThreadsShowcase.client, status: .connected, needsRepairing: false,
                    isActive: true, profiles: ThreadsShowcase.profiles)
            ]
        }
        #endif
        let active = activeInstance?.id
        return instancesActiveFirst.map { instance in
            ThreadsMac(
                id: instance.id, name: displayName(of: instance.id), client: instance.client, status: instance.connectionStatus,
                needsRepairing: instance.needsRepairing, isActive: instance.id == active, profiles: instance.profiles)
        }
    }

    /// True once there is more than one Mac to tell threads apart by.
    var threadsHasSeveralMacs: Bool { threadsMacs.count > 1 }

    /// The Macs to ask for threads and to search.
    var threadsSources: [ThreadsSource] {
        threadsMacs.filter(\.isAsked).compactMap(\.source)
    }

    /// True when a new thread has to say which bot it is with (on the active Mac).
    var threadsHasSeveralBots: Bool {
        #if DEBUG
        if ThreadsShowcase.isActive { return ThreadsShowcase.profiles.count > 1 }
        #endif
        return hasMultipleProfiles
    }

    /// True when a message can be sent on the active Mac.
    var threadsIsConnected: Bool {
        #if DEBUG
        if ThreadsShowcase.isActive { return true }
        #endif
        return isConnected
    }

    /// The active Mac's client.
    var threadsClient: HermesClient? {
        #if DEBUG
        if ThreadsShowcase.isActive { return ThreadsShowcase.client }
        #endif
        return client
    }

    /// The client of the Mac `thread` is on: for edits made from its row.
    func threadsClient(for thread: SessionSummary) -> HermesClient? {
        #if DEBUG
        if ThreadsShowcase.isActive { return ThreadsShowcase.client }
        #endif
        return instance(thread.instanceID)?.client
    }

    /// The client of the Mac an open thread talks to: for the chat screen's own
    /// edits (pin, rename, archive) and its earlier pages.
    func threadsClient(for chat: ChatSession) -> HermesClient? {
        #if DEBUG
        if ThreadsShowcase.isActive { return ThreadsShowcase.client }
        #endif
        return instance(instanceID(of: chat))?.client
    }

    /// True when the Mac an open thread talks to is connected.
    func threadsIsConnected(for chat: ChatSession) -> Bool {
        #if DEBUG
        if ThreadsShowcase.isActive { return true }
        #endif
        return instance(instanceID(of: chat))?.isConnected ?? false
    }

    /// The bot's name for a row, when its Mac has more than one bot to tell apart.
    func threadsBotName(for thread: SessionSummary) -> String? {
        #if DEBUG
        if ThreadsShowcase.isActive {
            guard let profile = thread.profile else { return nil }
            return ThreadsShowcase.profiles.first { $0.name == profile }?.title ?? profile.capitalized
        }
        #endif
        guard let profile = thread.profile, let profiles = instance(thread.instanceID)?.profiles, profiles.count > 1 else { return nil }
        return profiles.first { $0.name == profile }?.title ?? profile
    }

    /// Machine display name for an open chat (used in Canary's `machine // agent` subtitle).
    func threadsMachineName(for chat: ChatSession) -> String {
        #if DEBUG
        if ThreadsShowcase.isActive { return "Studio" }
        #endif
        if let id = instanceID(of: chat) {
            return displayName(of: id)
        }
        return threadsMacs.first?.name ?? "Hermes"
    }

    /// Agent profile metadata for an open chat (used for orb avatar and `machine // agent` header).
    func threadsAgentProfile(for chat: ChatSession, summary: SessionSummary?) -> BotProfile? {
        let profileName = chat.profile ?? summary?.profile ?? "default"
        #if DEBUG
        if ThreadsShowcase.isActive {
            return ThreadsShowcase.profiles.first { $0.name == profileName } ?? ThreadsShowcase.profiles.first
        }
        #endif
        let profiles = instance(instanceID(of: chat))?.profiles ?? self.profiles
        return profiles.first { $0.name == profileName } ?? profiles.first(where: \.isDefault)
    }

    /// A thread ready to put on screen, or nil when there is no Mac to load it from.
    func threadsChat(for thread: SessionSummary) -> ThreadsOpenedChat? {
        #if DEBUG
        if ThreadsShowcase.isActive { return ThreadsShowcase.chat(for: thread) }
        #endif
        let instanceID = thread.instanceID ?? activeInstance?.id
        return chat(for: thread, instanceID: instanceID).map { ThreadsOpenedChat(chat: $0, summary: thread, instanceID: instanceID) }
    }

    /// A new thread on the Mac `instanceID` names (the active one by default).
    func threadsNewChat(profile: String?, instanceID: UUID? = nil) -> ThreadsOpenedChat? {
        #if DEBUG
        if ThreadsShowcase.isActive { return ThreadsOpenedChat(chat: ThreadsShowcase.newChat(profile: profile), summary: nil) }
        #endif
        let instanceID = instanceID ?? activeInstance?.id
        return newChat(profile: profile, instanceID: instanceID).map { ThreadsOpenedChat(chat: $0, summary: nil, instanceID: instanceID) }
    }

    /// True while a reply is being written in `thread`, here or anywhere else.
    func threadsIsWorking(_ thread: SessionSummary) -> Bool {
        #if DEBUG
        if ThreadsShowcase.isActive { return ThreadsShowcase.isWorking(thread) }
        #endif
        return thread.isActive || busyChatIDs.contains(thread.id)
    }

    /// Where a new thread can start: each Mac that can take one (the active one
    /// first), and on a Mac with several bots, each of its bots.
    var threadsComposeTargets: [ThreadsComposeTarget] {
        threadsMacs.filter(\.canStartThreads).flatMap { mac -> [ThreadsComposeTarget] in
            let bots = mac.isActive ? (threadsHasSeveralBots ? mac.profiles : []) : (mac.profiles.count > 1 ? mac.profiles : [])
            guard !bots.isEmpty else {
                return [ThreadsComposeTarget(instanceID: mac.id, macName: mac.name, profile: nil, botName: nil)]
            }
            return bots.map { ThreadsComposeTarget(instanceID: mac.id, macName: mac.name, profile: $0.name, botName: $0.title) }
        }
    }
}
