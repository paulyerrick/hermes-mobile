import HermesKit
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// One thread: its transcript, the composer, and whatever Hermes is waiting on.
///
/// Get the `ChatSession` from `app.chat(for:)` or `app.newChat(profile:)`, so a
/// reply that is still streaming carries on when this screen goes away.
struct ChatView: View {
    let chat: ChatSession
    /// How the screen is used outside the Threads tab (a bot's Bot Chat, canned data).
    let options: ChatViewOptions

    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.showsDetailColumn) private var showsDetailColumn
    @Environment(\.tabBarPlacement) private var tabBarPlacement

    /// The thread's row on the Mac: where it started, pinned, archived, counts.
    @State private var summary: SessionSummary?
    @State private var draft = ""
    @State private var expanded: Set<String> = []
    @State private var scroll = ChatScrollModel()
    @State private var sheet: ChatSheet?
    @State private var isRenaming = false
    @State private var renameText = ""
    /// A title set from here, shown until Hermes reports the thread's title again.
    @State private var renamedTitle: String?
    @State private var banner: ChatBanner?
    @State private var isUpdating = false
    @State private var isCopying = false
    @State private var screenHeight: CGFloat = 0
    @FocusState private var composerFocused: Bool
    /// Pictures and files that go with the next message.
    @State private var attachments: [OutgoingAttachment] = []
    /// Picked or dropped items still being read.
    @State private var preparing = 0
    @State private var photoSelection: [PhotosPickerItem] = []
    @State private var isPickingPhotos = false
    @State private var isPickingFiles = false
    @State private var isTakingPhoto = false
    @State private var isDropTargeted = false
    /// The `/` menu for what is in the composer.
    @State private var slashSuggestions: [SlashSuggestion] = []

    init(chat: ChatSession, summary: SessionSummary? = nil, options: ChatViewOptions = ChatViewOptions()) {
        self.chat = chat
        self.options = options
        _summary = State(initialValue: summary)
    }

    var body: some View {
        ChatTranscriptArea(
            chat: chat, scroll: scroll, expanded: $expanded, agentName: resolvedAgentTitle,
            machineAgentTag: machineAgentSubtitle, orbProfile: agentProfile, isForeverChat: options.isForeverChat
        ) { text in
            sheet = .selectText(text)
        }
        .safeAreaInset(edge: .top, spacing: 0) { bannerView }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
        // Pictures, files, text and links dragged in from another app, such as Photos
        // beside this one on the open Duo.
        .onDrop(of: [.item], isTargeted: $isDropTargeted) { providers in
            receiveDrop(providers)
            return true
        }
        .overlay {
            if isDropTargeted { ChatDropOverlay() }
        }
        .photosPicker(isPresented: $isPickingPhotos, selection: $photoSelection, maxSelectionCount: 10, matching: .images)
        .onChange(of: photoSelection) { _, picked in
            guard !picked.isEmpty else { return }
            photoSelection = []
            for item in picked { prepare { try await ChatAttachmentPrep.photo(item) } }
        }
        .fileImporter(isPresented: $isPickingFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                for url in urls { prepare { try await ChatAttachmentPrep.pickedFile(url) } }
            case .failure(let error):
                banner = ChatBanner(title: "Couldn’t open that file", message: error.localizedDescription, isFailure: true)
            }
        }
        .fullScreenCover(isPresented: $isTakingPhoto) {
            ChatCameraPicker { image in
                prepare { try await ChatAttachmentPrep.cameraPhoto(image) }
            }
            .ignoresSafeArea()
        }
        .hermesScreenBackground()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { principalHeader }
            ToolbarItem(placement: .primaryAction) { actionsMenu }
        }
        .toolbarBackground(.hermesBackground.opacity(0.95), for: .navigationBar)
        .toolbarBackgroundVisibility(.visible, for: .navigationBar)
        .toolbarVisibility(hidesTabBar ? .hidden : .automatic, for: .tabBar)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { height in
            screenHeight = height
        }
        .task(id: chat.id) { await start() }
        .task(id: SummaryKey(storedID: chat.storedSessionID, changes: app.changes(.sessions), isStreaming: chat.isStreaming)) {
            await refreshSummary()
        }
        .onChange(of: chat.title) { renamedTitle = nil }
        // Kept as it is typed, not only on the way out, so the words are safe
        // whatever becomes of this screen.
        .onChange(of: draft) { ChatDrafts.save(draft, for: chat.id) }
        .task(id: draft) { await loadSlashSuggestions(for: draft) }
        .onChange(of: attachments) { ChatDrafts.save(attachments, for: chat.id) }
        .onChange(of: isWaitingOnOwner) { _, isWaiting in
            // Whatever Hermes is asking must not sit behind the keyboard.
            if isWaiting { composerFocused = false }
        }
        .onDisappear {
            ChatDrafts.save(draft, for: chat.id)
            ChatDrafts.save(attachments, for: chat.id)
            Task { await chat.detach() }
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .details:
                ChatDetailsSheet(chat: chat, summary: summary, botName: botName)
            case .model:
                ChatModelPicker(chat: chat, current: currentModel) { outcome in
                    switch outcome {
                    case .switched(let model):
                        banner = ChatBanner(title: "Now using \(model.shortModelName)", message: nil, isFailure: false)
                    case .deferred(let model):
                        banner = ChatBanner(
                            title: "Switching to \(model.shortModelName)", message: "It takes over when the current reply finishes.",
                            isFailure: false)
                    case .needsConfirmation:
                        break
                    }
                }
            case .selectText(let text):
                ChatSelectTextSheet(text: text)
            }
        }
        .alert("Rename thread", isPresented: $isRenaming) {
            TextField("Title", text: $renameText)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { rename(to: renameText) }
                .disabled(renameText.threadsTrimmed == nil)
        } message: {
            Text("Each thread needs its own title.")
        }
    }

    // MARK: Title and state

    private var title: String {
        options.title ?? renamedTitle ?? chat.title.threadsTrimmed ?? summary?.displayTitle ?? "New chat"
    }

    /// Who answers: the bot's own name on a Bot Chat, else the agent's.
    private var agentName: String {
        options.agentName ?? app.threadsAgentName
    }

    private var agentProfile: BotProfile? {
        app.threadsAgentProfile(for: chat, summary: summary)
    }

    private var resolvedAgentTitle: String {
        if let optionName = options.agentName { return optionName }
        if let profile = agentProfile { return profile.title }
        return agentName
    }

    private var machineAgentSubtitle: String {
        let machine = app.threadsMachineName(for: chat)
        return "\(machine) // \(resolvedAgentTitle)".uppercased()
    }

    private var principalHeader: some View {
        HStack(spacing: Spacing.sm) {
            PortalAgentOrbAvatar(
                profileName: agentProfile?.name ?? chat.profile ?? summary?.profile ?? "default",
                uiMeta: agentProfile?.uiMeta,
                size: 24,
                isWorking: chat.isStreaming
            )
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.hermesHeadline)
                    .foregroundStyle(.hermesInk)
                    .lineLimit(1)
                Text(machineAgentSubtitle)
                    .font(.hermesMonoMicro)
                    .tracking(0.6)
                    .foregroundStyle(.hermesInkTertiary)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(resolvedAgentTitle)")
    }

    /// Rename, pin and archive: not for a conversation that must keep its title
    /// (a Bot Chat is found by it), nor for canned data.
    private var canEditThread: Bool {
        chat.storedSessionID != nil && !chat.isNewHere && !options.isForeverChat && !options.isSample
    }

    /// The tab bar steps aside for a thread only where that gives the composer its
    /// height: one stack, with the bar along the bottom (an ordinary iPhone). Beside
    /// the list the thread is not a pushed screen and the other tabs have to stay one
    /// tap away; and a bar the system keeps anywhere else costs the composer nothing.
    private var hidesTabBar: Bool {
        guard !showsDetailColumn else { return false }
        return tabBarPlacement == nil || tabBarPlacement == .bottomBar
    }

    /// The model the thread runs on: what the live session said, else the stored
    /// thread's, else the bot's default.
    private var currentModel: String? {
        chat.model ?? chat.usage?.model ?? summary?.model ?? agentProfile?.model
    }

    /// The model can be changed from here on a live install, not on canned data.
    private var canPickModel: Bool {
        !isOffline && !chat.isStreaming
    }

    private var isWaitingOnOwner: Bool {
        chat.pendingApproval != nil || chat.pendingClarify != nil
    }

    private var isOffline: Bool {
        if options.isSample { return false }
        #if DEBUG
        if ThreadsDebug.has("offline") { return true }
        #endif
        return !app.threadsIsConnected(for: chat)
    }

    /// The owning bot's name, when there is more than one bot to tell apart.
    private var botName: String? {
        guard app.threadsHasSeveralBots, let profile = chat.profile ?? summary?.profile else { return nil }
        let profiles = app.instance(app.instanceID(of: chat))?.profiles ?? app.profiles
        return profiles.first { $0.name == profile }?.title ?? profile
    }

    /// The origin, when it is a messaging channel that will not see replies sent from here.
    private var messagingChannel: ThreadSource? {
        guard let summary else { return nil }
        let source = ThreadSource(summary.source)
        return ThreadSourceCatalog.isMessagingChannel(source) ? source : nil
    }

    // MARK: Bottom bar

    private var bottomBar: some View {
        VStack(spacing: 0) {
            if !scroll.isFollowing {
                // Floats over the transcript, just above the bar.
                jumpToLatest
                    .padding(.bottom, Spacing.sm)
                    .transition(.opacity)
            }
            bar
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: scroll.isFollowing)
    }

    /// The composer, or the prompt that has taken its place.
    private var bar: some View {
        VStack(spacing: 0) {
            if let approval = chat.pendingApproval {
                prompt(tint: .hermesWarn) {
                    ChatApprovalPanel(approval: approval, agentName: resolvedAgentTitle, availableHeight: screenHeight) { choice in
                        Task { await chat.answerApproval(choice) }
                    }
                }
            } else if let clarify = chat.pendingClarify {
                prompt(tint: .hermesAccent) {
                    ChatClarifyPanel(request: clarify, agentName: resolvedAgentTitle, availableHeight: screenHeight) { answers in
                        Task { await chat.answerClarify(answers) }
                    } skip: {
                        Task { await chat.cancelClarify() }
                    }
                }
            } else {
                composerArea
            }
        }
        .background(isWaitingOnOwner ? Color.hermesSurface : Color.hermesBackground)
    }

    /// A prompt from Hermes takes the composer's place: a raised panel under a
    /// colored rule, so it cannot be mistaken for part of the conversation.
    private func prompt(tint: Color, @ViewBuilder _ content: () -> some View) -> some View {
        content()
            .padding(.horizontal, Layout.screenMargin)
            .padding(.top, Spacing.lg)
            .padding(.bottom, Spacing.sm)
            .frame(maxWidth: Layout.readableWidth)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(tint)
                    .frame(height: Spacing.xs)
                    .accessibilityHidden(true)
            }
    }

    private var composerArea: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            if let working = workingStatus {
                StatusDot(.busy, label: working)
                    .padding(.horizontal, Spacing.xs)
            }
            if let failure = unshownFailure {
                InlineBanner(.error, "That didn’t go through", message: failure.localizedDescription)
            }
            connectionNote
            ChatComposer(
                text: $draft, attachments: attachments, preparing: preparing,
                removeAttachment: { id in attachments.removeAll { $0.id == id } },
                attach: attachActions,
                modelLabel: currentModel ?? (isOffline ? nil : "Model"),
                pickModel: canPickModel ? { composerFocused = false; sheet = .model } : nil,
                suggestions: slashSuggestions,
                pickSuggestion: { suggestion in
                    draft = suggestion.insertion + " "
                    slashSuggestions = []
                },
                isFocused: $composerFocused, placeholder: dynamicTypeSize.isAccessibilitySize ? "Message" : "Message \(resolvedAgentTitle)…",
                isStreaming: chat.isStreaming,
                canSend: !isOffline, send: send, stop: { Task { await chat.stop() } })
        }
        .padding(.horizontal, Layout.screenMargin)
        .padding(.vertical, Spacing.sm)
        .frame(maxWidth: Layout.readableWidth)
        .frame(maxWidth: .infinity)
    }

    private var attachActions: ChatAttachActions {
        ChatAttachActions(
            pickPhotos: { isPickingPhotos = true },
            takePhoto: ChatCameraPicker.isAvailable ? { isTakingPhoto = true } : nil,
            pickFiles: { isPickingFiles = true })
    }

    /// What Hermes is doing right now, in its own words when it has said.
    private var workingStatus: String? {
        guard chat.phase == .streaming else { return nil }
        return chat.statusLine?.threadsTrimmed ?? "\(agentName) is working…"
    }

    /// A failure that no message in the transcript already explains.
    private var unshownFailure: HermesError? {
        guard case .failed(let error) = chat.phase, chat.hasLoaded else { return nil }
        if case .failed = chat.items.last(where: { $0.userMessage != nil })?.userMessage?.delivery { return nil }
        return error
    }

    @ViewBuilder private var connectionNote: some View {
        if isOffline {
            if app.connectionStatus == .connecting {
                StatusDot(.busy, label: "Connecting to your Mac…")
                    .padding(.horizontal, Spacing.xs)
            } else {
                StatusDot(.error, label: "Offline. You can keep typing; sending works again when your Mac is reachable.")
                    .padding(.horizontal, Spacing.xs)
            }
        } else if let channel = messagingChannel, !composerFocused {
            // Shown on arrival; it steps aside while typing, when room above the keyboard is short.
            Text("Started in \(channel.title). Messages you send here are answered here and may not show up in \(channel.title).")
                .font(.hermesCaption)
                .foregroundStyle(.hermesInkTertiary)
                .padding(.horizontal, Spacing.xs)
        }
    }

    private var jumpToLatest: some View {
        Button {
            scroll.jumpToLatest()
        } label: {
            Label("Jump to latest", systemImage: "arrow.down")
                .font(.hermesFootnote.weight(.semibold))
                .foregroundStyle(.hermesAccentStrong)
                .padding(.horizontal, Spacing.lg)
                .frame(minHeight: Layout.minTapTarget)
                .background(.hermesSurface, in: Capsule())
                .overlay(Capsule().strokeBorder(.hermesHairline))
        }
        .buttonStyle(.plain)
    }

    // MARK: Banner

    @ViewBuilder private var bannerView: some View {
        if let banner {
            InlineBanner(
                banner.isFailure ? .error : .success, banner.title, message: banner.message,
                actionTitle: banner.isFailure ? "Dismiss" : nil, action: banner.isFailure ? { self.banner = nil } : nil
            )
            .padding(.horizontal, Layout.screenMargin)
            .padding(.vertical, Spacing.sm)
            .background(.hermesBackground)
            .task(id: banner.id) {
                try? await Task.sleep(for: .seconds(banner.isFailure ? 12 : 2))
                if !Task.isCancelled, self.banner?.id == banner.id { self.banner = nil }
            }
        }
    }

    // MARK: Menu

    private var actionsMenu: some View {
        Menu {
            Button {
                sheet = .details
            } label: {
                Label("Thread details", systemImage: "info.circle")
            }
            Button {
                Task { await copyThread() }
            } label: {
                Label("Copy thread text", systemImage: "doc.on.doc")
            }
            .disabled(chat.items.isEmpty || isCopying)

            // A thread exists on the Mac only after its first message.
            if canEditThread {
                Divider()
                Button {
                    renameText = title
                    isRenaming = true
                } label: {
                    Label("Rename", systemImage: "pencil")
                }
                Button {
                    let pinned = !(summary?.pinned ?? false)
                    update(SessionChanges(pinned: pinned), couldNot: pinned ? "pin" : "unpin") { $0.pinned = pinned }
                } label: {
                    Label(summary?.pinned == true ? "Unpin" : "Pin", systemImage: summary?.pinned == true ? "pin.slash" : "pin")
                }
                Button {
                    let archived = !(summary?.archived ?? false)
                    update(SessionChanges(archived: archived), couldNot: archived ? "archive" : "unarchive") { $0.archived = archived }
                } label: {
                    Label(
                        summary?.archived == true ? "Unarchive" : "Archive",
                        systemImage: summary?.archived == true ? "tray.and.arrow.up" : "archivebox")
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("Thread actions")
        .disabled(isUpdating)
    }

    // MARK: Actions

    private func start() async {
        if options.isForeverChat { chat.keepsOneConversation = true }
        if let saved = ChatDrafts.draft(for: chat.id), draft.isEmpty { draft = saved }
        if attachments.isEmpty { attachments = ChatDrafts.attachments(for: chat.id) }
        if chat.hasLoaded {
            await chat.refresh()
        } else {
            await chat.load()
        }
        if chat.storedSessionID == nil, chat.items.isEmpty { composerFocused = true }
        #if DEBUG
        await runDebugScript()
        #endif
    }

    private func send() {
        let text = draft.threadsTrimmed ?? ""
        let sending = attachments
        guard !isOffline, preparing == 0, !text.isEmpty || !sending.isEmpty else { return }
        if sending.isEmpty, Self.isCommand(text) {
            runCommand(text)
            return
        }
        draft = ""
        attachments = []
        scroll.jumpToLatest()
        Task {
            await chat.send(text, attachments: sending)
            // Hermes never took it: the bubble says why, and the words and attachments go
            // back in the composer so nothing is lost.
            let last = chat.items.last { $0.userMessage != nil }?.userMessage
            if let last, last.text == text, case .failed = last.delivery {
                if draft.isEmpty { draft = text }
                if attachments.isEmpty { attachments = sending }
            }
        }
    }

    /// `/name …` on one line is a command for Hermes, not a message for the model.
    /// A path such as `/Users/me/file` is not: command names have no slash in them.
    static func isCommand(_ text: String) -> Bool {
        guard text.hasPrefix("/"), !text.contains("\n") else { return false }
        let name = text.dropFirst().prefix { $0 != " " }
        return !name.isEmpty && !name.contains("/")
    }

    private func runCommand(_ text: String) {
        draft = ""
        slashSuggestions = []
        scroll.jumpToLatest()
        Task {
            switch await chat.runCommand(text) {
            case .done:
                break
            case .prefill(let message):
                if draft.isEmpty { draft = message }
            case .showModelPicker:
                composerFocused = false
                sheet = .model
            }
        }
    }

    /// Fills the `/` menu while a command name or its argument is being typed.
    private func loadSlashSuggestions(for text: String) async {
        guard text.hasPrefix("/"), !text.contains("\n"), !isOffline else {
            if !slashSuggestions.isEmpty { slashSuggestions = [] }
            return
        }
        // Wait for a pause in typing; a new keystroke cancels this.
        try? await Task.sleep(for: .milliseconds(text == "/" ? 0 : 180))
        guard !Task.isCancelled else { return }
        let found = (try? await chat.slashSuggestions(for: text)) ?? []
        guard !Task.isCancelled, draft == text else { return }
        // Once the typed text is exactly the only suggestion, the menu has nothing left to offer.
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        slashSuggestions = Array(found.filter { $0.insertion != trimmed }.prefix(30))
    }

    /// Reads a picked or dropped item into the composer, saying so if it cannot be sent.
    private func prepare(_ load: @escaping () async throws -> OutgoingAttachment) {
        preparing += 1
        Task {
            do {
                attachments.append(try await load())
            } catch {
                banner = ChatBanner(title: "Couldn’t attach that", message: error.localizedDescription, isFailure: true)
            }
            preparing -= 1
        }
    }

    /// Pictures and files join the attachments; dragged words or links go into the message.
    private func receiveDrop(_ providers: [NSItemProvider]) {
        for provider in providers {
            preparing += 1
            Task {
                do {
                    switch try await ChatAttachmentPrep.dropped(provider) {
                    case .attachment(let attachment):
                        attachments.append(attachment)
                    case .text(let text):
                        draft = draft.isEmpty ? text : draft + (draft.hasSuffix(" ") || draft.hasSuffix("\n") ? "" : " ") + text
                    }
                } catch {
                    banner = ChatBanner(title: "Couldn’t attach that", message: error.localizedDescription, isFailure: true)
                }
                preparing -= 1
            }
        }
    }

    private func refreshSummary() async {
        guard !options.isSample, let id = chat.storedSessionID, let client = app.threadsClient(for: chat), !isUpdating else { return }
        if let fresh = try? await client.session(id: id, profile: chat.profile), !isUpdating { summary = fresh }
    }

    private func rename(to newTitle: String) {
        guard let newTitle = newTitle.threadsTrimmed, newTitle != title else { return }
        let previous = renamedTitle
        renamedTitle = newTitle
        update(SessionChanges(title: newTitle), couldNot: "rename", failureMessage: { error in
            // The other threads' titles are not known here, so the duplicate is not asserted.
            ThreadListModel.renameFailureMessage(error, title: newTitle, isKnownDuplicate: false)
        }, undo: { renamedTitle = previous }) { $0.title = newTitle }
    }

    /// Changes the thread on screen at once, sends the change, and puts things
    /// back with the reason if the Mac refuses.
    private func update(
        _ changes: SessionChanges, couldNot verb: String, failureMessage: ((HermesError) -> String)? = nil,
        undo: (() -> Void)? = nil, change: (inout SessionSummary) -> Void
    ) {
        guard canEditThread, let id = chat.storedSessionID, let client = app.threadsClient(for: chat), !isUpdating else { return }
        isUpdating = true
        let before = summary
        if var changed = summary {
            change(&changed)
            summary = changed
        }
        Task {
            do {
                try await client.updateSession(id: id, profile: chat.profile, changes: changes)
                banner = nil
            } catch {
                let error = HermesError.wrap(error)
                summary = before
                undo?()
                banner = ChatBanner(
                    title: "Couldn’t \(verb) this thread", message: failureMessage?(error) ?? error.localizedDescription, isFailure: true)
            }
            isUpdating = false
            await refreshSummary()
        }
    }

    /// Copies the whole conversation, fetching the part of it that is not loaded yet.
    private func copyThread() async {
        isCopying = true
        defer { isCopying = false }
        var items = chat.items
        if chat.hasEarlier, !options.isSample, let id = chat.storedSessionID, let client = app.threadsClient(for: chat) {
            do {
                var rows: [StoredMessage] = []
                var offset = 0
                let pageSize = 500
                while offset < 20_000 {
                    let page = try await client.messages(sessionID: id, profile: chat.profile, limit: pageSize, offset: offset)
                    let known = Set(rows.map(\.id))
                    rows = page.messages.filter { !known.contains($0.id) } + rows
                    offset += pageSize
                    if page.returned < pageSize { break }
                }
                items = TranscriptReducer.items(from: rows)
            } catch {
                banner = ChatBanner(
                    title: "Couldn’t copy the whole thread", message: HermesError.wrap(error).localizedDescription, isFailure: true)
                return
            }
        }
        UIPasteboard.general.string = ChatThreadExport.text(title: title, items: items, agentName: agentName)
        banner = ChatBanner(title: "Thread text copied", message: nil, isFailure: false)
    }

    private struct SummaryKey: Hashable {
        var storedID: String?
        var changes: Int
        var isStreaming: Bool
    }
}

/// How a chat screen is used outside the Threads tab. The defaults are an
/// ordinary thread.
struct ChatViewOptions: Hashable {
    /// Shown in the bar instead of the thread's title.
    var title: String?
    /// Who answers, for the composer and the empty transcript: a bot's own name.
    var agentName: String?
    /// One permanent conversation, a bot's Bot Chat: it is never renamed, pinned
    /// or archived from here, and `/new` compacts it instead of starting over.
    var isForeverChat = false
    /// Canned data: the screen behaves as connected and asks the Mac for nothing.
    var isSample = false
}

private enum ChatSheet: Identifiable, Hashable {
    case details
    case model
    case selectText(String)

    var id: Self { self }
}

/// A line at the top of the chat: an action that failed, or a short confirmation.
private struct ChatBanner: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var message: String?
    var isFailure: Bool
}

/// The space above the composer: the transcript, or what stands in for it while
/// it loads, fails to load, or has nothing in it yet.
private struct ChatTranscriptArea: View {
    let chat: ChatSession
    let scroll: ChatScrollModel
    @Binding var expanded: Set<String>
    let agentName: String
    let machineAgentTag: String
    let orbProfile: BotProfile?
    var isForeverChat = false
    let selectText: (String) -> Void

    var body: some View {
        if !chat.items.isEmpty {
            ChatTranscriptView(chat: chat, scroll: scroll, expanded: $expanded, selectText: selectText)
        } else if !chat.hasLoaded {
            if case .failed(let error) = chat.phase {
                ErrorStateView(error: error, title: "Couldn’t load this chat") { Task { await chat.load() } }
            } else {
                LoadingView("Loading chat…")
            }
        } else if chat.storedSessionID == nil || chat.isNewHere {
            portalEmptyStage(
                title: "Talk to \(agentName)",
                message: "Ask a question or hand over a task. It runs on your machine with all of its tools and memories, streaming back here live."
            )
        } else if isForeverChat {
            portalEmptyStage(
                title: "Say hello to \(agentName)",
                message: "Your ongoing conversation with \(agentName). Everything said here stays part of its continuous memory."
            )
        } else {
            portalEmptyStage(
                title: "Nothing here yet",
                message: "This chat has no messages. Send one to get it going."
            )
        }
    }

    private func portalEmptyStage(title: String, message: String) -> some View {
        ZStack {
            PortalBackdropView()
            VStack(spacing: Spacing.md) {
                PortalAgentOrbAvatar(
                    profileName: orbProfile?.name ?? chat.profile ?? "default",
                    uiMeta: orbProfile?.uiMeta,
                    size: 56
                )
                VStack(spacing: Spacing.xs) {
                    Text(title)
                        .font(.hermesTitle)
                        .foregroundStyle(.hermesInk)
                        .multilineTextAlignment(.center)
                    Text(machineAgentTag)
                        .font(.hermesMonoMicro)
                        .tracking(1.0)
                        .foregroundStyle(.hermesInkTertiary)
                }
                Text(message)
                    .font(.hermesCallout)
                    .foregroundStyle(.hermesInkSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 340)
            }
            .padding(Spacing.xl)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Debug script

#if DEBUG
extension ChatView {
    /// Drives the screen from launch arguments, since simulator checks cannot tap.
    /// See `ThreadsDebug` for the flags.
    private func runDebugScript() async {
        if let text = ThreadsDebug.draft { draft = text }
        if ThreadsDebug.has("attachments"), attachments.isEmpty { attachments = await ThreadsDebug.sampleAttachments() }
        if ThreadsDebug.has("sendattachments"), ThreadsShowcase.isActive, !attachments.isEmpty {
            try? await Task.sleep(for: .seconds(1))
            send()
        }
        if ThreadsDebug.has("focus") { composerFocused = true }
        if ThreadsDebug.has("details") { sheet = .details }
        if ThreadsDebug.has("modelpicker") { sheet = .model }
        if ThreadsDebug.has("copy") { await copyThread() }
        // The menu's edits, only on a thread this build created (named in -debugOwnedThreads).
        if let id = chat.storedSessionID, ThreadsDebug.ownedThreadIDs.contains(id) {
            if ThreadsDebug.has("chatpin") { update(SessionChanges(pinned: true), couldNot: "pin") { $0.pinned = true } }
            if ThreadsDebug.has("chatunpin") { update(SessionChanges(pinned: false), couldNot: "unpin") { $0.pinned = false } }
            if ThreadsDebug.has("chatarchive") { update(SessionChanges(archived: true), couldNot: "archive") { $0.archived = true } }
            if ThreadsDebug.has("chatunarchive") { update(SessionChanges(archived: false), couldNot: "unarchive") { $0.archived = false } }
            if ThreadsDebug.has("chatrename"), let newTitle = ThreadsDebug.title { rename(to: newTitle) }
        }
        if ThreadsDebug.has("expand") {
            // Open a thinking block and two tool calls: the first ones with `top`, else the latest.
            try? await Task.sleep(for: .seconds(2.5))
            let entries = ThreadsDebug.has("top") ? Array(chat.items.prefix(14)) : Array(chat.items.suffix(14))
            let ids = entries.filter { $0.reasoning != nil }.prefix(1).map(\.id) + entries.filter { $0.toolCall != nil }.prefix(2).map(\.id)
            expanded.formUnion(ids)
        }
        if ThreadsDebug.has("top") {
            try? await Task.sleep(for: .seconds(ThreadsDebug.has("expand") ? 0.2 : 2))
            scroll.debugScroll = "top"
        }
        if ThreadsDebug.has("scrollup") {
            try? await Task.sleep(for: .seconds(ThreadsDebug.delay ?? 4))
            scroll.debugScroll = "up"
        }
        // Only ever into a thread that does not exist yet, never one of the owner's.
        if let prompt = ThreadsDebug.prompt, chat.storedSessionID == nil, chat.items.isEmpty, !ThreadsDebug.didSendPrompt {
            ThreadsDebug.didSendPrompt = true
            for _ in 0..<100 where !app.isConnected { try? await Task.sleep(for: .milliseconds(100)) }
            composerFocused = false
            draft = prompt
            send()
        }
        if let stopAfter = ThreadsDebug.stopAfter {
            for _ in 0..<200 where !chat.isStreaming { try? await Task.sleep(for: .milliseconds(50)) }
            guard chat.isStreaming else { return }
            try? await Task.sleep(for: .seconds(stopAfter))
            await chat.stop()
        }
        if let choice = ThreadsDebug.approvalChoice {
            for _ in 0..<600 where chat.pendingApproval == nil { try? await Task.sleep(for: .milliseconds(100)) }
            guard chat.pendingApproval != nil else { return }
            try? await Task.sleep(for: .seconds(ThreadsDebug.delay ?? 6))
            await chat.answerApproval(choice)
        }
    }
}
#endif
