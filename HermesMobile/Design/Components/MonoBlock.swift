import SwiftUI

/// Monospaced text in a sunken block: commands, tool arguments and output, logs, raw JSON.
///
///     MonoBlock("hermes-mobile pair")
///     MonoBlock(toolOutput, maxHeight: 240)          // caps the height; scrolls both ways inside
///     MonoBlock(logLine, wraps: true)                // wrap long lines instead of scrolling sideways
///
/// Long lines scroll horizontally by default so columns and indentation survive.
/// The text is selectable, and a long press offers Copy.
struct MonoBlock: View {
    let text: String
    var wraps: Bool = false
    var maxHeight: CGFloat?

    init(_ text: String, wraps: Bool = false, maxHeight: CGFloat? = nil) {
        self.text = text
        self.wraps = wraps
        self.maxHeight = maxHeight
    }

    private var axes: Axis.Set {
        switch (wraps, maxHeight != nil) {
        case (true, true): .vertical
        case (true, false): []
        case (false, true): [.horizontal, .vertical]
        case (false, false): .horizontal
        }
    }

    var body: some View {
        ScrollView(axes) {
            Text(text)
                .font(.hermesMonoSmall)
                .foregroundStyle(.hermesInk)
                .textSelection(.enabled)
                .fixedSize(horizontal: !wraps, vertical: true)
                .frame(maxWidth: wraps ? .infinity : nil, alignment: .leading)
                .padding(Spacing.md)
        }
        .scrollBounceBehavior(.basedOnSize, axes: [.horizontal, .vertical])
        .frame(maxWidth: .infinity, maxHeight: maxHeight, alignment: .leading)
        .fixedSize(horizontal: false, vertical: maxHeight == nil)
        .background(.hermesSurfaceSunken, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .contextMenu {
            Button {
                UIPasteboard.general.string = text
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }
        }
        .accessibilityLabel(text)
    }
}

#Preview("MonoBlock") {
    ScrollView {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            MonoBlock("hermes-mobile pair")
            MonoBlock("{\n  \"tool\": \"search_files\",\n  \"query\": \"a very long argument that runs past the edge of the screen and scrolls sideways\"\n}")
            MonoBlock("A long log line that wraps instead of scrolling sideways because wrapping was requested for it.", wraps: true)
            MonoBlock((1...40).map { "line \($0): GET /api/health 200" }.joined(separator: "\n"), maxHeight: 160)
        }
        .padding(Layout.screenMargin)
    }
    .background(.hermesBackground)
}
