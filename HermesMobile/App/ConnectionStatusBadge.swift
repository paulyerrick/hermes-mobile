import HermesKit
import SwiftUI

/// The shared "is my Mac there?" indicator. The shell puts one in every tab's
/// toolbar; any screen can also place it inline. Tapping it opens the System tab.
///
/// Quiet when things are fine (a dot), explicit when they aren't (dot + word).
struct ConnectionStatusBadge: View {
    @Environment(AppModel.self) private var app

    private var dot: StatusDot.Status {
        switch app.connectionStatus {
        case .connected: .ok
        case .connecting: .busy
        case .offline: .error
        }
    }

    private var word: String {
        switch app.connectionStatus {
        case .connected: "Connected"
        case .connecting: "Connecting"
        case .offline: "Offline"
        }
    }

    var body: some View {
        Button {
            app.selectedTab = .system
        } label: {
            StatusDot(dot, label: app.connectionStatus == .connected ? nil : word)
                .padding(.horizontal, Spacing.xs)
                .frame(minWidth: 28, minHeight: 28)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("\(app.connection?.name ?? "Mac"): \(word)")
        .accessibilityHint("Opens System")
    }
}

/// The paired Mac at a glance, with the way out. Used by the System tab.
struct ConnectionSummaryView: View {
    @Environment(AppModel.self) private var app
    @State private var confirmsUnpair = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            SectionHeader("This connection")
            KeyValueRow("Mac", value: app.connection?.name ?? "Not paired")
            Hairline()
            KeyValueRow("Status") {
                StatusDot(statusDot, label: statusText)
            }
            if let address = app.activeBaseURL {
                Hairline()
                KeyValueRow("Address", value: Self.display(address), monospaced: true)
            }
            if let version = app.hermesVersion {
                Hairline()
                KeyValueRow("Hermes", value: "Version \(version)")
            }
            Button("Disconnect this Mac", role: .destructive) {
                confirmsUnpair = true
            }
            .buttonStyle(.hermesSecondary)
            .padding(.top, Spacing.md)
            .confirmationDialog(
                "Disconnect \(app.connection?.name ?? "this Mac")?", isPresented: $confirmsUnpair, titleVisibility: .visible
            ) {
                Button("Disconnect", role: .destructive) { app.unpair() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Hermes keeps running on the Mac. To use it from this iPhone again, scan a new pairing code.")
            }
        }
    }

    private var statusDot: StatusDot.Status {
        switch app.connectionStatus {
        case .connected: .ok
        case .connecting: .busy
        case .offline: .error
        }
    }

    private var statusText: String {
        switch app.connectionStatus {
        case .connected: "Connected"
        case .connecting: "Connecting"
        case .offline(let reason): reason ?? "Offline"
        }
    }

    private static func display(_ url: URL) -> String {
        guard let host = url.host() else { return url.absoluteString }
        return url.port.map { "\(host):\($0)" } ?? host
    }
}

#if DEBUG
#Preview("ConnectionStatusBadge") {
    let connected = AppModel.preview(status: .connected)
    let connecting = AppModel.preview(status: .connecting)
    let offline = AppModel.preview(status: .offline(reason: nil))
    return VStack(spacing: Spacing.xl) {
        ConnectionStatusBadge().environment(connected)
        ConnectionStatusBadge().environment(connecting)
        ConnectionStatusBadge().environment(offline)
    }
    .padding()
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(.hermesBackground)
}
#endif
