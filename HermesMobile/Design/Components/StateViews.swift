import SwiftUI

/// Fills a screen (or a region) that has nothing to show yet.
///
///     EmptyStateView(symbol: "bubble.left.and.bubble.right", title: "No threads yet",
///                    message: "Conversations with Hermes show up here.")
///     EmptyStateView(symbol: "magnifyingglass", title: "No matches", message: "Try a different search.",
///                    actionTitle: "Clear search") { query = "" }
struct EmptyStateView: View {
    let symbol: String
    let title: String
    var message: String?
    var actionTitle: String?
    var action: (() -> Void)?

    init(symbol: String, title: String, message: String? = nil, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.symbol = symbol
        self.title = title
        self.message = message
        self.actionTitle = actionTitle
        self.action = action
    }

    var body: some View {
        StateLayout(symbol: symbol, symbolTint: .hermesInkTertiary, title: title, message: message, actionTitle: actionTitle, action: action)
    }
}

/// Fills a screen (or a region) whose content failed to load, with a way to try again.
///
///     ErrorStateView("The Mac didn't answer.") { reload() }
///     ErrorStateView(error: error, retry: reload)
struct ErrorStateView: View {
    var title: String
    let message: String
    var retryTitle: String
    var retry: (() -> Void)?

    init(_ message: String, title: String = "Couldn’t load this", retryTitle: String = "Try again", retry: (() -> Void)? = nil) {
        self.title = title
        self.message = message
        self.retryTitle = retryTitle
        self.retry = retry
    }

    /// Shows the error's own description (`LocalizedError.errorDescription` when it has one).
    init(error: any Error, title: String = "Couldn’t load this", retryTitle: String = "Try again", retry: (() -> Void)? = nil) {
        self.init(error.localizedDescription, title: title, retryTitle: retryTitle, retry: retry)
    }

    var body: some View {
        StateLayout(
            symbol: "exclamationmark.triangle", symbolTint: .hermesWarn, title: title, message: message,
            actionTitle: retry == nil ? nil : retryTitle, action: retry)
    }
}

/// A centered spinner with a line saying what is loading.
///
///     LoadingView()                       // "Loading…"
///     LoadingView("Loading threads…")
struct LoadingView: View {
    var label: String

    init(_ label: String = "Loading…") {
        self.label = label
    }

    var body: some View {
        VStack(spacing: Spacing.md) {
            ProgressView()
                .controlSize(.regular)
            Text(label)
                .font(.hermesSubheadline)
                .foregroundStyle(.hermesInkSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }
}

/// Shared layout for the empty and error states: symbol, title, message, one action.
private struct StateLayout: View {
    let symbol: String
    let symbolTint: Color
    let title: String
    let message: String?
    let actionTitle: String?
    let action: (() -> Void)?

    var body: some View {
        // Centered when it fits; scrolls when large type makes it taller than its space.
        ViewThatFits(in: .vertical) {
            stack
            ScrollView { stack }
        }
    }

    private var stack: some View {
        VStack(spacing: Spacing.lg) {
            Image(systemName: symbol)
                .font(.system(.largeTitle, weight: .regular))
                .foregroundStyle(symbolTint)
                .accessibilityHidden(true)
            VStack(spacing: Spacing.sm) {
                Text(title)
                    .font(.hermesTitle3)
                    .foregroundStyle(.hermesInk)
                if let message {
                    Text(message)
                        .font(.hermesCallout)
                        .foregroundStyle(.hermesInkSecondary)
                }
            }
            .multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.hermesSecondary(fullWidth: false))
                    .padding(.top, Spacing.xs)
            }
        }
        .frame(maxWidth: 340)
        .padding(Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#Preview("EmptyStateView") {
    EmptyStateView(
        symbol: "bubble.left.and.bubble.right", title: "No threads yet",
        message: "Conversations with Hermes show up here, wherever they started.",
        actionTitle: "New thread") {}
        .background(.hermesBackground)
}

#Preview("ErrorStateView") {
    ErrorStateView("The Mac didn’t answer. Check that it’s awake and Tailscale is on.") {}
        .background(.hermesBackground)
}

#Preview("LoadingView") {
    LoadingView("Loading threads…")
        .background(.hermesBackground)
}
