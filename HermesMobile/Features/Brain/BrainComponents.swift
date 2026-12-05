import HermesKit
import SwiftUI

/// The few sizes the Brain screens share that the design system has no token for.
nonisolated enum BrainLayout {
    /// Width kept for a row's leading symbol, so titles line up down the list.
    static let symbolColumn: CGFloat = 28
    /// Height an empty state is given inside a list, so it reads as a region and not a row.
    static let emptyRegionMinHeight: CGFloat = 340
}

/// The mark a skill carries when Hermes wrote it: a small symbol and two words.
struct BrainOriginMark: View {
    let origin: BrainSkillOrigin

    var body: some View {
        if let mark = origin.mark {
            Label(mark, systemImage: origin == .selfTaught ? "sparkles" : "person.wave.2")
                .labelStyle(BrainTightLabelStyle())
                .font(.hermesLabel)
                .foregroundStyle(.hermesTeal)
                .accessibilityLabel(origin == .selfTaught ? "Hermes taught itself this" : "You taught Hermes this")
        }
    }
}

/// An icon and a title set close together, for metadata lines.
struct BrainTightLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}

/// A skill's on/off switch. Flips at once; the model puts it back if the Mac refuses.
struct BrainSkillSwitch: View {
    let model: BrainModel
    let entry: BrainSkillEntry

    var body: some View {
        Toggle(
            "Turn \(entry.title) on or off",
            isOn: Binding(
                get: { entry.skill.enabled },
                set: { model.setSkill(entry.skill.name, enabled: $0) }
            )
        )
        .labelsHidden()
        .tint(.hermesAccentFill)
        .disabled(entry.skill.locked || model.skillSwitches[entry.skill.name] != nil)
        .accessibilityLabel(entry.title)
        .accessibilityValue(entry.skill.enabled ? "On" : "Off")
        .accessibilityHint(entry.skill.locked ? "Locked on the Mac, so it can’t be changed from here." : "")
    }
}

/// Shows the model's latest failed action over the foot of a screen until dismissed.
///
/// It sits at the bottom on purpose. A banner inset at the top of a screen
/// that has a large title makes the navigation bar drop the title; at the
/// bottom it is also in view wherever the list is scrolled to. The root, which
/// has a large title, reports a failed refresh here too for the same reason.
private struct BrainNoticeModifier: ViewModifier {
    let model: BrainModel
    var showsActions = true
    var refreshFailure: HermesError?
    var retry: (() async -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var notice: BrainNotice? { showsActions ? model.notice : nil }

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if refreshFailure != nil || notice != nil {
                    VStack(spacing: Spacing.sm) {
                        if let refreshFailure {
                            InlineBanner(
                                .warning, "Showing what was loaded earlier", message: refreshFailure.localizedDescription,
                                actionTitle: retry == nil ? nil : "Try again",
                                action: retry.map { retry in { Task { await retry() } } })
                        }
                        if let notice {
                            InlineBanner(.error, notice.title, message: notice.message, actionTitle: "Dismiss") {
                                model.notice = nil
                            }
                        }
                    }
                    .padding(.horizontal, Layout.screenMargin)
                    .padding(.vertical, Spacing.sm)
                    .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: notice)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: refreshFailure)
    }
}

extension View {
    /// Adds the banner for an action that failed and was rolled back, and
    /// (when given one) for a refresh that failed while older content is showing.
    ///
    /// `showsActions` is false where another screen on show is already reporting
    /// the failed action: the root list, while a screen is open beside it.
    func brainNotice(
        _ model: BrainModel, showsActions: Bool = true, refreshFailure: HermesError? = nil, retry: (() async -> Void)? = nil
    ) -> some View {
        modifier(BrainNoticeModifier(model: model, showsActions: showsActions, refreshFailure: refreshFailure, retry: retry))
    }

    /// For the `List` of a screen that fills the detail column: keeps its rows
    /// from stretching past `Layout.detailWidth` when the column is wider than
    /// that, by widening the margins. The list itself still spans the column, so
    /// it scrolls from anywhere and its scroll bar stays at the edge.
    func brainDetailColumn() -> some View {
        modifier(BrainDetailColumnModifier())
    }

    /// A list row that carries its own spacing and draws no separator: a
    /// heading, a paragraph, a control that is not one of a run of like rows.
    func brainPlainRow(top: CGFloat = Spacing.md, bottom: CGFloat = Spacing.md) -> some View {
        listRowBackground(Color.hermesBackground)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: top, leading: Layout.screenMargin, bottom: bottom, trailing: Layout.screenMargin))
    }
}

/// See `View.brainDetailColumn()`.
private struct BrainDetailColumnModifier: ViewModifier {
    @State private var width: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .contentMargins(.horizontal, max(0, (width - Layout.detailWidth) / 2), for: .scrollContent)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { width in
                self.width = width
            }
    }
}

/// The mark on a row that pushes another screen.
///
/// `inRootList` rows drop it when the tab shows two columns: there the screen
/// opens beside the list, and the open row is marked instead.
struct BrainRowChevron: View {
    var inRootList = false
    @Environment(\.showsDetailColumn) private var showsDetailColumn

    var body: some View {
        if !(inRootList && showsDetailColumn) {
            Image(systemName: "chevron.right")
                .font(.hermesFootnote.weight(.semibold))
                .foregroundStyle(.hermesInkTertiary)
                .accessibilityHidden(true)
        }
    }
}

/// A quiet line of explanation under a group of rows.
struct BrainFootnote: View {
    private let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.hermesFootnote)
            .foregroundStyle(.hermesInkTertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .brainPlainRow(top: Spacing.sm, bottom: Spacing.md)
    }
}

/// A `SectionHeader` as the first row of a group in a list.
///
/// It is a row rather than the section's pinned header on purpose: a pinned
/// header has no background of its own, so the rows scroll through it.
struct BrainListHeader<Trailing: View>: View {
    private let title: String
    private let count: Int?
    private let trailing: Trailing

    init(_ title: String, count: Int? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.count = count
        self.trailing = trailing()
    }

    var body: some View {
        SectionHeader(title, count: count) { trailing }
            .brainPlainRow(top: Spacing.xl, bottom: Spacing.xs)
    }
}

extension BrainListHeader where Trailing == EmptyView {
    init(_ title: String, count: Int? = nil) {
        self.init(title, count: count) { EmptyView() }
    }
}
