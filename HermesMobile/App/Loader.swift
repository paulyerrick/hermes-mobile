import HermesKit
import Observation
import SwiftUI

/// Loads one value from the Mac and remembers it across refreshes.
///
/// Every list and detail screen uses this, so they all behave the same way: a
/// spinner only on the very first load, the previous value kept on screen during
/// a refresh, and a failed refresh that does not blank out what was showing.
///
///     @State private var jobs = Loader<[CronJob]>()
///     …
///     LoaderView(jobs, retry: reload) { jobs in List(jobs) { … } }
///         .task(id: app.changes(.cron)) { await reload() }
@Observable
final class Loader<Value> {
    private(set) var value: Value?
    /// The most recent failure. Cleared by the next success.
    private(set) var error: HermesError?
    private(set) var isLoading = false
    /// When `value` was last fetched.
    private(set) var loadedAt: Date?

    @ObservationIgnored private var generation = 0

    init(_ initial: Value? = nil) {
        value = initial
    }

    // Keep this explicit, empty deinit. Without it the Swift 6.3 optimizer
    // crashes in Release builds on the implicit deinit of a generic class under
    // the target's default MainActor isolation (EarlyPerfInliner on `Loader.deinit`).
    deinit {}

    /// Runs `operation` and stores its result. If a newer load starts before this
    /// one finishes, the older result is dropped.
    func load(_ operation: () async throws -> Value) async {
        generation += 1
        let mine = generation
        isLoading = true
        defer { if mine == generation { isLoading = false } }
        do {
            let fresh = try await operation()
            guard mine == generation else { return }
            value = fresh
            error = nil
            loadedAt = Date()
        } catch is CancellationError {
            return
        } catch {
            let wrapped = HermesError.wrap(error)
            guard mine == generation, wrapped != .cancelled else { return }
            self.error = wrapped
        }
    }

    /// Changes the loaded value in place: for optimistic updates after an action.
    func update(_ change: (inout Value) -> Void) {
        guard var current = value else { return }
        change(&current)
        value = current
    }

    func set(_ newValue: Value) {
        value = newValue
        error = nil
        loadedAt = Date()
    }

    func reset() {
        generation += 1
        value = nil
        error = nil
        isLoading = false
        loadedAt = nil
    }
}

/// Renders a `Loader`: spinner, error with retry, or the content.
///
/// With a value on screen, a failed refresh shows as a banner pinned below the
/// content instead of replacing it. (Below, because a top inset pushes a large
/// navigation title off screen.)
struct LoaderView<Value, Content: View>: View {
    private let loader: Loader<Value>
    private let loadingLabel: String
    private let retry: (() async -> Void)?
    private let content: (Value) -> Content

    init(
        _ loader: Loader<Value>,
        loadingLabel: String = "Loading…",
        retry: (() async -> Void)? = nil,
        @ViewBuilder content: @escaping (Value) -> Content
    ) {
        self.loader = loader
        self.loadingLabel = loadingLabel
        self.retry = retry
        self.content = content
    }

    var body: some View {
        if let value = loader.value {
            content(value)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if let error = loader.error {
                        InlineBanner(
                            .warning, "Showing what was loaded earlier",
                            message: error.localizedDescription,
                            actionTitle: retry == nil ? nil : "Try again",
                            action: retry.map { retry in { Task { await retry() } } }
                        )
                        .padding(.horizontal, Layout.screenMargin)
                        .padding(.vertical, Spacing.sm)
                        .background(.hermesBackground)
                    }
                }
        } else if let error = loader.error {
            ErrorStateView(error: error, retry: retry.map { retry in { Task { await retry() } } })
        } else {
            LoadingView(loadingLabel)
        }
    }
}
