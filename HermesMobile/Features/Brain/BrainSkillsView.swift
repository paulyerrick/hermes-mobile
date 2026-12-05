import HermesKit
import SwiftUI

/// The skill library: everything Hermes knows how to do, with a switch for each.
///
/// Browsing everything opens with the most used skills, then one group per
/// category. The filter narrows to what Hermes wrote itself, or to what is
/// switched on or off.
struct BrainSkillsView: View {
    let model: BrainModel

    @Environment(AppModel.self) private var app
    @State private var filter: BrainSkillFilter
    @State private var query: String
    /// The skill whose row was tapped, by name. Pushed from here, so with two
    /// columns it opens in the detail column, over this list, with a way back.
    @State private var opened: String?
    /// A skill to push on arrival.
    private let opening: String?
    @State private var didOpen = false

    init(model: BrainModel, filter: BrainSkillFilter = .all, search: String = "", opening: String? = nil) {
        self.model = model
        self.opening = opening
        _filter = State(initialValue: filter)
        _query = State(initialValue: search)
    }

    var body: some View {
        LoaderView(model.skills, loadingLabel: "Loading skills…", retry: reload) { _ in
            list
        }
        .hermesScreenBackground()
        .brainNotice(model)
        #if DEBUG
        .brainFrameMeter()
        #endif
        .navigationTitle("Skills")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search skills")
        .navigationDestination(item: $opened) { BrainDestination(model: model, route: .skill(name: $0)) }
        .task(id: app.changes(.skills)) { await reload() }
    }

    private var list: some View {
        let entries = model.skillEntries
        let sections = BrainSkillCatalog.sections(entries, filter: filter, query: query)

        return List {
            VStack(alignment: .leading, spacing: Spacing.md) {
                Picker("Show", selection: $filter) {
                    ForEach(BrainSkillFilter.allCases) { filter in
                        Text(filter.title).tag(filter)
                    }
                }
                .pickerStyle(.segmented)
                if !entries.isEmpty {
                    Text(tally(entries))
                        .font(.hermesFootnote)
                        .foregroundStyle(.hermesInkSecondary)
                        // Never cut short: at the largest sizes it runs to three lines.
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .brainPlainRow(top: Spacing.sm, bottom: Spacing.sm)

            if sections.isEmpty {
                emptyState(hasSkills: !entries.isEmpty)
                    .frame(minHeight: BrainLayout.emptyRegionMinHeight)
                    .brainPlainRow()
            }

            ForEach(sections) { section in
                Section {
                    BrainListHeader(section.title, count: section.showsCount ? section.entries.count : nil)
                    ForEach(section.entries) { entry in
                        BrainSkillRow(model: model, entry: entry) { opened = entry.skill.name }
                    }
                    .hermesListRow()
                }
            }
        }
        .hermesListStyle()
        .brainDetailColumn()
        .refreshable { await reload() }
        .task { openIfAsked() }
        #if DEBUG
        .task { flipIfAsked() }
        #endif
    }

    /// Pushes the skill a route named, once the list it is pushed from is showing.
    private func openIfAsked() {
        guard !didOpen, let opening else { return }
        didOpen = true
        opened = opening
        #if DEBUG
        // `skills/open/top`: the most used skill, for opening one without knowing its name.
        if opening == "top" { opened = BrainSkillCatalog.ranked(model.skillEntries).first?.skill.name }
        // `skills/open/<name>/back`: then go back, as the back button does, to check the list is still there.
        guard BrainLaunch.current.parts.contains("back") else { return }
        Task {
            try? await Task.sleep(for: .seconds(2))
            opened = nil
        }
        #endif
    }

    /// "86 skills. Hermes wrote 15 of them itself. 3 are switched off."
    private func tally(_ entries: [BrainSkillEntry]) -> String {
        var sentences = [BrainNaming.counted(entries.count, "skill", "skills") + "."]
        let selfTaught = entries.count { $0.origin == .selfTaught }
        if selfTaught > 0 {
            sentences.append(
                selfTaught == entries.count
                    ? "\(model.agentName(app)) wrote all of them itself."
                    : "\(model.agentName(app)) wrote \(selfTaught.formatted()) of them itself.")
        }
        let off = entries.count { !$0.skill.enabled }
        if off > 0 { sentences.append(off == 1 ? "1 is switched off." : "\(off.formatted()) are switched off.") }
        return sentences.joined(separator: " ")
    }

    @ViewBuilder
    private func emptyState(hasSkills: Bool) -> some View {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !hasSkills {
            EmptyStateView(
                symbol: "books.vertical", title: "No skills yet",
                message: "Skills that come with \(model.agentName(app)), ones you install and ones it writes for itself are listed here.")
        } else if !search.isEmpty {
            EmptyStateView(
                symbol: "magnifyingglass", title: "No skills match “\(search)”",
                message: filter == .all ? "Try a different word." : "Nothing under “\(filter.spokenTitle)” matches. Try a different word, or look in all skills.",
                actionTitle: "Clear search"
            ) { query = "" }
        } else {
            switch filter {
            case .learned:
                EmptyStateView(
                    symbol: "sparkles", title: "Nothing self-taught yet",
                    message: "When \(model.agentName(app)) works out how to do something and writes it down as a skill, it shows up here.")
            case .off:
                EmptyStateView(
                    symbol: "switch.2", title: "Every skill is on",
                    message: "A skill you switch off is listed here. \(model.agentName(app)) won’t use it until you switch it back on.")
            case .on, .all:
                EmptyStateView(
                    symbol: "switch.2", title: "Every skill is off",
                    message: "\(model.agentName(app)) can’t use a skill while it is switched off. Switch one back on under Off.")
            }
        }
    }

    private func reload() async {
        model.connect(app.client)
        async let skills: Void = model.reloadSkills()
        // The learning record says which skills Hermes wrote; without it the list still works.
        async let graph: Void = model.reloadGraph()
        _ = await (skills, graph)
    }

    #if DEBUG
    /// `sample/…/skills/flip/<name>`: flips that skill's switch on sample data, to watch it settle or roll back.
    private func flipIfAsked() {
        guard model.isSample, let name = BrainLaunch.current.value(after: "flip"),
              let entry = model.skillEntry(named: name), model.skillSwitches[name] == nil
        else { return }
        model.setSkill(name, enabled: !entry.skill.enabled)
    }
    #endif
}

/// One skill: its name in words, what it does, how much it is used, and its switch.
struct BrainSkillRow: View {
    let model: BrainModel
    let entry: BrainSkillEntry
    let open: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // Two controls share the row: the words open the skill, the switch turns it on or off.
        // A `NavigationLink` beside a `Toggle` never fires in a list row, so the words are a button.
        // At the largest text sizes the switch drops under the words instead of squeezing them.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.md))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Spacing.md))
        layout {
            Button(action: open) {
                HStack(alignment: .center, spacing: Spacing.sm) {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text(entry.title)
                            .font(.hermesHeadline)
                            .foregroundStyle(entry.skill.enabled ? .hermesInk : .hermesInkSecondary)
                        if !entry.summary.isEmpty {
                            Text(entry.summary)
                                .font(.hermesSubheadline)
                                .foregroundStyle(.hermesInkSecondary)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 4 : 2)
                        }
                        meta
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    BrainRowChevron()
                }
                .multilineTextAlignment(.leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the skill")
            BrainSkillSwitch(model: model, entry: entry)
        }
    }

    private var meta: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.xxs))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Spacing.sm))
        return layout {
            Text(BrainNaming.usage(entry.skill.usage))
                .font(.hermesFootnote)
                .foregroundStyle(.hermesInkTertiary)
            BrainOriginMark(origin: entry.origin)
            if entry.skill.locked {
                Label("Locked on the Mac", systemImage: "lock.fill")
                    .labelStyle(BrainTightLabelStyle())
                    .font(.hermesLabel)
                    .foregroundStyle(.hermesInkTertiary)
            } else if !entry.skill.enabled {
                Text("Off")
                    .font(.hermesLabel)
                    .foregroundStyle(.hermesInkTertiary)
            }
        }
        .padding(.top, Spacing.xxs)
    }
}

#if DEBUG
#Preview("Skills") {
    let model = BrainModel(source: .sample(.full))
    return NavigationStack { BrainSkillsView(model: model) }
        .environment(AppModel.preview(status: .connected))
        .tint(.hermesAccent)
}

#Preview("Skills, nothing matches") {
    let model = BrainModel(source: .sample(.full))
    return NavigationStack { BrainSkillsView(model: model, search: "zeppelin") }
        .environment(AppModel.preview(status: .connected))
        .tint(.hermesAccent)
}

#Preview("Skills, none") {
    let model = BrainModel(source: .sample(.empty))
    return NavigationStack { BrainSkillsView(model: model, filter: .learned) }
        .environment(AppModel.preview(status: .connected))
        .tint(.hermesAccent)
}
#endif
