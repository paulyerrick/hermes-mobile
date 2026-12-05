import SwiftUI

extension EnvironmentValues {
    /// True when the tab shows two columns: its root list on the leading side and
    /// the opened screen beside it (the iPhone Duo's inner display). False when
    /// the tab is one stack (any other iPhone, the Duo's outer display).
    ///
    /// Read this instead of `horizontalSizeClass` inside a tab: the root list
    /// lives in a narrow column, so its own size class says "compact" even when
    /// two columns are showing.
    ///
    /// Use it only to decide presentation: highlight the open row, pick a default
    /// detail, drop a "see all" row that the detail column makes redundant. Never
    /// keep different state for the two cases; the device can open or close at
    /// any moment and the same screen has to carry on.
    @Entry var showsDetailColumn: Bool = false
}

/// One tab's two columns: its root on the leading side, the opened screen beside it.
///
/// This is a `NavigationSplitView`, so in a narrow window it collapses into one
/// stack and behaves like a `NavigationStack`: the root's `NavigationLink(value:)`
/// and `.navigationDestination` modifiers push as they always did. In a wide
/// window the same links fill the detail column instead, and links inside that
/// screen push within the detail column.
///
/// `placeholder` is what the detail column shows while nothing has been opened.
/// It is the root of the detail column's own stack, never a pushed screen, so
/// it costs nothing when the tab is a single stack: there it is simply not shown.
struct TabColumns<Root: View, Placeholder: View>: View {
    @ViewBuilder var root: Root
    @ViewBuilder var placeholder: Placeholder

    @Environment(\.horizontalSizeClass) private var windowSizeClass
    /// The width the two columns share (the window less its side insets).
    @State private var availableWidth: CGFloat = 0

    /// True when both columns fit side by side at a comfortable width. Then the
    /// button that hides the root column is dropped: it would only take room
    /// from the title, and there is nothing to gain by hiding the list.
    private var columnsFitSideBySide: Bool {
        availableWidth >= Layout.sidebarIdealWidth + Layout.detailMinWidth
    }

    var body: some View {
        NavigationSplitView {
            root
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        ConnectionStatusBadge()
                    }
                }
                .toolbarTitleDisplayMode(.inlineLarge)
                .toolbar(removing: columnsFitSideBySide ? .sidebarToggle : nil)
                .navigationSplitViewColumnWidth(
                    min: Layout.sidebarMinWidth, ideal: Layout.sidebarIdealWidth, max: Layout.sidebarMaxWidth)
        } detail: {
            NavigationStack {
                placeholder
            }
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width - proxy.safeAreaInsets.leading - proxy.safeAreaInsets.trailing
        } action: { width in
            availableWidth = width
        }
        .environment(\.showsDetailColumn, windowSizeClass == .regular)
    }
}
