import Foundation
import HermesKit

/// Turns Hermes's identifiers into words a person would say.
nonisolated enum BrainNaming {
    /// "email-receipt-lookup" → "Email receipt lookup", "github-pr-workflow" → "GitHub PR workflow".
    static func readable(_ identifier: String) -> String {
        // A plugin's skill arrives as "plugin:skill"; the skill's own name is what reads well.
        let name = identifier.split(separator: ":").last.map(String.init) ?? identifier
        let words = name.split(whereSeparator: { "-_ ".contains($0) }).map(String.init)
        guard !words.isEmpty else { return identifier }
        return words.enumerated().map { index, word in
            let lower = word.lowercased()
            if let known = knownWords[lower] { return known }
            if looksLikeInitials(lower) { return lower.uppercased() }
            return index == 0 ? lower.prefix(1).uppercased() + lower.dropFirst() : lower
        }.joined(separator: " ")
    }

    /// A category's name for a section header; skills with no category go under "Other".
    static func categoryTitle(_ category: String?) -> String {
        guard let category, !category.trimmingCharacters(in: .whitespaces).isEmpty else { return "Other" }
        return readable(category)
    }

    /// "Used 302 times", "Used once", "Not used yet".
    static func usage(_ count: Int) -> String {
        switch count {
        case ..<1: "Not used yet"
        case 1: "Used once"
        case 2: "Used twice"
        default: "Used \(count.formatted()) times"
        }
    }

    /// "12 things", "1 thing".
    static func counted(_ count: Int, _ singular: String, _ plural: String) -> String {
        "\(count.formatted()) \(count == 1 ? singular : plural)"
    }

    /// Short all-consonant words are almost always initials ("mcp", "pdf", "twc").
    private static func looksLikeInitials(_ word: String) -> Bool {
        (2...4).contains(word.count) && word.allSatisfy { $0.isLetter && !"aeiouy".contains($0) }
    }

    private static let knownWords: [String: String] = [
        "ai": "AI", "api": "API", "ascii": "ASCII", "aws": "AWS", "cli": "CLI", "csv": "CSV", "id": "ID", "ios": "iOS", "json": "JSON",
        "llm": "LLM", "llms": "LLMs", "macos": "macOS", "ocr": "OCR", "tui": "TUI", "ui": "UI", "url": "URL", "usb": "USB", "ux": "UX",
        "comfyui": "ComfyUI", "devops": "DevOps", "discord": "Discord", "dspy": "DSPy", "github": "GitHub",
        "gitlab": "GitLab", "gmail": "Gmail", "hermes": "Hermes", "huggingface": "Hugging Face", "imessage": "iMessage",
        "iphone": "iPhone", "linkedin": "LinkedIn", "mlops": "MLOps", "openai": "OpenAI", "slack": "Slack",
        "spotify": "Spotify", "telegram": "Telegram", "vllm": "vLLM", "webflow": "Webflow", "whatsapp": "WhatsApp",
        "wifi": "Wi-Fi", "youtube": "YouTube",
    ]
}

/// Where a skill came from.
///
/// The Mac labels every skill that is neither bundled nor installed from the
/// hub as `agent`, which covers skills Hermes wrote and skills someone put
/// there by hand. Only the learning record (`createdBy` on the skill's node in
/// the learning graph) says Hermes really wrote one, so that record, not the
/// label, decides what counts as self-taught.
nonisolated enum BrainSkillOrigin: Hashable, Sendable {
    /// Hermes wrote it on its own initiative.
    case selfTaught
    /// Hermes wrote it because the owner asked it to learn something.
    case taughtByOwner
    /// It lives on this Mac and nothing records who wrote it.
    case local
    case bundled
    /// Installed from the skills hub.
    case installed
    /// Loaded from a folder outside Hermes's own.
    case external
    case unknown

    init(provenance: String?, createdBy: String?) {
        switch (createdBy, provenance) {
        case ("agent", _): self = .selfTaught
        case ("learn", _): self = .taughtByOwner
        case (_, "bundled"): self = .bundled
        case (_, "hub"): self = .installed
        case (_, "external"): self = .external
        case (_, "agent"): self = .local
        default: self = .unknown
        }
    }

    /// Hermes wrote it, on its own or when asked.
    var isLearned: Bool { self == .selfTaught || self == .taughtByOwner }

    /// Where the skill came from, in a sentence.
    func sentence(agentName: String) -> String {
        switch self {
        case .selfTaught: "\(agentName) wrote this skill itself after working out how to do it."
        case .taughtByOwner: "\(agentName) wrote this skill when you asked it to learn how."
        case .local: "This skill was added on your Mac. \(agentName) has no record of who wrote it."
        case .bundled: "This skill came with \(agentName)."
        case .installed: "This skill was installed from the skills hub."
        case .external: "This skill is loaded from a folder outside \(agentName)’s own."
        case .unknown: "\(agentName) didn’t record where this skill came from."
        }
    }

    /// The mark a learned skill carries in lists.
    var mark: String? {
        switch self {
        case .selfTaught: "Self-taught"
        case .taughtByOwner: "Taught by you"
        default: nil
        }
    }
}

/// A skill with what the learning graph adds to it.
nonisolated struct BrainSkillEntry: Identifiable, Hashable, Sendable {
    var skill: Skill
    var origin: BrainSkillOrigin
    /// `active` or `stale`; nil when Hermes keeps no record for this skill.
    var state: String?

    var id: String { skill.name }
    var title: String { BrainNaming.readable(skill.name) }
    /// The description on one line, with the hard line breaks of a wrapped file removed.
    var summary: String {
        skill.description.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
    var isStale: Bool { state == "stale" }
}

nonisolated enum BrainSkillFilter: String, CaseIterable, Hashable, Sendable, Identifiable {
    case all, learned, on, off

    var id: String { rawValue }

    /// Short enough for a four-part segmented control.
    var title: String {
        switch self {
        case .all: "All"
        case .learned: "Learned"
        case .on: "On"
        case .off: "Off"
        }
    }

    var spokenTitle: String {
        switch self {
        case .all: "All skills"
        case .learned: "Learned by Hermes"
        case .on: "Turned on"
        case .off: "Turned off"
        }
    }

    func includes(_ entry: BrainSkillEntry) -> Bool {
        switch self {
        case .all: true
        case .learned: entry.origin.isLearned
        case .on: entry.skill.enabled
        case .off: !entry.skill.enabled
        }
    }
}

/// One group of rows in the skills list.
nonisolated struct BrainSkillSection: Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    var entries: [BrainSkillEntry]
    /// False for the "Most used" lead, whose rows appear again under their category.
    var showsCount = true
}

/// Builds the skills list: who wrote what, in what order, under which heading.
nonisolated enum BrainSkillCatalog {
    static let leadCount = 5

    /// Joins the skill list with the learning graph's record of each skill.
    static func entries(skills: [Skill], graph: LearningGraph?) -> [BrainSkillEntry] {
        var nodes: [String: LearningNode] = [:]
        for node in graph?.nodes ?? [] where !node.isMemory { nodes[node.id] = node }
        return skills.map { skill in
            let node = nodes[skill.name]
            return BrainSkillEntry(
                skill: skill, origin: BrainSkillOrigin(provenance: skill.provenance, createdBy: node?.createdBy),
                state: node?.state)
        }
    }

    /// The skills Hermes wrote on its own initiative, or nil when the graph that says so is missing.
    static func selfTaughtCount(skills: [Skill]?, graph: LearningGraph?) -> Int? {
        guard let graph else { return nil }
        let known = skills.map { Set($0.map(\.name)) }
        return graph.nodes.count { node in
            !node.isMemory && node.createdBy == "agent" && (known?.contains(node.id) ?? true)
        }
    }

    /// The most used first, then the ones Hermes wrote, then by name.
    static func ranked(_ entries: [BrainSkillEntry]) -> [BrainSkillEntry] {
        entries.sorted { a, b in
            if a.skill.usage != b.skill.usage { return a.skill.usage > b.skill.usage }
            if a.origin.isLearned != b.origin.isLearned { return a.origin.isLearned }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
    }

    static func matches(_ entry: BrainSkillEntry, query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return true }
        return entry.title.localizedStandardContains(needle)
            || entry.skill.name.localizedStandardContains(needle)
            || entry.skill.description.localizedStandardContains(needle)
            || BrainNaming.categoryTitle(entry.skill.category).localizedStandardContains(needle)
    }

    /// The list as shown: a "Most used" lead when browsing (not searching) a
    /// list long enough to need one, then one section per category by name,
    /// with "Other" last.
    static func sections(_ entries: [BrainSkillEntry], filter: BrainSkillFilter, query: String) -> [BrainSkillSection] {
        let shown = entries.filter { filter.includes($0) && matches($0, query: query) }
        guard !shown.isEmpty else { return [] }

        var sections: [BrainSkillSection] = []
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let lead = ranked(shown).prefix(leadCount).filter { $0.skill.usage > 0 }
            // A lead that repeats most of a short list is noise, not a highlight.
            if !lead.isEmpty, shown.count > leadCount * 2 {
                sections.append(BrainSkillSection(id: "lead", title: "Most used", entries: Array(lead), showsCount: false))
            }
        }

        let byCategory = Dictionary(grouping: shown) { BrainNaming.categoryTitle($0.skill.category) }
        let titles = byCategory.keys.sorted { a, b in
            if (a == "Other") != (b == "Other") { return b == "Other" }
            return a.localizedStandardCompare(b) == .orderedAscending
        }
        for title in titles {
            sections.append(BrainSkillSection(id: "category:\(title)", title: title, entries: ranked(byCategory[title] ?? [])))
        }
        return sections
    }
}
