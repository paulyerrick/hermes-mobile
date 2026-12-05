import HermesKit
import SwiftUI

/// The most recent lines of one of Hermes's logs: pick a log, filter by text and
/// level, refresh, copy. Opens at the newest line.
///
/// The screens this runs on are short, so the lines get nearly all of it: the
/// controls are one row (the logs, then the text filter's button and the level
/// menu), and the text filter's field takes a second row only while it is in use.
struct SystemLogsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The logs that have anything in them, in a fixed order.
    @State private var available: Loader<[LogFile]>
    @State private var tail: Loader<SystemLogTail>
    @State private var file: LogFile?
    @State private var level: SystemLogLevelFilter = .all
    @State private var search = ""
    /// The text filter the lines on screen were loaded with; typing waits a moment before asking again.
    @State private var loadedSearch = ""
    /// Moves on every successful load so the list is rebuilt at its newest line.
    @State private var loadCount = 0
    @State private var justCopied = false
    /// The text filter's field is out. It is put away empty, so a filter is never in force out of sight.
    @State private var showsFilterField = false
    @FocusState private var filterIsFocused: Bool

    private let opening: LogFile?

    /// How many lines to ask for: the most the backend returns.
    private static let lineCount = 500

    init(opening: LogFile? = nil) {
        self.opening = opening
        _available = State(initialValue: Loader())
        _tail = State(initialValue: Loader())
        #if DEBUG
        if let raw = SystemDebug.value(after: "level") {
            _level = State(initialValue: raw == "error" ? .errors : .warnings)
        }
        if let text = SystemDebug.value(after: "search") {
            _search = State(initialValue: text)
            _showsFilterField = State(initialValue: true)
        }
        #endif
    }

    /// Starts with lines already loaded, for previews.
    init(showing tail: SystemLogTail, among files: [LogFile] = LogFile.allCases) {
        opening = tail.file
        _available = State(initialValue: Loader(files))
        _tail = State(initialValue: Loader(tail))
        _file = State(initialValue: tail.file)
    }

    private struct Query: Hashable {
        var file: LogFile?
        var level: SystemLogLevelFilter
        var search: String
        var isConnected: Bool
    }

    private var query: Query {
        Query(file: file, level: level, search: search.trimmingCharacters(in: .whitespaces), isConnected: app.isConnected)
    }

    private var isFiltered: Bool { level != .all || !query.search.isEmpty }

    var body: some View {
        LoaderView(available, loadingLabel: "Looking for logs…", retry: { await findLogs() }) { files in
            if files.isEmpty {
                EmptyStateView(
                    symbol: "text.alignleft", title: "No logs yet",
                    message: "Hermes writes logs on the Mac as it works. Once it has, the most recent lines appear here.")
            } else {
                screen(files)
            }
        }
        .hermesScreenBackground()
        .navigationTitle("Logs")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    copyAll()
                } label: {
                    Image(systemName: justCopied ? "checkmark" : "doc.on.doc")
                }
                .accessibilityLabel(justCopied ? "Copied" : "Copy these lines")
                .disabled(tail.value?.isEmpty ?? true)

                Button {
                    Task { await reloadTail() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel("Refresh")
                .disabled(tail.isLoading || file == nil)
            }
        }
        .task(id: app.isConnected) {
            // Once the list of logs is known it is kept: when the Mac stops answering,
            // the failure shows once, on the lines, not a second time up here.
            if available.value == nil { await findLogs() }
        }
        .task(id: query) {
            // Typing: wait for a pause before asking the Mac again.
            if query.search != loadedSearch {
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
            }
            await reloadTail()
        }
        #if DEBUG
        .task {
            // `logs/…/find`: bring out the text filter the way its button does.
            guard SystemDebug.has("find"), !showsFilterField else { return }
            try? await Task.sleep(for: .seconds(2))
            toggleFilterField()
        }
        #endif
    }

    // MARK: Layout

    private func screen(_ files: [LogFile]) -> some View {
        VStack(spacing: 0) {
            controls(files)
            Hairline()
            LoaderView(
                tail, loadingLabel: "Reading the \(file.map(SystemLogName.title)?.lowercased() ?? "") log…",
                retry: { await reloadTail() }
            ) { tail in
                if tail.isEmpty {
                    if isFiltered {
                        EmptyStateView(
                            symbol: "line.3.horizontal.decrease.circle", title: "No lines match",
                            message: "Nothing recent in the \(SystemLogName.title(tail.file).lowercased()) log matches these filters.",
                            actionTitle: "Clear filters"
                        ) {
                            search = ""
                            level = .all
                            showsFilterField = false
                        }
                    } else {
                        EmptyStateView(
                            symbol: "text.alignleft", title: "This log is empty",
                            message: "Nothing has been written to the \(SystemLogName.title(tail.file).lowercased()) log yet.")
                    }
                } else {
                    SystemLogLinesView(tail: tail) { await reloadTail() }
                        .id(loadCount)
                }
            }
        }
    }

    private func controls(_ files: [LogFile]) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            // One row: the logs scroll sideways in the room the two filter buttons
            // leave. At the largest text sizes the buttons get a row of their own.
            let row = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                : AnyLayout(HStackLayout(spacing: 0))
            row {
                logChips(files)
                HStack(spacing: Spacing.sm) {
                    filterButton
                    levelMenu
                }
                .padding(.horizontal, dynamicTypeSize.isAccessibilitySize ? Layout.screenMargin : 0)
                .padding(.trailing, dynamicTypeSize.isAccessibilitySize ? 0 : Layout.screenMargin)
            }

            VStack(alignment: .leading, spacing: Spacing.sm) {
                if showsFilterField {
                    filterField
                }
                Text(caption)
                    .font(.hermesFootnote)
                    .foregroundStyle(.hermesInkTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // Never squeezed to make room for the lines below it.
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, Layout.screenMargin)
        }
        .padding(.bottom, Spacing.sm)
    }

    private func logChips(_ files: [LogFile]) -> some View {
        ScrollViewReader { chips in
            ScrollView(.horizontal) {
                HStack(spacing: Spacing.sm) {
                    ForEach(files, id: \.self) { candidate in
                        SystemLogChip(title: SystemLogName.title(candidate), isSelected: candidate == file) {
                            guard candidate != file else { return }
                            // A different log: show its own loading state, not the last log's lines.
                            tail.reset()
                            file = candidate
                        }
                        .accessibilityHint(SystemLogName.summary(candidate))
                        .id(candidate)
                    }
                }
                .padding(.leading, Layout.screenMargin)
                .padding(.trailing, Spacing.lg)
            }
            .scrollIndicators(.hidden)
            // A chip that runs off either end fades out, so it reads as "more this
            // way" and not as a name cut short against the edge or the buttons.
            .mask {
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                        .frame(width: Spacing.md)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: Spacing.xl)
                }
            }
            // Keep the chosen log's chip on screen, including one chosen before the row appeared.
            .onChange(of: file, initial: true) {
                if let file { chips.scrollTo(file, anchor: .center) }
            }
        }
    }

    /// Brings out the text filter's field, or puts it away and clears it.
    private var filterButton: some View {
        Button {
            toggleFilterField()
        } label: {
            SystemLogControlLabel(symbol: "magnifyingglass", title: nil, isOn: showsFilterField)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Filter lines by text")
        .accessibilityValue(showsFilterField ? (query.search.isEmpty ? "Open" : query.search) : "Off")
    }

    private func toggleFilterField() {
        if showsFilterField {
            filterIsFocused = false
            search = ""
            showsFilterField = false
        } else {
            showsFilterField = true
            // Focus once the field is on screen: asked for any sooner, there is nothing to take it.
            Task { filterIsFocused = true }
        }
    }

    private var filterField: some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.hermesInkTertiary)
                .accessibilityHidden(true)
            TextField("Filter lines", text: $search)
                .font(.hermesCallout)
                .foregroundStyle(.hermesInk)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($filterIsFocused)
                .frame(minWidth: 120)
            if !search.isEmpty {
                Button {
                    search = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.hermesInkTertiary)
                        .frame(minWidth: 28, minHeight: Layout.minTapTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear the text filter")
            }
        }
        .padding(.horizontal, Spacing.md)
        .frame(minHeight: Layout.minTapTarget)
        .background(.hermesSurfaceSunken, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    private var levelMenu: some View {
        Menu {
            Picker("Level", selection: $level) {
                ForEach(SystemLogLevelFilter.allCases) { choice in
                    Text(choice.title).tag(choice)
                }
            }
        } label: {
            // Just the symbol while every level shows; the level's name once it filters.
            SystemLogControlLabel(
                symbol: "line.3.horizontal.decrease", title: level == .all ? nil : level.shortTitle, isOn: level != .all)
        }
        .accessibilityLabel("Level filter")
        .accessibilityValue(level.title)
    }

    /// What this log is, and what the lines below are.
    private var caption: String {
        guard let file else { return "" }
        // At the largest text sizes the description would crowd out the log itself;
        // VoiceOver still gets it as the chip's hint.
        var sentences = dynamicTypeSize.isAccessibilitySize ? [] : [SystemLogName.summary(file)]
        if let tail = tail.value, tail.file == file, !tail.isEmpty {
            let count = SystemFormat.counted(tail.lineCount, isFiltered ? "matching line" : "line", isFiltered ? "matching lines" : "lines")
            sentences.append(tail.lineCount >= Self.lineCount ? "The last \(count), newest at the bottom." : "\(count), newest at the bottom.")
            if level != .all, !tail.marksLevels {
                sentences.append("This log doesn’t mark lines with a level, so the level filter changes nothing here.")
            }
        }
        return sentences.joined(separator: " ")
    }

    // MARK: Actions

    private func copyAll() {
        guard let text = tail.value?.text, !text.isEmpty else { return }
        UIPasteboard.general.string = text
        AccessibilityNotification.Announcement("Copied").post()
        justCopied = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            justCopied = false
        }
    }

    // MARK: Loading

    /// Asks each log for its last line and keeps the ones that have one.
    private func findLogs() async {
        #if DEBUG
        if SystemDebug.isShowcase {
            available.set(SystemShowcase.logFiles)
            chooseFile()
            return
        }
        if SystemDebug.has("logs"), SystemDebug.has("sample") || SystemDebug.has("none") {
            available.set(SystemDebug.has("none") ? [] : LogFile.allCases)
            chooseFile()
            return
        }
        #endif
        guard let client = app.client else { return }
        await available.load {
            let answers = await withTaskGroup(of: (LogFile, Result<Bool, HermesError>).self) { group in
                for candidate in LogFile.allCases {
                    group.addTask {
                        do {
                            let lines = try await client.logs(file: candidate, lines: 1).lines
                            return (candidate, .success(!lines.isEmpty))
                        } catch {
                            return (candidate, .failure(HermesError.wrap(error)))
                        }
                    }
                }
                var answers: [LogFile: Result<Bool, HermesError>] = [:]
                for await (candidate, answer) in group { answers[candidate] = answer }
                return answers
            }
            // One log failing to answer only hides that log. None answering is the error.
            let failures = answers.values.compactMap { answer -> HermesError? in
                if case .failure(let error) = answer { error } else { nil }
            }
            if failures.count == answers.count, let failure = failures.first { throw failure }
            return LogFile.allCases.filter { answers[$0] == .success(true) }
        }
        chooseFile()
    }

    /// Keeps the current log if it is still there; otherwise the one asked for, or the first.
    private func chooseFile() {
        guard let files = available.value else { return }
        if let file, files.contains(file) { return }
        file = opening.flatMap { files.contains($0) ? $0 : nil } ?? files.first
    }

    private func reloadTail() async {
        guard let file else { return }
        let search = query.search
        let level = level
        #if DEBUG
        if SystemDebug.isShowcase || (SystemDebug.has("logs") && SystemDebug.has("sample")) {
            await tail.load { Self.sampleTail(file: file, level: level, search: search) }
            loadedSearch = search
            loadCount += 1
            return
        }
        #endif
        guard let client = app.client else { return }
        await tail.load {
            let answer = try await client.logs(file: file, lines: Self.lineCount, level: level.query, search: search)
            return SystemLogTail(file: file, raw: answer.lines)
        }
        guard tail.error == nil, tail.value != nil else { return }
        loadedSearch = search
        loadCount += 1
    }

    #if DEBUG
    /// The made-up log, filtered here the way the Mac would filter a real one.
    private static func sampleTail(file: LogFile, level: SystemLogLevelFilter, search: String) -> SystemLogTail {
        let all = SystemLogTail(file: file, raw: SystemDebug.isShowcase ? SystemShowcase.logLines(file) : SystemSamples.logLines)
        let floor: SystemLogLevel? = switch level {
        case .all: nil
        case .warnings: .warning
        case .errors: .error
        }
        let kept = all.days.flatMap(\.lines).filter { line in
            if let floor, let own = line.level, own.rawValue < floor.rawValue { return false }
            return search.isEmpty || line.text.localizedCaseInsensitiveContains(search)
        }
        return SystemLogTail(file: file, raw: kept.map(\.text))
    }
    #endif
}

/// One choice in the row of logs.
private struct SystemLogChip: View {
    let title: String
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            Text(title)
                .font(.hermesSubheadline.weight(isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Color.hermesAccentStrong : Color.hermesInkSecondary)
                .padding(.horizontal, Spacing.md)
                .padding(.vertical, Spacing.sm)
                .background(isSelected ? Color.hermesAccentSoft : Color.hermesSurfaceSunken, in: Capsule())
                .frame(minHeight: Layout.minTapTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// What the text filter's button and the level menu look like: a symbol in a
/// capsule the height of a log chip, with a word beside it when there is one to say.
private struct SystemLogControlLabel: View {
    let symbol: String
    let title: String?
    let isOn: Bool

    var body: some View {
        HStack(spacing: Spacing.xs) {
            Image(systemName: symbol)
                .accessibilityHidden(true)
            if let title {
                Text(title)
            }
        }
        .font(.hermesSubheadline.weight(isOn ? .semibold : .regular))
        .foregroundStyle(isOn ? Color.hermesAccentStrong : Color.hermesInkSecondary)
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.sm)
        .background(isOn ? Color.hermesAccentSoft : Color.hermesSurfaceSunken, in: Capsule())
        .frame(minHeight: Layout.minTapTarget)
        .contentShape(Rectangle())
        .fixedSize()
    }
}

/// The lines themselves: monospaced, wrapped to the width of the screen, with
/// the day they were written pinned above them.
///
/// A log line is far longer than a phone is wide. Wrapped, every line can be
/// read where it stands; scrolled sideways, each one has to be dragged across
/// and back. The time of day keeps a narrow column of its own, so a line's
/// continuation rows (and the traceback under an error) hang under its message
/// and the times stay easy to run an eye down.
///
/// The wrapping is done here, from the width of the screen and of one character
/// of the log font (see `SystemLogRow`), and done again when either changes: the
/// device opening or closing, a different text size. The list is rebuilt for the
/// new rows and reopens where it was: at the newest line, or near the line that
/// was at the top if the reader had scrolled back.
private struct SystemLogLinesView: View {
    let tail: SystemLogTail
    let refresh: () async -> Void

    /// The room the list has, and the size of one row and one character of the log font.
    @State private var size = CGSize.zero
    @State private var rowHeight: CGFloat = 0
    @State private var characterWidth: CGFloat = 0
    @State private var wrapped: Wrapped?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// What the wrapping depends on.
    private struct Fit: Hashable {
        var columns: Int
        var timeColumn: Bool
    }

    private struct Wrapped {
        var fit: Fit
        /// The width of the list these rows were wrapped for.
        var width: CGFloat
        var days: [SystemLogRowDay]
        /// The point of the rows to open on: their end, or part of the way down.
        var opensAt: UnitPoint
        /// Where the reader has scrolled these rows to.
        let place = SystemLogPlace()
    }

    /// How many characters of text fit in a row, once both are measured.
    private var fit: Fit? {
        guard size.width > 0, characterWidth > 0 else { return nil }
        // At the largest text sizes a column for the time would leave the message a
        // few characters a row, so there the time just starts the line.
        let timeColumn = tail.hasTimes && !dynamicTypeSize.isAccessibilitySize
        var room = size.width - 2 * Layout.screenMargin
        if timeColumn { room -= SystemLogRowView.timeColumns * characterWidth + SystemLogRowView.timeGap }
        // A hair short of the full count, so rounding never puts one character too many in a row.
        return Fit(columns: Int(((room - 0.5) / characterWidth).rounded(.down)), timeColumn: timeColumn)
    }

    var body: some View {
        Color.clear
            .overlay {
                if let wrapped {
                    SystemLogRowsView(
                        days: wrapped.days, hasTimeColumn: wrapped.fit.timeColumn, opensAt: wrapped.opensAt,
                        width: wrapped.width, rowHeight: rowHeight, place: wrapped.place, refresh: refresh)
                        .id(wrapped.fit)
                }
            }
            .background {
                // One row of the log font, to turn points into a count of characters across and rows down.
                Text(String(repeating: "0", count: 40))
                    .font(.hermesMonoSmall)
                    .fixedSize()
                    .padding(.vertical, SystemLogRowView.verticalPadding)
                    .hidden()
                    .onGeometryChange(for: CGSize.self) { proxy in
                        proxy.size
                    } action: { row in
                        characterWidth = row.width / 40
                        rowHeight = row.height
                    }
            }
            .onGeometryChange(for: CGSize.self) { proxy in
                proxy.size
            } action: { size in
                self.size = size
            }
            .onChange(of: fit, initial: true) { _, fit in
                guard let fit else { return }
                let days = SystemLogWrap.days(of: tail, columns: fit.columns, timeColumn: fit.timeColumn)
                wrapped = Wrapped(fit: fit, width: size.width, days: days, opensAt: opening(in: days, after: wrapped))
            }
    }

    /// The point of the new rows to open on: their end, or, for a reader who had
    /// scrolled the old rows back, the row their top line now starts on, as a
    /// share of the way the list can scroll. Every row is the same height, so
    /// this is arithmetic, not a search.
    private func opening(in days: [SystemLogRowDay], after old: Wrapped?) -> UnitPoint {
        guard let old, !old.place.isAtEnd, rowHeight > 0,
              let line = old.days.lazy.flatMap(\.rows).dropFirst(old.place.topRow).first?.id.line
        else { return .bottom }
        var index = 0
        var count = 0
        for row in days.lazy.flatMap(\.rows) {
            if row.id.line < line { index += 1 }
            count += 1
        }
        let scrollable = CGFloat(count) * rowHeight - size.height
        guard scrollable > 0 else { return .top }
        return UnitPoint(x: 0.5, y: min(CGFloat(index) * rowHeight / scrollable, 1))
    }
}

/// Where the reader has scrolled a list of rows to. Only read when the rows are
/// about to be wrapped again, so it is plain storage, not view state: scrolling
/// the log redraws nothing.
private final class SystemLogPlace {
    /// The row at the top of the list, counted from the first.
    var topRow = 0
    /// The newest line is in view. True until the reader scrolls back.
    var isAtEnd = true
}

/// The rows, built lazily: a 500-line tail costs only what is on screen. Every
/// row is one line of text, so the list knows its own height without building it.
private struct SystemLogRowsView: View {
    let days: [SystemLogRowDay]
    let hasTimeColumn: Bool
    let opensAt: UnitPoint
    /// The width the rows were wrapped for, and the height of each.
    let width: CGFloat
    let rowHeight: CGFloat
    let place: SystemLogPlace
    let refresh: () async -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// What is read off the scroll view as it moves, in whole rows so it changes
    /// a few times a second at most.
    private struct Reading: Equatable {
        var topRow: Int
        var isAtEnd: Bool
        var width: CGFloat
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                ForEach(days) { day in
                    Section {
                        ForEach(day.rows) { row in
                            SystemLogRowView(row: row, hasTimeColumn: hasTimeColumn)
                        }
                    } header: {
                        if let date = day.day {
                            // The short form at the largest sizes, where the long one runs off the screen.
                            SectionHeader(SystemLogTail.dayTitle(date, abbreviated: dynamicTypeSize.isAccessibilitySize))
                                .padding(.horizontal, Layout.screenMargin)
                                .padding(.vertical, Spacing.sm)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.hermesBackground)
                        }
                    }
                }
            }
            .padding(.bottom, Spacing.sm)
        }
        // Open at the newest line (or back at the reader's place); a tail shorter
        // than the screen still starts at the top.
        .defaultScrollAnchor(opensAt, for: .initialOffset)
        .defaultScrollAnchor(.top, for: .alignment)
        .onScrollGeometryChange(for: Reading.self) { geometry in
            Reading(
                topRow: rowHeight > 0 ? Int(max(geometry.visibleRect.minY, 0) / rowHeight) : 0,
                isAtEnd: geometry.visibleRect.maxY >= geometry.contentSize.height - 3 * rowHeight,
                width: geometry.containerSize.width)
        } action: { _, reading in
            // While the screen changes shape the list is laid out for a moment at
            // its new width with the old rows. That is not where the reader was.
            guard abs(reading.width - width) < 1 else { return }
            place.topRow = reading.topRow
            place.isAtEnd = reading.isAtEnd
        }
        .refreshable { await refresh() }
    }
}

private struct SystemLogRowView: View {
    let row: SystemLogRow
    /// The times have a column of their own (see `SystemLogLinesView`).
    let hasTimeColumn: Bool

    /// The time column holds `10:01:52`, and stands this far from the text.
    static let timeColumns: CGFloat = 8
    static let timeGap = Spacing.sm
    /// The same above and below every row: the rows have to be one height.
    static let verticalPadding: CGFloat = 1

    private var tint: Color {
        if row.isNote { return .hermesInkTertiary }
        return switch row.level {
        case .error: .hermesError
        case .warning: .hermesWarn
        case .debug: .hermesInkSecondary
        case .info, nil: .hermesInk
        }
    }

    /// The row's text in the level's color, behind a quiet time when the time starts the row.
    private var styled: AttributedString {
        var time = AttributedString(row.text.prefix(row.timeLength))
        time.foregroundColor = Color.hermesInkTertiary
        var message = AttributedString(row.text.dropFirst(row.timeLength))
        message.foregroundColor = tint
        return time + message
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Self.timeGap) {
            if hasTimeColumn {
                // Every row keeps the column, with a time in it or not, so the text lines up.
                Text(row.time.isEmpty ? "00:00:00" : row.time)
                    .foregroundStyle(.hermesInkTertiary)
                    .opacity(row.time.isEmpty ? 0 : 1)
                    .fixedSize()
            }
            Text(row.text.isEmpty ? AttributedString(" ") : styled)
                // The rows are cut to fit by counting characters. Should a glyph from
                // another font run wider than counted, the row is drawn a little
                // smaller; it never loses its end.
                .minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.hermesMonoSmall)
        .lineLimit(1)
        .padding(.vertical, Self.verticalPadding)
        .padding(.horizontal, Layout.screenMargin)
        .contextMenu {
            Button {
                UIPasteboard.general.string = row.line
            } label: {
                Label("Copy line", systemImage: "doc.on.doc")
            }
        }
        // VoiceOver reads a line once, whole, from its first row.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.line.isEmpty ? "Blank line" : row.line)
        .accessibilityHidden(row.id.piece > 0)
    }
}

#if DEBUG
#Preview("Logs") {
    NavigationStack { SystemLogsView(showing: SystemLogTail(file: .gateway, raw: SystemSamples.logLines)) }
        .environment(AppModel.preview(status: .connected))
        .tint(.hermesAccent)
}

#Preview("Logs, none") {
    NavigationStack { SystemLogsView(showing: SystemLogTail(file: .agent, raw: []), among: []) }
        .environment(AppModel.preview(status: .connected))
        .tint(.hermesAccent)
}
#endif
