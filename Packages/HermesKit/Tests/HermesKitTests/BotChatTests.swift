import Foundation
import Testing

@testable import HermesKit

/// The Bot Chat: found by title, made only when certainly missing, never forked.
@Suite struct BotChatTests {
    // MARK: Fixtures

    /// A `profiles.list` answer with one bot, optionally with its Bot Chat.
    static func roster(name: String = "workshop", chat: JSONValue = .null) -> JSONValue {
        [
            "profiles": [
                ["name": "default", "is_default": true, "canonical_session": .null],
                ["name": .string(name), "canonical_session": chat, "ui_meta_revisions": [:]],
            ],
            "bot_mode_protocol": true,
        ]
    }

    static let rosterChat: JSONValue = [
        "id": "root-1", "resolved_id": "tip-7", "root_title": "Bot Chat", "title": "Bot Chat",
        "preview": "Sure, I’ll look at it.", "last_active": 1_790_000_100, "message_count": 12,
    ]

    func transport(roster: JSONValue? = BotChatTests.roster(), list: JSONValue? = ["sessions": []]) -> FakeTransport {
        let transport = FakeTransport()
        if let roster { transport.on("profiles.list", result: roster) } else {
            transport.on("profiles.list") { _ in throw HermesError.rpc(code: 5061, message: "profiles unavailable") }
        }
        if let list { transport.on("session.list", result: list) } else {
            transport.on("session.list") { _ in throw HermesError.timeout }
        }
        transport.on("session.create", result: ["session_id": "rt-1", "stored_session_id": "stored-1"])
        transport.on("session.title", result: ["pending": false, "title": "Bot Chat"])
        transport.on("prompt.submit", result: ["status": "streaming"])
        return transport
    }

    // MARK: Looking it up

    @Test func theRostersCanonicalSessionWinsAndOpensTheLineageTip() async throws {
        let transport = transport(roster: Self.roster(chat: Self.rosterChat))
        let handle = try await BotChatRegistry.open(profile: "workshop", transport: transport)
        #expect(handle.registryID == "root-1")
        #expect(handle.openID == "tip-7")
        #expect(handle.wasCreated == false)
        #expect(transport.calls(to: "session.list").isEmpty, "the roster answer is enough")
        #expect(transport.calls(to: "session.create").isEmpty)
        #expect(transport.calls(to: "profiles.list").first?["include_sessions"] == true)
    }

    @Test func otherwiseTheExactTitleListingFindsIt() async throws {
        let transport = transport(list: ["sessions": [["id": "root-2", "resolved_id": "tip-3", "title": "Bot Chat", "message_count": 4]]])
        let handle = try await BotChatRegistry.open(profile: "workshop", transport: transport)
        #expect(handle.openID == "tip-3")
        #expect(handle.registryID == "root-2")
        let query = try #require(transport.calls(to: "session.list").first)
        #expect(query["profile"] == "workshop")
        #expect(query["title"] == "Bot Chat")
        #expect(query["include_hidden"] == true)
        #expect(transport.calls(to: "session.create").isEmpty)
    }

    @Test func aListingRowWithoutAResolvedIDOpensItself() throws {
        let row = try json(#"{"id": "s9", "title": "Bot Chat"}"#).decode(BotSessionPreview.self)
        #expect(row.openID == "s9")
        #expect(row.isBotChat)
        let other = try json(#"{"id": "s10", "title": "Groceries", "root_title": "Bot Chat"}"#).decode(BotSessionPreview.self)
        #expect(other.isBotChat, "a compacted Bot Chat keeps its root's title")
        let side = try json(#"{"id": "s11", "title": "Bot Chat ideas"}"#).decode(BotSessionPreview.self)
        #expect(side.isBotChat == false)
    }

    // MARK: Making it

    @Test func aMissingChatIsMadeHiddenTitledAndFollowingTheProfile() async throws {
        let transport = transport()
        let handle = try await BotChatRegistry.open(profile: "workshop", transport: transport)
        #expect(handle.wasCreated)
        #expect(handle.openID == "stored-1")
        #expect(handle.needsKickoff == false, "opening a bot never sends the introduction")

        let create = try #require(transport.calls(to: "session.create").first)
        #expect(create["profile"] == "workshop")
        #expect(create["title"] == "Bot Chat")
        #expect(create["hidden"] == true)
        #expect(create["follow_profile_config"] == true)
        let title = try #require(transport.calls(to: "session.title").first)
        #expect(title["session_id"] == "rt-1")
        #expect(title["title"] == "Bot Chat")
        #expect(transport.calls(to: "prompt.submit").isEmpty, "a titled chat waits for the owner to speak first")
    }

    @Test func aNewBotAsksTheCallerToSendTheIntroduction() async throws {
        let transport = transport()
        let handle = try await BotChatRegistry.open(profile: "workshop", kickoff: true, transport: transport)
        #expect(handle.needsKickoff)
        #expect(transport.calls(to: "prompt.submit").isEmpty, "the chat screen sends it, so the reply streams in")
    }

    @Test func aFailedListingNeverMakesAChat() async {
        let transport = transport(list: nil)
        await #expect(throws: BotChatError.self) {
            _ = try await BotChatRegistry.open(profile: "workshop", transport: transport)
        }
        #expect(transport.calls(to: "session.create").isEmpty)
    }

    @Test func aFailedRosterWithAnEmptyListingStillDoesNotMakeOne() async {
        let transport = transport(roster: nil)
        await #expect(throws: BotChatError.self) {
            _ = try await BotChatRegistry.open(profile: "workshop", transport: transport)
        }
        #expect(transport.calls(to: "session.create").isEmpty)
    }

    @Test func aFailedRosterIsFineWhenTheListingFindsIt() async throws {
        let transport = transport(roster: nil, list: ["sessions": [["id": "root-2", "title": "Bot Chat"]]])
        let handle = try await BotChatRegistry.open(profile: "workshop", transport: transport)
        #expect(handle.openID == "root-2")
    }

    @Test func aTitleConflictAdoptsTheChatThatHoldsIt() async throws {
        let transport = transport()
        let lookups = Counter()
        transport.on("session.list") { _ in
            // The first lookup misses; by the second, another writer has made it.
            lookups.increment() == 1 ? ["sessions": []] : ["sessions": [["id": "winner", "title": "Bot Chat"]]]
        }
        transport.on("session.title") { _ in
            throw HermesError.rpc(code: 4022, message: "Title 'Bot Chat' is already in use by session winner")
        }
        let handle = try await BotChatRegistry.open(profile: "workshop", transport: transport)
        #expect(handle.openID == "winner")
        #expect(handle.wasCreated == false)
        #expect(transport.calls(to: "prompt.submit").isEmpty, "the stray new session is never prompted")
    }

    @Test func aConflictNamingALiveBotChatOpensIt() async throws {
        let transport = transport()
        transport.on("session.title") { _ in
            throw HermesError.rpc(code: 4022, message: "Title 'Bot Chat' is already in use by session holder-5.")
        }
        transport.on("session.info", result: ["title": "Bot Chat", "archived": false])
        let handle = try await BotChatRegistry.open(profile: "workshop", transport: transport)
        #expect(handle.openID == "holder-5")
        #expect(transport.calls(to: "session.info").first?["session_id"] == "holder-5")
    }

    @Test func aSilentlyDroppedTitleIsTreatedAsAConflict() async {
        let transport = transport()
        transport.on("session.title", result: ["pending": false, "title": "Something else"])
        await #expect(throws: BotChatError.self) {
            _ = try await BotChatRegistry.open(profile: "workshop", transport: transport)
        }
        #expect(transport.calls(to: "prompt.submit").isEmpty)
    }

    @Test func anOlderGatewayGetsTheIntroductionToKeepItsChat() async throws {
        let transport = transport()
        transport.on("session.title") { _ in throw HermesError.rpc(code: -32601, message: "unknown method: session.title") }
        let handle = try await BotChatRegistry.open(profile: "workshop", transport: transport)
        #expect(handle.wasCreated)
        #expect(handle.needsKickoff == false, "already sent")
        let prompt = try #require(transport.calls(to: "prompt.submit").first)
        #expect(prompt["session_id"] == "rt-1")
        #expect(prompt["text"] == .string(BotChat.kickoff))
    }

    @Test func aListingThatIgnoredTheTitleCannotProveAbsenceWithoutTheTitleWrite() async {
        // Rows that are not the Bot Chat: an old gateway answered with its recency window.
        let transport = transport(list: ["sessions": [["id": "x", "title": "Groceries"]]])
        transport.on("session.title") { _ in throw HermesError.rpc(code: -32601, message: "unknown method") }
        await #expect(throws: BotChatError.self) {
            _ = try await BotChatRegistry.open(profile: "workshop", transport: transport)
        }
        #expect(transport.calls(to: "prompt.submit").isEmpty)
    }

    @Test func theTitleHolderIsReadFromTheRefusal() {
        #expect(BotChat.titleHolder(in: "Title 'Bot Chat' is already in use by session 20261130_ab12") == "20261130_ab12")
        #expect(BotChat.titleHolder(in: "title already in use by session 'abc'") == nil)
        #expect(BotChat.titleHolder(in: "nothing here") == nil)
    }

    // MARK: /new in a Bot Chat

    @Test func newAndResetCompactInstead() {
        #expect(BotChatCommand.interpret("/new") == .compact(focus: nil, rerouted: true))
        #expect(BotChatCommand.interpret("  /reset \n") == .compact(focus: nil, rerouted: true))
        #expect(BotChatCommand.interpret("/compact") == .compact(focus: nil, rerouted: false))
        #expect(BotChatCommand.interpret("/compress the travel plans") == .compact(focus: "the travel plans", rerouted: false))
        #expect(BotChatCommand.interpret("/new idea for the garden") == .message)
        #expect(BotChatCommand.interpret("start a /new list") == .message)
        #expect(BotChatCommand.interpret("/newsletter") == .message)
    }

    @MainActor @Test func aBotChatCompactsOnNewWhileAThreadSendsIt() async throws {
        let backend = StubBackend { _ in (200, ChatSessionTests.page(ChatSessionTests.history)) }
        let transport = FakeTransport()
        transport.on("session.resume", result: ["session_id": "rt", "running": false])
        transport.on("prompt.submit", result: ["status": "streaming", "user_row_id": 90])
        transport.on("session.compress", result: [
            "status": "compressed", "before_messages": 40, "after_messages": 6, "info": ["stored_session_id": "s1"],
        ])

        let thread = ChatSession(client: backend.client, transport: transport, storedSessionID: "s1", profile: "workshop")
        await thread.send("/new")
        #expect(transport.calls(to: "prompt.submit").first?["text"] == "/new", "an ordinary thread is unchanged")
        #expect(transport.calls(to: "session.compress").isEmpty)

        let botChat = ChatSession(client: backend.client, transport: transport, storedSessionID: "s1", profile: "workshop")
        botChat.keepsOneConversation = true
        await botChat.load()
        await botChat.send("/new")
        #expect(transport.calls(to: "session.compress").count == 1)
        #expect(transport.calls(to: "prompt.submit").count == 1, "nothing was sent as a message")
        let notices = botChat.items.compactMap(\.notice).map(\.text)
        #expect(notices.contains { $0.contains("never resets") })
        #expect(notices.contains { $0.contains("40 messages") })
        #expect(botChat.phase == .idle)
    }
}
