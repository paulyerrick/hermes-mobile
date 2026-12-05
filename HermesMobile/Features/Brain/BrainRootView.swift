import HermesKit
import SwiftUI

/// Root of the Brain tab: everything Hermes knows about its owner.
///
/// It lists what Hermes knows about the owner, then the notes it keeps for
/// itself, with skills and connections one tap away from the top.
///
/// The tab is one stack on a narrow window and two columns on a wide one (the
/// iPhone Duo's inner display), and the same views serve both. As one stack the
/// list opens with a sentence saying how much Hermes knows. With two columns
/// that sentence heads the overview in the detail column instead
/// (`BrainDetailPlaceholder`), and the list marks the row whose screen is open.
struct BrainRootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.showsDetailColumn) private var showsDetailColumn
    @State private var model: BrainModel
    @State private var query: String
    /// The screen opened from this list: pushed on the stack, or filling the
    /// detail column. Owned here so the list can mark its row.
    @State private var opened: BrainRoute?
    @State private var didOpenLaunchRoute = false

    init() {
        #if DEBUG
        let launch = BrainLaunch.current
        _model = State(initialValue: BrainModel(source: launch.sample.map { BrainSource.sample($0) }))
        _query = State(initialValue: launch.searchText ?? "")
        #else
        _model = State(initialValue: BrainModel())
        _query = State(initialValue: "")
        #endif
    }

    /// For previews: a model already pointed at sample data.
    init(model: BrainModel, query: String = "") {
        _model = State(initialValue: model)
        _query = State(initialValue: query)
    }

    var body: some View {
        // The same three states `LoaderView` gives, spelled out here because its
        // banner for a failed refresh sits at the top, where this screen's large
        // title would vanish under it. That failure is shown at the bottom instead.
        Group {
            if model.graph.value != nil {
                BrainRootList(model: model, query: $query, opened: $opened, agentName: model.agentName(app), refresh: reload)
            } else if let error = model.graph.error {
                ErrorStateView(error: error) { Task { await reload() } }
            } else {
                LoadingView("Loading what \(model.agentName(app)) knows…")
            }
        }
        .hermesScreenBackground()
        // With a screen open beside the list, that screen reports a failed action; once is enough.
        .brainNotice(
            model, showsActions: !(showsDetailColumn && opened != nil),
            refreshFailure: model.graph.value == nil || detailReportsFailedRefresh ? nil : model.graph.error, retry: reload)
        .navigationTitle("Brain")
        .searchable(text: $query, prompt: "Search memories")
        .navigationDestination(item: $opened) { route in
            // A fresh screen for each thing opened: with two columns one row's screen replaces another's in place.
            BrainDestination(model: model, route: route)
                .id(route)
        }
        .onAppear {
            BrainTabModel.shared.adopt(model)
            #if DEBUG
            BrainFoldCheck.startIfAsked()
            #endif
        }
        .task(id: app.changes(.skills)) { await reload() }
    }

    /// True when the screen beside the list is already saying that a refresh failed
    /// and older content is showing. The lists refresh together, so one notice covers both.
    private var detailReportsFailedRefresh: Bool {
        guard showsDetailColumn else { return false }
        switch opened {
        case .skills: return model.skills.value != nil && model.skills.error != nil
        case .connections: return model.connections.value != nil && model.connections.error != nil
        default: return false
        }
    }

    private func reload() async {
        model.connect(app.client)
        await model.reloadAll()
        #if DEBUG
        if !didOpenLaunchRoute, model.graph.value != nil {
            didOpenLaunchRoute = true
            let launch = BrainLaunch.current
            let first = launch.destination(facts: model.facts, notes: model.notes)
            let next = launch.nextStep(facts: model.facts, notes: model.notes)
            opened = first
            // Not tied to this view's task: as one stack the root goes off screen once the first route opens.
            Task {
                try? await Task.sleep(for: .seconds(1))
                if opened == nil, first != nil, !(launch.confirms && launch.parts.contains("forget")) {
                    // Seen once in some sixty launches (and once before this code existed): a screen
                    // opened in the very first moments of a launch was closed again by the time the
                    // window settled. A route is there to show its screen, so open it again.
                    NSLog("Brain: the launch route had closed; opening it again")
                    opened = first
                }
                guard let next else { return }
                try? await Task.sleep(for: .seconds(1))
                switch next {
                case .open(let route): opened = route
                case .close: opened = nil
                }
            }
        }
        #endif
    }
}

/// Builds the screen a route leads to.
struct BrainDestination: View {
    let model: BrainModel
    let route: BrainRoute

    var body: some View {
        switch route {
        case .memory(let card, let opening):
            BrainMemoryDetailView(model: model, card: card, opening: opening)
        case .skills(let filter, let search, let opening):
            BrainSkillsView(model: model, filter: filter, search: search, opening: opening)
        case .skill(let name):
            BrainSkillDetailView(model: model, name: name)
        case .connections(let asking):
            BrainConnectionsView(model: model, asking: asking)
        }
    }
}

// MARK: - The list

private struct BrainRootList: View {
    let model: BrainModel
    @Binding var query: String
    @Binding var opened: BrainRoute?
    let agentName: String
    let refresh: () async -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.showsDetailColumn) private var showsDetailColumn

    private var isSearching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// The row whose screen is open. As one stack the list is only on show while nothing is.
    private var openRow: BrainRootRow? {
        switch opened {
        case nil: .overview
        case .skills: .skills
        case .connections: .connections
        case .memory(let card, _): .memory(model.currentID(of: card))
        // Reached from the skills list or a memory, never from a row here.
        case .skill: nil
        }
    }

    private func open(_ route: BrainRoute, from row: BrainRootRow) {
        // Tapping the row that is already open leaves its screen as it stands.
        guard openRow != row else { return }
        opened = route
    }

    var body: some View {
        let facts = model.facts.filter { BrainMemoryText.matches($0, query: query) }
        let notes = model.notes.filter { BrainMemoryText.matches($0, query: query) }

        List {
            if isSearching {
                if facts.isEmpty && notes.isEmpty {
                    EmptyStateView(
                        symbol: "magnifyingglass", title: "No memories match “\(query)”",
                        message: "Search looks through what \(agentName) knows about you and the notes it keeps.",
                        actionTitle: "Clear search"
                    ) { query = "" }
                    .frame(minHeight: BrainLayout.emptyRegionMinHeight)
                    .brainPlainRow()
                }
                if !facts.isEmpty { factsSection(facts) }
                if !notes.isEmpty { notesSection(notes) }
            } else {
                if !showsDetailColumn {
                    // With two columns the overview beside the list opens with this sentence.
                    BrainSummaryView(
                        summary: BrainSummary(
                            agentName: agentName, facts: facts.count, notes: notes.count,
                            skills: model.skills.value?.count, selfTaught: model.selfTaughtCount),
                        size: .compact
                    )
                    .brainPlainRow(top: Spacing.xs, bottom: Spacing.sm)
                }

                Section {
                    if showsDetailColumn {
                        // The way back to the overview once something else is open.
                        Button {
                            opened = nil
                        } label: {
                            BrainEntryRow(symbol: "brain", title: "Overview", count: nil)
                        }
                        .hermesSelectedRow(openRow == .overview)
                        .accessibilityHint("What \(agentName) knows, at a glance")
                    }
                    Button {
                        open(.skills(), from: .skills)
                    } label: {
                        BrainEntryRow(symbol: "books.vertical", title: "Skills", count: model.skills.value?.count)
                    }
                    .hermesSelectedRow(openRow == .skills)
                    .accessibilityHint("What it knows how to do")
                    Button {
                        open(.connections(), from: .connections)
                    } label: {
                        BrainEntryRow(symbol: "link", title: "Connections", count: model.connections.value?.servers.count)
                    }
                    .hermesSelectedRow(openRow == .connections)
                    .accessibilityHint("Outside tools it can reach")
                }
                .hermesListRow()

                factsSection(facts)
                notesSection(notes)
            }
        }
        .hermesListStyle()
        .refreshable { await refresh() }
    }

    private func factsSection(_ facts: [MemoryCard]) -> some View {
        Section {
            // With two columns the overview says when each kind last changed, and has the room to.
            let changed = isSearching || showsDetailColumn ? nil : facts.compactMap(\.timestamp).max()
            BrainListHeader("About you", count: facts.isEmpty ? nil : facts.count) {
                if let changed, !dynamicTypeSize.isAccessibilitySize {
                    BrainChangedNote(date: changed)
                }
            }
            if let changed, dynamicTypeSize.isAccessibilitySize {
                // No room beside the heading at these sizes, so it gets a line of its own.
                BrainChangedNote(date: changed)
                    .font(.hermesFootnote)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .brainPlainRow(top: 0, bottom: Spacing.xs)
            }
            if facts.isEmpty {
                BrainEmptyNote(
                    "Nothing yet. When \(agentName) learns something lasting about you, like your name or how you like things done, it keeps it here."
                )
            }
            ForEach(facts) { card in
                memoryRow(card, isSecondary: false)
            }
            .hermesListRow()
        }
    }

    private func notesSection(_ notes: [MemoryCard]) -> some View {
        Section {
            BrainListHeader("\(agentName)’s notes", count: notes.isEmpty ? nil : notes.count)
            if notes.isEmpty {
                BrainEmptyNote(
                    "No notes yet. \(agentName) writes notes for itself about your setup and how to get things done."
                )
            }
            ForEach(notes) { card in
                memoryRow(card, isSecondary: true)
            }
            .hermesListRow()
        }
    }

    private func memoryRow(_ card: MemoryCard, isSecondary: Bool) -> some View {
        Button {
            open(.memory(card), from: .memory(card.id))
        } label: {
            HStack(alignment: .center, spacing: Spacing.sm) {
                BrainMemoryRow(card: card, isSecondary: isSecondary, query: query)
                BrainRowChevron(inRootList: true)
            }
            .contentShape(Rectangle())
        }
        .hermesSelectedRow(openRow == .memory(card.id))
    }
}

// MARK: - Pieces

/// The opening sentence: the counted phrases in full ink, the rest quieter.
struct BrainSummaryView: View {
    nonisolated enum Size: Sendable {
        /// Set large, where it is the heading of the screen: the overview.
        case display
        /// A few lines above the root list, which has memories to get to.
        case compact
    }

    let summary: BrainSummary
    var size: Size = .display

    private var sentence: AttributedString {
        summary.parts.reduce(into: AttributedString()) { sentence, part in
            var piece = AttributedString(part.text)
            piece.foregroundColor = part.isStrong ? .hermesInk : .hermesInkTertiary
            sentence += piece
        }
    }

    var body: some View {
        Text(sentence)
            .font(size == .display ? .hermesTitle : .hermesHeadline)
            .lineSpacing(Spacing.xxs)
            .frame(maxWidth: Layout.readableWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Display type is already large; past this size it would fill the screen. Above the
            // list the sentence stops growing sooner: the counts it gives follow at full size.
            .dynamicTypeSize(...(size == .display ? DynamicTypeSize.accessibility1 : .xxxLarge))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(summary.plain)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A way into another Brain screen: what it is and how many are there.
private struct BrainEntryRow: View {
    let symbol: String
    let title: String
    let count: Int?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.md) {
            // At the largest sizes the words need the whole width; the symbol is decoration.
            if !dynamicTypeSize.isAccessibilitySize {
                Image(systemName: symbol)
                    .font(.hermesHeadline)
                    .foregroundStyle(.hermesAccent)
                    .frame(width: BrainLayout.symbolColumn)
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(.hermesHeadline)
                .foregroundStyle(.hermesInk)
            Spacer(minLength: Spacing.sm)
            if let count {
                Text(count, format: .number)
                    .font(.hermesSubheadline)
                    .monospacedDigit()
                    .foregroundStyle(.hermesInkTertiary)
            }
            BrainRowChevron(inRootList: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        // Rules run from the margin like every other row's, not from the text after the symbol.
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }
}

/// One memory in a list: its heading when it has one, then its words, cut to a few lines.
struct BrainMemoryRow: View {
    let card: MemoryCard
    /// Hermes's own notes sit a step back from what it knows about the owner.
    var isSecondary = false
    /// When searching, the row shows the words around the match.
    var query = ""

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.showsDetailColumn) private var showsDetailColumn

    /// Very large type fits few words to a line, so the cut comes later.
    private var extraLines: Int { dynamicTypeSize.isAccessibilitySize ? 3 : 0 }
    /// With two columns the whole memory opens beside the list at a tap, and the
    /// column is short, so what Hermes knows about the owner is cut a line sooner.
    private var factLines: Int { showsDetailColumn ? 2 : 3 }

    var body: some View {
        let text = BrainMemoryText(card)
        VStack(alignment: .leading, spacing: Spacing.xs) {
            if let headline = text.headline {
                Text(BrainSearchHighlight.excerpt(of: headline, matching: query))
                    .font(isSecondary ? .hermesSubheadline.weight(.semibold) : .hermesHeadline)
                    .foregroundStyle(.hermesInk)
                    .lineLimit(2)
                Text(BrainSearchHighlight.excerpt(of: text.detail, matching: query))
                    .font(isSecondary ? .hermesSubheadline : .hermesBody)
                    .foregroundStyle(.hermesInkSecondary)
                    .lineLimit((isSecondary ? 2 : factLines) + extraLines)
            } else {
                Text(BrainSearchHighlight.excerpt(of: text.detail, matching: query))
                    .font(isSecondary ? .hermesSubheadline : .hermesBody)
                    .foregroundStyle(isSecondary ? .hermesInkSecondary : .hermesInk)
                    .lineLimit((isSecondary ? 3 : factLines + 1) + extraLines)
            }
        }
        .lineSpacing(Spacing.xxs)
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// When a kind of memory last changed: the one time the Mac really records.
struct BrainChangedNote: View {
    let date: Date
    var color: Color = .hermesInkTertiary

    var body: some View {
        // One piece of text, so that at large sizes it wraps as a phrase.
        TimelineView(.periodic(from: .now, by: 60)) { context in
            Text("Changed \(RelativeTimeText.string(for: date, relativeTo: context.date, style: .long))")
                .monospacedDigit()
                .foregroundStyle(color)
        }
    }
}

/// What a section says when it has nothing to list.
private struct BrainEmptyNote: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.hermesCallout)
            .foregroundStyle(.hermesInkSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .brainPlainRow(top: Spacing.xs, bottom: Spacing.lg)
    }
}

/// Marks where a search matched, and brings a late match into the visible lines.
nonisolated enum BrainSearchHighlight {
    static func excerpt(of text: String, matching query: String) -> AttributedString {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty, let match = text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) else {
            return AttributedString(text)
        }
        // A match beyond the first few lines would be cut off: start shortly before it instead.
        var shown = text
        if text.distance(from: text.startIndex, to: match.lowerBound) > 90 {
            let back = text.index(match.lowerBound, offsetBy: -40)
            let start = text[back..<match.lowerBound].firstIndex(of: " ").map(text.index(after:)) ?? back
            shown = "…" + text[start...]
        }
        var attributed = AttributedString(shown)
        if let range = attributed.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) {
            attributed[range].foregroundColor = .hermesInk
            attributed[range].backgroundColor = .hermesAccentSoft
        }
        return attributed
    }
}

// MARK: - Previews

#if DEBUG
#Preview("Brain") {
    NavigationStack { BrainRootView(model: BrainModel(source: .sample(.full))) }
        .environment(AppModel.preview(status: .connected))
        .tint(.hermesAccent)
}

#Preview("Brain, nothing yet") {
    NavigationStack { BrainRootView(model: BrainModel(source: .sample(.empty))) }
        .environment(AppModel.preview(status: .connected))
        .tint(.hermesAccent)
}

#Preview("Brain, searching") {
    NavigationStack { BrainRootView(model: BrainModel(source: .sample(.full)), query: "printer") }
        .environment(AppModel.preview(status: .connected))
        .tint(.hermesAccent)
}
#endif
