import Foundation
import HermesKit

/// Where the Brain tab can go from its root.
nonisolated enum BrainRoute: Hashable, Sendable {
    /// One memory. `opening` presents the editor or the forget confirmation on arrival.
    case memory(MemoryCard, opening: BrainMemoryAction? = nil)
    /// `opening` names a skill to push from the list on arrival.
    case skills(filter: BrainSkillFilter = .all, search: String = "", opening: String? = nil)
    case skill(name: String)
    /// `asking` names a connection whose on/off confirmation to present on arrival.
    case connections(asking: String? = nil)
}

nonisolated enum BrainMemoryAction: Hashable, Sendable {
    case edit, forget
    /// Push the first skill the memory relates to.
    case relatedSkill
}

/// A row of the root list that has a screen of its own. The root marks the one
/// whose screen is showing beside it when the tab has two columns.
nonisolated enum BrainRootRow: Hashable, Sendable {
    /// Nothing is open: the detail column shows the overview.
    case overview
    case skills
    case connections
    /// By `MemoryCard.id` as it stands now (an edit gives a memory a new one).
    case memory(String)
}

#if DEBUG
/// `-debugTab brain -debugRoute …`: opens a Brain screen at launch, since the
/// simulator cannot be tapped. Routes (each may be prefixed with a sample set):
///
///     search/<words>                      the root, searching
///     fact/<n>  note/<n>  longest         a memory's detail (n counts from 0, newest first)
///     fact/<n>/edit   fact/<n>/forget     …with the editor or the forget confirmation open
///     fact/<n>/related                    …with the first skill it relates to pushed from it
///     skills[/all|learned|on|off][/search/<words>]
///     skills/open/<name>[/back]           the skills list with that skill pushed from it (`top` for the
///                                         most used one); `back` pops it again
///     skill/<name>[/bottom]               a skill's detail, optionally scrolled to its end
///     …/frames                            on a memory, a skill or the skills list: show a count of late frames
///     connections[/toggle/<name>]         …with that connection's confirmation open
///
///     <route>/then/<route>                open the first, then the second two seconds later, the way
///                                         tapping another row does. `then/overview` closes what is open.
///     …/fold/<seconds>                    after that long, switch the window between one stack and two
///                                         columns, as an iPhone Duo does when it closes or opens
///                                         (see `BrainFoldCheck`)
///
///     sample/full/…  sample/empty/…  sample/failing/…  sample/flaky/…  sample/unreachable
///         the same screens on made-up data (nothing is read from or written to
///         the Mac): a lived-in install, a fresh one, one that refuses every
///         change, one whose refreshes fail, and one that never loads. On sample
///         data only, a trailing `/confirm` carries an action through its
///         confirmation, `skills/flip/<name>` flips a skill's switch, so the
///         optimistic update and its rollback can be watched, and
///         `fact/<n>/edit/draft/<words>` types those words into the editor
///         (with `/confirm`, saves them).
///
///     sample/showcase/…
///         the set for pictures that are shown to other people (`BrainShowcaseData`): what a
///         well-run agent knows about someone who runs a small design studio. Nothing in it
///         is the owner's, the agent is called by the set's own name, and changes stay in
///         memory. It is on in any launch whose route has `showcase` in it, whichever tab the
///         route names, so one launch shows the same made-up install on every tab.
///         The screens worth showing:
///             sample/showcase                  the root (two columns: the overview beside it)
///             sample/showcase/skills           the skills list, most used first
///             sample/showcase/skills/learned   only what Hermes wrote itself
///             sample/showcase/fact/2           a memory with the two self-taught skills it bears on
///             sample/showcase/connections      the four outside tools
nonisolated struct BrainLaunch: Sendable {
    var sample: BrainSampleSet?
    /// Every part of the route. Flags (`confirm`, `bottom`, `frames`, …) are looked up anywhere in it.
    var parts: [String]

    static let current = BrainLaunch(parts: DebugLaunchOptions.routeParts)

    init(parts: [String]) {
        var parts = parts
        if parts.first == "sample" {
            parts.removeFirst()
            if let set = parts.first.flatMap(BrainSampleSet.init(rawValue:)) {
                sample = set
                parts.removeFirst()
            } else {
                sample = .full
            }
        }
        // A route for another tab that asks for the showcase set asks it of this tab too.
        if parts.contains(where: { $0.contains("showcase") }) { sample = .showcase }
        self.parts = parts
    }

    /// The words after `key`, up to the next keyword.
    func value(after key: String) -> String? {
        guard let index = parts.firstIndex(of: key), index + 1 < parts.count else { return nil }
        return parts[index + 1].removingPercentEncoding ?? parts[index + 1]
    }

    var searchText: String? { parts.first == "search" ? value(after: "search") : nil }
    var wantsBottom: Bool { parts.contains("bottom") }
    /// Carry the action through its confirmation. Honored on sample data only.
    var confirms: Bool { parts.contains("confirm") }
    /// Words to type into the memory editor once it is open. Honored on sample data only.
    var draft: String? { value(after: "draft") }
    /// Seconds to wait before switching the window between one stack and two columns.
    var foldDelay: Double? { value(after: "fold").flatMap(Double.init) }

    /// What a route does to the root's open screen.
    enum Step: Sendable {
        case open(BrainRoute)
        /// Back to nothing open.
        case close
    }

    /// The screen to push at launch, once the memories are loaded.
    func destination(facts: [MemoryCard], notes: [MemoryCard]) -> BrainRoute? {
        Self.destination(Array(parts.prefix { $0 != "then" }), facts: facts, notes: notes)
    }

    /// What `…/then/<route>` asks for after the first screen has opened; nil when the route has no `then`.
    func nextStep(facts: [MemoryCard], notes: [MemoryCard]) -> Step? {
        guard let index = parts.firstIndex(of: "then") else { return nil }
        let rest = Array(parts[(index + 1)...])
        return Self.destination(rest, facts: facts, notes: notes).map(Step.open) ?? .close
    }

    private static func destination(_ parts: [String], facts: [MemoryCard], notes: [MemoryCard]) -> BrainRoute? {
        guard let first = parts.first else { return nil }
        func value(after key: String) -> String? {
            guard let index = parts.firstIndex(of: key), index + 1 < parts.count else { return nil }
            return parts[index + 1].removingPercentEncoding ?? parts[index + 1]
        }
        let action: BrainMemoryAction? =
            parts.contains("edit") ? .edit : parts.contains("forget") ? .forget : parts.contains("related") ? .relatedSkill : nil
        func pick(_ cards: [MemoryCard]) -> BrainRoute? {
            let index = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
            guard cards.indices.contains(index) else { return nil }
            return .memory(cards[index], opening: action)
        }
        switch first {
        case "fact": return pick(facts)
        case "note": return pick(notes)
        case "longest":
            return (facts + notes).max { $0.body.count < $1.body.count }.map { .memory($0, opening: action) }
        case "skills":
            let opening = value(after: "open")
            let filter = parts.dropFirst().filter { $0 != opening }.compactMap(BrainSkillFilter.init(rawValue:)).first ?? .all
            return .skills(filter: filter, search: value(after: "search") ?? "", opening: opening)
        case "skill":
            return parts.count > 1 ? .skill(name: parts[1]) : nil
        case "connections":
            return .connections(asking: value(after: "toggle"))
        default:
            return nil
        }
    }
}
#endif
