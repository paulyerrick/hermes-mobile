import HermesKit
import SwiftUI

/// Pairing without the camera: paste the link the Mac shows alongside its QR code.
struct PasteLinkSheet: View {
    let onConnection: (HermesConnection) -> Void

    @State private var text: String
    @State private var errorMessage: String?
    @FocusState private var isEditing: Bool
    @Environment(\.dismiss) private var dismiss

    init(initialText: String = "", onConnection: @escaping (HermesConnection) -> Void) {
        _text = State(initialValue: initialText)
        self.onConnection = onConnection
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    Text("Paste the pairing link from your Mac. It starts with hermesmobile://")
                        .font(.hermesCallout)
                        .foregroundStyle(.hermesInkSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    TextField("hermesmobile://pair?…", text: $text, axis: .vertical)
                        .lineLimit(3...8)
                        .font(.hermesMonoSmall)
                        .foregroundStyle(.hermesInk)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .focused($isEditing)
                        .padding(Spacing.md)
                        .background(.hermesSurfaceSunken, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                        .accessibilityLabel("Pairing link")

                    PasteButton(payloadType: String.self) { strings in
                        if let pasted = strings.first {
                            text = pasted
                            errorMessage = nil
                        }
                    }
                    .labelStyle(.titleAndIcon)
                    .buttonBorderShape(.capsule)
                    .tint(.hermesAccentFill)

                    if let errorMessage {
                        InlineBanner(.error, "That link didn’t work", message: errorMessage)
                    }

                    Button("Connect", action: connect)
                        .buttonStyle(.hermesPrimary)
                        .disabled(trimmed.isEmpty)
                        .padding(.top, Spacing.sm)
                }
                .padding(Layout.screenMargin)
                .frame(maxWidth: Layout.readableWidth)
                .frame(maxWidth: .infinity)
            }
            .hermesScreenBackground()
            .navigationTitle("Paste a link")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onChange(of: text) { errorMessage = nil }
        }
    }

    private func connect() {
        do {
            let connection = try PairingLink.parse(trimmed)
            isEditing = false
            onConnection(connection)
        } catch {
            errorMessage = (error as? PairingLink.ParseError)?.errorDescription ?? error.localizedDescription
        }
    }
}

#Preview("PasteLinkSheet") {
    PasteLinkSheet(initialText: "hermesmobile://pair?v=1&name=Mac%20Studio&url=http%3A%2F%2F100.64.0.1%3A9119&token=example") { _ in }
}
