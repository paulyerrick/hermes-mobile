import Foundation
import HermesKit
import Observation

/// A Mac the thread list reads from, and the client that reaches it. `id` is
/// nil only for a made-up install (the showcase set), whose rows are unmarked.
nonisolated struct ThreadsSource: Sendable {
    let id: UUID?
    let client: HermesClient
}

/// The thread list's data: pages of threads for the current filter from every
/// Mac that answers, search hits, and the edits (pin, archive, rename, delete)
/// that update the list first and roll back if the Mac refuses.
///
/// Every row is marked with the Mac it came from (`SessionSummary.instanceID`),
/// and each Mac is paged on its own.
@Observable
final class ThreadListModel {
    /// How far one Mac's threads are loaded.
    nonisolated struct Page: Sendable, Hashable {
        /// How many threads match the filter on that Mac.
        var total = 0
        /// Where its next page starts in the backend's ordering.
        var nextOffset = 0

        var hasMore: Bool { nextOffset < total }
    }

    /// The threads loaded so far for one filter.
    nonisolated struct Content: Sendable {
        var filter: ThreadListFilter
        /// Every Mac's rows, the active Mac's first.
        var threads: [SessionSummary] = []
        /// Per Mac (keyed like the rows' `instanceID`).
        var pages: [UUID?: Page] = [:]
        /// Macs that were asked and did not answer, with why.
        var failures: [UUID?: HermesError] = [:]

        /// How many threads match the filter, on every Mac that answered.
        var total: Int { pages.values.reduce(0) { $0 + $1.total } }
        var nextOffset: Int { pages.values.reduce(0) { $0 + $1.nextOffset } }
        var hasMore: Bool { pages.values.contains(where: \.hasMore) }

        init(filter: ThreadListFilter) {
            self.filter = filter
        }

        /// One Mac's rows (made-up lists for debug routes and previews).
        init(filter: ThreadListFilter, threads: [SessionSummary], total: Int, nextOffset: Int, instanceID: UUID? = nil) {
            self.filter = filter
            self.threads = threads
            pages = [instanceID: Page(total: total, nextOffset: nextOffset)]
        }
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

    nonisolated static let pageSize = 50
    /// The most rows the backend returns in one request.
    nonisolated private static let largestPage = 500

    let threads = Loader<Content>()
    let search = Loader<[SessionSearchHit]>()
    var filter = ThreadListFilter()
    var actionFailure: ActionFailure?

    /// Macs with a further page on its way.
    private(set) var loadingMoreFrom: Set<UUID?> = []
    private(set) var loadMoreErrors: [UUID?: HermesError] = [:]
    /// Threads per origin, on every Mac together, for the filter menu.
    private(set) var sourceCounts: [ThreadSource: Int] = [:]
    /// Threads with an edit in flight; their actions are disabled meanwhile.
    private(set) var busyIDs: Set<ThreadKey> = []

    @ObservationIgnored private var reloadGeneration = 0
    @ObservationIgnored private var countsLoadedAt: Date?
    @ObservationIgnored private var countsIncludedArchived = false
    @ObservationIgnored private var countsSources: Set<UUID?> = []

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

    /// How many threads the current filter matches on the Macs, once known.
    var matchingTotal: Int? {
        guard let content = threads.value, content.filter == filter else { return nil }
        return content.total
    }

    /// How far one Mac's threads are loaded for the current filter.
    func page(for instanceID: UUID?) -> Page? {
        guard let content = threads.value, content.filter == filter else { return nil }
        return content.pages[instanceID]
    }

    /// Why one Mac's threads could not be loaded for the current filter, if they could not.
    func failure(for instanceID: UUID?) -> HermesError? {
        guard let content = threads.value, content.filter == filter else { return nil }
        return content.failures[instanceID]
    }

    func loadMoreError(for instanceID: UUID?) -> HermesError? {
        loadMoreErrors[instanceID]
    }

    func isBusy(_ thread: SessionSummary) -> Bool {
        busyIDs.contains(thread.threadKey)
    }

    // MARK: Loading

    /// Loads the list for the current filter from every Mac in `sources` at
    /// once. A refresh fetches as many rows from each as were already showing,
    /// so the list keeps its place. Fails only when no Mac answers.
    func reload(from sources: [ThreadsSource]) async {
        let filter = filter
        let previous = threads.value.flatMap { $0.filter == filter ? $0 : nil }
        reloadGeneration += 1
        loadMoreErrors = [:]

        await threads.load {
            var content = Content(filter: filter)
            let results = await withTaskGroup(of: (Int, Result<([SessionSummary], Page), any Error>).self) { group in
                for (index, source) in sources.enumerated() {
                    let wanted = max(Self.pageSize, previous?.pages[source.id]?.nextOffset ?? 0)
                    group.addTask {
                        do {
                            return (index, .success(try await Self.fetch(filter, wanted: wanted, from: source)))
                        } catch {
                            return (index, .failure(error))
                        }
                    }
                }
                var results: [(Int, Result<([SessionSummary], Page), any Error>)] = []
                for await result in group { results.append(result) }
                return results.sorted { $0.0 < $1.0 }.map(\.1)
            }
            var firstError: (any Error)?
            for (source, result) in zip(sources, results) {
                switch result {
                case .success(let (rows, page)):
                    content.threads.append(contentsOf: rows)
                    content.pages[source.id] = page
                case .failure(let error):
                    if error is CancellationError { throw error }
                    firstError = firstError ?? error
                    content.failures[source.id] = HermesError.wrap(error)
                    // Keep what this Mac showed before, as a failed refresh of the whole list does.
                    if let previous, let page = previous.pages[source.id] {
                        content.threads.append(contentsOf: previous.threads.filter { $0.instanceID == source.id })
                        content.pages[source.id] = page
                    }
                }
            }
            // No Mac answered: the whole list failed, as it does with one Mac.
            if let firstError, content.failures.count == sources.count { throw firstError }
            return content
        }
    }

    /// One Mac's first `wanted` rows, marked with the Mac.
    nonisolated private static func fetch(_ filter: ThreadListFilter, wanted: Int, from source: ThreadsSource) async throws -> ([SessionSummary], Page) {
        var rows: [SessionSummary] = []
        var page = Page()
        repeat {
            let limit = min(largestPage, wanted - page.nextOffset)
            let result = try await source.client.sessions(query(filter, limit: limit, offset: page.nextOffset))
            rows.appendPage(result.sessions.map { $0.from(instance: source.id) })
            page.total = result.total
            // The backend adds matching pinned threads to every page, so a page can
            // hold more rows than asked for. Its own ordering still advances by `limit`.
            page.nextOffset += limit
        } while page.nextOffset < wanted && page.hasMore
        return (rows, page)
    }

    /// Appends the next page from one Mac, if it has one.
    func loadMore(from source: ThreadsSource) async {
        guard let content = threads.value, content.filter == filter, let page = content.pages[source.id], page.hasMore,
              !loadingMoreFrom.contains(source.id), !threads.isLoading
        else { return }
        loadingMoreFrom.insert(source.id)
        defer { loadingMoreFrom.remove(source.id) }
        let generation = reloadGeneration
        do {
            let result = try await source.client.sessions(Self.query(content.filter, limit: Self.pageSize, offset: page.nextOffset))
            guard generation == reloadGeneration else { return }
            threads.update { content in
                // Each Mac's rows stay together, so its new page goes after its last row.
                let rows = result.sessions.map { $0.from(instance: source.id) }
                let known = Set(content.threads.map(\.threadKey))
                let fresh = rows.filter { !known.contains($0.threadKey) }
                let end = (content.threads.lastIndex { $0.instanceID == source.id }).map { $0 + 1 } ?? content.threads.endIndex
                content.threads.insert(contentsOf: fresh, at: end)
                content.pages[source.id]?.total = result.total
                content.pages[source.id]?.nextOffset += Self.pageSize
            }
            loadMoreErrors[source.id] = nil
        } catch {
            let wrapped = HermesError.wrap(error)
            if wrapped != .cancelled { loadMoreErrors[source.id] = wrapped }
        }
    }

    /// Counts the threads per origin (one tiny request each, on every Mac) so the
    /// filter menu lists every place threads actually started, not just those on
    /// the loaded pages.
    func refreshSourceCounts(from sources: [ThreadsSource], force: Bool = false) async {
        let includesArchived = filter.includesArchived
        let sourceIDs = Set(sources.map(\.id))
        if !force, includesArchived == countsIncludedArchived, sourceIDs == countsSources, let countsLoadedAt,
           Date().timeIntervalSince(countsLoadedAt) < 300 { return }

        let counts = await withTaskGroup(of: (ThreadSource, Int)?.self) { group in
            for source in sources {
                for entry in ThreadSourceCatalog.known {
                    group.addTask {
                        let query = SessionQuery(limit: 1, archived: includesArchived ? .include : .exclude, sources: entry.raw)
                        guard let page = try? await source.client.sessions(query) else { return nil }
                        return (entry.source, page.total)
                    }
                }
            }
            var counts: [ThreadSource: Int] = [:]
            var answered = 0
            for await result in group {
                guard let (source, total) = result else { continue }
                answered += 1
                if total > 0 { counts[source, default: 0] += total }
            }
            return answered > 0 ? counts : nil
        }
        guard let counts else { return }
        sourceCounts = counts
        countsLoadedAt = Date()
        countsIncludedArchived = includesArchived
        countsSources = sourceIDs
    }

    nonisolated private static func query(_ filter: ThreadListFilter, limit: Int, offset: Int) -> SessionQuery {
        SessionQuery(
            limit: limit, offset: offset, order: .recent, archived: filter.includesArchived ? .include : .exclude, minMessages: 1,
            sources: filter.source.map(ThreadSourceCatalog.rawSources) ?? [],
            excludeSources: filter.hidesScheduledRuns ? ThreadSourceCatalog.rawSources(for: .cron) : [])
    }

    // MARK: Search

    /// Searches message text on every Mac in `sources`. Shorter than two
    /// characters clears the results. Fails only when no Mac answers.
    func runSearch(_ text: String, from sources: [ThreadsSource]) async {
        guard let text = text.threadsTrimmed, text.count >= 2 else {
            search.reset()
            return
        }
        await search.load {
            let results = await withTaskGroup(of: (Int, Result<[SessionSearchHit], any Error>).self) { group in
                for (index, source) in sources.enumerated() {
                    group.addTask {
                        do {
                            let hits = try await source.client.searchSessions(text, limit: 30)
                            return (index, .success(hits.map { hit in
                                var hit = hit
                                hit.session = hit.session.from(instance: source.id)
                                return hit
                            }))
                        } catch {
                            return (index, .failure(error))
                        }
                    }
                }
                var results: [(Int, Result<[SessionSearchHit], any Error>)] = []
                for await result in group { results.append(result) }
                return results.sorted { $0.0 < $1.0 }.map(\.1)
            }
            var hits: [SessionSearchHit] = []
            var firstError: (any Error)?
            var answered = false
            for result in results {
                switch result {
                case .success(let found):
                    hits.append(contentsOf: found)
                    answered = true
                case .failure(let error):
                    firstError = firstError ?? error
                }
            }
            if !answered, let firstError { throw firstError }
            return hits
        }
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
        let listedIDs = Set(listed.map(\.threadKey))
        let loaded = Dictionary((threads.value?.threads ?? []).map { ($0.threadKey, $0) }, uniquingKeysWith: { first, _ in first })
        return (search.value ?? []).compactMap { hit in
            guard !listedIDs.contains(hit.session.threadKey) else { return nil }
            var hit = hit
            // A search row carries fewer fields than a list row; prefer the full one when it is loaded.
            if let full = loaded[hit.session.threadKey] { hit.session = full }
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
        let isTaken = (threads.value?.threads ?? []).contains {
            $0.instanceID == thread.instanceID && $0.id != thread.id && $0.title?.threadsTrimmed == title
        }
        let error = await update(thread, with: SessionChanges(title: title), using: client) { $0.title = title }
        if let error {
            actionFailure = ActionFailure(
                title: "Couldn’t rename “\(thread.displayTitle)”",
                message: Self.renameFailureMessage(error, title: title, isKnownDuplicate: isTaken),
                renaming: thread, attemptedTitle: title)
        }
    }

    func delete(_ thread: SessionSummary, using client: HermesClient) async {
        guard !busyIDs.contains(thread.threadKey) else { return }
        busyIDs.insert(thread.threadKey)
        defer { busyIDs.remove(thread.threadKey) }

        let listIndex = threads.value?.threads.firstIndex { $0.isSameThread(as: thread) }
        let searchIndex = search.value?.firstIndex { $0.session.isSameThread(as: thread) }
        let searchHit = searchIndex.flatMap { search.value?[$0] }
        threads.update { content in
            content.threads.removeAll { $0.isSameThread(as: thread) }
            if let total = content.pages[thread.instanceID]?.total { content.pages[thread.instanceID]?.total = max(total - 1, 0) }
        }
        search.update { hits in hits.removeAll { $0.session.isSameThread(as: thread) } }

        do {
            try await client.deleteSession(id: thread.id, profile: thread.profile)
            actionFailure = nil
        } catch {
            // Put the row back where it was.
            if let listIndex {
                threads.update { content in
                    guard !content.threads.contains(where: { $0.isSameThread(as: thread) }) else { return }
                    content.threads.insert(thread, at: min(listIndex, content.threads.count))
                    content.pages[thread.instanceID]?.total += 1
                }
            }
            if let searchIndex, let searchHit {
                search.update { hits in
                    guard !hits.contains(where: { $0.session.isSameThread(as: thread) }) else { return }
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
        guard !busyIDs.contains(thread.threadKey) else { return nil }
        busyIDs.insert(thread.threadKey)
        defer { busyIDs.remove(thread.threadKey) }

        let original = threads.value?.threads.first { $0.isSameThread(as: thread) } ?? thread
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
            if let index = content.threads.firstIndex(where: { $0.isSameThread(as: thread) }) { content.threads[index] = thread }
        }
        search.update { hits in
            if let index = hits.firstIndex(where: { $0.session.isSameThread(as: thread) }) { hits[index].session = thread }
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
