import Foundation
import Testing

@testable import HermesKit

@Suite struct TranscriptReducerTests {
    // MARK: Stored rows

    @Test func storedRowsBecomeItemsWithToolResultsPaired() throws {
        let page = try Fixture.decode(MessagePage.self, from: "messages")
        let items = TranscriptReducer.items(from: page.messages)

        #expect(items.first?.userMessage?.text == "Example user message.")
        #expect(items.first?.id == "row-1001")
        #expect(items.first?.userMessage?.delivery == .sent)

        // No stray "tool" rows: each result was folded into its call.
        let calls = items.compactMap(\.toolCall)
        let storedCalls = page.messages.flatMap(\.toolCalls)
        #expect(calls.count == storedCalls.count)
        #expect(Set(items.map(\.id)).count == items.count, "ids are unique")

        let answered = Set(page.messages.compactMap(\.toolCallID))
        for call in calls where answered.contains(call.callID) {
            #expect(call.status == .succeeded)
            #expect(call.result?.contains("example output") == true)
        }
        // The last call has no result row yet and sits at the end: still running.
        let last = try #require(items.last?.toolCall)
        #expect(!answered.contains(last.callID))
        #expect(last.status == .running)

        // Labels and arguments come through.
        let labelled = try #require(calls.first)
        #expect(labelled.label == "Example text")
        #expect(labelled.emoji?.isEmpty == false)
        #expect(labelled.arguments?.contains("\"query\" : \"example\"") == true, "arguments are pretty-printed")

        // Reasoning precedes its assistant row.
        let reasoningIndex = try #require(items.firstIndex { $0.reasoning != nil })
        #expect(items[reasoningIndex].id.hasSuffix("-reasoning"))
        #expect(items.contains { $0.assistantMessage?.text == "Example **assistant** reply." })
    }

    @Test func hiddenAndSystemRowsAreSkippedAndFailuresFlagged() {
        let rows = [
            StoredMessage(id: 1, role: "system", content: "You are…"),
            StoredMessage(id: 2, role: "user", content: "[System: internal]", displayKind: "hidden"),
            StoredMessage(id: 3, role: "user", content: "hello"),
            StoredMessage(id: 4, role: "assistant", content: "", toolCalls: [StoredToolCall(id: "c1", name: "run_command", arguments: "not json")]),
            StoredMessage(id: 5, role: "tool", content: #"{"error": "exit 1"}"#, toolCallID: "c1"),
            StoredMessage(id: 6, role: "assistant", content: "The provider refused.", displayKind: "turn_failed"),
            StoredMessage(id: 7, role: "tool", content: "orphan output", toolCallID: "earlier-page", toolName: "search_files"),
        ]
        let items = TranscriptReducer.items(from: rows)
        #expect(items.map(\.id) == ["row-3", "tool-c1", "row-6", "tool-earlier-page"])
        #expect(items[1].toolCall?.status == .failed)
        #expect(items[1].toolCall?.label == "Run command")
        #expect(items[1].toolCall?.arguments == "not json")
        #expect(items[2].notice?.style == .error)
        #expect(items[3].toolCall?.label == "Search files")
        #expect(items[3].toolCall?.result == "orphan output")
    }

    @Test func anEarlierPageJoinsUpWithItsLaterResults() {
        var reducer = TranscriptReducer()
        reducer.setStored([
            StoredMessage(id: 12, role: "tool", content: "done", toolCallID: "c9", toolName: "read_file"),
            StoredMessage(id: 13, role: "assistant", content: "All set."),
        ])
        #expect(reducer.items.map(\.id) == ["tool-c9", "row-13"])

        reducer.prependStored([
            StoredMessage(id: 10, role: "user", content: "read it"),
            StoredMessage(id: 11, role: "assistant", content: "", toolCalls: [StoredToolCall(id: "c9", name: "read_file", arguments: #"{"path":"a"}"#)]),
            StoredMessage(id: 13, role: "assistant", content: "All set."),
        ])
        #expect(reducer.items.map(\.id) == ["row-10", "tool-c9", "row-13"])
        #expect(reducer.items[1].toolCall?.result == "done")
        #expect(reducer.items[1].toolCall?.arguments != nil)
    }

    @Test func toolNamesReadLikeWords() {
        #expect(ToolCall.humanize("search_files") == "Search files")
        #expect(ToolCall.humanize("mcp__github__list_issues") == "Github: list issues")
        #expect(ToolCall.humanize("web-search") == "Web search")
        #expect(ToolCall.humanize("") == "")
    }

    // MARK: Live events

    private func event(_ type: String, _ payload: JSONValue = [:]) -> GatewayEvent {
        GatewayEvent(type: type, sessionID: "rt", payload: payload)
    }

    @Test func aRecordedTurnReplaysIntoOneReply() throws {
        var reducer = TranscriptReducer()
        reducer.appendUserMessage("Connection test. Reply with exactly one word: pong")
        var sawStatus = false
        for frame in try Fixture.frames("ws_turn.jsonl") where frame["method"].stringValue == "event" {
            guard let event = GatewayEvent(params: frame["params"]), event.sessionID != nil else { continue }
            reducer.apply(event)
            if reducer.statusLine != nil { sawStatus = true }
        }
        #expect(sawStatus, "the spinner line showed while thinking")
        #expect(reducer.statusLine == nil, "and cleared at the end")
        #expect(reducer.isStreaming == false)
        #expect(reducer.lastTurnStatus == .complete)
        #expect(reducer.completedTurns == 1)
        #expect(reducer.items.count == 2)
        #expect(reducer.items[1].assistantMessage == AssistantMessage(text: "pong", isStreaming: false))
        #expect(reducer.usage?.model == "example-model")
        #expect(reducer.usage?.totalTokens ?? 0 > 0)
    }

    @Test func deltasAppendAndReSentChunksAreDropped() {
        var reducer = TranscriptReducer()
        reducer.apply(event("message.start", ["turn_id": "t1"]))
        #expect(reducer.isStreaming)
        reducer.apply(event("message.delta", ["text": "Hello", "turn_id": "t1", "segment": 0, "offset": 0]))
        reducer.apply(event("message.delta", ["text": ", wor", "turn_id": "t1", "segment": 0, "offset": 5]))
        // A reconnect replays the last two chunks, one of them overlapping what is new.
        let changed1 = reducer.apply(event("message.delta", ["text": ", wor", "turn_id": "t1", "segment": 0, "offset": 5]))
        #expect(changed1 == false)
        reducer.apply(event("message.delta", ["text": "world", "turn_id": "t1", "segment": 0, "offset": 7]))
        let changed2 = reducer.apply(event("message.start", ["turn_id": "t1"]))
        #expect(changed2 == false, "a re-sent start does not open a second turn")
        #expect(reducer.items.count == 1)
        #expect(reducer.items[0].assistantMessage == AssistantMessage(text: "Hello, world", isStreaming: true))

        reducer.apply(event("message.complete", ["text": "Hello, world!", "status": "complete"]))
        #expect(reducer.items[0].assistantMessage == AssistantMessage(text: "Hello, world!", isStreaming: false))
        #expect(reducer.isStreaming == false)
    }

    @Test func emojiSurviveUTF16Offsets() {
        var reducer = TranscriptReducer()
        reducer.apply(event("message.delta", ["text": "ok 👍", "segment": 0, "offset": 0]))
        // "ok 👍" is 5 UTF-16 units; this chunk re-sends the emoji and adds a word.
        reducer.apply(event("message.delta", ["text": "👍 done", "segment": 0, "offset": 3]))
        #expect(reducer.items[0].assistantMessage?.text == "ok 👍 done")
    }

    @Test func aToolCallMovesThroughItsStates() throws {
        var reducer = TranscriptReducer()
        reducer.apply(event("message.start", ["turn_id": "t1"]))
        reducer.apply(event("reasoning.delta", ["text": "I should "]))
        reducer.apply(event("reasoning.delta", ["text": "look."]))
        reducer.apply(event("message.delta", ["text": "Let me check.", "segment": 0, "offset": 0]))
        reducer.apply(event("tool.generating", ["name": "search_files"]))
        let changed3 = reducer.apply(event("tool.generating", ["name": "search_files"]))
        #expect(changed3 == false)
        #expect(reducer.items.map { $0.toolCall?.status } == [nil, nil, .generating])
        #expect(reducer.items[0].reasoning == ReasoningBlock(text: "I should look.", isStreaming: false))
        #expect(reducer.items[1].assistantMessage?.isStreaming == false, "the reply segment closed when the tool began")
        let placeholderID = reducer.items[2].id

        reducer.apply(event("tool.start", [
            "tool_id": "call_1", "name": "search_files", "args": ["pattern": "TODO"],
            "labels": [["kind": "tool", "app": "Files", "action": "search", "emoji": "🔎", "text": "Searching files", "name": "search_files", "preview": "TODO"]],
        ]))
        var call = try #require(reducer.items[2].toolCall)
        #expect(reducer.items[2].id == placeholderID, "the placeholder row is upgraded in place")
        #expect(call.status == .running)
        #expect(call.callID == "call_1")
        #expect(call.label == "Searching files")
        #expect(call.emoji == "🔎")
        #expect(call.preview == "TODO")
        #expect(call.arguments?.contains("TODO") == true)

        reducer.apply(event("tool.progress", ["tool_id": "call_1", "name": "search_files", "progress": 2, "total": 8, "message": "scanning"]))
        call = try #require(reducer.items[2].toolCall)
        #expect(call.progress == 0.25)
        #expect(call.progressMessage == "scanning")

        reducer.apply(event("tool.complete", [
            "tool_id": "call_1", "name": "search_files", "duration_s": 1.5, "result": ["matches": 3], "summary": "3 matches",
        ]))
        call = try #require(reducer.items[2].toolCall)
        #expect(call.status == .succeeded)
        #expect(call.durationSeconds == 1.5)
        #expect(call.summary == "3 matches")
        #expect(call.result?.contains("\"matches\" : 3") == true)
        #expect(call.progress == nil)
        let changed4 = reducer.apply(event("tool.start", ["tool_id": "call_1", "name": "search_files"]))
        #expect(changed4 == false, "a replayed start does not reopen it")

        reducer.apply(event("message.delta", ["text": "Found three.", "segment": 1, "offset": 0]))
        reducer.apply(event("message.complete", ["text": "Found three.", "status": "complete"]))
        #expect(reducer.items.count == 4)
        #expect(reducer.items[3].assistantMessage == AssistantMessage(text: "Found three.", isStreaming: false))
        #expect(reducer.items[1].assistantMessage?.text == "Let me check.", "the earlier segment is untouched by the final text")
    }

    @Test func aFailedToolAndAFailedTurnAreVisible() {
        var reducer = TranscriptReducer()
        reducer.apply(event("tool.start", ["tool_id": "c1", "name": "run_command"]))
        reducer.apply(event("tool.complete", ["tool_id": "c1", "name": "run_command", "result": ["success": false, "error": "exit 1"]]))
        #expect(reducer.items[0].toolCall?.status == .failed)

        reducer.apply(event("tool.start", ["tool_id": "c2", "name": "run_command"]))
        reducer.apply(event("message.complete", ["text": "", "status": "error", "error": "The model is overloaded."]))
        #expect(reducer.items[1].toolCall?.status == .failed, "a call cut off by the failure is settled")
        #expect(reducer.items.last?.notice == Notice(text: "The model is overloaded.", style: .error))
        #expect(reducer.lastTurnStatus == .error)
        #expect(reducer.isStreaming == false)
    }

    @Test func stoppingLeavesWhatWasWrittenAndSaysSo() {
        var reducer = TranscriptReducer()
        reducer.apply(event("message.start", ["turn_id": "t1"]))
        reducer.apply(event("message.delta", ["text": "Partial ans", "segment": 0, "offset": 0]))
        reducer.apply(event("tool.start", ["tool_id": "c1", "name": "web_search"]))
        reducer.apply(event("message.complete", ["text": "", "status": "interrupted"]))
        #expect(reducer.items.map(\.id).count == 3)
        #expect(reducer.items[0].assistantMessage == AssistantMessage(text: "Partial ans", isStreaming: false))
        #expect(reducer.items[1].toolCall?.status == .cancelled)
        #expect(reducer.items[2].notice == Notice(text: "Stopped.", style: .info))
        #expect(reducer.lastTurnStatus == .interrupted)
    }

    @Test func segmentsInterimTextAndUnstreamedRepliesAllLand() {
        var reducer = TranscriptReducer()
        reducer.apply(event("message.start", ["turn_id": "t1"]))
        reducer.apply(event("message.delta", ["text": "First thought", "segment": 0, "offset": 0]))
        // The seal of a streamed segment replaces its text rather than adding a bubble.
        reducer.apply(event("message.interim", ["text": "First thought.", "already_streamed": true, "segment": 0]))
        #expect(reducer.items.count == 1)
        #expect(reducer.items[0].assistantMessage == AssistantMessage(text: "First thought.", isStreaming: false))

        // Commentary that never streamed arrives whole.
        reducer.apply(event("message.interim", ["text": "Second thought.", "already_streamed": false, "segment": 1]))
        #expect(reducer.items.count == 2)

        // A null chunk is only a boundary.
        reducer.apply(event("message.delta", ["text": "Third", "segment": 2, "offset": 0]))
        reducer.apply(event("message.delta", ["text": nil]))
        #expect(reducer.items[2].assistantMessage?.isStreaming == false)

        // A provider that does not stream sends the reply only in the completion.
        reducer.apply(event("message.complete", ["text": "Final answer.", "status": "complete"]))
        #expect(reducer.items.map { $0.assistantMessage?.text } == ["First thought.", "Second thought.", "Third", "Final answer."])

        // A reused response adds nothing.
        reducer.apply(event("message.start", ["turn_id": "t2"]))
        reducer.apply(event("message.delta", ["text": "Same", "segment": 0, "offset": 0]))
        reducer.apply(event("message.complete", ["text": "Same", "status": "complete", "response_reused": true]))
        #expect(reducer.items.count == 5)
    }

    @Test func statusLinesAreTransientAndErrorsOutsideATurnShow() {
        var reducer = TranscriptReducer()
        let changed5 = reducer.apply(event("thinking.delta", ["text": "pondering..."]))
        #expect(changed5)
        #expect(reducer.statusLine == "pondering...")
        #expect(reducer.items.isEmpty, "the spinner line is not reasoning")
        let changed6 = reducer.apply(event("thinking.delta", ["text": "pondering..."]))
        #expect(changed6 == false)
        reducer.apply(event("status.update", ["kind": "compacting", "text": "Compacting context"]))
        #expect(reducer.statusLine == "Compacting context")
        reducer.apply(event("thinking.delta", ["text": ""]))
        #expect(reducer.statusLine == nil)

        reducer.apply(event("error", ["message": "Could not switch model."]))
        #expect(reducer.items.last?.notice?.style == .error)
        reducer.apply(event("notice", ["message": "Capabilities refreshed."]))
        #expect(reducer.items.last?.notice?.style == .info)
        let changed7 = reducer.apply(event("some.future.event", ["x": 1]))
        #expect(changed7 == false)
    }

    @Test func optimisticMessagesTrackDelivery() {
        var reducer = TranscriptReducer()
        let id = reducer.appendUserMessage("hi")
        #expect(reducer.items[0].userMessage?.delivery == .sending)
        reducer.setDelivery(.sent, forItem: id, rowID: 55)
        #expect(reducer.items[0].userMessage?.delivery == .sent)
        #expect(reducer.items[0].rowID == 55)
        let failed = reducer.appendUserMessage("again")
        reducer.setDelivery(.failed("Not connected."), forItem: failed)
        #expect(reducer.items[1].userMessage?.delivery == .failed("Not connected."))

        reducer.markStreaming()
        reducer.apply(event("tool.start", ["tool_id": "c1", "name": "x"]))
        reducer.endTurn()
        #expect(reducer.isStreaming == false)
        #expect(reducer.items.last?.toolCall?.status == .cancelled)
        #expect(reducer.completedTurns == 1)
    }
}
