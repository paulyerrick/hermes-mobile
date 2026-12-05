import Foundation
import Testing

@testable import HermesKit

/// Every model decodes a sanitized copy of what the real backend returned.
@Suite struct ModelDecodingTests {
    @Test func health() throws {
        let health = try Fixture.decode(Health.self, from: "health")
        #expect(health.ok)
        #expect(health.version == "0.0.0")
        #expect(health.authRequired == false)
    }

    @Test func status() throws {
        let status = try Fixture.decode(SystemStatus.self, from: "status")
        #expect(status.gatewayRunning)
        #expect(status.gatewayState == "running")
        #expect(status.platforms.map(\.id) == ["slack", "telegram", "webhook"])
        #expect(status.platforms.allSatisfy { $0.isConnected })
        #expect(status.platforms[0].updatedAt != nil)
        #expect(status.components.map(\.name) == ["dashboard", "gateway", "platforms", "storage"])
        #expect(status.components.allSatisfy { $0.isOK })
        #expect(status.isHealthy)
        #expect(status.disk?.usedPercent != nil)
        #expect(status.profiles == ["default"])
        #expect(status.gatewayMode == "single")
        #expect(status.gatewayUpdatedAt != nil)
    }

    @Test func profiles() throws {
        struct Envelope: Decodable { let profiles: [BotProfile] }
        let profile = try #require(Fixture.decode(Envelope.self, from: "profiles").profiles.first)
        #expect(profile.name == "default")
        #expect(profile.title == "default", "an empty display name falls back to the profile name")
        #expect(profile.isDefault)
        #expect(profile.gatewayRunning)
        #expect(profile.model == "example-model")
        #expect(profile.description == nil)

        let active = try Fixture.decode(ActiveProfile.self, from: "active_profile")
        #expect(active.current == "default")
        let soul = try Fixture.decode(SoulDocument.self, from: "soul")
        #expect(soul.exists)
        #expect(!soul.content.isEmpty)
    }

    @Test func sessionList() throws {
        let page = try Fixture.decode(SessionPage.self, from: "sessions")
        #expect(page.sessions.count == 4)
        #expect(page.total >= page.sessions.count)
        #expect(page.profileTotals["default"] != nil)
        let first = page.sessions[0]
        #expect(first.source == "gui")
        #expect(first.profile == "default")
        #expect(first.title == "Example title")
        #expect(first.displayTitle == "Example title")
        #expect(first.startedAt != nil)
        #expect(first.lastActive != nil)
        #expect(first.sortDate == first.lastActive)
        #expect(first.isActive)
        #expect(first.archived == false)
        #expect(first.hidden == false, "hidden arrives as 0/1")
        #expect(first.messageCount > 0)
        #expect(Set(page.sessions.map(\.source)).count > 1)
    }

    @Test func sessionDetailToleratesIntegerFlags() throws {
        // The detail sends archived/pinned as 0/1 where the list sends booleans.
        let raw = try Fixture.json("session_detail")
        #expect(raw["archived"].intValue == 0)
        let detail = try Fixture.decode(SessionSummary.self, from: "session_detail")
        #expect(detail.archived == false)
        #expect(detail.pinned == false)
        #expect(detail.source == "gui")
        #expect(detail.runtimeRevision != nil)
    }

    @Test func titlesFallBackSensibly() {
        #expect(SessionSummary(id: "a", title: "  ", preview: "First line\nsecond").displayTitle == "First line")
        #expect(SessionSummary(id: "a", displayName: "Family chat").displayTitle == "Family chat")
        #expect(SessionSummary(id: "a").displayTitle == "Untitled")
    }

    @Test func appendingPagesSkipsRepeatedRows() {
        var rows = [SessionSummary(id: "a"), SessionSummary(id: "b")]
        rows.appendPage([SessionSummary(id: "b"), SessionSummary(id: "c")])
        #expect(rows.map(\.id) == ["a", "b", "c"])
    }

    @Test func searchHits() throws {
        struct Envelope: Decodable { let results: [SessionSearchHit] }
        let hits = try Fixture.decode(Envelope.self, from: "search").results
        #expect(!hits.isEmpty)
        #expect(hits[0].snippet == "Example snippet")
        #expect(hits[0].role == "tool")
        #expect(hits[0].session.id == hits[0].id)
        #expect(hits[0].session.startedAt != nil)
    }

    @Test func messages() throws {
        let page = try Fixture.decode(MessagePage.self, from: "messages")
        #expect(page.messages.count == 15)
        #expect(page.returned == 15)
        #expect(page.order == "latest")
        #expect(page.mayHaveMore == false)
        #expect(page.messages.map(\.id) == Array(1001...1015))
        #expect(page.messages[0].role == "user")
        #expect(page.messages[0].timestamp != nil)

        let assistant = page.messages[1]
        #expect(assistant.role == "assistant")
        #expect(assistant.reasoning != nil)
        #expect(assistant.finishReason == "tool_calls")
        let call = try #require(assistant.toolCalls.first)
        #expect(call.arguments.contains("query"))
        let label = try #require(assistant.toolCallLabels[call.id]?.first)
        #expect(label.kind == "tool")
        #expect(!label.emoji.isEmpty)

        let tool = page.messages[2]
        #expect(tool.role == "tool")
        #expect(tool.toolCallID == call.id)
    }

    @Test func multiPartContentFlattensToText() throws {
        let message = try JSONDecoder().decode(StoredMessage.self, from: Data(#"""
            {"id": 7, "role": "user", "content": [{"type": "text", "text": "look at this"}, {"type": "image_url", "image_url": {"url": "x"}}]}
            """#.utf8))
        #expect(message.content == "look at this\n[image]")
    }

    @Test func platforms() throws {
        let list = try Fixture.decode(MessagingPlatformList.self, from: "platforms")
        #expect(list.platforms.map(\.id) == ["telegram", "slack", "discord", "webhook"])
        #expect(list.signature != nil)
        let telegram = list.platforms[0]
        #expect(telegram.isConnected)
        #expect(telegram.name == "Telegram")
        #expect(!telegram.settings.isEmpty)
        #expect(telegram.settings[0].key == "TELEGRAM_SETTING_1")
        #expect(list.platforms.contains { $0.state == "disabled" })
        #expect(list.active.count <= list.platforms.count)
        #expect(list.available.count == 1)
    }

    @Test func pairing() throws {
        let pairing = try Fixture.decode(PairingList.self, from: "pairing")
        #expect(pairing.pending.count == 2)
        #expect(pairing.pending[0].requestID == "req-0001")
        #expect(pairing.pending[0].userName == "Example User")
        #expect(pairing.pending[1].userName == nil)
        #expect(Set(pairing.pending.map(\.id)).count == 2)
        #expect(pairing.approved[0].approvedAt != nil)
    }

    @Test func cronJobs() throws {
        let jobs = try Fixture.decode(LossyArray<CronJob>.self, from: "cron").values
        #expect(jobs.count == 4)
        let job = jobs[0]
        #expect(job.scheduleExpression == "0 9 * * 1")
        #expect(job.scheduleDisplay == "0 9 * * 1")
        #expect(job.scheduleKind == "cron")
        #expect(job.state == "scheduled")
        #expect(job.isPaused == false)
        #expect(job.createdAt != nil, "microsecond ISO timestamps parse")
        #expect(job.nextRunAt != nil, "whole-second ISO timestamps parse")
        #expect(job.lastRunAt != nil)
        #expect(job.lastStatus == "ok")
        #expect(job.lastRunFailed == false)
        #expect(job.profile == "default")
        #expect(jobs.contains { $0.isPaused })
        #expect(jobs.contains { $0.lastRunFailed })

        let detail = try Fixture.decode(CronJob.self, from: "cron_detail")
        #expect(!detail.id.isEmpty)

        struct Runs: Decodable { let runs: [SessionSummary] }
        let runs = try Fixture.decode(Runs.self, from: "cron_runs").runs
        #expect(!runs.isEmpty)
        #expect(runs.allSatisfy { $0.source == "cron" })
    }

    @Test func aDraftEncodesOnlyWhatWasSet() throws {
        let draft = CronJobDraft(name: "Weekly review", prompt: "Summarize my week", schedule: "0 9 * * 1", paused: true)
        let body = try JSONValue(encoding: draft)
        #expect(body["schedule"].stringValue == "0 9 * * 1")
        #expect(body["paused"].boolValue == true)
        #expect(body["deliver"].stringValue == "local")
        #expect(body.objectValue?.keys.contains("repeat") == false)
        #expect(body.objectValue?.keys.contains("timezone") == false)
    }

    @Test func webhooks() throws {
        let list = try Fixture.decode(WebhookList.self, from: "webhooks")
        #expect(list.enabled)
        let hook = try #require(list.subscriptions.first)
        #expect(hook.enabled)
        #expect(hook.secretSet)
        #expect(hook.createdAt != nil)
        #expect(hook.prompt == nil, "an empty prompt reads as none")
    }

    @Test func learningGraph() throws {
        let graph = try Fixture.decode(LearningGraph.self, from: "learning")
        #expect(graph.nodes.count == 10)
        #expect(graph.edges.count == 2)
        #expect(graph.memories.count == 4)
        #expect(graph.userFacts.count == 1)
        #expect(graph.notes.count == 3)
        #expect(graph.nodes.filter(\.isMemory).count == 4)
        for card in graph.memories {
            let nodeID = try #require(graph.nodeID(for: card))
            #expect(nodeID.hasPrefix("memory:\(card.source):"))
            #expect(nodeID.hasSuffix(card.fingerprint))
        }
        #expect(graph.memories[0].timestamp != nil)
        #expect(graph.stats["nodes"].intValue != nil)

        let memory = try Fixture.decode(LearningNodeDetail.self, from: "learning_node_memory")
        #expect(memory.kind == "memory")
        let skill = try Fixture.decode(LearningNodeDetail.self, from: "learning_node_skill")
        #expect(skill.kind == "skill")
    }

    @Test func memoryAndSkills() throws {
        let memory = try Fixture.decode(MemorySummary.self, from: "memory")
        #expect(memory.activeProvider.isEmpty, "empty means the built-in files")
        #expect(!memory.providers.isEmpty)
        #expect(memory.memoryBytes > 0)

        let skills = try Fixture.decode(LossyArray<Skill>.self, from: "skills").values
        #expect(skills.count == 4)
        #expect(Set(skills.map(\.name)).count == 4)
        #expect(skills.contains { $0.wasLearned })
        #expect(Set(skills.compactMap(\.provenance)) == ["agent", "bundled", "hub"])

        let content = try Fixture.decode(SkillContent.self, from: "skill_content")
        #expect(!content.content.isEmpty)
    }

    @Test func mcpServers() throws {
        struct Envelope: Decodable { let servers: [MCPServer] }
        let servers = try Fixture.decode(Envelope.self, from: "mcp").servers
        #expect(servers.count == 4)
        #expect(Set(servers.compactMap(\.transport)) == ["http", "stdio"])
        let stdio = try #require(servers.first { $0.transport == "stdio" })
        #expect(stdio.endpoint.hasPrefix("Example command"))
        let http = try #require(servers.first { $0.transport == "http" })
        #expect(http.endpoint.hasPrefix("https://"))
    }

    @Test func systemEndpoints() throws {
        let model = try Fixture.decode(ModelInfo.self, from: "model_info")
        #expect(model.model == "example-model")
        #expect(model.effectiveContextLength != nil)

        let update = try Fixture.decode(UpdateCheck.self, from: "update")
        #expect(update.installMethod == "git")

        let stats = try Fixture.decode(SystemStats.self, from: "sysstats")
        #expect(stats.cpuCount != nil)
        #expect(stats.loadAverage.count == 3)
        #expect(stats.memoryTotalBytes != nil)

        let logs = try Fixture.decode(LogTail.self, from: "logs")
        #expect(!logs.lines.isEmpty)

        let usage = try Fixture.decode(UsageReport.self, from: "usage")
        #expect(!usage.daily.isEmpty)
        #expect(usage.daily[0].date != nil)
        #expect(usage.totals.apiCalls > 0)
        #expect(!usage.byModel.isEmpty)
        #expect(!usage.topSkills.isEmpty)
        #expect(!usage.tools.isEmpty)

        let snapshot = try Fixture.decode(MutationSnapshot.self, from: "snapshot")
        #expect(snapshot.exists)
    }

    @Test func oneBadRowDoesNotSinkTheList() throws {
        let page = try JSONDecoder().decode(SessionPage.self, from: Data(#"""
            {"sessions": [{"id": "good", "source": "gui"}, {"source": "no id"}, 7, {"id": "also-good"}], "total": 3}
            """#.utf8))
        #expect(page.sessions.map(\.id) == ["good", "also-good"])
    }
}

@Suite struct LenientDecodingTests {
    @Test func datesInEveryWireFormat() throws {
        let reference = try #require(HermesDate.parse("2026-11-30T16:33:00Z"))
        #expect(HermesDate.parse("2026-11-30T09:33:00-07:00") == reference)
        #expect(HermesDate.parse("2026-11-30T16:33:00+00:00") == reference)
        #expect(HermesDate.parse("2026-11-30T16:33:00") == reference, "no zone reads as UTC")
        #expect(HermesDate.parse("2026-11-30 16:33:00") == reference)

        let micro = try #require(HermesDate.parse("2026-11-30T09:33:00.250000-07:00"))
        #expect(abs(micro.timeIntervalSince(reference) - 0.25) < 0.001)

        #expect(HermesDate.parse(.number(1_796_056_901.67))?.timeIntervalSince1970 == 1_796_056_901.67)
        #expect(HermesDate.parse(.number(1_796_056_901_000))?.timeIntervalSince1970 == 1_796_056_901, "milliseconds")
        #expect(HermesDate.parse("2026-11-30") != nil)
        #expect(HermesDate.parse("") == nil)
        #expect(HermesDate.parse("soon") == nil)
        #expect(HermesDate.parse(.null) == nil)
        #expect(HermesDate.parse(.number(0)) == nil)
    }

    @Test func flagsArriveAsBoolsIntsOrStrings() throws {
        struct Probe: Decodable {
            let a: Bool?, b: Bool?, c: Bool?, d: Bool?, count: Int?, name: String?
            init(from decoder: any Decoder) throws {
                let f = Fields(decoder)
                a = f.bool("a"); b = f.bool("b"); c = f.bool("c"); d = f.bool("d")
                count = f.int("count"); name = f.string("name")
            }
        }
        let probe = try JSONDecoder().decode(Probe.self, from: Data(#"{"a": true, "b": 1, "c": 0, "d": "true", "count": "12", "name": 42}"#.utf8))
        #expect(probe.a == true)
        #expect(probe.b == true)
        #expect(probe.c == false)
        #expect(probe.d == true)
        #expect(probe.count == 12)
        #expect(probe.name == "42")
    }

    @Test func wholeNumbersEncodeAsIntegers() throws {
        let data = try JSONEncoder().encode(JSONValue.object(["limit": 3, "ratio": 0.5]))
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains(#""limit":3"#))
        #expect(!text.contains("3.0"))
        #expect(text.contains(#""ratio":0.5"#))
    }

    @Test func errorsReadLikeSentences() {
        for error in [
            HermesError.unauthorized, .unreachable(""), .unreachable("timed out"), .http(status: 500, message: ""),
            .http(status: 404, message: "No such job"), .decoding("x"), .rpc(code: 1, message: "busy"), .notConnected,
            .timeout, .conflict(""), .conflict("session_busy"), .cancelled, .hostRejected,
        ] {
            let text = error.errorDescription ?? ""
            #expect(text.count > 8, "\(error)")
            #expect(text.hasSuffix(".") || text.hasSuffix(")") || text.contains(": "), "\(text)")
        }
        #expect(HermesError.unauthorized.needsRepairing)
        #expect(HermesError.hostRejected.needsRepairing)
        #expect(!HermesError.timeout.needsRepairing)
        #expect(HermesError.timeout.isConnectivity)
        #expect(HermesError.wrap(URLError(.timedOut)) == .timeout)
        #expect(HermesError.wrap(CancellationError()) == .cancelled)
        #expect(HermesError.wrap(HermesError.unauthorized) == .unauthorized)
        #expect(HermesError.wrap(URLError(.cannotConnectToHost)).isConnectivity)
    }
}
