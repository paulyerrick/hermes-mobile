import HermesKit
import SwiftUI

/// Root of the Threads tab: every thread across all bots, most recently active
/// first, with search, a filter, and the edits a thread list needs.
///
/// With several Macs paired, the list has one part per Mac (the active one first),
/// each with its own sections, and every row remembers which Mac it is on: opening
/// it, editing it and its chat all go to that Mac.
struct ThreadsRootView: View {
    @Environment(AppModel.self) private var app
    @State private var model = ThreadListModel()
    /// The thread on screen: pushed in the one-stack layout, in the detail column
    /// when there are two. The only navigation state, so it carries over when the
    /// layout changes under a running app (an iPhone Duo opening or closing).
    @State private var opened: ThreadsOpenedChat?
    /// False for the tab's first moments on screen; see `show(_:)`.
    @State private var hasSettled = false
    /// A thread asked for before then.
    @State private var waitingToOpen: ThreadsOpenedChat?
    /// What `show(_:)` last put on screen and when; see `showAgainIfDropped(_:)`.
    @State private var lastShown: ShownThread?
    @State private var query = ""
    @State private var isSearchPresented = false
    @State private var renaming: SessionSummary?
    @State private var renameText = ""
    @State private var deleting: SessionSummary?
    #if DEBUG
    @State private var debugShowsMarkdown = false
    #endif

    private var isSearching: Bool { query.threadsTrimmed != nil }

    var body: some View {
        content
            .hermesScreenBackground()
            .navigationTitle("Threads")
            .searchable(
                text: $query, isPresented: $isSearchPresented, placement: .navigationBarDrawer(displayMode: .automatic),
                prompt: "Search titles and messages")
            .toolbar { toolbarContent }
            .navigationDestination(item: $opened) { opened in
                ChatView(chat: opened.chat, summary: opened.summary)
                    // Beside the list, one thread replaces another without the screen
                    // being popped first. Each thread is its own screen with its own
                    // draft, scroll position and details, never the last one's.
                    .id(opened.id)
            }
            // At the bottom, where it is on screen however far the list is scrolled
            // (a top inset here pushes the large title out of the navigation bar).
            .safeAreaInset(edge: .bottom, spacing: 0) { failureBanner }
            .task(id: ReloadKey(changes: app.changes(.sessions), filter: model.filter)) { await reload() }
            .task(id: query) { await searchAfterPause() }
            .task { await settle() }
            .onChange(of: app.threadToOpen?.id, initial: true) { openRequestedThread() }
            .onChange(of: ThreadsCompose.shared.request) { startRequestedThread() }
            .onChange(of: opened) { old, new in
                guard let old, new == nil, !showAgainIfDropped(old) else { return }
                // Coming back from a thread: it may have a new title, a new reply, a pin.
                Task { await reload() }
            }
            .alert("Rename thread", isPresented: isRenaming) {
                TextField("Title", text: $renameText)
                Button("Cancel", role: .cancel) {}
                Button("Rename") { commitRename() }
                    .disabled(renameText.threadsTrimmed == nil)
            } message: {
                Text("Each thread needs its own title.")
            }
            #if DEBUG
            .navigationDestination(isPresented: $debugShowsMarkdown) { ThreadsMarkdownCheckView() }
            .task { await runDebugRoute() }
            .task { runDebugFold() }
            #endif
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        if isSearching {
            searchResults
        } else {
            LoaderView(model.threads, loadingLabel: "Loading threads…", retry: { await reload() }) { _ in
                threadList
            }
        }
    }

    @ViewBuilder private var threadList: some View {
        if app.threadsHasSeveralMacs {
            macsThreadList
        } else {
            oneMacThreadList
        }
    }

    @ViewBuilder private var oneMacThreadList: some View {
        let sections = ThreadListGrouping.sections(for: model.visibleThreads)
        if sections.isEmpty {
            if model.isSwitchingFilter {
                LoadingView("Loading threads…")
            } else {
                ScrollView {
                    emptyState
                        .containerRelativeFrame(.vertical)
                }
                .refreshable { await reload(refreshingCounts: true) }
            }
        } else {
            List {
                if !model.filter.isDefault { filterSummary }
                ForEach(sections) { section in
                    Section {
                        ForEach(section.threads) { thread in row(thread, showsPin: section.group != .pinned) }
                    } header: {
                        sectionHeader(SectionHeader(section.group.title))
                    }
                    .listSectionSeparator(.hidden)
                }
                pageFooter(for: app.threadsMacs.first)
                listFooter
            }
            .hermesListStyle()
            .threadsCompactSections()
            .refreshable { await reload(refreshingCounts: true) }
        }
    }

    /// Several Macs: a part per Mac, the active one first, each with its own
    /// sections. A Mac that does not answer says so in one quiet line.
    @ViewBuilder private var macsThreadList: some View {
        let macs = app.threadsMacs
        let shown = Set(macs.filter(\.showsThreads).map(\.id))
        let byMac = ThreadListGrouping.sectionsByMac(
            for: model.visibleThreads.filter { shown.contains($0.instanceID ?? macs.first?.id) }, unmarked: macs.first?.id)
        let everyMacAnswered = macs.allSatisfy { $0.showsThreads && model.failure(for: $0.id) == nil }
        if byMac.isEmpty, everyMacAnswered {
            if model.isSwitchingFilter {
                LoadingView("Loading threads…")
            } else {
                ScrollView {
                    emptyState
                        .containerRelativeFrame(.vertical)
                }
                .refreshable { await reload(refreshingCounts: true) }
            }
        } else {
            List {
                if !model.filter.isDefault { filterSummary }
                ForEach(macs) { mac in
                    let sections = byMac[mac.id] ?? []
                    Section {
                        macNote(mac, isEmpty: sections.isEmpty)
                    } header: {
                        macHeader(mac)
                    }
                    .listSectionSeparator(.hidden)
                    ForEach(sections) { section in
                        Section {
                            ForEach(section.threads) { thread in row(thread, showsPin: section.group != .pinned) }
                        } header: {
                            sectionHeader(SectionHeader(section.group.title))
                        }
                        .listSectionSeparator(.hidden)
                    }
                    if mac.showsThreads { pageFooter(for: mac) }
                }
                listFooter
            }
            .hermesListStyle()
            .threadsCompactSections()
            .refreshable { await reload(refreshingCounts: true) }
        }
    }

    /// The heading of one Mac's part of the list.
    private func macHeader(_ mac: ThreadsMac) -> some View {
        HStack(spacing: Spacing.sm) {
            StatusDot(Self.dot(for: mac))
            Text(mac.name)
                .font(.hermesHeadline)
                .foregroundStyle(.hermesInk)
                .lineLimit(1)
            if mac.isActive {
                Text("In use")
                    .font(.hermesCaption)
                    .foregroundStyle(.hermesInkTertiary)
            }
            Spacer(minLength: 0)
        }
        .textCase(nil)
        .padding(.top, Spacing.lg)
        .padding(.bottom, Spacing.xxs)
        .listRowInsets(EdgeInsets(top: 0, leading: Layout.screenMargin, bottom: 0, trailing: Layout.screenMargin))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityLabel(mac.isActive ? "\(mac.name), in use" : mac.name)
    }

    /// One quiet line under a Mac's heading when its threads are not listed.
    @ViewBuilder private func macNote(_ mac: ThreadsMac, isEmpty: Bool) -> some View {
        let failed = mac.showsThreads && model.failure(for: mac.id) != nil
        let note: String? =
            if mac.needsRepairing {
                "Needs pairing again. Its threads show once it is paired."
            } else if !mac.showsThreads {
                mac.status == .connecting ? "Connecting…" : "Offline. Its threads show when it is back."
            } else if failed {
                switch (mac.status, isEmpty) {
                case (.connected, true): "Couldn’t load its threads."
                case (.connected, false): "Couldn’t refresh its threads. Showing what was loaded earlier."
                case (_, true): "Offline. Its threads show when it is back."
                case (_, false): "Offline. Showing what was loaded earlier."
                }
            } else if isEmpty, model.page(for: mac.id) != nil {
                "No threads here."
            } else {
                nil
            }
        if let note {
            HStack(spacing: Spacing.sm) {
                Text(note)
                    .font(.hermesFootnote)
                    .foregroundStyle(.hermesInkTertiary)
                Spacer(minLength: Spacing.sm)
                if failed {
                    Button("Try again") {
                        app.retryConnection()
                        Task { await reload() }
                    }
                    .buttonStyle(.borderless)
                    .font(.hermesFootnote.weight(.semibold))
                }
            }
            .hermesListRow()
            .listRowSeparator(.hidden)
        }
    }

    private static func dot(for mac: ThreadsMac) -> StatusDot.Status {
        if mac.needsRepairing { return .warn }
        switch mac.status {
        case .connected: return .ok
        case .connecting: return .busy
        case .offline: return .error
        }
    }

    @ViewBuilder private var emptyState: some View {
        if let source = model.filter.source {
            EmptyStateView(
                symbol: source.symbol, title: "No threads from \(source.title)",
                message: model.filter.includesArchived
                    ? "Threads that start there will be listed here."
                    : "Threads that start there will be listed here. Archived threads are hidden.",
                actionTitle: "Show all threads") { model.filter = ThreadListFilter() }
        } else {
            EmptyStateView(
                symbol: "bubble.left.and.bubble.right", title: "No threads yet",
                message: "Every conversation with \(app.threadsAgentName) shows up here, wherever it started: Telegram, the desktop app, a schedule. You can start one from this phone.",
                actionTitle: "New thread") { startNewThread(profile: nil) }
        }
    }

    /// A section heading with only as much room around it as it needs: on a short
    /// screen the list's default heading spacing costs a row per section.
    private func sectionHeader(_ header: some View) -> some View {
        header
            .padding(.top, Spacing.md)
            .padding(.bottom, Spacing.xs)
            .listRowInsets(EdgeInsets(top: 0, leading: Layout.screenMargin, bottom: 0, trailing: Layout.screenMargin))
    }

    private var filterSummary: some View {
        HStack(spacing: Spacing.sm) {
            if let source = model.filter.source { SourceBadge(source) }
            Text(filterSummaryText)
                .font(.hermesFootnote)
                .foregroundStyle(.hermesInkSecondary)
            Spacer(minLength: Spacing.sm)
            Button("Show all") { model.filter = ThreadListFilter() }
                .buttonStyle(.borderless)
                .font(.hermesFootnote.weight(.semibold))
        }
        .hermesListRow()
        .listRowSeparator(.hidden)
    }

    private var filterSummaryText: String {
        var parts: [String] = []
        if let total = model.matchingTotal { parts.append(total == 1 ? "1 thread" : "\(total.formatted()) threads") }
        if model.filter.includesScheduledRuns, model.filter.source == nil { parts.append("including scheduled runs") }
        if model.filter.includesArchived { parts.append("including archived") }
        return parts.joined(separator: ", ")
    }

    /// Loads one Mac's next page when it scrolls into view.
    @ViewBuilder private func pageFooter(for mac: ThreadsMac?) -> some View {
        if let mac, let page = model.page(for: mac.id), page.hasMore, let source = mac.source {
            Group {
                if model.loadMoreError(for: mac.id) != nil {
                    Button("Couldn’t load more threads. Try again") { Task { await model.loadMore(from: source) } }
                        .buttonStyle(.borderless)
                        .font(.hermesFootnote.weight(.semibold))
                } else {
                    ProgressView()
                        .accessibilityLabel("Loading more threads")
                }
            }
            .frame(maxWidth: .infinity, minHeight: Layout.minTapTarget)
            .hermesListRow()
            .listRowSeparator(.hidden)
            .task(id: FooterKey(offset: page.nextOffset, loadedAt: model.threads.loadedAt)) {
                guard model.loadMoreError(for: mac.id) == nil else { return }
                await model.loadMore(from: source)
            }
        }
    }

    @ViewBuilder private var listFooter: some View {
        if let content = model.threads.value, content.filter == model.filter {
            if content.hasMore {
                // Each Mac's own footer loads its next page.
                EmptyView()
            } else if content.threads.count > ThreadListModel.pageSize / 2 {
                Text(content.total == 1 ? "1 thread" : "\(content.total.formatted()) threads")
                    .font(.hermesCaption)
                    .foregroundStyle(.hermesInkTertiary)
                    .frame(maxWidth: .infinity)
                    .hermesListRow()
                    .listRowSeparator(.hidden)
            }
            if !content.hasMore, model.filter.hidesScheduledRuns, let hidden = model.sourceCounts[.cron], hidden > 0 {
                Button(hidden == 1 ? "1 scheduled run is hidden. Show it" : "\(hidden.formatted()) scheduled runs are hidden. Show them") {
                    model.filter.includesScheduledRuns = true
                }
                .buttonStyle(.borderless)
                .font(.hermesFootnote.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: Layout.minTapTarget)
                .hermesListRow()
                .listRowSeparator(.hidden)
            }
        }
    }

    // MARK: Search

    @ViewBuilder private var searchResults: some View {
        let titleMatches = model.titleMatches(for: query)
        let hits = model.messageHits(excluding: titleMatches)
        let isWaiting = model.search.value == nil && model.search.error == nil
        if titleMatches.isEmpty, hits.isEmpty, !isWaiting, model.search.error == nil {
            EmptyStateView(
                symbol: "magnifyingglass", title: "No matches",
                message: "Nothing in thread titles or messages matches “\(query.threadsTrimmed ?? query)”.")
        } else {
            List {
                if !titleMatches.isEmpty {
                    Section {
                        ForEach(titleMatches, id: \.threadKey) { thread in row(thread, namingMac: true) }
                    } header: {
                        sectionHeader(SectionHeader("Titles", count: titleMatches.count))
                    }
                }
                Section {
                    if let error = model.search.error {
                        InlineBanner(
                            .warning, "Couldn’t search messages", message: error.localizedDescription, actionTitle: "Try again"
                        ) { Task { await model.runSearch(query, from: app.threadsSources) } }
                            .hermesListRow()
                            .listRowSeparator(.hidden)
                    } else if isWaiting {
                        HStack(spacing: Spacing.md) {
                            ProgressView()
                            Text("Searching messages…")
                                .font(.hermesSubheadline)
                                .foregroundStyle(.hermesInkSecondary)
                        }
                        .hermesListRow()
                        .listRowSeparator(.hidden)
                    } else if hits.isEmpty {
                        Text("No messages match.")
                            .font(.hermesSubheadline)
                            .foregroundStyle(.hermesInkSecondary)
                            .hermesListRow()
                            .listRowSeparator(.hidden)
                    } else {
                        ForEach(hits, id: \.session.threadKey) { hit in
                            row(hit.session, snippet: ThreadSearchText.parts(of: hit.snippet), namingMac: true)
                        }
                    }
                } header: {
                    sectionHeader(SectionHeader("In messages", count: hits.isEmpty ? nil : hits.count))
                }
            }
            .hermesListStyle()
            .threadsCompactSections()
        }
    }

    private func searchAfterPause() async {
        let sources = app.threadsSources
        guard !sources.isEmpty, query.threadsTrimmed != nil else {
            model.clearSearch()
            return
        }
        // Wait for a pause in typing before asking the Macs.
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        await model.runSearch(query, from: sources)
    }

    // MARK: Rows

    /// - Parameter namingMac: names the row's Mac, where several are paired and the
    ///   row is not under its Mac's heading (search results).
    private func row(_ thread: SessionSummary, snippet: [ThreadSnippetPart]? = nil, showsPin: Bool = true, namingMac: Bool = false) -> some View {
        let isBusy = model.isBusy(thread)
        return Button {
            open(thread)
        } label: {
            ThreadRow(
                thread: thread, isWorking: app.threadsIsWorking(thread),
                botName: botName(for: thread), macName: namingMac ? macName(for: thread) : nil, snippet: snippet, showsPin: showsPin)
        }
        // The thread showing in the detail column. A new thread has no row until its
        // first message creates it on the Mac; from then on its row is marked too.
        .hermesSelectedRow(isOpen(thread))
        .hermesListRow()
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            pinButton(thread).tint(.hermesAccent)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            // Not `role: .destructive`: the row must stay until the deletion is confirmed.
            Button { deleting = thread } label: { Label("Delete", systemImage: "trash") }
                .tint(.hermesError)
            archiveButton(thread).tint(.hermesViolet)
            renameButton(thread).tint(.hermesInkTertiary)
        }
        .contextMenu {
            pinButton(thread)
            renameButton(thread)
            archiveButton(thread)
            Button {
                perform(on: thread) { client in await model.setUnread(thread, to: !thread.unread, using: client) }
            } label: {
                Label(thread.unread ? "Mark as read" : "Mark as unread", systemImage: thread.unread ? "envelope.open" : "envelope.badge")
            }
            Divider()
            Button(role: .destructive) { deleting = thread } label: { Label("Delete…", systemImage: "trash") }
        }
        // On the row itself, so the question appears next to the thread it is about.
        .confirmationDialog("Delete “\(thread.displayTitle)”?", isPresented: isDeleting(thread), titleVisibility: .visible) {
            Button("Delete thread", role: .destructive) {
                perform(on: thread) { client in await model.delete(thread, using: client) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The thread and all of its messages are removed from Hermes on your Mac. This can’t be undone.")
        }
        .disabled(isBusy)
    }

    private func pinButton(_ thread: SessionSummary) -> some View {
        Button {
            perform(on: thread) { client in await model.setPinned(thread, to: !thread.pinned, using: client) }
        } label: {
            Label(thread.pinned ? "Unpin" : "Pin", systemImage: thread.pinned ? "pin.slash" : "pin")
        }
    }

    private func archiveButton(_ thread: SessionSummary) -> some View {
        Button {
            perform(on: thread) { client in await model.setArchived(thread, to: !thread.archived, using: client) }
        } label: {
            Label(thread.archived ? "Unarchive" : "Archive", systemImage: thread.archived ? "tray.and.arrow.up" : "archivebox")
        }
    }

    private func renameButton(_ thread: SessionSummary) -> some View {
        Button {
            startRenaming(thread, suggesting: thread.displayTitle)
        } label: {
            Label("Rename", systemImage: "pencil")
        }
    }

    private func botName(for thread: SessionSummary) -> String? {
        #if DEBUG
        if ThreadsDebug.usesSampleList { return thread.profile?.capitalized }
        #endif
        return app.threadsBotName(for: thread)
    }

    private func macName(for thread: SessionSummary) -> String? {
        let macs = app.threadsMacs
        guard macs.count > 1 else { return nil }
        let id = thread.instanceID ?? macs.first?.id
        return macs.first { $0.id == id }?.name
    }

    /// The thread is the one open beside the list.
    private func isOpen(_ thread: SessionSummary) -> Bool {
        guard let opened, opened.chat.storedSessionID == thread.id else { return false }
        let active = app.threadsMacs.first?.id
        return (opened.instanceID ?? active) == (thread.instanceID ?? active)
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) { filterMenu }
        ToolbarItem(placement: .primaryAction) { composeButton }
    }

    private var filterMenu: some View {
        @Bindable var model = model
        return Menu {
            Picker("Started from", selection: $model.filter.source) {
                Label("All threads", systemImage: "tray.full")
                    .tag(ThreadSource?.none)
                ForEach(model.sourceOptions) { option in
                    Label {
                        Text(option.source.title)
                        if let count = option.count {
                            Text(count == 1 ? "1 thread" : "\(count.formatted()) threads")
                        }
                    } icon: {
                        Image(systemName: option.source.symbol)
                    }
                    .tag(ThreadSource?.some(option.source))
                }
            }
            Divider()
            Toggle(isOn: $model.filter.includesScheduledRuns) {
                Label("Include scheduled runs", systemImage: "calendar.badge.clock")
            }
            .disabled(model.filter.source != nil)
            Toggle(isOn: $model.filter.includesArchived) {
                Label("Include archived", systemImage: "archivebox")
            }
        } label: {
            Image(systemName: model.filter.isDefault ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
        }
        .accessibilityLabel("Filter threads")
        .accessibilityValue(filterAccessibilityValue)
    }

    private var filterAccessibilityValue: String {
        var parts = [model.filter.source.map { "Started from \($0.title)" } ?? "All threads"]
        if model.filter.source == nil {
            parts.append(model.filter.includesScheduledRuns ? "including scheduled runs" : "scheduled runs hidden")
        }
        if model.filter.includesArchived { parts.append("including archived") }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder private var composeButton: some View {
        if app.threadsHasSeveralMacs {
            // More than one Mac: ask which one (and which bot there) the thread is on.
            let targets = app.threadsComposeTargets
            Menu {
                ForEach(app.threadsMacs.filter(\.canStartThreads)) { mac in
                    Section(mac.isActive ? "On \(mac.name) (in use)" : "On \(mac.name)") {
                        ForEach(targets.filter { $0.instanceID == mac.id }) { target in
                            Button(target.botName ?? "New thread") { startNewThread(profile: target.profile, instanceID: target.instanceID) }
                        }
                    }
                }
            } label: {
                Image(systemName: "square.and.pencil")
            }
            .accessibilityLabel("New thread")
        } else if app.threadsHasSeveralBots {
            // More than one bot: ask which one the new thread is with.
            Menu {
                Section("New thread with") {
                    ForEach(app.profiles) { bot in
                        Button(bot.title) { startNewThread(profile: bot.name) }
                    }
                }
            } label: {
                Image(systemName: "square.and.pencil")
            }
            .accessibilityLabel("New thread")
        } else {
            Button {
                startNewThread(profile: nil)
            } label: {
                Image(systemName: "square.and.pencil")
            }
            .accessibilityLabel("New thread")
        }
    }

    // MARK: Failure banner

    @ViewBuilder private var failureBanner: some View {
        if let failure = model.actionFailure {
            let retriesRename = failure.renaming != nil
            InlineBanner(
                .error, failure.title, message: failure.message, actionTitle: retriesRename ? "Choose another title" : "Dismiss"
            ) {
                if let thread = failure.renaming { startRenaming(thread, suggesting: failure.attemptedTitle ?? thread.displayTitle) }
                model.actionFailure = nil
            }
            .padding(.horizontal, Layout.screenMargin)
            .padding(.vertical, Spacing.sm)
            .background(.hermesBackground)
            .task(id: failure.id) {
                // A failure nobody acted on clears itself.
                try? await Task.sleep(for: .seconds(12))
                if !Task.isCancelled, model.actionFailure?.id == failure.id { model.actionFailure = nil }
            }
        }
    }

    // MARK: Actions

    private func reload(refreshingCounts: Bool = false) async {
        let sources = app.threadsSources
        guard !sources.isEmpty else { return }
        #if DEBUG
        if ThreadsDebug.usesSampleList { return }
        #endif
        async let counts: Void = model.refreshSourceCounts(from: sources, force: refreshingCounts)
        await model.reload(from: sources)
        await counts
    }

    /// Runs an edit against the Mac `thread` is on.
    private func perform(on thread: SessionSummary, _ action: @escaping @MainActor (HermesClient) async -> Void) {
        guard let client = app.threadsClient(for: thread) else { return }
        Task { await action(client) }
    }

    private func open(_ thread: SessionSummary, markingRead: Bool = true) {
        guard let chat = app.threadsChat(for: thread) else {
            model.actionFailure = .init(title: "Couldn’t open “\(thread.displayTitle)”", message: HermesError.notConnected.localizedDescription)
            return
        }
        show(chat)
        if markingRead, thread.unread {
            perform(on: thread) { client in await model.setUnread(thread, to: false, using: client, reportingFailure: false) }
        }
    }

    private func openRequestedThread() {
        guard app.threadToOpen != nil, let thread = app.consumeThreadToOpen() else { return }
        open(thread)
    }

    /// A new thread on the Mac `instanceID` names (the active one by default).
    private func startNewThread(profile: String?, instanceID: UUID? = nil) {
        guard let chat = app.threadsNewChat(profile: profile, instanceID: instanceID) else {
            model.actionFailure = .init(title: "Couldn’t start a thread", message: HermesError.notConnected.localizedDescription)
            return
        }
        show(chat)
    }

    /// The detail column's placeholder asked for a new thread.
    private func startRequestedThread() {
        guard let request = ThreadsCompose.shared.take() else { return }
        startNewThread(profile: request.profile, instanceID: request.instanceID)
    }

    /// Puts a thread on screen.
    ///
    /// While the tab is still being put on screen, the split view drops a push when
    /// it is showing two columns. A thread asked for that early (one handed over
    /// from another tab that opens this tab for the first time, a launch route)
    /// waits here until the tab has settled.
    private func show(_ chat: ThreadsOpenedChat) {
        if hasSettled {
            lastShown = ShownThread(chat: chat)
            opened = chat
        } else {
            waitingToOpen = chat
        }
    }

    /// The navigation container can undo a push it is handed while busy with
    /// something else: its toolbar changing as the connection comes up, the list
    /// arriving, the layout changing. That happens within a moment of the push,
    /// sooner than anyone could have opened a thread and gone back, so a thread
    /// that vanishes that fast is put on screen again.
    private func showAgainIfDropped(_ chat: ThreadsOpenedChat) -> Bool {
        guard var shown = lastShown, shown.chat == chat, shown.retries < 4,
              Date.now.timeIntervalSince(shown.at) < 0.3
        else { return false }
        shown.retries += 1
        lastShown = shown
        Task {
            try? await Task.sleep(for: .milliseconds(150))
            guard opened == nil, lastShown?.chat == chat else { return }
            lastShown?.at = .now
            opened = chat
        }
        return true
    }

    private func settle() async {
        guard !hasSettled else { return }
        try? await Task.sleep(for: .milliseconds(150))
        guard !Task.isCancelled else { return }
        hasSettled = true
        if let chat = waitingToOpen {
            waitingToOpen = nil
            show(chat)
        }
    }

    private func startRenaming(_ thread: SessionSummary, suggesting title: String) {
        renameText = title
        renaming = thread
    }

    private func commitRename() {
        guard let thread = renaming else { return }
        let title = renameText
        perform(on: thread) { client in await model.rename(thread, to: title, using: client) }
    }

    private var isRenaming: Binding<Bool> {
        Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
    }

    private func isDeleting(_ thread: SessionSummary) -> Binding<Bool> {
        Binding(
            get: { deleting?.isSameThread(as: thread) == true },
            set: { isPresented in
                if !isPresented, deleting?.isSameThread(as: thread) == true { deleting = nil }
            })
    }

    private struct ShownThread {
        var chat: ThreadsOpenedChat
        var at = Date.now
        var retries = 0
    }

    private struct ReloadKey: Hashable {
        var changes: Int
        var filter: ThreadListFilter
    }

    private struct FooterKey: Hashable {
        var offset: Int
        var loadedAt: Date?
    }
}

private extension View {
    /// Lets the thread list's section headings set their own height and spacing.
    func threadsCompactSections() -> some View {
        environment(\.defaultMinListHeaderHeight, 0)
            .listSectionSpacing(0)
    }
}

/// A thread pushed onto the tab's stack, with the row it was opened from.
struct ThreadsOpenedChat: Identifiable, Hashable {
    let chat: ChatSession
    /// The list row, or nil for a thread that does not exist on the Mac yet.
    let summary: SessionSummary?
    /// The Mac the thread is on; nil for the active one (or a made-up install).
    var instanceID: UUID?

    var id: UUID { chat.id }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.chat.id == rhs.chat.id }
    nonisolated func hash(into hasher: inout Hasher) { hasher.combine(chat.id) }
}

// MARK: - Debug routes

#if DEBUG
extension ThreadsRootView {
    /// `-debugTab threads -debugRoute <route>`: reach a screen or state at launch
    /// without taps. The routes are listed in `ThreadsDebug`.
    private func runDebugRoute() async {
        guard !ThreadsDebug.didRunRoute else { return }
        ThreadsDebug.didRunRoute = true
        // The showcase list is here whichever tab the route was meant for.
        if ThreadsShowcase.isActive { showShowcaseList() }
        if let next = ThreadsDebug.thenRoute {
            // Not part of this view's task, which a change of layout restarts.
            Task {
                try? await Task.sleep(for: .seconds(ThreadsDebug.thenAfter))
                await runDebugRoute(next)
            }
        }
        // A push made while the split view is still collapsing is dropped, so let it finish.
        if ThreadsDebug.has("startfolded") { try? await Task.sleep(for: .seconds(1.5)) }
        await runDebugRoute(DebugLaunchOptions.routeParts)
    }

    private func runDebugRoute(_ parts: [String]) async {
        guard let command = parts.first else { return }
        let argument = parts.dropFirst().joined(separator: "/")

        switch command {
        case "open":
            guard let thread = await debugThread(named: argument) else { return }
            var readOnly = thread
            readOnly.isActive = false  // never attach to a turn in one of the owner's threads
            open(readOnly, markingRead: false)
        case "new":
            startNewThread(profile: nil)
        case "compose":
            ThreadsCompose.shared.newThread(profile: nil)
        case "sample":
            if parts.dropFirst().first == "showcase" {
                openShowcaseThread(parts.dropFirst(2).first)
            } else if argument == "instances" {
                // Made-up rows on both made-up Macs (`DebugInstances`); the offline one's are not shown.
                let threads = ThreadsSamples.threadsOnTwoMacs
                var content = ThreadListModel.Content(filter: model.filter)
                content.threads = threads
                for id in [DebugInstances.studioID, DebugInstances.laptopID] {
                    let count = threads.count(where: { $0.instanceID == id })
                    content.pages[id] = .init(total: count, nextOffset: count)
                }
                model.threads.set(content)
            } else if argument == "list" || argument == "empty" {
                model.threads.set(.init(
                    filter: model.filter, threads: argument == "list" ? ThreadsSamples.threads : [],
                    total: argument == "list" ? ThreadsSamples.threads.count : 0, nextOffset: ThreadsSamples.threads.count))
                // Edits on made-up rows, to watch one fail and roll back: the Mac has no such threads.
                if argument == "list", let client = app.client {
                    if ThreadsDebug.has("samplepin") { await model.setPinned(ThreadsSamples.threads[4], to: true, using: client) }
                    if ThreadsDebug.has("sampledelete") { await model.delete(ThreadsSamples.threads[2], using: client) }
                }
            } else if let client = app.client, let chat = ThreadsSamples.chat(argument, client: client) {
                show(chat)
            }
        case "search":
            query = argument
            isSearchPresented = true
        case "filter":
            if !argument.isEmpty, argument != "all" { model.filter.source = ThreadSource(argument) }
            if ThreadsDebug.has("archived") { model.filter.includesArchived = true }
        case "markdown":
            debugShowsMarkdown = true
        case "handoff":
            // What another tab does to open a thread here. With no id, a made-up thread
            // (which the Mac does not have, so the chat shows its failed-to-load state).
            let thread = argument.isEmpty ? nil : await debugThread(named: argument)
            app.openThread(thread ?? ThreadsSamples.threads[0])
        case "ask":
            guard parts.count >= 3, let thread = await debugThread(named: parts[2]) else { return }
            if parts[1] == "rename" { startRenaming(thread, suggesting: thread.displayTitle) }
            if parts[1] == "delete" { deleting = thread }
        case "act":
            // Edits only threads this build created, named in `-debugOwnedThreads`.
            guard parts.count >= 3, ThreadsDebug.ownedThreadIDs.contains(parts[2]), let client = app.client,
                  let thread = await debugThread(named: parts[2])
            else { return }
            await waitForList()
            switch parts[1] {
            case "pin": await model.setPinned(thread, to: true, using: client)
            case "unpin": await model.setPinned(thread, to: false, using: client)
            case "archive": await model.setArchived(thread, to: true, using: client)
            case "unarchive": await model.setArchived(thread, to: false, using: client)
            case "unread": await model.setUnread(thread, to: true, using: client)
            case "read": await model.setUnread(thread, to: false, using: client)
            case "rename": await model.rename(thread, to: ThreadsDebug.title ?? parts.dropFirst(3).joined(separator: "/"), using: client)
            case "delete": await model.delete(thread, using: client)
            default: break
            }
            await reload()
        default:
            break
        }
    }

    /// Fills the list with the showcase set (see `ThreadsShowcase`). Runs of
    /// scheduled jobs are included, as the filter menu's own switch would have it,
    /// unless `-debugFlags noruns` leaves the filter alone.
    private func showShowcaseList() {
        model.filter.includesScheduledRuns = !ThreadsDebug.has("noruns")
        let threads = ThreadsShowcase.threads
        model.threads.set(.init(
            filter: model.filter, threads: threads, total: threads.count(where: model.filter.matches), nextOffset: threads.count))
    }

    /// `sample/showcase/chat`, `sample/showcase/approval` or `sample/showcase/<thread>`:
    /// opens that thread, when the route was meant for this tab.
    private func openShowcaseThread(_ name: String?) {
        guard DebugLaunchOptions.tab == nil || DebugLaunchOptions.tab == .threads, let name else { return }
        let key: ThreadsShowcase.Key? =
            switch name {
            case "chat": .dinner
            case "approval": .invoices
            default: ThreadsShowcase.Key(rawValue: name)
            }
        guard let key, let thread = ThreadsShowcase.thread(key) else { return }
        open(thread, markingRead: false)
    }

    /// `-debugFold <seconds>` and `-debugFlags startfolded`: see `ThreadsDebug.setFolded`.
    private func runDebugFold() {
        guard !ThreadsDebug.didRunFold else { return }
        ThreadsDebug.didRunFold = true
        let startsFolded = ThreadsDebug.has("startfolded")
        if startsFolded { ThreadsDebug.setFolded(true) }
        guard let delay = ThreadsDebug.foldAfter else { return }
        // Not a `.task`: the switch itself restarts this view's tasks.
        Task {
            try? await Task.sleep(for: .seconds(delay))
            ThreadsDebug.setFolded(!startsFolded)
        }
    }

    /// `latest`, `latest/<source>`, `pinned`, or a thread id.
    private func debugThread(named name: String) async -> SessionSummary? {
        guard let client = app.client else { return nil }
        let parts = name.split(separator: "/").map(String.init)
        switch parts.first {
        case "latest":
            let sources = parts.count > 1 ? ThreadSourceCatalog.rawSources(for: ThreadSource(parts[1])) : []
            return try? await client.sessions(SessionQuery(limit: 1, sources: sources)).sessions.first
        case "pinned":
            return try? await client.sessions(SessionQuery(limit: 1)).sessions.first(where: \.pinned)
        default:
            return try? await client.session(id: name)
        }
    }

    private func waitForList() async {
        for _ in 0..<50 where model.threads.value == nil {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }
}

#Preview("Threads") {
    NavigationStack { ThreadsRootView() }
        .environment(AppModel.preview(status: .connected))
        .tint(.hermesAccent)
}
#endif
