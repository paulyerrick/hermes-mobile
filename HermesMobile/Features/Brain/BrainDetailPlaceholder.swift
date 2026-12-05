import HermesKit
import SwiftUI

/// What the Brain tab's detail column shows before anything has been opened
/// (two-column layout only: the iPhone Duo's inner display). It is the root of
/// the detail column's stack, so it has a navigation bar of its own.
///
/// It is the tab's overview: the sentence that says how much Hermes knows, set
/// large, and a few lines about each kind of thing. All of it comes from what
/// the root list has already loaded (see `BrainTabModel`). Until that has
/// arrived, or if it failed, the column stays empty: the list beside it is
/// already saying which.
struct BrainDetailPlaceholder: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            if let model = BrainTabModel.shared.model, model.graph.value != nil {
                BrainOverviewView(model: model, agentName: model.agentName(app))
            } else {
                Color.clear
            }
        }
        .hermesScreenBackground()
    }
}

/// The overview: what Hermes knows, at a glance.
struct BrainOverviewView: View {
    let model: BrainModel
    let agentName: String

    var body: some View {
        let facts = model.facts
        let notes = model.notes

        List {
            BrainSummaryView(
                summary: BrainSummary(
                    agentName: agentName, facts: facts.count, notes: notes.count,
                    skills: model.skills.value?.count, selfTaught: model.selfTaughtCount)
            )
            .brainPlainRow(top: Spacing.lg, bottom: Spacing.sm)

            Section {
                BrainListHeader("Memory")
                Group {
                    KeyValueRow("About you") { changed(facts, none: "Nothing yet") }
                    KeyValueRow("\(agentName)’s notes") { changed(notes, none: "No notes yet") }
                    if let provider = model.connections.value?.memory?.activeProvider.trimmingCharacters(in: .whitespaces),
                       !provider.isEmpty {
                        KeyValueRow("Kept in", value: BrainNaming.readable(provider))
                    }
                }
                .hermesListRow()
            }

            if model.skills.value?.isEmpty == false {
                let entries = model.skillEntries
                Section {
                    BrainListHeader("Skills")
                    Group {
                        // The three it reaches for most, one to a line.
                        let most = BrainSkillCatalog.ranked(entries).prefix(3).filter { $0.skill.usage > 0 }
                        if !most.isEmpty {
                            KeyValueRow("Most used", value: most.map(\.title).joined(separator: "\n"))
                        }
                        let taught = entries.count { $0.origin == .taughtByOwner }
                        if taught > 0 {
                            KeyValueRow("Taught by you", value: taught.formatted())
                        }
                        let off = entries.count { !$0.skill.enabled }
                        KeyValueRow("Switched off", value: off == 0 ? "None" : off.formatted())
                    }
                    .hermesListRow()
                }
            }

            if let servers = model.connections.value?.servers {
                Section {
                    BrainListHeader("Connections")
                    KeyValueRow("Outside tools", value: Self.tally(servers.map(model.serverIsOn)))
                        .hermesListRow()
                }
            }
        }
        .hermesListStyle()
        .brainDetailColumn()
        .refreshable { await model.reloadAll() }
        .navigationTitle("Overview")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// When a kind of memory last changed, or what to say when there is none of it.
    @ViewBuilder
    private func changed(_ cards: [MemoryCard], none: String) -> some View {
        if cards.isEmpty {
            value(none)
        } else if let date = cards.compactMap(\.timestamp).max() {
            BrainChangedNote(date: date, color: .hermesInk)
                .font(.hermesSubheadline)
        } else {
            value("Not recorded")
        }
    }

    private func value(_ text: String) -> some View {
        Text(text)
            .font(.hermesSubheadline)
            .foregroundStyle(.hermesInk)
    }

    /// "3 of 4 switched on", "All 4 switched on", "1 switched off", "None yet".
    private static func tally(_ switches: [Bool]) -> String {
        let on = switches.count { $0 }
        switch (switches.count, on) {
        case (0, _): return "None yet"
        case (1, _): return on == 1 ? "1 switched on" : "1 switched off"
        case (let all, 0): return "All \(all.formatted()) switched off"
        case (let all, let on) where on == all: return "All \(all.formatted()) switched on"
        case (let all, let on): return "\(on.formatted()) of \(all.formatted()) switched on"
        }
    }
}

#if DEBUG
#Preview("Overview") {
    let model = BrainModel(source: .sample(.full))
    return NavigationStack {
        BrainOverviewView(model: model, agentName: "Hermes")
            .task { await model.reloadAll() }
    }
    .environment(AppModel.preview(status: .connected))
    .tint(.hermesAccent)
}

#Preview("Overview, nothing yet") {
    let model = BrainModel(source: .sample(.empty))
    return NavigationStack {
        BrainOverviewView(model: model, agentName: "Hermes")
            .task { await model.reloadAll() }
    }
    .environment(AppModel.preview(status: .connected))
    .tint(.hermesAccent)
}
#endif
