import Foundation
import HermesKit
import Observation

/// A failed action, said in words: what did not happen and why.
nonisolated struct BrainNotice: Hashable, Sendable {
    var title: String
    var message: String
}

/// The Brain tab's state, shared by its screens so that a change made on one
/// (a memory forgotten, a skill switched off) shows on the others at once.
///
/// Actions are optimistic: the screen changes first, the Mac is asked second,
/// and a refusal puts the screen back and leaves a `notice` saying why.
@Observable
final class BrainModel {
    /// Memories, and the learning record of each skill.
    let graph = Loader<LearningGraph>()
    let skills = Loader<[Skill]>()
    let connections = Loader<BrainConnections>()

    /// Memories being forgotten right now, by `MemoryCard.id`. Hidden from the lists meanwhile.
    private(set) var forgetting: Set<String> = []
    /// Switches that have been flipped and not yet confirmed by the Mac: name → wanted state.
    private(set) var skillSwitches: [String: Bool] = [:]
    private(set) var serverSwitches: [String: Bool] = [:]
    /// The most recent action that failed, until dismissed.
    var notice: BrainNotice?
    /// Memories that were edited: the `MemoryCard.id` each had before → the one it has now.
    /// The Mac names a memory by a fingerprint of its words, so an edit gives it a new id.
    private var renamed: [String: String] = [:]

    @ObservationIgnored private var source: BrainSource?

    init(source: BrainSource? = nil) {
        self.source = source
    }

    /// Points the model at the paired Mac. A source set at `init` (sample data) wins.
    func connect(_ client: HermesClient?) {
        guard source?.isSample != true else { return }
        source = client.map(BrainSource.live)
    }

    /// True when the screens are showing made-up data.
    var isSample: Bool { source?.isSample ?? false }

    /// What the Brain screens call the agent: the name the data brings with it when it
    /// has one (the showcase set does), else the name the paired Mac's Hermes goes by.
    func agentName(_ app: AppModel) -> String {
        source?.agentName ?? app.agentName
    }

    // MARK: Loading

    func reloadAll() async {
        async let graph: Void = reloadGraph()
        async let skills: Void = reloadSkills()
        async let connections: Void = reloadConnections()
        _ = await (graph, skills, connections)
    }

    func reloadGraph() async {
        await graph.load { try await requireSource().graph() }
    }

    func reloadSkills() async {
        await skills.load { try await requireSource().skills() }
    }

    func reloadConnections() async {
        await connections.load {
            let source = try requireSource()
            async let servers = source.servers()
            async let memory = try? source.memorySummary()
            return BrainConnections(servers: try await servers, memory: await memory)
        }
    }

    /// The whole text of a memory, for reading in full and for editing.
    func fullText(of card: MemoryCard) async throws -> String {
        let source = try requireSource()
        return try await source.memoryText(try nodeID(for: card))
    }

    func skillFile(named name: String) async throws -> String {
        try await requireSource().skillFile(name)
    }

    private func requireSource() throws -> BrainSource {
        guard let source else { throw HermesError.notConnected }
        return source
    }

    // MARK: What the screens read

    /// What Hermes knows about the owner, newest first.
    var facts: [MemoryCard] { visible(graph.value?.userFacts ?? []) }
    /// What Hermes has noted for itself, newest first.
    var notes: [MemoryCard] { visible(graph.value?.notes ?? []) }

    private func visible(_ cards: [MemoryCard]) -> [MemoryCard] {
        BrainMemoryWhen.newestFirst(cards.filter { !forgetting.contains($0.id) })
    }

    /// The id a memory has now, for a screen that opened it before it was edited.
    func currentID(of card: MemoryCard) -> String {
        var id = card.id
        // Bounded, though `rewrite` keeps the chain free of loops.
        for _ in 0..<renamed.count {
            guard let next = renamed[id] else { break }
            id = next
        }
        return id
    }

    /// Every skill with its origin and state, switches shown as the owner last set them.
    var skillEntries: [BrainSkillEntry] {
        var entries = BrainSkillCatalog.entries(skills: skills.value ?? [], graph: graph.value)
        for index in entries.indices {
            if let wanted = skillSwitches[entries[index].skill.name] { entries[index].skill.enabled = wanted }
        }
        return entries
    }

    func skillEntry(named name: String) -> BrainSkillEntry? {
        skillEntries.first { $0.skill.name == name }
    }

    /// How many skills Hermes wrote on its own initiative; nil until both lists are in.
    var selfTaughtCount: Int? {
        guard skills.value != nil else { return nil }
        return BrainSkillCatalog.selfTaughtCount(skills: skills.value, graph: graph.value)
    }

    /// The skills a memory is related to, most used first.
    func relatedSkills(for card: MemoryCard) -> [BrainSkillEntry] {
        guard let graph = graph.value, let node = graph.nodeID(for: card) else { return [] }
        var names: [String] = []
        for edge in graph.edges {
            let other = edge.source == node ? edge.target : edge.target == node ? edge.source : nil
            if let other, !names.contains(other) { names.append(other) }
        }
        let known = Dictionary(uniqueKeysWithValues: skillEntries.map { ($0.skill.name, $0) })
        let memoryIDs = Set(graph.nodes.filter(\.isMemory).map(\.id))
        return names.filter { !memoryIDs.contains($0) }.map { name in
            // A skill the list has not loaded (or no longer has) still opens by name.
            known[name] ?? BrainSkillEntry(skill: Skill(name: name), origin: .unknown, state: nil)
        }
    }

    func serverIsOn(_ server: MCPServer) -> Bool {
        serverSwitches[server.name] ?? server.enabled
    }

    // MARK: Correcting what Hermes knows

    /// Replaces a memory's text. Returns the memory as it now stands.
    func rewrite(_ card: MemoryCard, as text: String) async throws -> MemoryCard {
        let source = try requireSource()
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try await source.editMemory(try nodeID(for: card), words)
        } catch {
            throw Self.explained(error)
        }
        // Show the new words at once, then let the Mac's own copy replace them.
        var updated = card
        updated.body = words
        updated.title = words.split(separator: "\n").first.map(String.init) ?? words
        graph.update { graph in
            if let index = graph.memories.firstIndex(where: { $0.id == card.id }) { graph.memories[index] = updated }
        }
        await reloadGraph()
        // The Mac's copy has a new fingerprint; find it by its opening words.
        let opening = String(words.prefix(200))
        let saved = graph.value?.memories.first { $0.source == card.source && $0.body.hasPrefix(opening) } ?? updated
        if saved.id != card.id {
            // Dropping any entry that starts at the new id keeps the chain from looping (edited back to old words).
            renamed[saved.id] = nil
            renamed[card.id] = saved.id
        }
        return saved
    }

    /// Removes a memory. The lists drop it immediately; a refusal brings it back with the reason.
    func forget(_ card: MemoryCard) {
        guard !forgetting.contains(card.id) else { return }
        let name = BrainMemoryText.name(of: card)
        let nodeID: String
        let source: BrainSource
        do {
            source = try requireSource()
            nodeID = try self.nodeID(for: card)
        } catch {
            notice = BrainNotice(title: "Couldn’t forget “\(name)”", message: Self.explained(error).localizedDescription)
            return
        }
        forgetting.insert(card.id)
        Task {
            do {
                try await source.forgetMemory(nodeID)
                graph.update { graph in
                    graph.memories.removeAll { $0.id == card.id }
                    graph.nodes.removeAll { $0.id == nodeID }
                    graph.edges.removeAll { $0.source == nodeID || $0.target == nodeID }
                }
                await reloadGraph()
            } catch {
                notice = BrainNotice(
                    title: "Couldn’t forget “\(name)”", message: Self.explained(error).localizedDescription)
            }
            forgetting.remove(card.id)
        }
    }

    /// Turns a skill on or off.
    func setSkill(_ name: String, enabled: Bool) {
        guard skillSwitches[name] == nil else { return }
        guard let source else {
            notice = switchNotice(BrainNaming.readable(name), enabled, HermesError.notConnected)
            return
        }
        skillSwitches[name] = enabled
        Task {
            do {
                try await source.setSkillEnabled(name, enabled)
                skills.update { skills in
                    if let index = skills.firstIndex(where: { $0.name == name }) { skills[index].enabled = enabled }
                }
            } catch {
                notice = switchNotice(BrainNaming.readable(name), enabled, error)
            }
            skillSwitches[name] = nil
        }
    }

    /// Turns a connection to an outside tool on or off.
    func setServer(_ name: String, enabled: Bool) {
        guard serverSwitches[name] == nil else { return }
        guard let source else {
            notice = switchNotice(BrainNaming.readable(name), enabled, HermesError.notConnected)
            return
        }
        serverSwitches[name] = enabled
        Task {
            do {
                try await source.setServerEnabled(name, enabled)
                connections.update { connections in
                    if let index = connections.servers.firstIndex(where: { $0.name == name }) {
                        connections.servers[index].enabled = enabled
                    }
                }
            } catch {
                notice = switchNotice(BrainNaming.readable(name), enabled, error)
            }
            serverSwitches[name] = nil
        }
    }

    // MARK: Helpers

    private func nodeID(for card: MemoryCard) throws -> String {
        guard let id = graph.value?.nodeID(for: card) else { throw HermesError.conflict("") }
        return id
    }

    private func switchNotice(_ name: String, _ enabled: Bool, _ error: any Error) -> BrainNotice {
        BrainNotice(
            title: "Couldn’t turn \(name) \(enabled ? "on" : "off")", message: Self.explained(error).localizedDescription)
    }

    /// Hermes refuses a change to a memory that moved since it was loaded with
    /// an internal phrase; say what happened and what to do instead.
    private static func explained(_ error: any Error) -> HermesError {
        let wrapped = HermesError.wrap(error)
        let text: String
        switch wrapped {
        case .http(_, let message), .conflict(let message), .rpc(_, let message): text = message
        default: return wrapped
        }
        return text.localizedCaseInsensitiveContains("stale") ? .conflict("") : wrapped
    }
}

/// Where the detail column finds the model the root column owns.
///
/// The shell builds the tab's two columns separately and hands nothing from
/// one to the other, so the overview that fills the detail column while
/// nothing is open looks here for the data the root has already loaded.
/// The root stays the owner: this only points at its model, and lets go of it
/// when the root does (unpairing).
@Observable
final class BrainTabModel {
    static let shared = BrainTabModel()

    @ObservationIgnored private weak var held: BrainModel?
    /// Moves when `held` is replaced, so readers of `model` are told.
    private var generation = 0

    var model: BrainModel? {
        _ = generation
        return held
    }

    func adopt(_ model: BrainModel) {
        guard held !== model else { return }
        held = model
        generation += 1
    }
}
