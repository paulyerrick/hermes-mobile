import Foundation
import Testing

@testable import HermesKit

/// The Bot Mode roster, routines, naming and the editor's payloads.
@Suite struct BotRosterTests {
    static let rosterJSON = #"""
    {"profiles": [
      {"name": "default", "path": "/x/default", "is_default": true, "model": "glm-5.3-flash", "provider": "ollama-cloud",
       "description": "", "display_name": "", "skill_count": 88, "has_avatar": false,
       "last_session": {"id": "s-last", "title": "Groceries", "preview": "Milk and eggs", "last_active": 1790000000, "message_count": 4},
       "worker_session": null, "canonical_session": null, "ui_meta_revisions": {}},
      {"name": "workshop", "is_default": false, "skill_count": 23, "has_avatar": true,
       "last_session": {"id": "s-old", "title": "Release notes", "last_active": 1790000000},
       "worker_session": {"id": "w1", "source": "kanban", "title": "Triage", "last_active": 1790000500},
       "canonical_session": {"id": "root", "resolved_id": "tip", "root_title": "Bot Chat", "title": "Bot Chat",
                             "preview": "Done, PR approved.", "last_active": 1790000400, "message_count": 30, "live_message_count": 28},
       "ui_meta_revisions": {"hermes-bots": 3},
       "ui_meta": {"hermes-bots": {"title": "Code reviewer", "color": "#7c3aed", "chat": "stale-pointer"}}},
      {"name": "legacy", "skill_count": 1}
    ], "bot_mode_protocol": true, "install_id": "abc"}
    """#

    @Test func decodesTheRoster() throws {
        let roster = try HermesJSON.decode(BotRoster.self, from: Self.rosterJSON)
        #expect(roster.profiles.map(\.name) == ["default", "workshop", "legacy"])
        #expect(roster.injectsMessagingProtocol)

        let workshop = try #require(roster.entry(named: "workshop"))
        #expect(workshop.hasAvatar)
        #expect(workshop.botTitle == "Code reviewer")
        #expect(workshop.botColor == "#7c3aed")
        #expect(workshop.botMetaRevision == 3)
        #expect(workshop.canonicalChat?.openID == "tip")
        #expect(workshop.canonicalChat?.liveMessageCount == 28)
        #expect(workshop.activitySession?.id == "root", "the fresher of the Bot Chat and the last visible session")
        #expect(workshop.profile.botTitle == "Code reviewer")

        let main = try #require(roster.entry(named: "default"))
        #expect(main.canonicalChat == nil)
        #expect(main.activitySession?.id == "s-last")
        #expect(main.botMetaRevision == 0, "counters present, key not written yet")
        #expect(roster.entry(named: "legacy")?.botMetaRevision == nil, "an older gateway takes no expected revision")
    }

    @Test func activityFollowsWorkersAndRecentChats() throws {
        let roster = try HermesJSON.decode(BotRoster.self, from: Self.rosterJSON)
        let workshop = try #require(roster.entry(named: "workshop"))
        let worker = Date(timeIntervalSince1970: 1_790_000_500)

        let busy = workshop.activity(now: worker.addingTimeInterval(60))
        #expect(busy.isWorking)
        #expect(busy.isActiveNow == false, "the chat was 160 s ago")
        #expect(busy.lastActiveAt == worker)

        let later = workshop.activity(now: worker.addingTimeInterval(151))
        #expect(later.isWorking == false)

        let chatting = workshop.activity(now: Date(timeIntervalSince1970: 1_790_000_450))
        #expect(chatting.isActiveNow)
    }

    // MARK: Routines

    static func job(_ id: String, _ name: String, profile: String?, paused: Bool = false, next: Double? = nil) -> CronJob {
        CronJob(
            id: id, name: name, enabled: !paused, state: paused ? "paused" : "scheduled",
            nextRunAt: next.map { Date(timeIntervalSince1970: $0) }, profile: profile)
    }

    @Test func routinesBelongByProfileOrTag() {
        let jobs = [
            Self.job("1", "[bot:workshop] Friday release notes", profile: "default", next: 300),
            Self.job("2", "Morning brief", profile: "default", next: 100),
            Self.job("3", "Nightly triage", profile: "workshop", next: 200),
            Self.job("4", "Old one", profile: "workshop", paused: true, next: 50),
            Self.job("5", "Untagged, no profile", profile: nil),
            Self.job("6", "[bot:WORKSHOP] Shouty tag", profile: "family-helper"),
        ]
        #expect(BotRoutines.jobs(for: "workshop", in: jobs).map(\.id) == ["3", "1", "6", "4"])
        #expect(BotRoutines.jobs(for: "default", in: jobs).map(\.id) == ["2", "1", "5"])
        #expect(BotRoutines.jobs(for: "family-helper", in: jobs).map(\.id) == ["6"])
        #expect(BotRoutines.title(of: jobs[0]) == "Friday release notes")
        #expect(BotRoutines.title(of: jobs[1]) == "Morning brief")
        #expect(BotRoutines.title(of: Self.job("7", "[bot:x] ", profile: nil)) == "Untitled routine")
    }

    // MARK: Names

    @Test func profileNamesFollowTheDesktop() {
        #expect(BotProfileName.slug(from: "Code Reviewer") == "code-reviewer")
        #expect(BotProfileName.slug(from: "  Résumé helper! ") == "resume-helper")
        #expect(BotProfileName.slug(from: "小助手") == "u5c0f-u52a9-u624b")
        #expect(BotProfileName.slug(from: "my_bot-2") == "my_bot-2")
        #expect(BotProfileName.slug(from: "!!!") == "")
        let long = BotProfileName.slug(from: String(repeating: "word ", count: 20))
        #expect(long.count <= 64)
        #expect(!long.hasSuffix("-"))
        #expect(BotProfileName.isValid("code-reviewer"))
        #expect(BotProfileName.isValid("-nope") == false)
        #expect(BotProfileName.isValid("") == false)
        #expect(BotProfileName.displayName(name: "default", title: nil) == "Hermes")
        #expect(BotProfileName.displayName(name: "code-reviewer", title: nil) == "Code Reviewer")
        #expect(BotProfileName.displayName(name: "x", title: "Researcher") == "Researcher")
    }

    @Test func aDraftMakesTheDesktopsCreateParams() {
        var draft = BotDraft(name: "Researcher", title: "Market scout", description: "Finds competitors.", cloneFrom: "default")
        let params = draft.createParams
        #expect(params["name"] == "researcher")
        #expect(params["description"] == "Market scout — Finds competitors.")
        #expect(params["clone_from"] == "default")
        #expect(params["share_auth"] == true)
        #expect(params["soul"].stringValue?.hasPrefix("# Market scout\n") == true)
        #expect(params["soul"].stringValue?.contains("profile `researcher`") == true)

        draft.cloneFrom = nil
        draft.title = ""
        #expect(draft.createParams["clone_from"] == .null)
        #expect(draft.createParams["description"] == "Finds competitors.")

        let unicode = BotDraft(name: "小助手")
        #expect(unicode.effectiveTitle == "小助手", "a name that cannot be the profile name is kept as the title")
    }

    // MARK: Editor payloads

    @Test func metaWritesMergeAndCarryTheRevision() {
        let params = BotMeta.configureParams(
            profile: "workshop", current: ["title": "Old", "color": "#111111", "chat": "stale"], revision: 3,
            changes: ["title": "New", "color": .null])
        #expect(params["name"] == "workshop")
        #expect(params["ui_meta"]["hermes-bots"] == ["title": "New"])
        #expect(params["ui_meta_expected_revisions"] == ["hermes-bots": 3])

        let legacy = BotMeta.configureParams(profile: "x", current: .null, revision: nil, changes: ["title": "T"])
        #expect(legacy["ui_meta_expected_revisions"] == .null)
    }

    @Test func configureSendsOnlyTheChangedSections() {
        var change = BotConfiguration()
        #expect(change.isEmpty)
        #expect(change.params(profile: "w") == ["name": "w"])

        change.description = "Reviews code."
        change.model = (provider: "openrouter", model: "anthropic/claude-sonnet-4.5")
        change.disabledSkills = ["web-search"]
        let params = change.params(profile: "w")
        #expect(params["description"] == "Reviews code.")
        #expect(params["model"] == "anthropic/claude-sonnet-4.5")
        #expect(params["provider"] == "openrouter")
        #expect(params["confirm_expensive_model"] == .null)
        #expect(params["disabled_skills"] == ["web-search"])
        #expect(params["enabled_toolsets"] == .null)

        change.confirmsExpensiveModel = true
        #expect(change.params(profile: "w")["confirm_expensive_model"] == true)
    }

    @Test func toolsetPinsClearWhenAllOrNoneAreOn() {
        let all = [BotToolsetSwitch(name: "web", enabled: true), BotToolsetSwitch(name: "terminal", enabled: true)]
        #expect(BotConfiguration.toolsetPin(all).isEmpty)
        let some = [BotToolsetSwitch(name: "web", enabled: true), BotToolsetSwitch(name: "terminal", enabled: false)]
        #expect(BotConfiguration.toolsetPin(some) == ["web"])
        let none = [BotToolsetSwitch(name: "web", enabled: false)]
        #expect(BotConfiguration.toolsetPin(none).isEmpty)
    }

    @Test func configureResultsSayWhatApplied() {
        let confirm = BotConfigureResult(json(#"""
        {"ok": true, "applied": {"description": true}, "confirm_required": true, "confirm_message": "This model is expensive."}
        """#))
        #expect(confirm.confirmRequired)
        #expect(confirm.confirmMessage == "This model is expensive.")
        #expect(confirm.failedSections.isEmpty)

        let conflict = BotConfigureResult(json(#"""
        {"ok": false, "applied": {"ui_meta": false, "ui_meta_conflicts": {"hermes-bots": {"expected": 2, "actual": 3}}, "skills": false}}
        """#))
        #expect(conflict.hasMetaConflict)
        #expect(conflict.failedSections == ["skills", "ui_meta"])
    }

    @Test func metaWriteRetriesOnAConflict() async throws {
        let transport = FakeTransport()
        let reads = Counter()
        transport.on("profiles.list") { _ in
            let revision = reads.increment() == 1 ? 2 : 3
            return ["profiles": [["name": "w", "ui_meta_revisions": ["hermes-bots": .number(Double(revision))], "ui_meta": ["hermes-bots": ["title": "A"]]]]]
        }
        let writes = Counter()
        transport.on("profiles.configure") { _ in
            writes.increment() == 1
                ? ["ok": false, "applied": ["ui_meta": false, "ui_meta_conflicts": ["hermes-bots": ["expected": 2, "actual": 3]]]]
                : ["ok": true, "applied": ["ui_meta": true, "ui_meta_revisions": ["hermes-bots": 4]]]
        }
        let applied = try await BotMeta.write(profile: "w", changes: ["title": "B"], transport: transport)
        #expect(applied)
        let sent = transport.calls(to: "profiles.configure")
        #expect(sent.count == 2)
        #expect(sent.last?["ui_meta_expected_revisions"]["hermes-bots"] == 3)
        #expect(sent.last?["ui_meta"]["hermes-bots"]["title"] == "B")
    }

    @Test func decodesTheModelCatalog() throws {
        let catalog = try HermesJSON.decode(BotModelCatalog.self, from: #"""
        {"providers": [
          {"slug": "openrouter", "name": "OpenRouter", "models": ["a/b", "c/d"], "authenticated": true},
          {"slug": "legacy", "models": [{"id": "old-1"}, {"name": "old-2"}]},
          {"slug": "nous", "name": "Nous", "models": ["hermes-4"], "authenticated": false, "warning": "paste NOUS_API_KEY to activate"},
          {"name": "no slug"}
        ], "model": "a/b", "provider": "openrouter"}
        """#)
        #expect(catalog.providers.map(\.slug) == ["openrouter", "legacy", "nous"])
        #expect(catalog.providers[1].models == ["old-1", "old-2"])
        #expect(catalog.usableFirst.map(\.slug) == ["openrouter", "legacy", "nous"])
        #expect(catalog.providers[2].isSetUp == false)
        #expect(catalog.currentModel == "a/b")
    }

    @Test func decodesADescription() throws {
        let described = try HermesJSON.decode(BotDescription.self, from: #"""
        {"name": "w", "description": "Reviews code", "soul": "# W", "model": {"provider": "openrouter", "default": "a/b"},
         "skills": [{"name": "git", "enabled": true}, {"name": "web-search", "enabled": false}],
         "toolsets": [{"name": "web", "label": "Web", "description": "Search", "tool_count": 3, "enabled": true}],
         "toolsets_pinned": false, "mcp_servers": []}
        """#)
        #expect(described.model == "a/b")
        #expect(described.provider == "openrouter")
        #expect(described.skills.filter(\.enabled).map(\.name) == ["git"])
        #expect(described.toolsets.first?.label == "Web")
    }

    @Test func readsDataURLs() {
        #expect(BotAsset.bytes(fromDataURL: "data:image/png;base64,AAEC") == Data([0, 1, 2]))
        #expect(BotAsset.bytes(fromDataURL: "data:image/png,raw") == nil)
    }
}
