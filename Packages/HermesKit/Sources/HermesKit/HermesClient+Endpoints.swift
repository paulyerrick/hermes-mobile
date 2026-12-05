import Foundation

// Typed endpoints. `profile` is always optional: nil means the profile the
// backend itself is serving (the default one on a normal install).

// MARK: - Status

extension HermesClient {
    /// `GET /api/health`. Needs no token; use it to check reachability.
    public func health() async throws -> Health {
        try await get("/api/health")
    }

    /// `GET /api/status`: gateway, platforms, component health, disk and memory.
    public func status(profile: String? = nil) async throws -> SystemStatus {
        try await get("/api/status", query: ["profile": profile])
    }

    /// `GET /api/model/info`: the model new chats run on.
    public func modelInfo(profile: String? = nil) async throws -> ModelInfo {
        try await get("/api/model/info", query: ["profile": profile])
    }

    /// `GET /api/hermes/update/check`. `force` skips the backend's cache and asks upstream.
    public func updateCheck(force: Bool = false) async throws -> UpdateCheck {
        try await get("/api/hermes/update/check", query: ["force": force ? "true" : nil])
    }

    /// `GET /api/system/stats`: the host machine's CPU, memory, disk and uptime.
    public func systemStats() async throws -> SystemStats {
        try await get("/api/system/stats")
    }

    /// `GET /api/logs`: the tail of one log file (at most 500 lines).
    public func logs(
        file: LogFile = .agent, lines: Int = 200, level: String? = nil, search: String? = nil, profile: String? = nil
    ) async throws -> LogTail {
        try await get("/api/logs", query: [
            "file": file.rawValue, "lines": String(lines), "level": level, "search": search?.nonEmpty, "profile": profile,
        ])
    }

    /// `GET /api/analytics/usage`: tokens, cost, skills and tools over the last `days` (1–365).
    public func usage(days: Int = 7, profile: String? = nil) async throws -> UsageReport {
        try await get("/api/analytics/usage", query: ["days": String(days), "profile": profile])
    }
}

// MARK: - Profiles (bots)

extension HermesClient {
    /// `GET /api/profiles`: every bot on this install with its model and gateway state.
    public func profiles() async throws -> [BotProfile] {
        struct Envelope: Decodable {
            let profiles: [BotProfile]
            init(from decoder: any Decoder) throws { profiles = Fields(decoder).array("profiles") }
        }
        return try await get("/api/profiles", as: Envelope.self).profiles
    }

    /// `GET /api/profiles/active`.
    public func activeProfile() async throws -> ActiveProfile {
        try await get("/api/profiles/active")
    }

    /// `GET /api/profiles/{name}/soul`: the bot's persona document.
    public func soul(profile: String) async throws -> SoulDocument {
        try await get("/api/profiles/\(Self.segment(profile))/soul")
    }

    /// `PUT /api/profiles/{name}/soul`: replaces the bot's persona document.
    @discardableResult
    public func setSoul(profile: String, content: String) async throws -> Acknowledgement {
        try await put("/api/profiles/\(Self.segment(profile))/soul", body: ["content": JSONValue.string(content)])
    }

    /// `PUT /api/profiles/{name}/description`.
    @discardableResult
    public func setProfileDescription(profile: String, description: String) async throws -> Acknowledgement {
        try await put("/api/profiles/\(Self.segment(profile))/description", body: ["description": JSONValue.string(description)])
    }

    /// `PUT /api/profiles/{name}/model`: switches the model the bot runs on.
    @discardableResult
    public func setProfileModel(profile: String, provider: String, model: String) async throws -> Acknowledgement {
        try await put(
            "/api/profiles/\(Self.segment(profile))/model",
            body: ["provider": JSONValue.string(provider), "model": JSONValue.string(model)])
    }
}

// MARK: - Sessions (threads)

extension HermesClient {
    /// `GET /api/profiles/sessions`: one page of threads across every profile (or the one in the query).
    public func sessions(_ query: SessionQuery = SessionQuery()) async throws -> SessionPage {
        try await get("/api/profiles/sessions", query: query.queryItems)
    }

    /// `GET /api/sessions/search`: full-text search over message content, one hit per thread.
    public func searchSessions(_ text: String, limit: Int = 30, profile: String? = nil, source: String? = nil) async throws -> [SessionSearchHit] {
        struct Envelope: Decodable {
            let results: [SessionSearchHit]
            init(from decoder: any Decoder) throws { results = Fields(decoder).array("results") }
        }
        return try await get(
            "/api/sessions/search", query: ["q": text, "limit": String(limit), "profile": profile, "source": source],
            as: Envelope.self
        ).results
    }

    /// `GET /api/sessions/{id}`: one thread's full row.
    public func session(id: String, profile: String? = nil) async throws -> SessionSummary {
        try await get("/api/sessions/\(Self.segment(id))", query: ["profile": profile])
    }

    /// `GET /api/sessions/{id}/messages`: a page of the stored transcript, oldest row first.
    ///
    /// With `.latest`, `offset` skips that many rows from the end, so paging
    /// backwards is `offset += limit`. The backend caps `limit` at 500.
    public func messages(
        sessionID: String, profile: String? = nil, limit: Int = 100, offset: Int = 0, order: MessageOrder = .latest,
        includeCompacted: Bool = true
    ) async throws -> MessagePage {
        try await get("/api/sessions/\(Self.segment(sessionID))/messages", query: [
            "profile": profile,
            "limit": String(limit),
            "offset": String(offset),
            "order": order.rawValue,
            "include_compacted": includeCompacted ? "true" : "false",
            "inline_images": "false",
        ])
    }

    /// `PATCH /api/sessions/{id}`: rename, archive, pin, hide or mark unread.
    ///
    /// Session edits are fenced: each one echoes the thread's current revision.
    /// This reads the revision first and, if another writer got in between,
    /// reads it again and retries once.
    @discardableResult
    public func updateSession(id: String, profile: String? = nil, changes: SessionChanges) async throws -> Acknowledgement {
        guard !changes.isEmpty else { throw HermesError.http(status: 400, message: "Nothing to change.") }
        return try await fencedMutation(sessionID: id, profile: profile) { snapshot in
            var body = changes.json
            body["request_id"] = .string(UUID().uuidString.lowercased())
            body["expected_revision"] = .number(Double(snapshot.runtimeRevision))
            if let profile { body["profile"] = .string(profile) }
            return try await self.patch("/api/sessions/\(Self.segment(id))", body: JSONValue.object(body))
        }
    }

    /// `DELETE /api/sessions/{id}`: deletes the thread and its transcript. A thread
    /// that is already gone counts as success. A thread with a turn running is
    /// refused with `.conflict`.
    @discardableResult
    public func deleteSession(id: String, profile: String? = nil) async throws -> Acknowledgement {
        try await fencedMutation(sessionID: id, profile: profile) { snapshot in
            // Unlike the sidebar edits, a delete must also echo the execution generation.
            try await self.delete("/api/sessions/\(Self.segment(id))", query: [
                "profile": profile,
                "request_id": UUID().uuidString.lowercased(),
                "expected_revision": String(snapshot.runtimeRevision),
                "expected_generation": snapshot.runtimeGeneration.map(String.init),
            ])
        }
    }

    private func fencedMutation(
        sessionID: String, profile: String?, _ attempt: (MutationSnapshot) async throws -> Acknowledgement
    ) async throws -> Acknowledgement {
        func snapshot() async throws -> MutationSnapshot {
            try await get("/api/sessions/\(Self.segment(sessionID))/mutation-snapshot", query: ["profile": profile])
        }
        do {
            return try await attempt(try await snapshot())
        } catch HermesError.conflict(let reason) where Self.isRevisionConflict(reason) {
            return try await attempt(try await snapshot())
        }
    }

    /// A 409 that a fresh revision can fix, as opposed to `session_busy` and friends.
    static func isRevisionConflict(_ reason: String) -> Bool {
        let reason = reason.lowercased()
        return reason.contains("revision") || reason.contains("generation") || reason.contains("stale") || reason.contains("conflict")
    }
}

// MARK: - Gateway and messaging platforms

extension HermesClient {
    /// `POST /api/gateway/{start|stop|restart}`: runs the real `hermes gateway …` in the background.
    ///
    /// Follow progress with `actionStatus(name:)` using the receipt's name.
    /// `interruptLiveSessions` only applies to `.stop`: without it the backend
    /// refuses (409) while a chat is mid-turn. A restart always interrupts.
    public func gateway(_ action: GatewayAction, profile: String? = nil, interruptLiveSessions: Bool = false) async throws -> ActionReceipt {
        try await post("/api/gateway/\(action.rawValue)", query: [
            "profile": profile,
            "interrupt": action == .stop && interruptLiveSessions ? "true" : nil,
        ])
    }

    /// `GET /api/actions/{name}/status`: whether a spawned action is still running, and its log tail.
    public func actionStatus(name: String, lines: Int = 100) async throws -> ActionStatus {
        try await get("/api/actions/\(Self.segment(name))/status", query: ["lines": String(lines)])
    }

    /// `GET /api/messaging/platforms`: every messaging channel and its state for one profile.
    public func messagingPlatforms(profile: String? = nil) async throws -> MessagingPlatformList {
        try await get("/api/messaging/platforms", query: ["profile": profile])
    }

    /// `PUT /api/messaging/platforms/{id}`: switches a channel on or off.
    @discardableResult
    public func setPlatformEnabled(id: String, enabled: Bool, profile: String? = nil) async throws -> Acknowledgement {
        var body: [String: JSONValue] = ["enabled": .bool(enabled)]
        if let profile { body["profile"] = .string(profile) }
        return try await put("/api/messaging/platforms/\(Self.segment(id))", query: ["profile": profile], body: JSONValue.object(body))
    }

    /// `GET /api/pairing`: who is approved to message the bots and who is waiting.
    public func pairing(profile: String? = nil) async throws -> PairingList {
        try await get("/api/pairing", query: ["profile": profile])
    }

    /// `POST /api/pairing/approve`: lets a waiting user in.
    @discardableResult
    public func approvePairing(_ request: PairingRequest, profile: String? = nil) async throws -> Acknowledgement {
        try await approvePairing(platform: request.platform, requestID: request.requestID, profile: profile)
    }

    /// `POST /api/pairing/approve` by request id, or by the one-time code the user read out.
    @discardableResult
    public func approvePairing(platform: String, requestID: String = "", code: String = "", profile: String? = nil) async throws -> Acknowledgement {
        var body: [String: JSONValue] = ["platform": .string(platform), "request_id": .string(requestID), "code": .string(code)]
        if let profile { body["profile"] = .string(profile) }
        return try await post("/api/pairing/approve", body: JSONValue.object(body))
    }

    /// `POST /api/pairing/revoke`: removes an approved user.
    @discardableResult
    public func revokePairing(platform: String, userID: String, profile: String? = nil) async throws -> Acknowledgement {
        var body: [String: JSONValue] = ["platform": .string(platform), "user_id": .string(userID)]
        if let profile { body["profile"] = .string(profile) }
        return try await post("/api/pairing/revoke", body: JSONValue.object(body))
    }
}

// MARK: - Cron and webhooks

extension HermesClient {
    /// `GET /api/cron/jobs`: scheduled jobs across every profile (or just one).
    public func cronJobs(profile: String? = nil) async throws -> [CronJob] {
        try await get("/api/cron/jobs", query: ["profile": profile ?? "all"], as: LossyArray<CronJob>.self).values
    }

    /// `GET /api/cron/jobs/{id}`.
    public func cronJob(id: String, profile: String? = nil) async throws -> CronJob {
        try await get("/api/cron/jobs/\(Self.segment(id))", query: ["profile": profile])
    }

    /// `GET /api/cron/jobs/{id}/runs`: the job's past runs, newest first. Each run is a thread.
    public func cronRuns(jobID: String, profile: String? = nil, limit: Int = 20) async throws -> [SessionSummary] {
        struct Envelope: Decodable {
            let runs: [SessionSummary]
            init(from decoder: any Decoder) throws { runs = Fields(decoder).array("runs") }
        }
        return try await get(
            "/api/cron/jobs/\(Self.segment(jobID))/runs", query: ["profile": profile, "limit": String(limit)], as: Envelope.self
        ).runs
    }

    /// `POST /api/cron/jobs`: creates a job in `profile` and returns it.
    public func createCronJob(_ draft: CronJobDraft, profile: String? = nil) async throws -> CronJob {
        try await post("/api/cron/jobs", query: ["profile": profile], body: draft)
    }

    /// `PUT /api/cron/jobs/{id}`: changes fields of a job (`name`, `prompt`, `schedule`, `deliver`, …).
    public func updateCronJob(id: String, profile: String? = nil, updates: [String: JSONValue]) async throws -> CronJob {
        try await put(
            "/api/cron/jobs/\(Self.segment(id))", query: ["profile": profile], body: JSONValue.object(["updates": .object(updates)]))
    }

    /// `POST /api/cron/jobs/{id}/pause`.
    public func pauseCronJob(id: String, profile: String? = nil) async throws -> CronJob {
        try await post("/api/cron/jobs/\(Self.segment(id))/pause", query: ["profile": profile])
    }

    /// `POST /api/cron/jobs/{id}/resume`.
    public func resumeCronJob(id: String, profile: String? = nil) async throws -> CronJob {
        try await post("/api/cron/jobs/\(Self.segment(id))/resume", query: ["profile": profile])
    }

    /// `POST /api/cron/jobs/{id}/trigger`: runs the job now. Throws `.conflict` if it is already running.
    public func triggerCronJob(id: String, profile: String? = nil) async throws -> CronJob {
        try await post("/api/cron/jobs/\(Self.segment(id))/trigger", query: ["profile": profile])
    }

    /// `DELETE /api/cron/jobs/{id}`.
    @discardableResult
    public func deleteCronJob(id: String, profile: String? = nil) async throws -> Acknowledgement {
        try await delete("/api/cron/jobs/\(Self.segment(id))", query: ["profile": profile])
    }

    /// `GET /api/webhooks`: inbound webhook triggers.
    public func webhooks(profile: String? = nil) async throws -> WebhookList {
        try await get("/api/webhooks", query: ["profile": profile])
    }

    /// `PUT /api/webhooks/{name}/enabled`. A disabled webhook stays on disk but its calls are refused.
    @discardableResult
    public func setWebhookEnabled(name: String, enabled: Bool, profile: String? = nil) async throws -> Acknowledgement {
        try await put(
            "/api/webhooks/\(Self.segment(name))/enabled", query: ["profile": profile], body: ["enabled": JSONValue.bool(enabled)])
    }
}

// MARK: - What Hermes knows: memories, skills, MCP servers

extension HermesClient {
    /// `GET /api/learning/graph`: skills and memories, with the full text of each memory entry.
    public func learningGraph(profile: String? = nil) async throws -> LearningGraph {
        try await get("/api/learning/graph", query: ["profile": profile])
    }

    /// `GET /api/learning/node`: the full, editable text of one skill or memory entry.
    public func learningNode(id: String, profile: String? = nil) async throws -> LearningNodeDetail {
        try await get("/api/learning/node", query: ["id": id, "profile": profile])
    }

    /// `PUT /api/learning/node`: rewrites a memory entry or a skill's SKILL.md.
    @discardableResult
    public func editLearningNode(id: String, content: String, profile: String? = nil) async throws -> Acknowledgement {
        var body: [String: JSONValue] = ["id": .string(id), "content": .string(content)]
        if let profile { body["profile"] = .string(profile) }
        return try await put("/api/learning/node", query: ["profile": profile], body: JSONValue.object(body))
    }

    /// `DELETE /api/learning/node`: removes a memory entry, or archives a skill (restorable).
    @discardableResult
    public func deleteLearningNode(id: String, profile: String? = nil) async throws -> Acknowledgement {
        var body: [String: JSONValue] = ["id": .string(id)]
        if let profile { body["profile"] = .string(profile) }
        return try await delete("/api/learning/node", query: ["profile": profile], body: JSONValue.object(body))
    }

    /// `GET /api/memory`: the active memory provider and the size of the built-in files.
    public func memorySummary(profile: String? = nil) async throws -> MemorySummary {
        try await get("/api/memory", query: ["profile": profile])
    }

    /// `GET /api/skills`.
    public func skills(profile: String? = nil) async throws -> [Skill] {
        try await get("/api/skills", query: ["profile": profile], as: LossyArray<Skill>.self).values
    }

    /// `PUT /api/skills/toggle`: enables or disables a skill.
    @discardableResult
    public func setSkillEnabled(name: String, enabled: Bool, profile: String? = nil) async throws -> Acknowledgement {
        var body: [String: JSONValue] = ["name": .string(name), "enabled": .bool(enabled)]
        if let profile { body["profile"] = .string(profile) }
        return try await put("/api/skills/toggle", query: ["profile": profile], body: JSONValue.object(body))
    }

    /// `GET /api/skills/content`: a skill's SKILL.md.
    public func skillContent(name: String, profile: String? = nil) async throws -> SkillContent {
        try await get("/api/skills/content", query: ["name": name, "profile": profile])
    }

    /// `GET /api/mcp/servers`.
    public func mcpServers(profile: String? = nil) async throws -> [MCPServer] {
        struct Envelope: Decodable {
            let servers: [MCPServer]
            init(from decoder: any Decoder) throws { servers = Fields(decoder).array("servers") }
        }
        return try await get("/api/mcp/servers", query: ["profile": profile], as: Envelope.self).servers
    }

    /// `PUT /api/mcp/servers/{name}/enabled`. Takes effect on the next session or gateway start.
    @discardableResult
    public func setMCPServerEnabled(name: String, enabled: Bool, profile: String? = nil) async throws -> Acknowledgement {
        var body: [String: JSONValue] = ["enabled": .bool(enabled)]
        if let profile { body["profile"] = .string(profile) }
        return try await put("/api/mcp/servers/\(Self.segment(name))/enabled", query: ["profile": profile], body: JSONValue.object(body))
    }
}
