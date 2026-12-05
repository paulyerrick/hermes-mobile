import SwiftUI

/// One fact: a quiet key on the leading edge, its value on the trailing edge.
/// At accessibility text sizes the value drops under the key instead of squeezing.
///
///     KeyValueRow("Model", value: "glm-5.3-flash")
///     KeyValueRow("Session", value: session.id, monospaced: true)
///     KeyValueRow("Gateway") { StatusDot(.ok, label: "Running") }
struct KeyValueRow<Value: View>: View {
    let key: String
    private let value: Value

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(_ key: String, @ViewBuilder value: () -> Value) {
        self.key = key
        self.value = value()
    }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    keyText
                    value
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.lg) {
                    keyText
                    Spacer(minLength: Spacing.sm)
                    value
                        .multilineTextAlignment(.trailing)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var keyText: some View {
        Text(key)
            .font(.hermesSubheadline)
            .foregroundStyle(.hermesInkSecondary)
    }
}

extension KeyValueRow where Value == KeyValueText {
    /// A plain text value. Long values wrap; the text is selectable so it can be copied.
    init(_ key: String, value: String, monospaced: Bool = false) {
        self.init(key) { KeyValueText(text: value, monospaced: monospaced) }
    }
}

/// The text value used by `KeyValueRow(_:value:monospaced:)`.
struct KeyValueText: View {
    let text: String
    let monospaced: Bool

    var body: some View {
        Text(text)
            .font(monospaced ? .hermesMonoSmall : .hermesSubheadline)
            .foregroundStyle(.hermesInk)
            .textSelection(.enabled)
    }
}

#Preview("KeyValueRow") {
    VStack(spacing: Spacing.md) {
        KeyValueRow("Mac", value: "Mac Studio")
        Hairline()
        KeyValueRow("Model", value: "glm-5.3-flash")
        Hairline()
        KeyValueRow("Address", value: "http://100.64.0.1:9119", monospaced: true)
        Hairline()
        KeyValueRow("Gateway") { StatusDot(.ok, label: "Running") }
        Hairline()
        KeyValueRow("Description", value: "A long value that needs to wrap onto a second line to be readable in full.")
    }
    .padding(Layout.screenMargin)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .background(.hermesBackground)
}
