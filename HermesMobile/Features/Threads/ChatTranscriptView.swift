import HermesKit
import Observation
import SwiftUI

/// Where the transcript is scrolled to, shared between the transcript (which
/// scrolls) and the chat screen (which shows "Jump to latest" and sends).
@Observable
final class ChatScrollModel {
    /// True while the transcript keeps itself at the newest message. It turns
    /// off when the owner scrolls up and back on when they return to the bottom.
    var isFollowing = true
    /// Moves each time something asks for the newest message to be shown.
    private(set) var jumpRequests = 0

    @ObservationIgnored fileprivate var isUserScrolling = false
    /// Earlier messages only load once the owner has scrolled, never on first layout.
    @ObservationIgnored fileprivate var hasUserScrolled = false
    /// While an earlier page is loading: the row that was first before it arrived.
    @ObservationIgnored fileprivate var firstItemBeforeEarlierPage: String?

    /// Where each row sits in the transcript, as last laid out.
    @ObservationIgnored fileprivate var rowSpans: [String: ChatRowSpan] = [:]
    @ObservationIgnored fileprivate var metrics: ChatScrollMetrics?
    /// The reader's place while they are reading back rather than following.
    @ObservationIgnored fileprivate var place: ChatScrollPlace?
    /// The place to go back to once a change of width has been laid out.
    @ObservationIgnored fileprivate var placeToRestore: ChatScrollPlace?
    @ObservationIgnored fileprivate var isPlaceUpdateScheduled = false

    func jumpToLatest() {
        isFollowing = true
        jumpRequests += 1
    }

    #if DEBUG
    /// Scripted scrolling for simulator checks: `top` or `up`.
    var debugScroll: String?
    #endif
}

/// What the follow logic needs to know about the scroll view.
nonisolated struct ChatScrollMetrics: Equatable, Sendable {
    var contentHeight: CGFloat
    var containerHeight: CGFloat
    var offsetY: CGFloat
    var topInset: CGFloat
    var bottomInset: CGFloat

    init(_ geometry: ScrollGeometry) {
        // Not rounded: keeping one's place when a page is added above needs the exact offset.
        contentHeight = geometry.contentSize.height
        containerHeight = geometry.containerSize.height
        offsetY = geometry.contentOffset.y
        topInset = geometry.contentInsets.top
        bottomInset = geometry.contentInsets.bottom
    }

    /// How far the newest content is below the visible area.
    var distanceFromBottom: CGFloat { max(0, contentHeight + bottomInset - offsetY - containerHeight) }
    /// How far the oldest loaded content is above the visible area.
    var distanceFromTop: CGFloat { max(0, offsetY + topInset) }
    /// The height content can show in: it shrinks when the keyboard or a taller composer takes room.
    var visibleHeight: CGFloat { containerHeight - topInset - bottomInset }
}

/// A row's top and bottom edges in the transcript's own coordinates.
nonisolated struct ChatRowSpan: Equatable, Sendable {
    var top: CGFloat
    var bottom: CGFloat

    var height: CGFloat { bottom - top }
}

/// A place in the transcript that survives the text being wrapped again at
/// another width: a row, and how far down that row the top of the screen is.
nonisolated struct ChatScrollPlace: Equatable, Sendable {
    var rowID: String
    /// 0 at the row's top edge, 1 at its bottom.
    var fraction: CGFloat
}

/// The scrolling transcript of one thread.
///
/// It stays at the newest message while a reply streams in, unless the owner
/// has scrolled up to read; then it leaves them there. Scrolling to the top
/// loads earlier messages and keeps what was on screen in place.
///
/// The column it is in can change width under it: an iPhone Duo opening or
/// closing moves the same screen between one stack and the detail column.
/// Every message then wraps differently. A reader who was following the newest
/// message stays on it; one who had scrolled back keeps the line they were on.
struct ChatTranscriptView: View {
    let chat: ChatSession
    let scroll: ChatScrollModel
    @Binding var expanded: Set<String>
    let selectText: (String) -> Void

    @State private var position = ScrollPosition()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Within this distance of the bottom counts as "at the bottom".
    private static let followWithin: CGFloat = 48
    /// Earlier messages are fetched when the top is this close.
    private static let loadEarlierWithin: CGFloat = 360
    private nonisolated static let contentSpace = "chat-transcript"

    var body: some View {
        let rows = ChatTranscriptLayout.rows(for: chat.items)
        let actions = ChatRowActions(toggle: toggle, selectText: selectText)
        ScrollView {
            // Not lazy on purpose: with every row measured, the content height is exact, so
            // staying at the bottom and keeping one's place when a page is added above are
            // exact too. A thread loads a page at a time, so the stack stays a manageable size.
            VStack(alignment: .leading, spacing: 0) {
                if chat.hasEarlier { earlierMessages }
                ForEach(rows) { row in
                    ChatRowView(row: row, expanded: expanded.intersection(row.expandableIDs), actions: actions)
                        .equatable()
                        .padding(.top, Self.spacing(above: row))
                        .onGeometryChange(for: ChatRowSpan.self) { proxy in
                            let frame = proxy.frame(in: .named(Self.contentSpace))
                            return ChatRowSpan(top: frame.minY, bottom: frame.maxY)
                        } action: { span in
                            scroll.rowSpans[row.id] = span
                            schedulePlaceUpdate()
                        }
                        .onDisappear { scroll.rowSpans[row.id] = nil }
                }
            }
            .coordinateSpace(.named(Self.contentSpace))
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { _, _ in
                textWidthChanged()
            }
            .padding(.horizontal, Layout.screenMargin)
            .padding(.bottom, Spacing.lg)
            .frame(maxWidth: Layout.readableWidth)
            .frame(maxWidth: .infinity)
        }
        .scrollPosition($position)
        // Open at the newest message; a thread shorter than the screen still starts at the top.
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .defaultScrollAnchor(.top, for: .alignment)
        .scrollDismissesKeyboard(.interactively)
        .onScrollGeometryChange(for: ChatScrollMetrics.self) { geometry in
            ChatScrollMetrics(geometry)
        } action: { old, new in
            geometryChanged(from: old, to: new)
        }
        .onScrollPhaseChange { _, phase, context in
            phaseChanged(to: phase, metrics: ChatScrollMetrics(context.geometry))
        }
        .onChange(of: scroll.jumpRequests) {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                position.scrollTo(edge: .bottom)
            }
        }
        #if DEBUG
        .onChange(of: scroll.debugScroll) { _, command in runDebugScroll(command) }
        #endif
    }

    /// The top of what is loaded: a spinner while the previous page arrives, and
    /// a button for anyone who cannot or does not scroll there.
    private var earlierMessages: some View {
        Group {
            if chat.isLoadingEarlier {
                ProgressView()
                    .accessibilityLabel("Loading earlier messages")
            } else {
                Button("Load earlier messages") { loadEarlier() }
                    .buttonStyle(.borderless)
                    .font(.hermesFootnote.weight(.semibold))
            }
        }
        .frame(maxWidth: .infinity, minHeight: Layout.minTapTarget)
    }

    private static func spacing(above row: ChatRow) -> CGFloat {
        switch row {
        case .timestamp, .user: Spacing.xl
        case .assistant, .notice: Spacing.md
        case .activity: Spacing.sm
        }
    }

    private func toggle(_ id: String) {
        if expanded.contains(id) {
            expanded.remove(id)
        } else {
            expanded.insert(id)
        }
    }

    // MARK: Following the newest message

    private func geometryChanged(from old: ChatScrollMetrics, to new: ChatScrollMetrics) {
        scroll.metrics = new
        schedulePlaceUpdate()

        if let anchor = scroll.firstItemBeforeEarlierPage, chat.items.first?.id != anchor, new.contentHeight > old.contentHeight {
            // An earlier page was added above: keep what was on screen exactly where it was.
            // (`scrollTo(y:)` counts from the resting top position, which is `-topInset` as an offset.)
            scroll.firstItemBeforeEarlierPage = nil
            position.scrollTo(y: old.offsetY + old.topInset + new.contentHeight - old.contentHeight)
            return
        }

        if scroll.isUserScrolling {
            let atBottom = new.distanceFromBottom <= Self.followWithin
            if scroll.isFollowing != atBottom { scroll.isFollowing = atBottom }
        } else if scroll.isFollowing, new.distanceFromBottom > 0.5,
                  abs(new.contentHeight - old.contentHeight) > 0.5 || abs(new.visibleHeight - old.visibleHeight) > 0.5
        {
            // The reply grew, or the keyboard took room: stay with the newest line.
            position.scrollTo(edge: .bottom)
        }

        if scroll.hasUserScrolled, new.distanceFromTop <= Self.loadEarlierWithin { loadEarlier() }
    }

    private func phaseChanged(to phase: ScrollPhase, metrics: ChatScrollMetrics) {
        switch phase {
        case .tracking, .interacting, .decelerating:
            scroll.isUserScrolling = true
            scroll.hasUserScrolled = true
        case .idle, .animating:
            guard scroll.isUserScrolling else { return }
            scroll.isUserScrolling = false
            scroll.isFollowing = metrics.distanceFromBottom <= Self.followWithin
        @unknown default:
            break
        }
    }

    // MARK: Keeping one's place when the width changes

    /// Notes where the reader is, once this layout pass has reported everything.
    /// (Rows and the scroll view report separately and in no set order, so the
    /// place is worked out afterwards, when both are known to agree.)
    private func schedulePlaceUpdate() {
        guard !scroll.isPlaceUpdateScheduled else { return }
        scroll.isPlaceUpdateScheduled = true
        Task { @MainActor in
            scroll.isPlaceUpdateScheduled = false
            // A width change in the same pass has first call on the place noted before it.
            guard scroll.placeToRestore == nil else { return }
            scroll.place = scroll.isFollowing ? nil : currentPlace()
        }
    }

    /// The row under the top edge of the visible transcript.
    private func currentPlace() -> ChatScrollPlace? {
        guard let metrics = scroll.metrics else { return nil }
        let top = metrics.offsetY + metrics.topInset
        var nearest: (id: String, span: ChatRowSpan, distance: CGFloat)?
        for (id, span) in scroll.rowSpans where span.height > 0 {
            let distance = top < span.top ? span.top - top : max(0, top - span.bottom)
            if nearest == nil || distance < nearest!.distance { nearest = (id, span, distance) }
            if distance == 0 { break }
        }
        guard let nearest else { return nil }
        return ChatScrollPlace(rowID: nearest.id, fraction: (top - nearest.span.top) / nearest.span.height)
    }

    /// The transcript's text column got wider or narrower, so every message has
    /// wrapped again and the old scroll offset now points somewhere else. Following
    /// the newest message needs nothing here (`geometryChanged` keeps to the bottom);
    /// a reader who had scrolled back is returned to the row they were on.
    private func textWidthChanged() {
        guard !scroll.isFollowing, scroll.placeToRestore == nil, let place = scroll.place else { return }
        scroll.placeToRestore = place
        Task { @MainActor in
            defer { scroll.placeToRestore = nil }
            guard !scroll.isUserScrolling, !scroll.isFollowing, let span = scroll.rowSpans[place.rowID], let metrics = scroll.metrics else { return }
            let top = max(0, span.top + place.fraction * span.height)
            let lowest = metrics.contentHeight - metrics.visibleHeight
            if top >= lowest - Self.followWithin {
                // What they were reading is now on the last screenful.
                scroll.isFollowing = true
                position.scrollTo(edge: .bottom)
            } else {
                position.scrollTo(y: top)
            }
        }
    }

    private func loadEarlier() {
        guard chat.hasEarlier, !chat.isLoadingEarlier, scroll.firstItemBeforeEarlierPage == nil, let first = chat.items.first?.id else { return }
        scroll.firstItemBeforeEarlierPage = first
        Task {
            #if DEBUG
            // `-debugFlags slowearlier`: hold the page back long enough to photograph before and after.
            if ThreadsDebug.has("slowearlier") { try? await Task.sleep(for: .seconds(2)) }
            #endif
            await chat.loadEarlier()
            // The new rows are laid out on the next pass, where `geometryChanged` restores
            // the place. If nothing was added, stop waiting for it.
            try? await Task.sleep(for: .milliseconds(400))
            if scroll.firstItemBeforeEarlierPage == first { scroll.firstItemBeforeEarlierPage = nil }
        }
    }

    #if DEBUG
    private func runDebugScroll(_ command: String?) {
        switch command {
        case "top":
            scroll.hasUserScrolled = true
            scroll.isFollowing = false
            position.scrollTo(edge: .top)
        case "up":
            scroll.isFollowing = false
            position.scrollTo(y: ThreadsDebug.scrollY ?? 260)
        default:
            break
        }
    }
    #endif
}
