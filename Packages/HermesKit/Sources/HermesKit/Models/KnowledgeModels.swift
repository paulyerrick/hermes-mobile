import Foundation

/// `GET /api/learning/graph`: everything Hermes has learned — its skills and its memories.
public struct LearningGraph: Decodable, Sendable, Hashable {
    public var nodes: [LearningNode]
    public var edges: [LearningEdge]
    public var clusters: [LearningCluster]
    /// The memory entries with their full text: `source == "memory"` is what Hermes
    /// noted for itself, `source == "profile"` is what it knows about the user.
    public var memories: [MemoryCard]
    /// Counters the desktop Star Map shows (`nodes`, `learned_skills`, `memory_nodes`, …).
    public var stats: JSONValue

    /// What Hermes knows about the user (USER.md entries).
    public var userFacts: [MemoryCard] { memories.filter { $0.source == "profile" } }
    /// What Hermes has noted for itself (MEMORY.md entries).
    public var notes: [MemoryCard] { memories.filter { $0.source != "profile" } }

    /// The graph node behind a memory card: the id `learningNode`, `editLearningNode`
    /// and `deleteLearningNode` take.
    public func nodeID(for card: MemoryCard) -> String? {
        let suffix = ":" + card.fingerprint
        return nodes.first {
            $0.kind == "memory" && $0.id.hasSuffix(suffix) && ($0.memorySource ?? card.source) == card.source
        }?.id
    }

    public init(nodes: [LearningNode] = [], edges: [LearningEdge] = [], clusters: [LearningCluster] = [], memories: [MemoryCard] = [], stats: JSONValue = .null) {
        self.nodes = nodes
        self.edges = edges
        self.clusters = clusters
        self.memories = memories
        self.stats = stats
    }

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        nodes = f.array("nodes")
        edges = f.array("edges")
        clusters = f.array("clusters")
        memories = f.array("memory")
        stats = f.json("stats")
    }
}

/// One thing Hermes learned: a skill or a memory entry.
public struct LearningNode: Decodable, Sendable, Hashable, Identifiable {
    /// A skill's name, or `memory:<source>:<index>:<fingerprint>` for a memory.
    public var id: String
    public var label: String
    /// `skill` or `memory`.
    public var kind: String
    public var timestamp: Date?
    public var category: String?
    public var useCount: Int
    /// `active` or `stale`.
    public var state: String?
    /// `agent`, `learn`, `memory`, or nil for bundled skills.
    public var createdBy: String?
    public var pinned: Bool
    /// On memories: `memory` (Hermes's own notes) or `profile` (facts about the user).
    public var memorySource: String?

    public var isMemory: Bool { kind == "memory" }

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        guard let id = f.nonEmptyString("id") else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "learning node has no id"))
        }
        self.id = id
        label = f.string("label") ?? id
        kind = f.nonEmptyString("kind") ?? "skill"
        timestamp = f.date("timestamp")
        category = f.nonEmptyString("category")
        useCount = f.int("useCount") ?? 0
        state = f.nonEmptyString("state")
        createdBy = f.nonEmptyString("createdBy")
        pinned = f.bool("pinned") ?? false
        memorySource = f.nonEmptyString("memorySource")
    }
}

public struct LearningEdge: Decodable, Sendable, Hashable {
    public var source: String
    public var target: String

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        source = f.string("source") ?? ""
        target = f.string("target") ?? ""
    }
}

public struct LearningCluster: Decodable, Sendable, Hashable, Identifiable {
    public var id: String { category }
    public var category: String
    public var count: Int

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        category = f.string("category") ?? ""
        count = f.int("count") ?? 0
    }
}

/// One memory entry with its text.
public struct MemoryCard: Decodable, Sendable, Hashable, Identifiable {
    public var id: String { "\(source):\(fingerprint)" }
    /// `memory` (Hermes's own notes) or `profile` (facts about the user).
    public var source: String
    public var timestamp: Date?
    public var title: String
    /// The entry's text, cut to about 1200 characters by the backend.
    public var body: String
    public var fingerprint: String

    public var isAboutUser: Bool { source == "profile" }

    public init(source: String, timestamp: Date? = nil, title: String, body: String, fingerprint: String) {
        self.source = source
        self.timestamp = timestamp
        self.title = title
        self.body = body
        self.fingerprint = fingerprint
    }

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        source = f.nonEmptyString("source") ?? "memory"
        timestamp = f.date("timestamp")
        title = f.string("title") ?? ""
        body = f.string("body") ?? ""
        fingerprint = f.string("fingerprint") ?? ""
    }
}

/// `GET /api/learning/node`: the full, editable text of one node.
public struct LearningNodeDetail: Decodable, Sendable, Hashable, Identifiable {
    public var id: String
    /// `skill` or `memory`.
    public var kind: String
    public var label: String
    /// A skill's SKILL.md, or a memory entry's text.
    public var content: String

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        id = f.string("id") ?? ""
        kind = f.nonEmptyString("kind") ?? "skill"
        label = f.string("label") ?? ""
        content = f.string("content") ?? ""
    }
}

/// `GET /api/memory`: which memory backend is active and how big the built-in files are.
public struct MemorySummary: Decodable, Sendable, Hashable {
    /// The external provider in use; empty means the built-in files.
    public var activeProvider: String
    public var providers: [MemoryProvider]
    /// Size of MEMORY.md in bytes.
    public var memoryBytes: Int
    /// Size of USER.md in bytes.
    public var userBytes: Int

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        activeProvider = f.string("active") ?? ""
        providers = f.array("providers")
        let files = f.json("builtin_files")
        memoryBytes = files["memory"].intValue ?? 0
        userBytes = files["user"].intValue ?? 0
    }
}

public struct MemoryProvider: Decodable, Sendable, Hashable, Identifiable {
    public var id: String { name }
    public var name: String
    public var description: String?
    public var available: Bool
    public var configured: Bool
    public var status: String?

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        name = f.string("name") ?? ""
        description = f.nonEmptyString("description")
        available = f.bool("available") ?? false
        configured = f.bool("configured") ?? false
        status = f.nonEmptyString("status")
    }
}

/// One skill: a reusable procedure Hermes can load.
public struct Skill: Decodable, Sendable, Hashable, Identifiable {
    public var id: String { name }
    public var name: String
    public var description: String
    public var category: String?
    /// Locked against edits by the agent.
    public var locked: Bool
    public var enabled: Bool
    /// How many times it has been loaded.
    public var usage: Int
    /// `bundled`, `hub`, `agent` (Hermes wrote it) or `external`.
    public var provenance: String?

    public var wasLearned: Bool { provenance == "agent" }

    public init(name: String, description: String = "", category: String? = nil, locked: Bool = false, enabled: Bool = true, usage: Int = 0, provenance: String? = nil) {
        self.name = name
        self.description = description
        self.category = category
        self.locked = locked
        self.enabled = enabled
        self.usage = usage
        self.provenance = provenance
    }

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        guard let name = f.nonEmptyString("name") else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "skill has no name"))
        }
        self.name = name
        description = f.string("description") ?? ""
        category = f.nonEmptyString("category")
        locked = f.bool("locked") ?? false
        enabled = f.bool("enabled") ?? true
        usage = f.int("usage") ?? 0
        provenance = f.nonEmptyString("provenance")
    }
}

/// `GET /api/skills/content`: a skill's SKILL.md.
public struct SkillContent: Decodable, Sendable, Hashable {
    public var name: String
    public var content: String
    public var path: String?

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        name = f.string("name") ?? ""
        content = f.string("content") ?? ""
        path = f.nonEmptyString("path")
    }
}

/// One MCP server Hermes can call tools on.
///
/// The server's environment (which can hold API keys) is deliberately not kept.
public struct MCPServer: Decodable, Sendable, Hashable, Identifiable {
    public var id: String { name }
    public var name: String
    /// `http` or `stdio`.
    public var transport: String?
    public var url: String?
    public var command: String?
    public var arguments: [String]
    /// `none`, `oauth`, `header`, or nil.
    public var auth: String?
    public var enabled: Bool
    /// Where the entry comes from (`config`, a plugin, …).
    public var source: String?
    public var plugin: String?

    /// The address or command line to show under the name.
    public var endpoint: String {
        url?.nonEmpty ?? ([command].compactMap { $0 } + arguments).joined(separator: " ")
    }

    public init(from decoder: any Decoder) throws {
        let f = Fields(decoder)
        guard let name = f.nonEmptyString("name") else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "MCP server has no name"))
        }
        self.name = name
        transport = f.nonEmptyString("transport")
        url = f.nonEmptyString("url")
        command = f.nonEmptyString("command")
        arguments = f.strings("args")
        auth = f.nonEmptyString("auth")
        enabled = f.bool("enabled") ?? true
        source = f.nonEmptyString("source")
        plugin = f.nonEmptyString("plugin")
    }
}
