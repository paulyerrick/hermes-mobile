import HermesKit
import SwiftUI

/// The shared "is my Mac there?" indicator. The shell puts one in every tab's
/// toolbar; any screen can also place it inline.
///
/// With one Mac paired it is quiet when things are fine (a dot), explicit when
/// they aren't (dot + word), and tapping it opens the System tab. With several
/// Macs it names the one in use beside its dot and opens a menu to switch to
/// another (each listed with its status) or to open System.
struct ConnectionStatusBadge: View {
    @Environment(AppModel.self) private var app

    private var word: String { Self.word(for: app.connectionStatus) }

    var body: some View {
        if app.hasMultipleInstances {
            switcher
        } else {
            Button {
                app.selectedTab = .system
            } label: {
                StatusDot(Self.dot(for: app.connectionStatus), label: app.connectionStatus == .connected ? nil : word)
                    .padding(.horizontal, Spacing.xs)
                    .frame(minWidth: 28, minHeight: 28)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("\(app.connection?.name ?? "Mac"): \(word)")
            .accessibilityHint("Opens System")
        }
    }

    private var switcher: some View {
        let activeName = app.displayName(of: nil)
        return Menu {
            Picker("Machine in use", selection: activeBinding) {
                ForEach(app.instances) { instance in
                    Label {
                        Text(app.displayName(of: instance.id))
                        Text(Self.statusLine(for: instance))
                    } icon: {
                        Image(systemName: "desktopcomputer")
                    }
                    .tag(Optional(instance.id))
                }
            }
            .pickerStyle(.inline)
            Section {
                Button {
                    app.selectedTab = .system
                } label: {
                    Label("Manage machines", systemImage: "server.rack")
                }
            }
        } label: {
            HStack(spacing: Spacing.xs) {
                StatusDot(Self.dot(for: app.connectionStatus))
                Text(Self.shortName(activeName))
                    .font(.hermesFootnote.weight(.semibold))
                    .foregroundStyle(.hermesInk)
                    .lineLimit(1)
            }
            .padding(.horizontal, Spacing.xs)
            .frame(minWidth: 28, maxWidth: 96, minHeight: 28)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Machine in use: \(activeName), \(word)")
        .accessibilityHint("Switches to another machine")
    }

    private var activeBinding: Binding<UUID?> {
        Binding(
            get: { app.activeInstance?.id },
            set: { id in if let id { app.activate(id) } })
    }

    /// The first word of a long name, so the toolbar keeps its room ("Paul's
    /// MacBook Pro" shows as "Paul's"); the menu has the whole name.
    private static func shortName(_ name: String) -> String {
        guard name.count > 10, let first = name.split(separator: " ").first, first.count >= 3 else { return name }
        return String(first)
    }

    static func dot(for status: AppModel.ConnectionStatus) -> StatusDot.Status {
        switch status {
        case .connected: .ok
        case .connecting: .busy
        case .offline: .error
        }
    }

    static func word(for status: AppModel.ConnectionStatus) -> String {
        switch status {
        case .connected: "Online"
        case .connecting: "Connecting"
        case .offline: "Offline"
        }
    }

    /// The status a machine is listed with.
    static func statusLine(for instance: HermesInstance) -> String {
        instance.needsRepairing ? "Needs pairing again" : word(for: instance.connectionStatus)
    }
}

/// Every paired machine, which one is in use, and the ways to add or remove one.
/// Used by the System tab.
///
/// Tapping a machine makes it the one in use; its menu (the ellipsis, or a long
/// press) removes it from this iPhone after asking.
struct ConnectionSummaryView: View {
    @Environment(AppModel.self) private var app
    @State private var removing: HermesInstance?
    @State private var isAddingMac = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            SectionHeader("Machines", count: app.instances.count)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(app.instances) { instance in
                    if instance.id != app.instances.first?.id { Hairline() }
                    MacRow(instance: instance, name: app.displayName(of: instance.id), isActive: instance.id == app.activeInstance?.id) {
                        app.activate(instance.id)
                    } onRemove: {
                        removing = instance
                    }
                }
            }
            Button {
                isAddingMac = true
            } label: {
                Label("Add another machine", systemImage: "plus")
            }
            .buttonStyle(.hermesSecondary)
            .padding(.top, Spacing.sm)
            if !app.hasMultipleInstances {
                Button("Disconnect this machine", role: .destructive) {
                    removing = app.activeInstance
                }
                .buttonStyle(.hermesSecondary)
            }
        }
        .confirmationDialog(removalTitle, isPresented: isRemoving, titleVisibility: .visible, presenting: removing) { instance in
            Button(app.hasMultipleInstances ? "Remove" : "Disconnect", role: .destructive) { app.forget(instance.id) }
            Button("Cancel", role: .cancel) {}
        } message: { instance in
            Text(removalMessage(instance))
        }
        .sheet(isPresented: $isAddingMac) {
            AddMacSheet()
        }
    }

    private var removalTitle: String {
        guard let removing else { return "" }
        let name = app.displayName(of: removing.id)
        return app.hasMultipleInstances ? "Remove \(name) from this iPhone?" : "Disconnect \(name)?"
    }

    private func removalMessage(_ instance: HermesInstance) -> String {
        let base = "Hermes keeps running on the machine. To use it from this iPhone again, scan a new pairing code."
        guard instance.id == app.activeInstance?.id, let next = app.instances.first(where: { $0.id != instance.id }) else { return base }
        return base + " \(app.displayName(of: next.id)) becomes the machine in use."
    }

    private var isRemoving: Binding<Bool> {
        Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })
    }
}

/// One paired machine: its status, address and version, and whether it is in use.
private struct MacRow: View {
    let instance: HermesInstance
    let name: String
    let isActive: Bool
    let onActivate: () -> Void
    let onRemove: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.md) {
            Button(action: onActivate) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        HStack(spacing: Spacing.sm) {
                            Text(name)
                                .font(.hermesHeadline)
                                .foregroundStyle(.hermesInk)
                                .lineLimit(2)
                            PortalStatusChip(text: chip.text, tone: chip.tone, showsDot: true)
                            if isActive {
                                Image(systemName: "checkmark")
                                    .font(.hermesFootnote.weight(.bold))
                                    .foregroundStyle(.hermesAccent)
                                    .accessibilityHidden(true)
                            }
                        }
                        if let offlineReason {
                            Text(offlineReason)
                                .font(.hermesFootnote)
                                .foregroundStyle(.hermesInkSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let details {
                            Text(details)
                                .font(.hermesMonoMicro)
                                .foregroundStyle(.hermesInkTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isActive)
            .accessibilityElement(children: .combine)
            .accessibilityLabel([name, isActive ? "In use" : nil, statusText, details].compactMap(\.self).joined(separator: ", "))
            .accessibilityHint(isActive ? "" : "Makes this the machine in use")

            Menu {
                if !isActive {
                    Button(action: onActivate) { Label("Use this machine", systemImage: "checkmark.circle") }
                }
                Button(role: .destructive, action: onRemove) { Label("Remove from this iPhone…", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.hermesBody)
                    .foregroundStyle(.hermesInkSecondary)
                    .frame(minWidth: Layout.minTapTarget, minHeight: Layout.minTapTarget)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Options for \(name)")
        }
        .padding(.vertical, Spacing.sm)
        .contextMenu {
            if !isActive {
                Button(action: onActivate) { Label("Use this machine", systemImage: "checkmark.circle") }
            }
            Button(role: .destructive, action: onRemove) { Label("Remove from this iPhone…", systemImage: "trash") }
        }
    }

    private var chip: (text: String, tone: PortalStatusChip.Tone) {
        if instance.needsRepairing { return ("Needs pairing", .warn) }
        switch instance.connectionStatus {
        case .connected: return ("Online", .online)
        case .connecting: return ("Connecting", .busy)
        case .offline: return ("Offline", .offline)
        }
    }

    private var offlineReason: String? {
        guard !instance.needsRepairing, case .offline(let reason) = instance.connectionStatus else { return nil }
        return reason
    }

    private var statusText: String {
        if instance.needsRepairing { return "Needs pairing again" }
        switch instance.connectionStatus {
        case .connected: return isActive ? "Online, in use" : "Online"
        case .connecting: return "Connecting"
        case .offline(let reason): return reason ?? "Offline"
        }
    }

    /// Address and version, on one line where they fit.
    private var details: String? {
        let address = instance.activeBaseURL.map(Self.display)
        let version = instance.hermesVersion.map { "Hermes \($0)" }
        let parts = [address, version].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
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
        ConnectionStatusBadge().environment(AppModel.previewWithInstances())
    }
    .padding()
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(.hermesBackground)
}

#Preview("Macs") {
    ScrollView {
        ConnectionSummaryView()
            .padding()
    }
    .environment(AppModel.previewWithInstances())
    .background(.hermesBackground)
}
#endif
