import HermesKit
import SwiftUI

// MARK: - Grouping Model for Canary Variation 1 Sidebar (Machines -> Agents -> Nested Chats)

/// One agent entry inside a Machine card on the Chats sidebar.
struct PortalSidebarAgent: Identifiable {
    /// Stable key combining machine id + profile name.
    let key: String
    var id: String { key }
    let macID: UUID?
    let profile: BotProfile
    /// Display name shown on the Agent card.
    let title: String
    /// Short quiet subtitle (custom description, model, or chat count).
    let subtitle: String
    /// All matching threads for this agent on this machine, newest first.
    let threads: [SessionSummary]
    /// True if any thread for this agent is currently streaming/working.
    let isWorking: Bool
}

/// Pure grouping helper turning paired Macs + threads into Canary's Machine -> Agent -> Chats hierarchy.
enum PortalSidebarGrouping {
    /// Default number of recent chats nested directly under each Agent card (Canary Variation 1).
    static let previewCount = 3

    static func agentKey(macID: UUID?, profileName: String) -> String {
        "\(macID?.uuidString ?? "local")::\(profileName.lowercased())"
    }

    /// Groups `threads` belonging to `mac` under its agents (`mac.profiles`, plus any profile found on threads).
    static func agents(
        for mac: ThreadsMac,
        threads: [SessionSummary],
        defaultAgentName: String,
        isWorking: (SessionSummary) -> Bool
    ) -> [PortalSidebarAgent] {
        // Bucket threads by normalized profile name (nil/empty -> default profile name).
        let defaultName = mac.profiles.first(where: \.isDefault)?.name ?? "default"
        var buckets: [String: [SessionSummary]] = [:]
        for thread in threads {
            let raw = thread.profile?.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = (raw?.isEmpty == false) ? raw! : defaultName
            buckets[name, default: []].append(thread)
        }

        // Start from known profiles (default first, preserving server order otherwise).
        var profiles: [BotProfile] = []
        if mac.profiles.isEmpty {
            profiles.append(BotProfile(name: defaultName, isDefault: true, displayName: defaultAgentName))
        } else {
            let defaults = mac.profiles.filter(\.isDefault)
            let others = mac.profiles.filter { !$0.isDefault }
            profiles = defaults + others
        }

        // Include any thread profile that wasn't returned in `mac.profiles`.
        let knownNames = Set(profiles.map(\.name))
        for extraName in buckets.keys.sorted() where !knownNames.contains(extraName) {
            profiles.append(BotProfile(name: extraName, isDefault: extraName == "default", displayName: extraName.capitalized))
        }

        return profiles.map { profile in
            let list = (buckets[profile.name] ?? []).sorted { a, b in
                (a.sortDate ?? .distantPast) > (b.sortDate ?? .distantPast)
            }
            let title: String
            if let display = profile.displayName?.trimmingCharacters(in: .whitespacesAndNewlines), !display.isEmpty {
                title = display
            } else if profile.isDefault || profile.name == "default" {
                title = defaultAgentName
            } else {
                title = profile.name.capitalized
            }

            let subtitle: String
            if let desc = profile.description?.trimmingCharacters(in: .whitespacesAndNewlines), !desc.isEmpty {
                subtitle = desc
            } else if let model = profile.model?.trimmingCharacters(in: .whitespacesAndNewlines), !model.isEmpty {
                let shortModel = model.split(separator: "/").last.map(String.init) ?? model
                subtitle = "\(shortModel) · \(chatCountLabel(list.count))"
            } else {
                subtitle = chatCountLabel(list.count)
            }

            return PortalSidebarAgent(
                key: agentKey(macID: mac.id, profileName: profile.name),
                macID: mac.id,
                profile: profile,
                title: title,
                subtitle: subtitle,
                threads: list,
                isWorking: list.contains(where: isWorking)
            )
        }
    }

    /// Selects the visible subset of chats for an agent card:
    /// all threads when expanded, else the 3 most recent plus any open/working/unread chat.
    static func visibleThreads(
        for agent: PortalSidebarAgent,
        showingAll: Bool,
        isOpen: (SessionSummary) -> Bool,
        isWorking: (SessionSummary) -> Bool
    ) -> [SessionSummary] {
        if showingAll || agent.threads.count <= previewCount {
            return agent.threads
        }
        var shown = Array(agent.threads.prefix(previewCount))
        let shownIDs = Set(shown.map(\.threadKey))
        for thread in agent.threads.dropFirst(previewCount) {
            if !shownIDs.contains(thread.threadKey), (isOpen(thread) || isWorking(thread) || thread.unread) {
                shown.append(thread)
            }
        }
        return shown
    }

    private static func chatCountLabel(_ count: Int) -> String {
        count == 1 ? "1 chat" : "\(count) chats"
    }
}

// MARK: - Portal Sidebar Header + New Chat Slab

/// Top of the Chats tab: Canary's `"Hermes // NOUS RESEARCH"` wordmark + full-width `"New chat"` slab.
struct PortalSidebarHeader<ActionMenu: View>: View {
    let hasMultipleTargets: Bool
    let startDefaultChat: () -> Void
    @ViewBuilder var targetsMenu: ActionMenu

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            PortalWordmarkHeader(compact: true)

            if hasMultipleTargets {
                Menu {
                    targetsMenu
                } label: {
                    newChatSlabLabel
                }
                .buttonStyle(.plain)
            } else {
                Button(action: startDefaultChat) {
                    newChatSlabLabel
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, Spacing.xs)
        .padding(.bottom, Spacing.sm)
    }

    private var newChatSlabLabel: some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: "square.and.pencil")
                .font(.hermesSubheadline.weight(.semibold))
                .foregroundStyle(.hermesAccent)
            Text("New chat")
                .font(.hermesHeadline)
                .foregroundStyle(.hermesInk)
            Spacer(minLength: 0)
            if hasMultipleTargets {
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.hermesInkTertiary)
            }
        }
        .padding(.horizontal, Spacing.md)
        .frame(maxWidth: .infinity, minHeight: 42)
        .background(.portalActionSlab, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                .strokeBorder(.hermesHairline, lineWidth: 1)
        )
        .contentShape(Rectangle())
    }
}

// MARK: - Portal Machine Header Row

/// Top cap of a Machine container card (`portalMachineCard`).
struct PortalMachineHeaderRow: View {
    let mac: ThreadsMac
    let isCollapsed: Bool
    let agentCount: Int
    let toggleCollapse: () -> Void

    private var dotStatus: StatusDot.Status {
        if mac.needsRepairing { return .warn }
        switch mac.status {
        case .connected: return .ok
        case .connecting: return .busy
        case .offline: return .error
        }
    }

    private var statusChip: (text: String, tone: PortalStatusChip.Tone) {
        if mac.needsRepairing { return ("Needs pairing", .warn) }
        switch mac.status {
        case .connected: return ("Online", .online)
        case .connecting: return ("Connecting", .busy)
        case .offline: return ("Offline", .offline)
        }
    }

    var body: some View {
        Button(action: toggleCollapse) {
            HStack(spacing: Spacing.sm) {
                StatusDot(dotStatus)
                VStack(alignment: .leading, spacing: 1) {
                    Text(mac.name)
                        .font(.hermesHeadline)
                        .foregroundStyle(.hermesInk)
                        .lineLimit(1)
                    if agentCount > 0 {
                        Text(agentCount == 1 ? "1 AGENT" : "\(agentCount) AGENTS")
                            .font(.hermesMonoMicro)
                            .tracking(0.6)
                            .foregroundStyle(.hermesInkTertiary)
                    }
                }
                Spacer(minLength: Spacing.xs)
                PortalStatusChip(text: statusChip.text, tone: statusChip.tone)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.hermesInkTertiary)
                    .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, Spacing.sm + 2)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityLabel("\(mac.name), \(statusChip.text)")
    }
}

// MARK: - Portal Agent Card Row

/// Canary's signature Agent Card (`portalAgentCard` / `#2E2EA8` `portalAgentCardOpen` with CRT texture,
/// Portal Orb avatar, agent name + mono subtitle, `+` new chat action, and disclosure chevron).
struct PortalAgentCardRow: View {
    let agent: PortalSidebarAgent
    let isHighlighted: Bool
    let isExpanded: Bool
    let canStartChat: Bool
    let toggleExpand: () -> Void
    let startNewChat: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
    }

    var body: some View {
        HStack(spacing: Spacing.sm + 2) {
            Button(action: toggleExpand) {
                HStack(spacing: Spacing.sm + 2) {
                    PortalAgentOrbAvatar(
                        profileName: agent.profile.name,
                        uiMeta: agent.profile.uiMeta,
                        size: 34,
                        isWorking: agent.isWorking
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text(agent.title)
                            .font(.hermesHeadline)
                            .foregroundStyle(.hermesInk)
                            .lineLimit(1)
                        Text(agent.subtitle)
                            .font(.hermesMonoMicro)
                            .foregroundStyle(isHighlighted ? .hermesInkSecondary : .hermesInkTertiary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if canStartChat {
                Button(action: startNewChat) {
                    Image(systemName: "plus")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.hermesInk)
                        .frame(width: 28, height: 28)
                        .background(
                            Color.white.opacity(colorScheme == .dark ? (isHighlighted ? 0.14 : 0.08) : 0.65),
                            in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                .strokeBorder(.hermesHairline, lineWidth: 1)
                        )
                        .frame(minWidth: 36, minHeight: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("New chat with \(agent.title)")
            }

            Button(action: toggleExpand) {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(isHighlighted ? .hermesInkSecondary : .hermesInkTertiary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: 22, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isExpanded ? "Collapse \(agent.title) chats" : "Expand \(agent.title) chats")
        }
        .padding(.horizontal, Spacing.sm + 2)
        .padding(.vertical, Spacing.sm + 1)
        .background {
            shape
                .fill(isHighlighted ? Color.portalAgentCardOpen : Color.portalAgentCard)
                .overlay {
                    Image("PortalAgentCRT")
                        .resizable()
                        .scaledToFill()
                        .opacity(colorScheme == .dark ? (isHighlighted ? 0.16 : 0.08) : 0.03)
                        .blendMode(.overlay)
                        .allowsHitTesting(false)
                }
                .clipShape(shape)
        }
        .overlay(
            shape.strokeBorder(isHighlighted ? Color.portalAgentCardRuleOpen : Color.portalAgentCardRule, lineWidth: 1)
        )
    }
}

// MARK: - Portal Compact Chat Row (Pinned & Nested under Agent)

/// Canary's tight, scannable chat row: 5pt leading indicator dot, crisp title, quiet source icon if
/// non-GUI, and trailing mono uppercase relative age (or live status dot).
struct PortalCompactChatRow: View {
    let thread: SessionSummary
    var isWorking: Bool = false
    var isSelected: Bool = false
    var subtitleTag: String? = nil
    var showsPin: Bool = false

    private var indicatorColor: Color {
        if isWorking { return .hermesOK }
        if thread.unread || isSelected { return .hermesAccent }
        return .hermesInkTertiary.opacity(0.38)
    }

    private var source: ThreadSource { ThreadSource(thread.source) }

    private var showsSourceIcon: Bool {
        switch source {
        case .desktop, .unknown: false
        default: true
        }
    }

    var body: some View {
        HStack(spacing: Spacing.sm) {
            Circle()
                .fill(indicatorColor)
                .frame(width: 5, height: 5)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(thread.displayTitle)
                    .font(thread.unread || isSelected ? .hermesHeadline : .hermesCallout)
                    .foregroundStyle(.hermesInk)
                    .lineLimit(1)
                if let subtitleTag {
                    Text(subtitleTag)
                        .font(.hermesMonoMicro)
                        .foregroundStyle(.hermesInkTertiary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: Spacing.xs)

            if showsSourceIcon {
                Image(systemName: source.symbol)
                    .font(.caption2)
                    .foregroundStyle(.hermesInkTertiary)
                    .accessibilityHidden(true)
            }
            if thread.pinned, showsPin {
                Image(systemName: "pin.fill")
                    .font(.caption2)
                    .foregroundStyle(.hermesAccent)
                    .accessibilityHidden(true)
            }
            if isWorking {
                PortalStatusChip(text: "Live", tone: .online, showsDot: true)
            } else {
                RelativeTimeText(thread.sortDate, placeholder: "")
                    .font(.hermesMonoMicro)
                    .textCase(.uppercase)
                    .foregroundStyle(.hermesInkTertiary)
                    .fixedSize()
            }
        }
        .padding(.horizontal, Spacing.sm + 2)
        .padding(.vertical, Spacing.sm)
        .frame(minHeight: 40)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .fill(.hermesAccentSoft)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel)
    }

    private var accessibilityLabel: String {
        var parts: [String] = []
        if thread.unread { parts.append("Unread") }
        parts.append(thread.displayTitle)
        if isWorking { parts.append("Working") }
        if let subtitleTag { parts.append(subtitleTag) }
        if let date = thread.sortDate, !isWorking {
            parts.append(RelativeTimeText.string(for: date, style: .long))
        }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Machine Card List Row Chrome

/// Wraps a `List` row inside a continuous Machine container card (`portalMachineCard`) so every nested
/// chat row keeps native `.swipeActions`, `.contextMenu`, and `.confirmationDialog`.
enum PortalCardSegment {
    case single
    case top
    case middle
    case bottom

    var radii: RectangleCornerRadii {
        switch self {
        case .single:
            RectangleCornerRadii(topLeading: Radius.lg, bottomLeading: Radius.lg, bottomTrailing: Radius.lg, topTrailing: Radius.lg)
        case .top:
            RectangleCornerRadii(topLeading: Radius.lg, bottomLeading: 0, bottomTrailing: 0, topTrailing: Radius.lg)
        case .middle:
            RectangleCornerRadii(topLeading: 0, bottomLeading: 0, bottomTrailing: 0, topTrailing: 0)
        case .bottom:
            RectangleCornerRadii(topLeading: 0, bottomLeading: Radius.lg, bottomTrailing: Radius.lg, topTrailing: 0)
        }
    }
}

extension View {
    /// Paints a `List` row as a slice of a Machine Card with exact outer margins and seamless edges.
    func portalMachineCardRow(_ segment: PortalCardSegment, innerHorizontalPadding: CGFloat = 6, innerVerticalPadding: CGFloat = 0) -> some View {
        self
            .padding(.horizontal, innerHorizontalPadding)
            .padding(.vertical, innerVerticalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                UnevenRoundedRectangle(cornerRadii: segment.radii, style: .continuous)
                    .fill(.portalMachineCard)
            }
            .padding(.horizontal, Layout.screenMargin)
            .padding(.bottom, (segment == .bottom || segment == .single) ? Spacing.md : 0)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.hermesBackground)
            .listRowSeparator(.hidden)
    }

    /// Plain Portal list row with no separator and screen margin insets.
    func portalPlainRow(verticalPadding: CGFloat = 0) -> some View {
        self
            .listRowInsets(EdgeInsets(top: verticalPadding, leading: Layout.screenMargin, bottom: verticalPadding, trailing: Layout.screenMargin))
            .listRowBackground(Color.hermesBackground)
            .listRowSeparator(.hidden)
    }
}

// MARK: - Add Machine Footer Button

/// Quiet Portal footer slab at the bottom of the Agents list for pairing another Mac / machine.
struct PortalAddMachineButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.sm) {
                Image(systemName: "plus.circle")
                    .font(.hermesSubheadline.weight(.medium))
                    .foregroundStyle(.hermesAccent)
                Text("Add machine")
                    .font(.hermesSubheadline.weight(.medium))
                    .foregroundStyle(.hermesInkSecondary)
                Spacer(minLength: 0)
                Text("PAIR MAC")
                    .font(.hermesMonoMicro)
                    .tracking(0.8)
                    .foregroundStyle(.hermesInkTertiary)
            }
            .padding(.horizontal, Spacing.md)
            .frame(maxWidth: .infinity, minHeight: 42)
            .background(
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .strokeBorder(.hermesHairline, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
