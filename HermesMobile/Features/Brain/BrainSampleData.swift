#if DEBUG
import Foundation
import HermesKit

/// Made-up data for previews and the `sample/…` debug routes.
nonisolated enum BrainSampleSet: String, Sendable {
    /// A lived-in install: facts, notes, skills of every origin, four connections.
    case full
    /// A fresh install: nothing remembered, no skills, no connections.
    case empty
    /// `full`, but every change is refused after a pause, to show the rollback.
    case failing
    /// `full`, but only the first load works; every refresh after it fails.
    case flaky
    /// Nothing loads at all.
    case unreachable
    /// A well-run agent on a good day, for pictures that are shown to other people.
    /// Its data is in `BrainShowcaseData`; changes work, and stay in memory.
    case showcase
}

nonisolated extension BrainSource {
    /// A source that never touches the network. Changes are kept in memory, so
    /// a forgotten memory stays forgotten until the next launch.
    static func sample(_ set: BrainSampleSet = .full) -> BrainSource {
        let store = BrainSampleStore(set)
        return BrainSource(
            graph: { try await store.loadGraph() },
            skills: { try await store.loadSkills() },
            servers: { try await store.loadServers() },
            memorySummary: {
                try set == .showcase
                    ? HermesJSON.decode(MemorySummary.self, from: BrainShowcaseData.memorySummaryJSON)
                    : BrainSampleData.memorySummary(empty: set == .empty)
            },
            memoryText: { try await store.text(of: $0) },
            skillFile: { try set == .showcase ? BrainShowcaseData.skillFile(named: $0) : BrainSampleData.skillFile(named: $0) },
            editMemory: { try await store.edit($0, $1) },
            forgetMemory: { try await store.forget($0) },
            setSkillEnabled: { try await store.setSkill($0, $1) },
            setServerEnabled: { try await store.setServer($0, $1) },
            isSample: true,
            agentName: set == .showcase ? BrainShowcaseData.agentName : nil
        )
    }
}

/// The sample "Mac": holds the data and applies changes to it.
private actor BrainSampleStore {
    private var graph: LearningGraph
    private var skills: [Skill]
    private var servers: [MCPServer]
    private var fullTexts: [String: String]
    private let fails: Bool
    private var edits = 0
    /// How many more reads of each kind will succeed; nil means all of them.
    private var readsLeft: [String: Int]?

    init(_ set: BrainSampleSet) {
        fails = set == .failing
        readsLeft = set == .flaky ? [:] : set == .unreachable ? ["": 0] : nil
        if set == .empty {
            graph = LearningGraph()
            skills = []
            servers = []
            fullTexts = [:]
        } else if set == .showcase {
            graph = (try? HermesJSON.decode(LearningGraph.self, from: BrainShowcaseData.graphJSON)) ?? LearningGraph()
            skills = (try? HermesJSON.decode([Skill].self, from: BrainShowcaseData.skillsJSON)) ?? []
            servers = (try? HermesJSON.decode([MCPServer].self, from: BrainShowcaseData.serversJSON)) ?? []
            fullTexts = [:]
        } else {
            graph = (try? HermesJSON.decode(LearningGraph.self, from: BrainSampleData.graphJSON)) ?? LearningGraph()
            skills = (try? HermesJSON.decode([Skill].self, from: BrainSampleData.skillsJSON)) ?? []
            servers = (try? HermesJSON.decode([MCPServer].self, from: BrainSampleData.serversJSON)) ?? []
            fullTexts = ["memory:memory:3:aaaaaaaa0004": BrainSampleData.longNote]
        }
    }

    func loadGraph() async throws -> LearningGraph {
        try await allowRead("graph")
        return graph
    }

    func loadSkills() async throws -> [Skill] {
        try await allowRead("skills")
        return skills
    }

    func loadServers() async throws -> [MCPServer] {
        try await allowRead("servers")
        return servers
    }

    /// Answers as the Mac would: always, once only (`flaky`), or never (`unreachable`).
    private func allowRead(_ list: String) async throws {
        guard let left = readsLeft else { return }
        let key = left[""] == 0 ? "" : list
        guard left[key, default: 1] > 0 else {
            try await Task.sleep(for: .milliseconds(400))
            throw HermesError.unreachable("")
        }
        readsLeft?[key] = left[key, default: 1] - 1
    }

    func text(of nodeID: String) throws -> String {
        if let text = fullTexts[nodeID] { return text }
        guard let card = card(nodeID) else { throw HermesError.http(status: 404, message: "memory node id is stale — refresh the graph") }
        return card.body
    }

    func edit(_ nodeID: String, _ text: String) async throws {
        try await answer()
        guard let card = card(nodeID), let index = graph.memories.firstIndex(of: card) else { return }
        graph.memories[index].body = String(text.prefix(1200))
        graph.memories[index].title = text.split(separator: "\n").first.map { String($0.prefix(80)) } ?? ""
        // As on the Mac, the fingerprint follows the words, so the memory comes back under a new id.
        edits += 1
        let fingerprint = "eeeeeeee" + String(format: "%04d", edits)
        let newID = String(nodeID.dropLast(card.fingerprint.count)) + fingerprint
        graph.memories[index].fingerprint = fingerprint
        if let node = graph.nodes.firstIndex(where: { $0.id == nodeID }) { graph.nodes[node].id = newID }
        for edge in graph.edges.indices {
            if graph.edges[edge].source == nodeID { graph.edges[edge].source = newID }
            if graph.edges[edge].target == nodeID { graph.edges[edge].target = newID }
        }
        fullTexts[nodeID] = nil
        fullTexts[newID] = text
    }

    func forget(_ nodeID: String) async throws {
        try await answer()
        if let card = card(nodeID) { graph.memories.removeAll { $0 == card } }
        graph.nodes.removeAll { $0.id == nodeID }
        graph.edges.removeAll { $0.source == nodeID }
    }

    func setSkill(_ name: String, _ enabled: Bool) async throws {
        try await answer()
        if let index = skills.firstIndex(where: { $0.name == name }) { skills[index].enabled = enabled }
    }

    func setServer(_ name: String, _ enabled: Bool) async throws {
        try await answer()
        if let index = servers.firstIndex(where: { $0.name == name }) { servers[index].enabled = enabled }
    }

    private func card(_ nodeID: String) -> MemoryCard? {
        graph.memories.first { graph.nodeID(for: $0) == nodeID }
    }

    /// The pause is long enough to see the screen change before the answer arrives.
    private func answer() async throws {
        try await Task.sleep(for: .seconds(fails ? 5 : 1))
        if fails { throw HermesError.unreachable("") }
    }
}

nonisolated enum BrainSampleData {
    static func graph(_ set: BrainSampleSet = .full) -> LearningGraph {
        set == .empty ? LearningGraph() : (try? HermesJSON.decode(LearningGraph.self, from: graphJSON)) ?? LearningGraph()
    }

    static func skills(_ set: BrainSampleSet = .full) -> [Skill] {
        set == .empty ? [] : (try? HermesJSON.decode([Skill].self, from: skillsJSON)) ?? []
    }

    static func memorySummary(empty: Bool) throws -> MemorySummary {
        try HermesJSON.decode(MemorySummary.self, from: empty
            ? #"{"active": "", "providers": [], "builtin_files": {"memory": 0, "user": 0}}"#
            : #"{"active": "", "providers": [{"name": "retaindb", "available": false, "configured": false}], "builtin_files": {"memory": 4703, "user": 2493}}"#)
    }

    // MARK: Memories

    static let longNote: String = {
        let opening = "Home network: the router sits in the hall cupboard and everything wired runs through the switch under the desk."
        let paragraph = " The office Mac is on a fixed address so the phone can always find it, the printer drops off the network when it sleeps and wakes again on the second try, and the backup drive only mounts when the desk lamp socket is on because they share a power strip."
        return opening + String(repeating: paragraph, count: 12) + "\n\nLast checked after the storm in March, when the cupboard router was replaced like for like."
    }()

    private static let facts: [(String, String)] = [
        ("aaaaaaaa1001", "Name: Alex Rivera. Goes by Alex; signs emails with just an A."),
        ("aaaaaaaa1002", "Family: partner Sam, two kids (Maya, 9, and Leo, 6) and a beagle called Biscuit. School run is 8:10 on weekdays."),
        ("aaaaaaaa1003", "Prefers short answers. Lead with the conclusion, then at most three supporting points; skip the preamble and the recap."),
        ("aaaaaaaa1004", "Work: runs a two-person design studio from the garden office. Mondays are for planning and are kept free of calls."),
        ("aaaaaaaa1005", "Allergic to shellfish; keep it out of any restaurant or recipe suggestion"),
        ("aaaaaaaa1006", "Morning routine\nUp at 6:15, coffee before anything else, a run on Tuesdays and Thursdays. Does not want messages before 7 unless something is on fire."),
    ]

    private static let notes: [(String, String)] = [
        ("aaaaaaaa0001", "Calendar: the shared family calendar is the source of truth; the work one only mirrors it."),
        ("aaaaaaaa0002", "Invoices go out on the last working day of the month. Check the studio spreadsheet first; the accounting export lags by a day."),
        ("aaaaaaaa0003", "Printer; office; second tray jams with heavy stock; use the bypass tray for card"),
        ("aaaaaaaa0004", String(longNote.prefix(1200))),
    ]

    static let graphJSON: String = {
        var memory: [[String: Any]] = []
        var nodes: [[String: Any]] = []
        let base = 1_795_900_000
        for (index, note) in notes.enumerated() {
            memory.append(["source": "memory", "timestamp": base + 7000 + index, "title": title(note.1), "body": note.1, "fingerprint": note.0])
        }
        for (index, fact) in facts.enumerated() {
            memory.append(["source": "profile", "timestamp": base + index, "title": title(fact.1), "body": fact.1, "fingerprint": fact.0])
        }
        for (index, card) in memory.enumerated() {
            nodes.append([
                "id": "memory:\(card["source"]!):\(index):\(card["fingerprint"]!)", "label": card["title"]!, "kind": "memory",
                "memorySource": card["source"]!, "timestamp": card["timestamp"]!, "category": "memory", "useCount": 0,
                "state": "active", "createdBy": "memory", "pinned": false,
            ])
        }
        let skillNodes: [(String, String, Int, String, String?)] = [
            ("morning-briefing", "productivity", 212, "active", "agent"),
            ("invoice-chaser", "finance", 64, "active", "agent"),
            ("school-newsletter-digest", "home", 18, "stale", "agent"),
            ("print-queue-rescue", "home", 3, "active", "agent"),
            ("studio-proposal-writer", "productivity", 9, "active", "learn"),
            ("email-triage", "email", 148, "active", nil),
        ]
        for skill in skillNodes {
            var node: [String: Any] = [
                "id": skill.0, "label": skill.0, "kind": "skill", "timestamp": base - 86_400, "category": skill.1,
                "useCount": skill.2, "state": skill.3, "pinned": false,
            ]
            if let createdBy = skill.4 { node["createdBy"] = createdBy }
            nodes.append(node)
        }
        let edges: [[String: String]] = [
            ["source": "memory:profile:5:aaaaaaaa1002", "target": "school-newsletter-digest"],
            ["source": "memory:profile:5:aaaaaaaa1002", "target": "morning-briefing"],
            ["source": "memory:profile:7:aaaaaaaa1004", "target": "studio-proposal-writer"],
            ["source": "memory:profile:7:aaaaaaaa1004", "target": "invoice-chaser"],
            ["source": "memory:profile:9:aaaaaaaa1006", "target": "morning-briefing"],
            ["source": "memory:memory:1:aaaaaaaa0002", "target": "invoice-chaser"],
            ["source": "memory:memory:2:aaaaaaaa0003", "target": "print-queue-rescue"],
            ["source": "memory:memory:3:aaaaaaaa0004", "target": "print-queue-rescue"],
            ["source": "morning-briefing", "target": "email-triage"],
        ]
        return json(["nodes": nodes, "edges": edges, "clusters": [], "memory": memory, "stats": [:] as [String: Any]])
    }()

    private static func title(_ body: String) -> String {
        let first = body.split(separator: "\n").first.map(String.init) ?? body
        return first.count > 80 ? String(first.prefix(80)) + "…" : first
    }

    // MARK: Skills

    static let skillsJSON: String = {
        let rows: [(String, String, String?, String, Int, Bool, Bool)] = [
            ("morning-briefing", "Put together the day's brief: calendar, weather, the three emails that matter and anything due.", "productivity", "agent", 431, true, false),
            ("email-triage", "Sort the inbox into reply today, read later and ignore, and draft the easy replies.", "email", "agent", 302, true, false),
            ("invoice-chaser", "Find unpaid invoices past their due date and draft a polite reminder for each client.", "finance", "agent", 128, true, false),
            ("pdf", "Read, split, merge, fill and sign PDF files.", "productivity", "bundled", 96, true, false),
            ("hermes-agent", "Use, configure, theme, extend, and orchestrate Hermes Agent.", "autonomous-ai-agents", "bundled", 71, true, true),
            ("school-newsletter-digest", "Pull the dates and asks out of the weekly school newsletter and add them to the family calendar.", "home", "agent", 37, true, false),
            ("studio-proposal-writer", "Turn call notes into a studio proposal in the house style, with scope, timeline and price.", "productivity", "agent", 19, true, false),
            ("github-pr-workflow", "Open, review and merge pull requests from the command line.", "github", "hub", 12, true, false),
            ("print-queue-rescue", "Clear a stuck print queue on the office printer and resend the job.", "home", "agent", 6, true, false),
            ("research-notes", "A long reference skill: how to research a topic, keep sources straight and write it up. This description runs on for a while to show how a long one is cut short in the list, and continues well past the point where a row would ever show it in full.", "research", "bundled", 4, true, false),
            ("ocr-and-documents", "Pull text out of scans and photos of documents.", "productivity", "hub", 2, false, false),
            ("spotify", "Control playback and build playlists.", "media", "hub", 1, false, false),
            ("macos-file-cleanup", "Find large and duplicate files and suggest what is safe to remove.", nil, "agent", 0, true, false),
            ("llm-benchmarks", "Run a small benchmark across local models and tabulate the results.", "mlops", "external", 0, true, false),
        ]
        return json(rows.map { row -> [String: Any] in
            var skill: [String: Any] = [
                "name": row.0, "description": row.1, "provenance": row.3, "usage": row.4, "enabled": row.5, "locked": row.6,
            ]
            if let category = row.2 { skill["category"] = category }
            return skill
        })
    }()

    static func skillFile(named name: String) throws -> String {
        switch name {
        case "research-notes":
            return longSkillFile
        case "macos-file-cleanup":
            throw HermesError.http(status: 404, message: "Skill 'macos-file-cleanup' not found")
        default:
            return """
            ---
            name: \(name)
            description: |
              \(BrainNaming.readable(name)): what it is for and when to reach
              for it. Written across two lines, the way skill files often are.
            version: 1.2.0
            author: Hermes
            license: MIT
            platforms: [macos, linux]
            metadata:
              hermes:
                tags: [sample, preview]
                related_skills: [email-triage]
            ---

            # \(BrainNaming.readable(name))

            Use this when the owner asks for it by name, or when the morning job runs.

            ## Steps

            1. Gather what is needed before starting.
            2. Do the work, **one step at a time**.
            3. Report back in two sentences.

            ```bash
            hermes run \(name) --dry-run
            ```

            ## Pitfalls

            - Do not send anything without showing a draft first.
            - If a source is missing, say so instead of guessing.
            """
        }
    }

    /// About 110 KB of Markdown with headings, lists, code and tables.
    static let longSkillFile: String = {
        var text = """
        ---
        name: research-notes
        title: Research Notes Pipeline
        description: "A long reference skill: research, sources and write-up."
        version: 2.4.1
        author: Hermes Agent
        license: MIT
        platforms: [linux, macos, windows]
        dependencies: [requests, numpy]
        metadata:
          hermes:
            tags: [research, writing]
            category: research
        ---

        # Research notes

        How to research a topic, keep the sources straight and write it up.

        """
        for section in 1...160 {
            text += """

            ## Section \(section): gathering and checking

            Start from the question, not from the first search result. Write down what would change the answer, then go looking for exactly that. Keep every source with the date it was read and one line on why it is trusted.

            - Prefer primary sources over summaries of them.
            - Note disagreements instead of averaging them away.
            - Stop when two more sources add nothing new.

            ```python
            def keep(source, section=\(section)):
                return source.is_primary and source.read_on is not None
            ```

            | Step | What to record | Why |
            | --- | --- | --- |
            | Find | Link and date | So it can be found again |
            | Read | One-line summary | So it can be compared |

            A closing paragraph for section \(section), long enough to wrap over a few lines on a phone so that the page has the rhythm of real instructions rather than a list of headings.

            """
        }
        return text
    }()

    // MARK: Connections

    static let serversJSON = """
    [
      {"name": "workspace-tools", "transport": "http", "url": "https://mcp.example-tools.dev/v3/mcp/abc123?api_key=sk-sample-not-real", "auth": "oauth", "enabled": true, "source": "config"},
      {"name": "home-assistant", "transport": "stdio", "command": "/opt/homebrew/bin/npx", "args": ["-y", "ha-mcp", "--token", "sample-secret-token"], "enabled": true, "source": "config"},
      {"name": "notes-archive", "transport": "http", "url": "http://192.168.1.20:8080/mcp", "auth": "header", "enabled": false, "source": "config"},
      {"name": "meshy", "transport": "stdio", "command": "uvx meshy-mcp --key sample", "enabled": true, "source": "plugin", "plugin": "meshy-3d"}
    ]
    """

    private static func json(_ value: Any) -> String {
        (try? JSONSerialization.data(withJSONObject: value)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }
}
#endif
