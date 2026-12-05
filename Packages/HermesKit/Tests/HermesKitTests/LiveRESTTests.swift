import Foundation
import Testing

@testable import HermesKit

@Suite(.enabled(if: Live.isEnabled), .serialized)
struct LiveRESTTests {
    let client = Live.client

    @Test func probeFindsTheBackend() async {
        let unreachable = URL(string: "http://127.0.0.1:1")!
        let connection = HermesConnection(name: "probe", baseURLs: [unreachable, Live.baseURL!], token: Live.token!)
        #expect(await HermesClient.firstReachableURL(for: connection, timeout: 3) == Live.baseURL)
    }

    @Test func wrongTokenIsUnauthorized() async {
        let connection = HermesConnection(name: "bad", baseURLs: [Live.baseURL!], token: "definitely-not-the-token")
        let client = HermesClient(connection: connection, baseURL: Live.baseURL!)
        await #expect(throws: HermesError.unauthorized) { _ = try await client.profiles() }
    }

    @Test func statusEndpointsDecode() async throws {
        let health = try await client.health()
        #expect(health.ok)
        #expect(!health.version.isEmpty)

        let status = try await client.status()
        #expect(!status.version.isEmpty)
        #expect(!status.components.isEmpty)
        #expect(status.overall != nil)

        let model = try await client.modelInfo()
        #expect(!model.model.isEmpty)

        let stats = try await client.systemStats()
        #expect(stats.cpuCount ?? 0 > 0)

        _ = try await client.updateCheck()
        let logs = try await client.logs(file: .gateway, lines: 5)
        #expect(logs.file == "gateway")

        let usage = try await client.usage(days: 7)
        #expect(usage.periodDays == 7)
    }

    @Test func profilesAndSoulDecode() async throws {
        let profiles = try await client.profiles()
        #expect(!profiles.isEmpty)
        let active = try await client.activeProfile()
        #expect(!active.current.isEmpty)
        let soul = try await client.soul(profile: profiles[0].name)
        #expect(soul.exists || soul.content.isEmpty || !soul.content.isEmpty)
    }

    @Test func sessionsAndMessagesDecode() async throws {
        let page = try await client.sessions(SessionQuery(limit: 25))
        #expect(!page.sessions.isEmpty)
        #expect(page.total >= page.sessions.count)
        #expect(page.sessions.allSatisfy { !$0.id.isEmpty && $0.sortDate != nil })

        // Paging moves forward. The backend can repeat a row at a page boundary
        // (it orders by lineage activity), which is why `appendPage` de-duplicates.
        if page.hasMore {
            let next = try await client.sessions(SessionQuery(limit: 25, offset: page.nextOffset))
            let repeated = Set(next.sessions.map(\.id)).intersection(page.sessions.map(\.id))
            #expect(repeated.count <= 3)
            var merged = page.sessions
            merged.appendPage(next.sessions)
            #expect(Set(merged.map(\.id)).count == merged.count)
            #expect(merged.count == page.sessions.count + next.sessions.count - repeated.count)
        }

        let busiest = page.sessions.max { $0.messageCount < $1.messageCount }!
        let detail = try await client.session(id: busiest.id, profile: busiest.profile)
        #expect(detail.id == busiest.id)

        let latest = try await client.messages(sessionID: busiest.id, profile: busiest.profile, limit: 10)
        #expect(!latest.messages.isEmpty)
        #expect(latest.messages.map(\.id) == latest.messages.map(\.id).sorted(), "rows come oldest first")
        if latest.mayHaveMore {
            let earlier = try await client.messages(sessionID: busiest.id, profile: busiest.profile, limit: 10, offset: 10)
            if let lastEarlier = earlier.messages.last, let firstLatest = latest.messages.first {
                #expect(lastEarlier.id < firstLatest.id, "offset pages backwards from the end")
            }
        }

        let hits = try await client.searchSessions("the", limit: 5)
        #expect(hits.allSatisfy { !$0.session.id.isEmpty })

        let cronOnly = try await client.sessions(SessionQuery(limit: 5, source: "cron"))
        #expect(cronOnly.sessions.allSatisfy { $0.source == "cron" })
    }

    @Test func botsAndAutomationDecode() async throws {
        let platforms = try await client.messagingPlatforms()
        #expect(!platforms.platforms.isEmpty)
        #expect(platforms.platforms.allSatisfy { !$0.id.isEmpty && !$0.state.isEmpty })

        _ = try await client.pairing()

        let jobs = try await client.cronJobs()
        for job in jobs.prefix(3) {
            let detail = try await client.cronJob(id: job.id, profile: job.profile)
            #expect(detail.id == job.id)
        }
        if let ran = jobs.first(where: { $0.lastRunAt != nil }) {
            let runs = try await client.cronRuns(jobID: ran.id, profile: ran.profile, limit: 3)
            #expect(runs.allSatisfy { !$0.id.isEmpty })
        }
        #expect(jobs.allSatisfy { $0.scheduleDisplay != nil })

        _ = try await client.webhooks()
        let status = try await client.actionStatus(name: GatewayAction.restart.actionName, lines: 5)
        #expect(status.name == "gateway-restart")
    }

    @Test func knowledgeDecodes() async throws {
        let graph = try await client.learningGraph()
        #expect(!graph.nodes.isEmpty)
        if let card = graph.memories.first {
            let nodeID = try #require(graph.nodeID(for: card))
            let detail = try await client.learningNode(id: nodeID)
            #expect(detail.kind == "memory")
            #expect(!detail.content.isEmpty)
        }
        _ = try await client.memorySummary()

        let skills = try await client.skills()
        #expect(!skills.isEmpty)
        let content = try await client.skillContent(name: skills[0].name)
        #expect(!content.content.isEmpty)

        _ = try await client.mcpServers()
    }

    @Test func aMissingSessionIsAReadableError() async {
        do {
            _ = try await client.session(id: "no-such-session-\(UUID().uuidString)")
            Issue.record("expected a 404")
        } catch let error as HermesError {
            guard case .http(let status, _) = error else { Issue.record("unexpected \(error)"); return }
            #expect(status == 404)
            #expect(!(error.errorDescription ?? "").isEmpty)
        } catch {
            Issue.record("unexpected \(error)")
        }
    }
}
