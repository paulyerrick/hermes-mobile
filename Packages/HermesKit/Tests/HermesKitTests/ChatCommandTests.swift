import Foundation
import Testing

@testable import HermesKit

/// The `/` menu, `/` commands and the model menu on a thread.
@MainActor
@Suite struct ChatCommandTests {
    func makeChat(_ transport: FakeTransport, stored: String? = "s1") -> ChatSession {
        let backend = StubBackend { _ in (200, ChatSessionTests.page(ChatSessionTests.history)) }
        return ChatSession(client: backend.client, transport: transport, storedSessionID: stored, profile: "default", title: "Thread")
    }

    func transport() -> FakeTransport {
        let transport = ChatSessionTests().attachedTransport()
        return transport
    }

    // MARK: Suggestions

    @Test func commandSuggestionsKeepTheirSlash() {
        let result = json(#"{"items": [{"text": "/model", "display": "/model", "meta": "Switch model", "kind": "command"}, {"text": "/wiki", "kind": "skill"}], "replace_from": 1}"#)
        let items = SlashSuggestion.parse(result, typed: "/m")
        #expect(items.map(\.insertion) == ["/model", "/wiki"])
        #expect(items[0].meta == "Switch model")
        #expect(items[1].isSkill)
    }

    @Test func argumentSuggestionsAreJoinedToTheCommand() {
        let result = json(#"{"items": [{"text": "concise", "meta": "Short answers"}], "replace_from": 13}"#)
        let items = SlashSuggestion.parse(result, typed: "/personality con")
        #expect(items.map(\.insertion) == ["/personality concise"])
        #expect(items[0].display == "concise")
    }

    @Test func suggestionsAskWithTheProfileAndNoSessionWhenNotLive() async throws {
        let transport = transport()
        transport.on("complete.slash", result: ["items": [["text": "/model"]], "replace_from": 1])
        let chat = makeChat(transport)
        let items = try await chat.slashSuggestions(for: "/mo")
        #expect(items.map(\.insertion) == ["/model"])
        let params = try #require(transport.calls(to: "complete.slash").first)
        #expect(params["text"].stringValue == "/mo")
        #expect(params["profile"].stringValue == "default")
        #expect(params["session_id"] == .null)
        #expect(transport.calls(to: "session.resume").isEmpty, "suggestions never attach the thread")
    }

    // MARK: Commands

    @Test func aCommandRunsOnTheLiveSessionAndItsOutputIsANotice() async throws {
        let transport = transport()
        transport.on("slash.exec", result: ["output": "Context: 12k of 200k"])
        let chat = makeChat(transport)
        let outcome = await chat.runCommand("/usage")
        #expect(outcome == .done)
        let params = try #require(transport.calls(to: "slash.exec").first)
        #expect(params["command"].stringValue == "usage")
        #expect(params["session_id"].stringValue == "rt")
        #expect(transport.calls(to: "prompt.submit").isEmpty, "a command is not sent to the model")
        guard case .notice(let notice) = chat.items.last?.kind else { Issue.record("no notice"); return }
        #expect(notice.text == "/usage\nContext: 12k of 200k")
        #expect(chat.phase == .idle)
    }

    @Test func aHandedOffCommandGoesToDispatchAndASkillIsSent() async throws {
        let transport = transport()
        transport.on("slash.exec") { _ in throw HermesError.rpc(code: 4018, message: "skill command: use command.dispatch for /wiki") }
        transport.on("command.dispatch", result: ["type": "skill", "message": "SKILL BODY\n\nfind the notes", "display": "/wiki find the notes"])
        let chat = makeChat(transport)
        _ = await chat.runCommand("/wiki find the notes")
        let dispatch = try #require(transport.calls(to: "command.dispatch").first)
        #expect(dispatch["name"].stringValue == "wiki")
        #expect(dispatch["arg"].stringValue == "find the notes")
        let submitted = try #require(transport.calls(to: "prompt.submit").first)
        #expect(submitted["text"].stringValue == "SKILL BODY\n\nfind the notes")
        #expect(chat.items.last?.userMessage?.text == "/wiki find the notes", "the bubble shows what was typed")
    }

    @Test func aBareModelCommandOpensThePicker() async {
        let transport = transport()
        let chat = makeChat(transport)
        #expect(await chat.runCommand("/model") == .showModelPicker)
        #expect(transport.calls(to: "slash.exec").isEmpty)
    }

    @Test func aFailedCommandSaysWhy() async {
        let transport = transport()
        transport.on("slash.exec") { _ in throw HermesError.rpc(code: 5030, message: "slash worker start failed") }
        let chat = makeChat(transport)
        _ = await chat.runCommand("/tools")
        guard case .notice(let notice) = chat.items.last?.kind else { Issue.record("no notice"); return }
        #expect(notice.style == .warning)
        #expect(notice.text.contains("slash worker start failed"))
    }

    @Test func prefillComesBackForTheComposer() async {
        let transport = transport()
        transport.on("slash.exec", result: ["type": "prefill", "message": "the last thing I said"])
        let chat = makeChat(transport)
        #expect(await chat.runCommand("/undo") == .prefill("the last thing I said"))
    }

    // MARK: Model

    @Test func switchingSetsTheModelForThisThreadOnly() async throws {
        let transport = transport()
        transport.on("config.set", result: ["key": "model", "value": "openai/gpt-5"])
        let chat = makeChat(transport)
        let outcome = try await chat.switchModel(to: ModelChoice(provider: "openrouter", model: "openai/gpt-5"))
        #expect(outcome == .switched("openai/gpt-5"))
        #expect(chat.model == "openai/gpt-5")
        let params = try #require(transport.calls(to: "config.set").first)
        #expect(params["key"].stringValue == "model")
        #expect(params["value"].stringValue == "openai/gpt-5 --provider openrouter --session")
        #expect(params["session_id"].stringValue == "rt")
        #expect(params["confirm_expensive_model"] == .null)
    }

    @Test func anExpensiveModelAsksFirst() async throws {
        let transport = transport()
        transport.on("config.set") { params in
            params["confirm_expensive_model"].boolValue == true
                ? ["key": "model", "value": "big"]
                : ["confirm_required": true, "confirm_message": "big costs $75 per million tokens."]
        }
        let chat = makeChat(transport)
        let choice = ModelChoice(provider: "p", model: "big")
        #expect(try await chat.switchModel(to: choice) == .needsConfirmation("big costs $75 per million tokens."))
        #expect(chat.model == "example-model", "nothing changed yet")
        #expect(try await chat.switchModel(to: choice, confirmed: true) == .switched("big"))
    }

    @Test func pickingAModelOnANewChatCreatesItButItStaysNew() async throws {
        let transport = transport()
        transport.on("config.set", result: ["key": "model", "value": "m"])
        let chat = makeChat(transport, stored: nil)
        _ = try await chat.switchModel(to: ModelChoice(provider: "p", model: "m"))
        #expect(transport.calls(to: "session.create").count == 1)
        #expect(chat.isNewHere)
        await chat.send("hello")
        #expect(chat.isNewHere == false)
    }
}
