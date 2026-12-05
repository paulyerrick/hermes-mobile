import Foundation
import Testing

@testable import HermesKit

@Suite struct HermesClientTests {
    @Test func everyRequestCarriesTheToken() async throws {
        let backend = StubBackend { _ in (200, #"{"profiles": [{"name": "default", "gateway_running": true}]}"#) }
        let profiles = try await backend.client.profiles()
        #expect(profiles.map(\.name) == ["default"])
        let request = try #require(backend.requests.first)
        #expect(request.method == "GET")
        #expect(request.path == "/api/profiles")
        #expect(request.headers[HermesClient.tokenHeader] == "stub-token")
    }

    @Test func buildsURLsUnderAPathPrefix() {
        let base = URL(string: "https://mac.example.ts.net/hermes/")!
        let url = HermesClient.endpoint(base: base, path: "/api/sessions/abc/messages", query: ["limit": "10", "profile": nil, "q": "a+b c"])
        #expect(url.absoluteString == "https://mac.example.ts.net/hermes/api/sessions/abc/messages?limit=10&q=a%2Bb%20c")
        #expect(HermesClient.segment("my profile/1") == "my%20profile%2F1")
    }

    @Test func sessionQueryBecomesTheRightParameters() async throws {
        let backend = StubBackend { _ in (200, #"{"sessions": [], "total": 0, "limit": 20, "offset": 40}"#) }
        let page = try await backend.client.sessions(
            SessionQuery(limit: 20, offset: 40, archived: .only, minMessages: 0, excludeSources: ["cron", "webhook"]))
        #expect(page.offset == 40)
        #expect(page.hasMore == false)
        let query = try #require(backend.requests.first).query
        #expect(query["limit"] == "20")
        #expect(query["offset"] == "40")
        #expect(query["order"] == "recent")
        #expect(query["archived"] == "only")
        #expect(query["profile"] == "all")
        #expect(query["exclude_sources"] == "cron,webhook")
        #expect(query["source"] == nil)
    }

    @Test func failuresBecomeReadableErrors() async {
        let backend = StubBackend { request in
            switch request.path {
            case "/api/profiles": (401, #"{"detail": "Unauthorized"}"#)
            case "/api/status": (403, #"{"detail": "Forbidden"}"#)
            case "/api/skills": (404, #"{"detail": "Skill 'x' not found."}"#)
            case "/api/webhooks": (409, #"{"detail": {"code": "busy", "message": "A chat is still running."}}"#)
            case "/api/memory": (422, #"{"detail": [{"loc": ["body", "schedule"], "msg": "Field required", "type": "missing"}]}"#)
            case "/api/model/info": (500, "Internal Server Error")
            case "/api/health": (200, "not json")
            default: (504, "")
            }
        }
        let client = backend.client
        await #expect(throws: HermesError.unauthorized) { _ = try await client.profiles() }
        await #expect(throws: HermesError.unauthorized) { _ = try await client.status() }
        await #expect(throws: HermesError.http(status: 404, message: "Skill 'x' not found.")) { _ = try await client.skills() }
        await #expect(throws: HermesError.conflict("A chat is still running.")) { _ = try await client.webhooks() }
        await #expect(throws: HermesError.http(status: 422, message: "schedule: Field required")) { _ = try await client.memorySummary() }
        await #expect(throws: HermesError.http(status: 500, message: "Internal Server Error")) { _ = try await client.modelInfo() }
        await #expect(throws: HermesError.timeout) { _ = try await client.systemStats() }
        do {
            _ = try await client.health()
            Issue.record("expected a decoding error")
        } catch let error as HermesError {
            guard case .decoding = error else { Issue.record("unexpected \(error)"); return }
        } catch {
            Issue.record("unexpected \(error)")
        }
    }

    @Test func aSessionEditEchoesTheCurrentRevision() async throws {
        let backend = StubBackend { request in
            request.path.hasSuffix("/mutation-snapshot")
                ? (200, #"{"session_id": "s1", "exists": true, "runtime_revision": 7, "runtime_generation": 2}"#)
                : (200, #"{"ok": true}"#)
        }
        let result = try await backend.client.updateSession(id: "s1", profile: "work", changes: SessionChanges(title: "Renamed", pinned: true))
        #expect(result.ok)

        let requests = backend.requests
        #expect(requests.map(\.method) == ["GET", "PATCH"])
        #expect(requests[0].query["profile"] == "work")
        let body = requests[1].body
        #expect(requests[1].path == "/api/sessions/s1")
        #expect(body["expected_revision"].intValue == 7)
        #expect(body["title"].stringValue == "Renamed")
        #expect(body["pinned"].boolValue == true)
        #expect(body["profile"].stringValue == "work")
        #expect(body["request_id"].stringValue?.isEmpty == false)
        #expect(body.objectValue?.keys.contains("archived") == false, "untouched fields are not sent")
    }

    @Test func aRevisionConflictIsRetriedOnceWithAFreshRevision() async throws {
        let attempts = Counter()
        let backend = StubBackend { request in
            if request.path.hasSuffix("/mutation-snapshot") {
                let revision = attempts.value == 0 ? 3 : 4
                return (200, #"{"exists": true, "runtime_revision": \#(revision)}"#)
            }
            return attempts.increment() == 1 ? (409, #"{"detail": "revision_conflict"}"#) : (200, #"{"ok": true}"#)
        }
        try await backend.client.updateSession(id: "s1", changes: SessionChanges(archived: true))
        let patches = backend.requests.filter { $0.method == "PATCH" }
        #expect(patches.map { $0.body["expected_revision"].intValue } == [3, 4])
        #expect(patches[0].body["request_id"] != patches[1].body["request_id"], "a retry is a new request")
    }

    @Test func bareRefusalCodesBecomeSentences() async {
        // Renaming onto a title another thread holds comes back as a bare code.
        let backend = StubBackend { request in
            request.path.hasSuffix("/mutation-snapshot") ? (200, #"{"exists": true, "runtime_revision": 1}"#) : (409, #"{"detail": "request_failed"}"#)
        }
        let client = backend.client
        do {
            try await client.updateSession(id: "s1", changes: SessionChanges(title: "Taken"))
            Issue.record("expected a refusal")
        } catch {
            #expect(HermesError.wrap(error) == .conflict("request_failed"))
            #expect(HermesError.wrap(error).errorDescription?.contains("already have that title") == true)
        }
        #expect(HermesError.conflict("session_busy").errorDescription?.contains("middle of a turn") == true)
        #expect(HermesError.http(status: 404, message: "not_found").errorDescription == "That thread no longer exists.")
        #expect(HermesError.http(status: 503, message: "owner_unavailable: starting: locked").errorDescription?.contains("gateway") == true)
        #expect(HermesError.conflict("Job is already running").errorDescription == "Hermes couldn't do that right now: Job is already running")
    }

    @Test func aBusySessionIsNotRetried() async {
        let backend = StubBackend { request in
            request.path.hasSuffix("/mutation-snapshot") ? (200, #"{"exists": true, "runtime_revision": 1}"#) : (409, #"{"detail": "session_busy"}"#)
        }
        let client = backend.client
        await #expect(throws: HermesError.conflict("session_busy")) {
            try await client.updateSession(id: "s1", changes: SessionChanges(archived: true))
        }
        #expect(backend.requests.filter { $0.method == "PATCH" }.count == 1)
    }

    @Test func deleteSendsTheFenceInTheQuery() async throws {
        let backend = StubBackend { request in
            request.method == "GET"
                ? (200, #"{"exists": true, "runtime_revision": 9, "runtime_generation": 2}"#)
                : (200, #"{"ok": true, "already_absent": true}"#)
        }
        let result = try await backend.client.deleteSession(id: "s 1", profile: nil)
        #expect(result.body["already_absent"].boolValue == true)
        let delete = try #require(backend.requests.last)
        #expect(delete.method == "DELETE")
        #expect(delete.path == "/api/sessions/s 1")
        #expect(delete.query["expected_revision"] == "9")
        #expect(delete.query["expected_generation"] == "2", "a delete is refused without the generation")
        #expect(delete.query["request_id"]?.isEmpty == false)
        #expect(delete.query["profile"] == nil)
    }

    @Test func writesUseTheBodiesTheBackendExpects() async throws {
        let backend = StubBackend { request in
            request.path.contains("/cron/jobs") ? (200, #"{"id": "job1", "name": "n", "state": "paused", "enabled": false}"#) : (200, #"{"ok": true}"#)
        }
        let client = backend.client
        try await client.setSoul(profile: "default", content: "Be kind.")
        try await client.setPlatformEnabled(id: "telegram", enabled: false, profile: "work")
        try await client.setSkillEnabled(name: "deploy", enabled: true)
        try await client.setMCPServerEnabled(name: "github", enabled: false)
        try await client.setWebhookEnabled(name: "ci hook", enabled: true)
        try await client.editLearningNode(id: "memory:memory:0:abc", content: "new text")
        try await client.deleteLearningNode(id: "memory:memory:0:abc")
        try await client.approvePairing(platform: "telegram", requestID: "req-1")
        try await client.revokePairing(platform: "telegram", userID: "42")
        _ = try await client.gateway(.stop, profile: "work", interruptLiveSessions: true)
        _ = try await client.gateway(.restart)
        let job = try await client.createCronJob(CronJobDraft(name: "n", prompt: "p", schedule: "0 9 * * 1", paused: true), profile: "work")
        #expect(job.isPaused)
        _ = try await client.pauseCronJob(id: "job1")
        _ = try await client.triggerCronJob(id: "job1", profile: "work")
        _ = try await client.updateCronJob(id: "job1", updates: ["name": "renamed"])

        let seen = backend.requests
        func find(_ method: String, _ path: String) throws -> RecordedRequest {
            try #require(seen.first { $0.method == method && $0.path == path }, "\(method) \(path)")
        }
        #expect(try find("PUT", "/api/profiles/default/soul").body == ["content": "Be kind."])
        let platform = try find("PUT", "/api/messaging/platforms/telegram")
        #expect(platform.body == ["enabled": false, "profile": "work"])
        #expect(try find("PUT", "/api/skills/toggle").body == ["name": "deploy", "enabled": true])
        #expect(try find("PUT", "/api/mcp/servers/github/enabled").body == ["enabled": false])
        #expect(try find("PUT", "/api/webhooks/ci hook/enabled").body == ["enabled": true])
        #expect(try find("PUT", "/api/learning/node").body == ["id": "memory:memory:0:abc", "content": "new text"])
        #expect(try find("DELETE", "/api/learning/node").body == ["id": "memory:memory:0:abc"])
        #expect(try find("POST", "/api/pairing/approve").body == ["platform": "telegram", "request_id": "req-1", "code": ""])
        #expect(try find("POST", "/api/pairing/revoke").body == ["platform": "telegram", "user_id": "42"])
        let stop = try find("POST", "/api/gateway/stop")
        #expect(stop.query == ["profile": "work", "interrupt": "true"])
        #expect(try find("POST", "/api/gateway/restart").query.isEmpty)
        let create = try find("POST", "/api/cron/jobs")
        #expect(create.query["profile"] == "work")
        #expect(create.body["paused"].boolValue == true)
        #expect(try find("POST", "/api/cron/jobs/job1/trigger").query["profile"] == "work")
        #expect(try find("PUT", "/api/cron/jobs/job1").body == ["updates": ["name": "renamed"]])
    }

    @Test func theProbePrefersTheFirstAddressThatAnswers() async {
        let good = StubBackend { _ in (200, #"{"ok": true, "version": "1"}"#) }
        let alsoGood = StubBackend { _ in (200, #"{"ok": true, "version": "1"}"#) }
        let bad = StubBackend { _ in (500, "") }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: configuration)

        var connection = HermesConnection(name: "x", baseURLs: [bad.baseURL, good.baseURL, alsoGood.baseURL], token: "t")
        #expect(await HermesClient.firstReachableURL(for: connection, timeout: 2, urlSession: session) == good.baseURL)
        connection.baseURLs = [alsoGood.baseURL, good.baseURL]
        #expect(await HermesClient.firstReachableURL(for: connection, timeout: 2, urlSession: session) == alsoGood.baseURL)
        connection.baseURLs = [bad.baseURL]
        #expect(await HermesClient.firstReachableURL(for: connection, timeout: 2, urlSession: session) == nil)
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    @discardableResult func increment() -> Int { lock.withLock { count += 1; return count } }
}

@Suite struct ConnectionStoreTests {
    let mac = HermesConnection(name: "Mac Studio", baseURLs: [URL(string: "http://100.64.0.1:9119")!], token: "one")

    @Test func rePairingTheSameMacReplacesItsEntry() {
        var saved = SavedConnections()
        saved.upsert(mac)
        #expect(saved.selected == mac)

        let again = HermesConnection(name: "Mac Studio", baseURLs: [URL(string: "http://192.168.1.5:9119")!, mac.baseURLs[0]], token: "two")
        saved.upsert(again)
        #expect(saved.connections.count == 1)
        #expect(saved.selected?.token == "two")
        #expect(saved.selected?.id == mac.id, "the entry keeps its identity")

        let other = HermesConnection(name: "Laptop", baseURLs: [URL(string: "http://100.64.0.2:9119")!], token: "three")
        saved.upsert(other)
        #expect(saved.connections.count == 2)
        #expect(saved.selected?.name == "Laptop")

        saved.select(id: mac.id)
        #expect(saved.selected?.name == "Mac Studio")
        saved.select(id: UUID())
        #expect(saved.selected?.name == "Mac Studio", "an unknown id changes nothing")

        saved.remove(id: mac.id)
        #expect(saved.selected?.name == "Laptop")
        saved.remove(id: other.id)
        #expect(saved.selected == nil)
    }

    @Test func theInMemoryStoreRoundTrips() throws {
        let store = InMemoryConnectionStore()
        #expect(try store.load().connections.isEmpty)
        let saved = try store.update { $0.upsert(mac) }
        #expect(saved.selected == mac)
        #expect(try store.load() == saved)
    }

    /// Writes one throwaway item to the login keychain, so it only runs on request:
    /// `HERMES_KEYCHAIN_TEST=1 swift test --filter keychain`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HERMES_KEYCHAIN_TEST"] == "1"))
    func theKeychainStoreRoundTrips() throws {
        let store = KeychainConnectionStore(service: "HermesMobile.tests.\(UUID().uuidString)")
        #expect(try store.load() == SavedConnections())
        let saved = try store.update { $0.upsert(mac) }
        #expect(try store.load() == saved)
        try store.update { $0.upsert(HermesConnection(id: mac.id, name: "Renamed", baseURLs: mac.baseURLs, token: "rotated")) }
        #expect(try store.load().selected?.token == "rotated")
        try store.save(SavedConnections())
        #expect(try store.load() == SavedConnections(), "saving nothing removes the item")
    }
}
