import SwiftUI

/// The spacing scale. Group with whitespace first; reach for a `Hairline` second.
nonisolated enum Spacing {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
    static let xxxl: CGFloat = 48
}

/// Corner radii — Hermes Portal squarer scale (chip 3, control 4, surface 6, agent/composer 9, machine 12).
nonisolated enum Radius {
    static let xs: CGFloat = 3
    static let sm: CGFloat = 6
    static let md: CGFloat = 9
    static let lg: CGFloat = 12
    static let xl: CGFloat = 15
}

nonisolated enum Layout {
    /// Horizontal margin between content and the screen edge. Matches where the
    /// system puts a large navigation title, so content lines up under it.
    static let screenMargin: CGFloat = 16
    /// Smallest comfortable touch target.
    static let minTapTarget: CGFloat = 44
    /// Widest a column of text or a form should grow (landscape, large phones).
    static let readableWidth: CGFloat = 520
    /// Widest the content of a detail column should grow when the column is wider
    /// than that (the iPhone Duo's inner display). Wider than `readableWidth`
    /// because detail screens mix text with tables, charts and controls.
    static let detailWidth: CGFloat = 680
    /// The root list's column when a tab shows two columns. The system picks a
    /// width in this range; rows must read well anywhere inside it.
    static let sidebarMinWidth: CGFloat = 280
    static let sidebarIdealWidth: CGFloat = 340
    static let sidebarMaxWidth: CGFloat = 400
    /// The narrowest a detail column can be and still read like a full screen.
    static let detailMinWidth: CGFloat = 400
}

extension View {
    /// Paints the screen background behind a screen's content, including under
    /// a `List` or `Form` (whose own background it hides).
    func hermesScreenBackground() -> some View {
        scrollContentBackground(.hidden)
            .background(Color.hermesBackground.ignoresSafeArea())
    }

    /// Flat list styling: plain rows on the screen background, token hairlines.
    /// Apply to a `List`; rows pick up the matching background and separator.
    func hermesListStyle() -> some View {
        listStyle(.plain)
            .hermesScreenBackground()
            .environment(\.defaultMinListRowHeight, Layout.minTapTarget)
    }

    /// Keeps a detail screen's content from stretching across a very wide column:
    /// caps it at `Layout.detailWidth` and centers it. Apply to the content inside
    /// a scroll view, not to the scroll view itself, so the whole column scrolls.
    func hermesDetailWidth() -> some View {
        frame(maxWidth: Layout.detailWidth)
            .frame(maxWidth: .infinity)
    }

    /// Marks the row whose screen is showing in the detail column. Has no effect
    /// unless `isSelected` is true and the tab is showing two columns, so a root
    /// list can pass "is this the open item" without checking the layout itself.
    func hermesSelectedRow(_ isSelected: Bool) -> some View {
        modifier(SelectedRowModifier(isSelected: isSelected))
    }

    /// Row chrome that matches `hermesListStyle()`. Apply to each row (or a `Section`'s content).
    func hermesListRow() -> some View {
        listRowBackground(Color.hermesBackground)
            .listRowSeparatorTint(.hermesHairline)
            .listRowInsets(EdgeInsets(top: Spacing.md, leading: Layout.screenMargin, bottom: Spacing.md, trailing: Layout.screenMargin))
    }
}

/// See `View.hermesSelectedRow(_:)`.
private struct SelectedRowModifier: ViewModifier {
    let isSelected: Bool
    @Environment(\.showsDetailColumn) private var showsDetailColumn

    func body(content: Content) -> some View {
        content
            .background {
                if isSelected && showsDetailColumn {
                    RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                        .fill(Color.hermesAccentSoft)
                        .padding(.horizontal, -Spacing.sm)
                        .padding(.vertical, -Spacing.xs)
                }
            }
            .accessibilityAddTraits(isSelected && showsDetailColumn ? .isSelected : [])
    }
}
