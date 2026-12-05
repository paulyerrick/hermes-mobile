#if DEBUG
import SwiftUI

/// Every design-system piece on one scrolling page, as a living reference.
/// Debug builds only:
///
///     xcrun simctl launch booted com.example.hermesmobile -debugGallery YES
///     … -debugGallery YES -debugGalleryAnchor Buttons     (start scrolled to a section)
struct DesignGallery: View {
    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xxl) {
                    group("StatusDot") {
                        HStack(spacing: Spacing.lg) {
                            ForEach(StatusDot.Status.allCases, id: \.self) { StatusDot($0) }
                        }
                        StatusDot(.ok, label: "Running")
                        StatusDot(.busy, label: "Working")
                        StatusDot(.error, label: "Disconnected")
                    }
                    group("SourceBadge") {
                        ForEach(["telegram", "gui", "tui", "local", "cron", "webhook", "oneshot", "sendblue", "api_server"], id: \.self) { raw in
                            HStack(spacing: Spacing.md) {
                                SourceBadge(raw, style: .iconOnly).frame(width: 22)
                                SourceBadge(raw)
                                Spacer()
                                RelativeTimeText(Date.now.addingTimeInterval(-Double(raw.count) * 1700))
                                    .font(.hermesCaption)
                                    .foregroundStyle(.hermesInkTertiary)
                            }
                        }
                    }
                    group("RelativeTimeText") {
                        KeyValueRow("Compact") { RelativeTimeText(Date.now.addingTimeInterval(-7200)).foregroundStyle(.hermesInk) }
                        KeyValueRow("Long, past") { RelativeTimeText(Date.now.addingTimeInterval(-300), style: .long).foregroundStyle(.hermesInk) }
                        KeyValueRow("Long, future") { RelativeTimeText(Date.now.addingTimeInterval(3 * 3600), style: .long).foregroundStyle(.hermesInk) }
                        KeyValueRow("Unknown") { RelativeTimeText(nil).foregroundStyle(.hermesInk) }
                    }
                    group("KeyValueRow & Hairline") {
                        KeyValueRow("Model", value: "glm-5.3-flash")
                        Hairline()
                        KeyValueRow("Session", value: "20261130_094512_a1b2c3", monospaced: true)
                        Hairline()
                        KeyValueRow("Gateway") { StatusDot(.ok, label: "Running") }
                    }
                    group("InlineBanner") {
                        InlineBanner(.info, "Hermes 0.23.5 is available", message: "You’re on 0.23.1.")
                        InlineBanner(.success, "Job resumed")
                        InlineBanner(.warning, "Telegram is reconnecting", message: "Messages sent now may be delayed.")
                        InlineBanner(.error, "Couldn’t pause the job", message: "The Mac didn’t answer.", actionTitle: "Retry") {}
                    }
                    group("Buttons") {
                        Button {} label: { Label("Scan pairing code", systemImage: "qrcode.viewfinder") }.buttonStyle(.hermesPrimary)
                        Button("Paste a link instead") {}.buttonStyle(.hermesSecondary)
                        Button("Disconnect this Mac", role: .destructive) {}.buttonStyle(.hermesSecondary)
                        Button("Disabled") {}.buttonStyle(.hermesPrimary).disabled(true)
                        HStack {
                            Button("Retry") {}.buttonStyle(.hermesSecondary(fullWidth: false))
                            Button("Continue") {}.buttonStyle(.hermesPrimary(fullWidth: false))
                        }
                    }
                    group("MonoBlock") {
                        MonoBlock("hermes-mobile pair")
                        MonoBlock("{\n  \"tool\": \"search_files\",\n  \"query\": \"a long argument that runs past the edge and scrolls sideways\"\n}")
                    }
                    group("LoadingView") {
                        LoadingView("Loading threads…").frame(height: 120)
                    }
                    group("EmptyStateView") {
                        EmptyStateView(symbol: "magnifyingglass", title: "No matches", message: "Try a different search.", actionTitle: "Clear search") {}
                            .frame(height: 260)
                    }
                    group("ErrorStateView") {
                        ErrorStateView("The Mac didn’t answer. Check that it’s awake and Tailscale is on.") {}
                            .frame(height: 280)
                    }
                }
                .padding(.horizontal, Layout.screenMargin)
                .padding(.vertical, Spacing.lg)
            }
            .hermesScreenBackground()
            .navigationTitle("Design system")
            .task {
                if let anchor = DebugLaunchOptions.galleryAnchor {
                    try? await Task.sleep(for: .milliseconds(300))
                    proxy.scrollTo(anchor, anchor: .top)
                }
            }
            }
        }
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            SectionHeader(title)
            content()
        }
        .id(title)
    }
}

#Preview("DesignGallery") {
    DesignGallery()
}
#endif
