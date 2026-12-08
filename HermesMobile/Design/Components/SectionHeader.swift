import SwiftUI

/// The label above a group of rows: small, uppercase, quiet.
///
///     SectionHeader("Scheduled")
///     SectionHeader("Memories", count: 24)
///     SectionHeader("Platforms") { Button("Edit") { … } }
///
/// Works as a `Section` header in a `List` and as a plain heading in a `VStack`.
struct SectionHeader<Trailing: View>: View {
    let title: String
    var count: Int?
    private let trailing: Trailing

    init(_ title: String, count: Int? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.count = count
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.sm) {
            Text(title)
                .textCase(.uppercase)
                .tracking(0.9)
                .foregroundStyle(.hermesInkTertiary)
            if let count {
                Text(count, format: .number)
                    .font(.hermesMonoMicro)
                    .monospacedDigit()
                    .foregroundStyle(.hermesAccent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.hermesAccentSoft, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
            }
            Spacer(minLength: Spacing.sm)
            trailing
                .font(.hermesFootnote)
                .textCase(nil)
        }
        .font(.hermesLabel)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(_ title: String, count: Int? = nil) {
        self.init(title, count: count) { EmptyView() }
    }
}

/// The one-pixel rule between groups. Flat screens use whitespace first and
/// at most one of these between neighbors.
///
///     Hairline()
///     Hairline(inset: Layout.screenMargin)   // indent the leading edge
struct Hairline: View {
    var inset: CGFloat = 0
    @Environment(\.displayScale) private var displayScale

    init(inset: CGFloat = 0) {
        self.inset = inset
    }

    var body: some View {
        Rectangle()
            .fill(.hermesHairline)
            .frame(height: 1 / max(displayScale, 1))
            .padding(.leading, inset)
            .accessibilityHidden(true)
    }
}

#Preview("SectionHeader & Hairline") {
    VStack(alignment: .leading, spacing: Spacing.md) {
        SectionHeader("Scheduled")
        Text("Morning brief").font(.hermesHeadline).foregroundStyle(.hermesInk)
        Hairline()
        SectionHeader("Memories", count: 24)
        Text("Prefers short answers").font(.hermesBody).foregroundStyle(.hermesInk)
        Hairline(inset: Spacing.xl)
        SectionHeader("Platforms") {
            Button("Edit") {}
        }
    }
    .padding(Layout.screenMargin)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(.hermesBackground)
}
