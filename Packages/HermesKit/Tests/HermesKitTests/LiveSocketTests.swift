import Foundation
import Testing

@testable import HermesKit

@Suite(.enabled(if: Live.isEnabled), .serialized)
struct LiveSocketTests {
    @Test func connectsListsSessionsAndSurvivesAForcedReconnect() async throws {
        let socket = GatewaySocket(connection: Live.connection, baseURL: Live.baseURL!)
        try await socket.connect()
        let ready = try #require(await socket.currentState.ready)
        #expect(ready.replayEpoch != nil)
        #expect(ready.color("ui_accent")?.hasPrefix("#") == true)
        #expect(ready.agentName != nil)

        // connect() is idempotent.
        try await socket.connect()

        let pong = try await socket.call("gateway.ping")
        #expect(pong["ok"].boolValue == true)

        let list = try await socket.call("session.list", ["limit": 3])
        #expect((list["sessions"].arrayValue ?? []).count <= 3)

        // An unknown method is an RPC error, not a dead socket.
        do {
            _ = try await socket.call("no.such.method")
            Issue.record("expected an RPC error")
        } catch let error as HermesError {
            guard case .rpc(let code, _) = error else { Issue.record("unexpected \(error)"); return }
            #expect(code == -32601)
        }

        // Drop the link; the next call rides the automatic reconnect.
        var states = socket.stateUpdates().makeAsyncIterator()
        #expect(await states.next()?.isConnected == true)
        await socket.reconnect()
        var sawReconnecting = false
        var reconnected = false
        while let state = await states.next() {
            if case .reconnecting = state { sawReconnecting = true }
            if state.isConnected, sawReconnecting { reconnected = true; break }
        }
        #expect(reconnected)
        let again = try await socket.call("gateway.ping")
        #expect(again["ok"].boolValue == true)

        await socket.disconnect()
        #expect(await socket.currentState == .idle)
        await #expect(throws: HermesError.notConnected) { _ = try await socket.call("gateway.ping") }
    }

    @Test func aWrongTokenFailsForGoodInsteadOfRetrying() async {
        let connection = HermesConnection(name: "bad", baseURLs: [Live.baseURL!], token: "definitely-not-the-token")
        let socket = GatewaySocket(connection: connection, baseURL: Live.baseURL!)
        await #expect(throws: HermesError.unauthorized) { try await socket.connect() }
        #expect(await socket.currentState == .failed(.unauthorized))
        await socket.disconnect()
    }

    @Test func anUnreachableBackendKeepsRetrying() async {
        let nowhere = URL(string: "http://127.0.0.1:1")!
        let connection = HermesConnection(name: "nowhere", baseURLs: [nowhere], token: "t")
        let socket = GatewaySocket(connection: connection, baseURL: nowhere)
        do {
            try await socket.connect()
            Issue.record("expected the first attempt to fail")
        } catch let error as HermesError {
            #expect(error.isConnectivity)
        } catch {
            Issue.record("unexpected \(error)")
        }
        if case .reconnecting = await socket.currentState {} else { Issue.record("expected to keep retrying") }
        await socket.disconnect()
    }
}
