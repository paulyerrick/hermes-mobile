import Foundation
import HermesKit
import Observation

/// The thread list's data: pages of threads for the current filter, search
/// hits, and the edits (pin, archive, rename, delete) that update the list
/// first and roll back if the Mac refuses.
@Observable
final class ThreadListModel {
    /// The threads loaded so far for one filter.
    nonisolated struct Content: Sendable {
        var filter: ThreadListFilter
        var threads: [SessionSummary] = []
        /// How many threads match the filter on the Mac.
        var total = 0
        /// Where the next page starts in the backend's ordering.
        var nextOffset = 0

        var hasMore: Bool { nextOffset < total }
    }

    /// An edit the Mac refused, worded for the banner.
    nonisolated struct ActionFailure: Identifiable, Hashable, Sendable {
        let id = UUID()
        var title: String
        var message: String
        /// For a refused rename: the thread, so the banner can reopen the prompt.
        var renaming: SessionSummary?
        /// For a refused rename: the title that was tried.
        var attemptedTitle: String?
    }

    static let pageSize = 50
    /// The most rows the backend returns in one request.
    private static let largestPage = 500

    let threads = Loader<Content>()
    let search = Loader<[SessionSearchHit]>()
    var filter = ThreadListFilter()
    var actionFailure: ActionFailure?

    private(set) var isLoadingMore = false
    private(set) var loadMoreError: HermesError?
    /// Threads per origin, for the filter menu.
    private(set) var sourceCounts: [ThreadSource: Int] = [:]
    /// Threads with an edit in flight; their actions are disabled meanwhile.
    private(set) var busyIDs: Set<String> = []

    @ObservationIgnored private var reloadGeneration = 0
    @ObservationIgnored private var countsLoadedAt: Date?
    @ObservationIgnored private var countsIncludedArchived = false

    // MARK: What the list shows

    /// Loaded threads that belong under the current filter, including edits not yet confirmed.
    var visibleThreads: [SessionSummary] {
        (threads.value?.threads ?? []).filter(filter.matches)
    }

    /// True while the first page for a newly chosen filter is on its way.
    var isSwitchingFilter: Bool {
        threads.isLoading && threads.value?.filter != filter
    }

    var sourceOptions: [ThreadSourceOption] {
        ThreadSourceCatalog.options(counts: sourceCounts, seenIn: threads.value?.threads ?? [])
    }

    /// How many threads the current filter matches on the Mac, once known.
    var matchingTotal: Int? {
        guard let content = threads.value, content.filter == filter else { return nil }
        return content.total
    }

    func isBusy(_ thread: SessionSummary) -> Bool {
        busyIDs.contains(thread.id)
    }

    // MARK: Loading

    /// Loads the list for the current filter. A refresh fetches as many rows as
    /// were already showing, so the list keeps its place.
    func reload(using client: HermesClient) async {
        let filter = filter
        let showing = threads.value.flatMap { $0.filter == filter ? $0.nextOffset : nil } ?? 0
        let wanted = max(Self.pageSize, showing)
        reloadGeneration += 1

        await threads.load {
            var content = Content(filter: filter)
            repeat {
                let limit = min(Self.largestPage, wanted - content.nextOffset)
                let page = try await client.sessions(Self.query(filter, limit: limit, offset: content.nextOffset))
                content.threads.appendPage(page.sessions)
                content.total = page.total
                // The backend adds matching pinned threads to every page, so a page can
                // hold more rows than asked for. Its own ordering still advances by `limit`.
                content.nextOffset += limit
            } while content.nextOffset < wanted && content.hasMore
            return content
        }
    }

    /// Appends the next page, if there is one.
    func loadMore(using client: HermesClient) async {
        guard let content = threads.value, content.hasMore, content.filter == filter, !isLoadingMore, !threads.isLoading else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        let generation = reloadGeneration
        do {
            let page = try await client.sessions(Self.query(content.filter, limit: Self.pageSize, offset: content.nextOffset))
            guard generation == reloadGeneration else { return }
            threads.update { content in
                content.threads.appendPage(page.sessions)
                content.total = page.total
                content.nextOffset += Self.pageSize
            }
            loadMoreError = nil
        } catch {
            let wrapped = HermesError.wrap(error)
            if wrapped != .cancelled { loadMoreError = wrapped }
        }
    }

    /// Counts the threads per origin (one tiny request each) so the filter menu
    /// lists every place threads actually started, not just those on the loaded pages.
    func refreshSourceCounts(using client: HermesClient, force: Bool = false) async {
        let includesArchived = filter.includesArchived
        if !force, includesArchived == countsIncludedArchived, let countsLoadedAt, Date().timeIntervalSince(countsLoadedAt) < 300 { return }

        let counts = await withTaskGroup(of: (ThreadSource, Int)?.self) { group in
            for entry in ThreadSourceCatalog.known {
                group.addTask {
                    let query = SessionQuery(limit: 1, archived: includesArchived ? .include : .exclude, sources: entry.raw)
                    guard let page = try? await client.sessions(query) else { return nil }
                    return (entry.source, page.total)
                }
            }
            var counts: [ThreadSource: Int] = [:]
            var answered = 0
            for await result in group {
                guard let (source, total) = result else { continue }
                answered += 1
                if total > 0 { counts[source] = total }
            }
            return answered > 0 ? counts : nil
        }
        guard let counts else { return }
        sourceCounts = counts
        countsLoadedAt = Date()
        countsIncludedArchived = includesArchived
    }

    private static func query(_ filter: ThreadListFilter, limit: Int, offset: Int) -> SessionQuery {
        SessionQuery(
            limit: limit, offset: offset, order: .recent, archived: filter.includesArchived ? .include : .exclude, minMessages: 1,
            sources: filter.source.map(ThreadSourceCatalog.rawSources) ?? [],
            excludeSources: filter.hidesScheduledRuns ? ThreadSourceCatalog.rawSources(for: .cron) : [])
    }

    // MARK: Search

    /// Searches message text on the Mac. Shorter than two characters clears the results.
    func runSearch(_ text: String, using client: HermesClient) async {
        guard let text = text.threadsTrimmed, text.count >= 2 else {
            search.reset()
            return
        }
        await search.load { try await client.searchSessions(text, limit: 30) }
    }

    func clearSearch() {
        search.reset()
    }

    /// Loaded threads whose title or preview contains the query.
    func titleMatches(for query: String) -> [SessionSummary] {
        visibleThreads.filter { ThreadSearchText.matches($0, query: query) }
    }

    /// Message hits for the current filter, leaving out threads already listed as title matches.
    func messageHits(excluding listed: [SessionSummary]) -> [SessionSearchHit] {
        let listedIDs = Set(listed.map(\.id))
        let loaded = Dictionary((threads.value?.threads ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return (search.value ?? []).compactMap { hit in
            guard !listedIDs.contains(hit.id) else { return nil }
            var hit = hit
            // A search row carries fewer fields than a list row; prefer the full one when it is loaded.
            if let full = loaded[hit.id] { hit.session = full }
            return filter.matches(hit.session) ? hit : nil
        }
    }

    // MARK: Edits

    func setPinned(_ thread: SessionSummary, to pinned: Bool, using client: HermesClient) async {
        let error = await update(thread, with: SessionChanges(pinned: pinned), using: client) { $0.pinned = pinned }
        if let error { report(error, couldNot: pinned ? "pin" : "unpin", thread) }
    }

    func setArchived(_ thread: SessionSummary, to archived: Bool, using client: HermesClient) async {
        let error = await update(thread, with: SessionChanges(archived: archived), using: client) { $0.archived = archived }
        if let error { report(error, couldNot: archived ? "archive" : "unarchive", thread) }
    }

    func setUnread(_ thread: SessionSummary, to unread: Bool, using client: HermesClient, reportingFailure: Bool = true) async {
        let error = await update(thread, with: SessionChanges(unread: unread), using: client) { $0.unread = unread }
        if let error, reportingFailure { report(error, couldNot: unread ? "mark as unread" : "mark as read", thread) }
    }

    func rename(_ thread: SessionSummary, to newTitle: String, using client: HermesClient) async {
        guard let title = newTitle.threadsTrimmed, title != thread.title else { return }
        // Only say another thread has the title when one can be seen that does.
        let isTaken = (threads.value?.threads ?? []).contains { $0.id != thread.id && $0.title?.threadsTrimmed == title }
        let error = await update(thread, with: SessionChanges(title: title), using: client) { $0.title = title }
        if let error {
            actionFailure = ActionFailure(
                title: "Couldn’t rename “\(thread.displayTitle)”",
                message: Self.renameFailureMessage(error, title: title, isKnownDuplicate: isTaken),
                renaming: thread, attemptedTitle: title)
        }
    }

    func delete(_ thread: SessionSummary, using client: HermesClient) async {
        guard !busyIDs.contains(thread.id) else { return }
        busyIDs.insert(thread.id)
        defer { busyIDs.remove(thread.id) }

        let listIndex = threads.value?.threads.firstIndex { $0.id == thread.id }
        let searchIndex = search.value?.firstIndex { $0.id == thread.id }
        let searchHit = searchIndex.flatMap { search.value?[$0] }
        threads.update { content in
            content.threads.removeAll { $0.id == thread.id }
            content.total = max(content.total - 1, 0)
        }
        search.update { hits in hits.removeAll { $0.id == thread.id } }

        do {
            try await client.deleteSession(id: thread.id, profile: thread.profile)
            actionFailure = nil
        } catch {
            // Put the row back where it was.
            if let listIndex {
                threads.update { content in
                    guard !content.threads.contains(where: { $0.id == thread.id }) else { return }
                    content.threads.insert(thread, at: min(listIndex, content.threads.count))
                    content.total += 1
                }
            }
            if let searchIndex, let searchHit {
                search.update { hits in
                    guard !hits.contains(where: { $0.id == thread.id }) else { return }
                    hits.insert(searchHit, at: min(searchIndex, hits.count))
                }
            }
            report(HermesError.wrap(error), couldNot: "delete", thread)
        }
    }

    /// Applies `change` to the row at once, sends it, and restores the row if the Mac refuses.
    private func update(
        _ thread: SessionSummary, with changes: SessionChanges, using client: HermesClient, change: (inout SessionSummary) -> Void
    ) async -> HermesError? {
        guard !busyIDs.contains(thread.id) else { return nil }
        busyIDs.insert(thread.id)
        defer { busyIDs.remove(thread.id) }

        let original = threads.value?.threads.first { $0.id == thread.id } ?? thread
        var updated = original
        change(&updated)
        replace(with: updated)
        do {
            try await client.updateSession(id: thread.id, profile: thread.profile, changes: changes)
            actionFailure = nil
            return nil
        } catch {
            replace(with: original)
            return HermesError.wrap(error)
        }
    }

    private func replace(with thread: SessionSummary) {
        threads.update { content in
            if let index = content.threads.firstIndex(where: { $0.id == thread.id }) { content.threads[index] = thread }
        }
        search.update { hits in
            if let index = hits.firstIndex(where: { $0.id == thread.id }) { hits[index].session = thread }
        }
    }

    private func report(_ error: HermesError, couldNot verb: String, _ thread: SessionSummary) {
        guard error != .cancelled else { return }
        actionFailure = ActionFailure(title: "Couldn’t \(verb) “\(thread.displayTitle)”", message: error.localizedDescription)
    }

    /// Words a refused rename.
    ///
    /// The backend refuses a title another thread already has, but only with a
    /// bare `request_failed` that does not say why. So the duplicate is stated as
    /// the cause only when the caller can see a thread with that title; otherwise
    /// it is offered as the usual reason, not as a fact.
    static func renameFailureMessage(_ error: HermesError, title: String, isKnownDuplicate: Bool) -> String {
        let code: String
        switch error {
        case .http(_, let message), .conflict(let message), .rpc(_, let message): code = message
        default: return error.localizedDescription
        }
        guard code == "request_failed" || code == "invalid_params" else { return error.localizedDescription }
        return isKnownDuplicate
            ? "Another thread is already called “\(title)”. Titles have to be unique, so pick a different one."
            : "Hermes refused the title “\(title)”. The usual reason is that another thread already has it, so try a different one."
    }
}
