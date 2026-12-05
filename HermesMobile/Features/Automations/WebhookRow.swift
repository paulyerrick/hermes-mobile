import HermesKit
import SwiftUI
import UIKit

/// A request to switch a webhook on or off, waiting for the owner's go-ahead.
nonisolated struct WebhookToggleRequest: Hashable, Sendable {
    let hook: WebhookSubscription
    let enable: Bool

    var title: String {
        enable ? "Turn on “\(hook.name)”?" : "Turn off “\(hook.name)”?"
    }

    var message: String {
        enable
            ? "Anything that calls its address will be able to start Hermes again."
            : "Calls to its address will be refused until you turn it back on. The webhook itself is kept."
    }

    var confirmLabel: String {
        enable ? "Turn on webhook" : "Turn off webhook"
    }
}

nonisolated extension WebhookSubscription {
    /// What a call to this webhook sets off, in a sentence.
    var triggerSentence: String {
        let delivery = AutomationsDelivery(deliver: deliver)
        let staysOnMac = (deliver ?? "local") == "local"
        if deliverOnly {
            return staysOnMac
                ? "When called, saves what it received on the Mac without running Hermes."
                : "When called, forwards what it received to \(delivery.title) without running Hermes."
        }
        let skillNote: String =
            switch skills.count {
            case 0: ""
            case 1: " with the \(skills[0]) skill"
            default: " with \(skills.count) skills"
            }
        return "When called, Hermes will run\(skillNote) and \(delivery.sentence)."
    }

    /// The description, unless it is only the placeholder Hermes writes for a webhook it created itself.
    var ownDescription: String? {
        guard let description, !description.lowercased().hasPrefix("agent-created subscription") else { return nil }
        return description
    }

    /// Which calls it answers: "Any event", "Only push and release events".
    var eventsPhrase: String {
        switch events.count {
        case 0: "Any event"
        case 1: "Only “\(events[0])” events"
        default: "Only \(events.count) kinds of event"
        }
    }
}

/// One inbound webhook: what it sets off, whether it is on, and the address to call.
struct WebhookRow: View {
    let hook: WebhookSubscription
    /// An on/off request for this webhook is in flight.
    var isBusy = false
    /// Asks to switch it; the list confirms before anything changes.
    let requestToggle: (Bool) -> Void

    @State private var justCopied = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            if dynamicTypeSize.isAccessibilitySize {
                // At the largest sizes the words need the full width, so the switch gets a line of its own.
                name
                facts
                toggle
            } else {
                // The switch shares a line with the name only, so the sentences under it
                // keep the full width of a narrow column.
                HStack(alignment: .center, spacing: Spacing.md) {
                    name
                    toggle.labelsHidden()
                }
                facts
            }
            if let url = hook.url {
                address(url)
            }
        }
        .contextMenu {
            if let url = hook.url {
                Button {
                    copy(url)
                } label: {
                    Label("Copy address", systemImage: "doc.on.doc")
                }
            }
        }
    }

    private var name: some View {
        Text(hook.name.isEmpty ? "Unnamed webhook" : hook.name)
            .font(.hermesHeadline)
            .foregroundStyle(.hermesInk)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            if let description = hook.ownDescription {
                Text(description)
                    .font(.hermesSubheadline)
                    .foregroundStyle(.hermesInk)
            }
            Text(hook.triggerSentence)
                .font(.hermesSubheadline)
                .foregroundStyle(.hermesInkSecondary)
            StatusDot(hook.enabled ? .ok : .idle, label: "\(hook.enabled ? "On" : "Off") · \(hook.eventsPhrase)")
                .padding(.top, Spacing.xxs)
        }
        // A row taller than the screen would otherwise squeeze its text into fewer lines.
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var toggle: some View {
        Toggle(isOn: Binding(get: { hook.enabled }, set: { requestToggle($0) })) {
            Text(hook.enabled ? "Turn off" : "Turn on")
                .font(.hermesSubheadline)
                .foregroundStyle(.hermesInk)
        }
        .tint(.hermesAccentFill)
        .disabled(isBusy)
        .accessibilityLabel("Webhook “\(hook.name)”")
    }

    private func address(_ url: String) -> some View {
        let text = Text(url)
            .font(.hermesMonoSmall)
            .foregroundStyle(.hermesInk)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel("Address: \(url)")
        let copyButton = Button {
            copy(url)
        } label: {
            Label(justCopied ? "Copied" : "Copy", systemImage: justCopied ? "checkmark" : "doc.on.doc")
                .labelStyle(AutomationsTightLabelStyle())
                .font(.hermesFootnote.weight(.semibold))
                .foregroundStyle(justCopied ? .hermesOK : .hermesAccent)
                .frame(minWidth: Layout.minTapTarget, minHeight: Layout.minTapTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(justCopied ? "Address copied" : "Copy address")

        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 0) {
                    text.padding(.top, Spacing.md)
                    copyButton
                }
            } else {
                HStack(alignment: .center, spacing: Spacing.sm) {
                    text
                    copyButton
                }
            }
        }
        .padding(.leading, Spacing.md)
        .padding(.trailing, Spacing.xs)
        .background(.hermesSurfaceSunken, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    private func copy(_ url: String) {
        UIPasteboard.general.string = url
        justCopied = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            justCopied = false
        }
    }
}

#if DEBUG
#Preview("WebhookRow") {
    List {
        ForEach(AutomationsDebug.sampleModel().webhooks.value?.subscriptions ?? []) { hook in
            WebhookRow(hook: hook) { _ in }
                .hermesListRow()
        }
    }
    .hermesListStyle()
}
#endif

extension View {
    /// Asks before switching a webhook on or off.
    func webhookToggleConfirmation(_ pending: Binding<WebhookToggleRequest?>, perform: @escaping (WebhookToggleRequest) -> Void) -> some View {
        alert(
            pending.wrappedValue?.title ?? "",
            isPresented: Binding(
                get: { pending.wrappedValue != nil },
                set: { if !$0 { pending.wrappedValue = nil } }),
            presenting: pending.wrappedValue
        ) { request in
            Button(request.confirmLabel) { perform(request) }
            Button("Cancel", role: .cancel) {}
        } message: { request in
            Text(request.message)
        }
    }
}
