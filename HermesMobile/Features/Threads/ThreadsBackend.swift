import HermesKit

/// Where the Threads tab gets what it shows. In the app that is always the
/// paired Mac. A debug build launched on a showcase route (see `ThreadsShowcase`)
/// gets a made-up install instead, and then nothing on these screens comes from
/// the Mac or is sent to it.
extension AppModel {
    /// The name Hermes goes by on the Threads screens.
    var threadsAgentName: String {
        #if DEBUG
        if ThreadsShowcase.isActive { return ThreadsShowcase.agentName }
        #endif
        return agentName
    }

    /// True when a new thread has to say which bot it is with.
    var threadsHasSeveralBots: Bool {
        #if DEBUG
        if ThreadsShowcase.isActive { return false }
        #endif
        return hasMultipleProfiles
    }

    /// True when a message can be sent.
    var threadsIsConnected: Bool {
        #if DEBUG
        if ThreadsShowcase.isActive { return true }
        #endif
        return isConnected
    }

    /// The Mac to ask for threads and to send edits to.
    var threadsClient: HermesClient? {
        #if DEBUG
        if ThreadsShowcase.isActive { return ThreadsShowcase.client }
        #endif
        return client
    }

    /// A thread ready to put on screen, or nil when there is no Mac to load it from.
    func threadsChat(for thread: SessionSummary) -> ThreadsOpenedChat? {
        #if DEBUG
        if ThreadsShowcase.isActive { return ThreadsShowcase.chat(for: thread) }
        #endif
        return chat(for: thread).map { ThreadsOpenedChat(chat: $0, summary: thread) }
    }

    func threadsNewChat(profile: String?) -> ChatSession? {
        #if DEBUG
        if ThreadsShowcase.isActive { return ThreadsShowcase.newChat() }
        #endif
        return newChat(profile: profile)
    }

    /// True while a reply is being written in `thread`, here or anywhere else.
    func threadsIsWorking(_ thread: SessionSummary) -> Bool {
        #if DEBUG
        if ThreadsShowcase.isActive { return ThreadsShowcase.isWorking(thread) }
        #endif
        return thread.isActive || busyChatIDs.contains(thread.id)
    }
}
