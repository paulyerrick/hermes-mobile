import Foundation
import Testing

@testable import HermesKit

@Suite struct GatewayTypesTests {
    @Test func theSocketURLCarriesTheTokenAndKeepsAnyPrefix() {
        let plain = HermesConnection(name: "Mac", baseURLs: [URL(string: "http://100.64.0.1:9119")!], token: "abc_DEF-123")
        #expect(GatewaySocket(connection: plain, baseURL: plain.baseURLs[0]).socketURL.absoluteString
            == "ws://100.64.0.1:9119/api/ws?token=abc_DEF-123")

        let secure = HermesConnection(name: "Mac", baseURLs: [URL(string: "https://mac.example.ts.net/hermes/")!], token: "a+b/c=")
        #expect(GatewaySocket(connection: secure, baseURL: secure.baseURLs[0]).socketURL.absoluteString
            == "wss://mac.example.ts.net/hermes/api/ws?token=a%2Bb/c%3D")
    }

    @Test func theReadyFrameExposesTheSkinAndEpoch() throws {
        let frame = try #require(try Fixture.frames("ws_turn.jsonl").first)
        let event = try #require(GatewayEvent(params: frame["params"]))
        #expect(event.type == "gateway.ready")
        #expect(event.sessionID == nil)
        #expect(event.seq == nil)

        let ready = GatewayReady(payload: event.payload)
        #expect(ready.skinName == "daylight")
        #expect(ready.color("ui_accent") == "#2563EB")
        #expect(ready.color("ui_error") == "#B91C1C")
        #expect(ready.agentName == "Hermes Agent")
        #expect(ready.responseLabel == "☤ Hermes")
        #expect(ready.promptSymbol == "❯")
        #expect(ready.replayEpoch == "epoch-0001")
        #expect(ready.changeEvents)
        #expect(GatewayReady().colors.isEmpty)
    }

    @Test func sessionEventsCarryTheirSequence() throws {
        let events = try Fixture.frames("ws_turn.jsonl").compactMap { GatewayEvent(params: $0["params"]) }
        let session = events.filter { $0.sessionID != nil }
        #expect(session.compactMap(\.seq) == Array(1...session.count), "per-session seq is gapless and ordered")
        #expect(Set(session.compactMap(\.sessionID)) == ["runtime-0001"])
        #expect(events.contains { $0.type == "sessions.changed" && $0.sessionID == nil && $0.seq == nil })
        #expect(GatewayEvent(params: ["payload": [:]]) == nil, "a frame without a type is not an event")
    }

    @Test func stateHelpers() {
        #expect(GatewayState.connected(GatewayReady()).isConnected)
        #expect(GatewayState.reconnecting("x").isConnected == false)
        #expect(GatewayState.idle.ready == nil)
        #expect(GatewayState.failed(.unauthorized) != .failed(.hostRejected))
    }

    @Test func broadcastsReachEverySubscriberAndReplayTheLatestState() async {
        let events = Broadcaster<Int>()
        var first = events.stream().makeAsyncIterator()
        var second = events.stream().makeAsyncIterator()
        events.send(1)
        events.send(2)
        #expect(await first.next() == 1)
        #expect(await first.next() == 2)
        #expect(await second.next() == 1)

        let states = Broadcaster<String>(replaysLatest: true, initial: "idle")
        states.send("connected")
        var late = states.stream().makeAsyncIterator()
        #expect(await late.next() == "connected", "a late subscriber starts from the current state")
        states.send("reconnecting")
        #expect(await late.next() == "reconnecting")
        states.finish()
        #expect(await late.next() == nil)
    }
}
