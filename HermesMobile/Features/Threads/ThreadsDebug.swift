#if DEBUG
import Foundation
import HermesKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Launch arguments that put the Threads tab into a given screen or state, for
/// simulator checks (which cannot tap). Compiled out of release builds.
///
/// Routes (`-debugTab threads -debugRoute <route>`):
///
///     open/<thread id>         push that thread, read-only (never attaches, never marks read)
///     open/latest[/<source>]   push the most recent thread (optionally from one origin, e.g. latest/telegram)
///     open/pinned              push the first pinned thread
///     new                      push a new, empty thread
///     compose                  ask for a new thread the way the detail column's placeholder does
///     search/<text>            start a search
///     filter/<source>          apply the "started from" filter (raw value: telegram, cron, desktop, …)
///     sample/list              the list with made-up rows (unread, working, archived, several bots)
///     sample/instances         two made-up Macs in place of the paired ones (`DebugInstances`): the list in a
///                              part per Mac, Studio's threads under it, MacBook offline. Add
///                              `-debugInstances sample-online` to have both online, each with its threads;
///                              the compose button then asks which Mac. Nothing reaches a Mac.
///     sample/empty             the list's empty state
///     sample/stream            a made-up thread whose reply streams in (no network, no data written)
///     sample/approval          a made-up thread that asks for approval
///     sample/clarify           a made-up thread that asks questions
///     sample/tools             a made-up thread with a long run of tool calls, a failure and notices
///     sample/failed            a made-up thread whose message fails to send
///     sample/showcase          the showcase set (`ThreadsShowcase`): a made-up install on a good day, for pictures
///                              that other people will see. The list only; nothing here reaches the Mac. (The list
///                              is the showcase set in any launch whose route has `showcase` in it, whichever tab
///                              the route names, so every tab shows the same install.)
///     sample/showcase/chat     the showcase thread "Dinner for six on Friday", whose reply (three tool calls, then
///                              the answer) starts 1.5 seconds after the thread appears and takes 7 seconds
///     sample/showcase/approval the showcase thread "Invoice follow-ups", waiting for approval to send three emails
///     sample/showcase/<thread> any other showcase thread, finished: weekly, briefing, update, deploy, passport,
///                              triage, inquiry, desks, flights, competitors or offsite
///     markdown                 the Markdown sample and the parser self-check
///     handoff[/<id>]           ask for a thread to be opened the way another tab does (`app.openThread`);
///                              with no id, a made-up thread, which shows the chat's failed-to-load state
///     ask/rename/<id>          show the rename prompt for that thread (nothing changes without a tap)
///     ask/delete/<id>          show the delete confirmation for that thread
///     act/<verb>/<id>          pin, unpin, archive, unarchive, unread, read, rename, delete: runs the list's
///                              own edit on a thread named in -debugOwnedThreads (a thread this build created)
///
/// Extra arguments:
///
///     -debugFlags a,b,c        offline (chat shows the offline state), focus (keyboard up), details (details
///                              sheet), modelpicker (the model menu), copy (copy the thread's text), chatpin / chatunpin / chatarchive /
///                              chatunarchive / chatrename (the chat menu's edits, on an owned thread only), slowearlier (hold an earlier page back
///                              two seconds), expand (open a thinking block and two tool calls), top (scroll to the
///                              top, loading earlier messages), scrollup (scroll up after -debugDelay seconds),
///                              archived (with filter/…: include archived), tail (with markdown: start at the end),
///                              samplepin / sampledelete (with sample/list: try that edit on a made-up row, which
///                              the Mac refuses or cannot be reached for, to see it roll back),
///                              startfolded (with -debugFold: start as one stack, so the switch opens it),
///                              settled (with sample/showcase/chat: the finished reply at once, nothing streams),
///                              noruns (with sample/showcase…: leave runs of scheduled jobs out of the list, as
///                              the list's own filter does until it is told otherwise),
///                              attachments (a made-up picture and PDF waiting in the composer),
///                              sendattachments (with sample/showcase…: send them, to the made-up install only)
///     -debugPrompt <text>      with `new`: send this as the thread's first message
///     -debugApprove <choice>   once, session, always or deny: answer an approval -debugDelay seconds after it shows
///     -debugDelay <seconds>
///     -debugStopAfter <seconds> press Stop this long after a reply starts streaming
///     -debugDraft <text>       text to put in the composer
///     -debugTitle <text>       the new title for act/rename
///     -debugOwnedThreads a,b   thread ids the act/ routes may edit
///     -debugScrollY <points>   with scrollup: how far down the transcript to scroll to (default 260)
///     -debugThenRoute <route>  a second route to run -debugThenAfter seconds (default 6) after the first,
///                              for example to replace one open thread with another beside the list
///     -debugFold <seconds>     that long after launch, switch between two columns and one stack while the app
///                              runs, as an iPhone Duo opening or closing does (see `setFolded`)
enum ThreadsDebug {
    static var didRunRoute = false
    static var didSendPrompt = false
    static var didRunFold = false

    static let flags: Set<String> = list("debugFlags")
    static let ownedThreadIDs: Set<String> = list("debugOwnedThreads")
    static let prompt = UserDefaults.standard.string(forKey: "debugPrompt")?.threadsTrimmed
    static let draft = UserDefaults.standard.string(forKey: "debugDraft")?.threadsTrimmed
    static let title = UserDefaults.standard.string(forKey: "debugTitle")?.threadsTrimmed
    static let delay = UserDefaults.standard.string(forKey: "debugDelay").flatMap { Double($0) }
    static let stopAfter = UserDefaults.standard.string(forKey: "debugStopAfter").flatMap { Double($0) }
    static let approvalChoice = UserDefaults.standard.string(forKey: "debugApprove").flatMap(ApprovalChoice.init(rawValue:))
    static let scrollY = UserDefaults.standard.string(forKey: "debugScrollY").flatMap { Double($0) }
    static let thenRoute = UserDefaults.standard.string(forKey: "debugThenRoute")?.split(separator: "/").map(String.init)
    static let thenAfter = UserDefaults.standard.string(forKey: "debugThenAfter").flatMap { Double($0) } ?? 6

    /// True when the list shows made-up rows and must not be replaced by a real load.
    static var usesSampleList: Bool {
        let parts = DebugLaunchOptions.routeParts
        return ThreadsShowcase.isActive
            || (parts.first == "sample" && (parts.last == "list" || parts.last == "empty" || parts.last == "instances"))
    }

    static func has(_ flag: String) -> Bool { flags.contains(flag) }

    /// A made-up screenshot and PDF for the composer's tray.
    static func sampleAttachments() async -> [OutgoingAttachment] {
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 640, height: 420)).image { context in
            let colors = [UIColor.systemTeal.cgColor, UIColor.systemIndigo.cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 640, y: 420), options: [])
            }
            ("Booking confirmation" as NSString).draw(
                at: CGPoint(x: 40, y: 180),
                withAttributes: [.font: UIFont.systemFont(ofSize: 44, weight: .bold), .foregroundColor: UIColor.white])
        }
        var items: [OutgoingAttachment] = []
        if let png = picture.pngData(), let image = try? await ChatAttachmentPrep.image(png, suggestedName: "Screenshot.png") {
            items.append(image)
        }
        if let pdf = try? ChatAttachmentPrep.file(Data("%PDF-1.4 sample".utf8), suggestedName: "Itinerary.pdf", type: .pdf) {
            items.append(pdf)
        }
        return items
    }

    /// `-debugFold <seconds>`: that long after launch, switch the window between two
    /// columns and one stack, the way opening or closing an iPhone Duo does while the
    /// app runs. With `-debugFlags startfolded` the app starts as one stack (on a
    /// simulator that would show two columns) and the switch opens it.
    static let foldAfter = UserDefaults.standard.string(forKey: "debugFold").flatMap { Double($0) }

    /// Stands in for the fold, which a simulator cannot do: overrides the window's
    /// horizontal size class. Debug builds only; the app itself never overrides it.
    @MainActor static func setFolded(_ folded: Bool) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for window in scenes.flatMap(\.windows) {
            if folded {
                window.traitOverrides.horizontalSizeClass = .compact
            } else {
                window.traitOverrides.remove(UITraitHorizontalSizeClass.self)
            }
        }
    }

    private static func list(_ key: String) -> Set<String> {
        Set((UserDefaults.standard.string(forKey: key) ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
    }
}

// MARK: - Made-up data

/// Sample values for previews and the `sample/…` routes. Nothing here comes from a real install.
nonisolated enum ThreadsSamples {
    static var threads: [SessionSummary] {
        let now = Date()
        func ago(_ hours: Double) -> Date { now.addingTimeInterval(-hours * 3600) }
        return [
            SessionSummary(
                id: "s-pinned", source: "telegram", title: "Travel plans for the spring conference", preview: "Can you check flights for the 14th?",
                profile: "default", lastActive: ago(30), messageCount: 48, pinned: true),
            SessionSummary(
                id: "s-working", source: "gui", title: "Refactor the backup script", preview: "Take a look at backup.sh and make it resumable.",
                profile: "default", lastActive: ago(0.01), messageCount: 12, unread: true, isActive: true),
            SessionSummary(
                id: "s-unread", source: "cron", title: "Morning brief", preview: "You are running the morning brief. Collect today's calendar…",
                profile: "default", lastActive: ago(2), messageCount: 9, unread: true),
            SessionSummary(
                id: "s-long", source: "sendblue",
                title: "A very long thread title that keeps going well past the edge of the screen to show how it truncates",
                preview: "A long preview line that also keeps going past the edge of the screen so truncation shows.",
                profile: "research", lastActive: ago(5), messageCount: 4),
            SessionSummary(
                id: "s-untitled", source: "tui", preview: "what was the name of that restaurant from last week",
                profile: "default", lastActive: ago(26), messageCount: 6),
            SessionSummary(
                id: "s-webhook", source: "webhook", title: "GitHub push to main", preview: "A push landed on main with 3 commits.",
                profile: "research", lastActive: ago(50), messageCount: 3, archived: true),
            SessionSummary(
                id: "s-old", source: "api_server", title: "Quarterly numbers", preview: "Pull the totals from the sheet and compare them.",
                profile: "default", lastActive: ago(24 * 40), messageCount: 21),
        ]
    }

    /// Rows on the two made-up Macs of `DebugInstances`, marked with them.
    static var threadsOnTwoMacs: [SessionSummary] {
        let now = Date()
        func ago(_ hours: Double) -> Date { now.addingTimeInterval(-hours * 3600) }
        let studio = DebugInstances.studioID
        let laptop = DebugInstances.laptopID
        return [
            SessionSummary(
                id: "m-studio-1", source: "telegram", title: "Travel plans for the spring conference", preview: "Can you check flights for the 14th?",
                lastActive: ago(0.4), messageCount: 18, pinned: true, instanceID: studio),
            SessionSummary(
                id: "m-studio-2", source: "gui", title: "Refactor the backup script", preview: "Take a look at backup.sh and make it resumable.",
                lastActive: ago(1.5), messageCount: 12, unread: true, instanceID: studio),
            SessionSummary(
                id: "m-studio-3", source: "cron", title: "Morning brief", preview: "You are running the morning brief.",
                lastActive: ago(27), messageCount: 9, instanceID: studio),
            SessionSummary(
                id: "m-studio-hidden", source: "gui", title: "Bot Chat", preview: "Hidden bookkeeping thread; never listed.",
                lastActive: ago(0.1), messageCount: 3, hidden: true, instanceID: studio),
            SessionSummary(
                id: "m-laptop-1", source: "tui", title: "Tidy the photo library", preview: "Find duplicates in ~/Pictures.",
                lastActive: ago(0.8), messageCount: 7, instanceID: laptop),
            SessionSummary(
                id: "m-laptop-2", source: "gui", title: "Draft the newsletter", preview: "Three items for this month's issue.",
                lastActive: ago(50), messageCount: 14, instanceID: laptop),
        ]
    }

    /// A short conversation with every kind of row.
    static var transcript: [TranscriptItem] {
        let start = Date().addingTimeInterval(-3600)
        return [
            TranscriptItem(id: "u1", kind: .user(UserMessage(text: "How did the backup go last night?")), timestamp: start),
            TranscriptItem(id: "r1", kind: .reasoning(ReasoningBlock(text: "The owner wants last night's backup result. **Plan:** read the log, then summarize.")), timestamp: start),
        ] + activityItems.prefix(3) + [
            TranscriptItem(
                id: "a1",
                kind: .assistant(AssistantMessage(text: "The backup **finished at 02:14** and copied 1,204 files.\n\n- Duration: 6m 12s\n- Skipped: 3 files that were in use\n\n```bash\nrsync -a --delete ~/Documents /Volumes/Backup\n```")),
                timestamp: start.addingTimeInterval(20)),
            TranscriptItem(id: "n1", kind: .notice(Notice(text: "Stopped.")), timestamp: start.addingTimeInterval(30)),
            TranscriptItem(id: "u2", kind: .user(UserMessage(text: "Run it again now.", delivery: .failed("Not connected to Hermes right now."))), timestamp: start.addingTimeInterval(40)),
            TranscriptItem(id: "n2", kind: .notice(Notice(text: "The model hit its context limit and the thread was compacted.", style: .warning)), timestamp: start.addingTimeInterval(50)),
        ]
    }

    /// A long run of tool calls in every state.
    static var activityItems: [TranscriptItem] {
        func tool(_ id: String, _ name: String, _ label: String, _ emoji: String?, _ preview: String?, _ status: ToolCall.Status, _ seconds: Double?) -> TranscriptItem {
            TranscriptItem(
                id: "tool-\(id)",
                kind: .tool(ToolCall(
                    callID: id, name: name, label: label, emoji: emoji, preview: preview,
                    arguments: "{\n  \"path\": \"~/Library/Logs/backup.log\",\n  \"lines\": 200\n}",
                    result: status == .failed ? "{\"error\": \"No such file or directory\"}" : "02:14:07 backup finished, 1204 files copied\n02:14:07 3 files skipped (in use)",
                    status: status, durationSeconds: seconds)))
        }
        return [
            tool("s1", "read_file", "Reading a file", "📖", "~/Library/Logs/backup.log", .succeeded, 0.4),
            tool("s2", "search_files", "Searching files", "🔎", "backup", .succeeded, 1.8),
            tool("s3", "terminal", "Running a command", "💻", "tail -n 200 backup.log", .failed, 0.2),
            tool("s4", "mcp__github__list_issues", "GitHub: list issues", nil, nil, .succeeded, 2.6),
            tool("s5", "execute_code", "Running code", "🐍", "summarize(log)", .succeeded, 72),
            tool("s6", "web_search", "Searching the web", "🌐", "rsync exit code 23", .cancelled, nil),
            tool("s7", "terminal", "Running a command", "💻", "rsync -a --delete ~/Documents /Volumes/Backup", .running, nil),
        ]
    }

    /// A thread that never touches the network: its replies come from a script.
    @MainActor static func chat(_ kind: String, client: HermesClient) -> ThreadsOpenedChat? {
        guard let script = ThreadsSampleTransport.Script(rawValue: kind) else { return nil }
        let chat = ChatSession(client: client, transport: ThreadsSampleTransport(script: script), storedSessionID: nil, title: script.title)
        Task { await chat.send(script.prompt) }
        // The streaming sample pretends to have started in Telegram, to show the channel note.
        let summary = script == .stream ? SessionSummary(id: "sample", source: "telegram", title: script.title, startedAt: Date(), messageCount: 2) : nil
        return ThreadsOpenedChat(chat: chat, summary: summary)
    }
}

// MARK: - A scripted backend

/// Stands in for the live socket and plays a canned turn: thinking, tool calls,
/// a streamed Markdown reply, an approval or a set of questions.
nonisolated final class ThreadsSampleTransport: GatewayTransport, @unchecked Sendable {
    nonisolated enum Script: String, Sendable {
        case stream, approval, clarify, tools, failed

        var title: String {
            switch self {
            case .stream: "Weekly summary"
            case .approval: "Clean up the cache"
            case .clarify: "Set up a reminder"
            case .tools: "Why did the backup fail?"
            case .failed: "New thread"
            }
        }

        var prompt: String {
            switch self {
            case .stream: "Give me a summary of this week."
            case .approval: "Clear out Hermes's temporary files."
            case .clarify: "Remind the team about Friday's review."
            case .tools: "Find out why last night's backup failed."
            case .failed: "Are you there?"
            }
        }
    }

    private static let runtimeID = "sample-runtime"

    private let script: Script
    private let lock = NSLock()
    private var eventSinks: [AsyncStream<GatewayEvent>.Continuation] = []
    private var requestSinks: [AsyncStream<ServerRequest>.Continuation] = []
    private var waiting: [String: CheckedContinuation<JSONValue, Never>] = [:]
    private var turn: Task<Void, Never>?

    init(script: Script) {
        self.script = script
    }

    func call(_ method: String, _ params: JSONValue, timeout: TimeInterval) async throws -> JSONValue {
        switch method {
        case "session.create":
            return ["session_id": .string(Self.runtimeID), "info": ["model": "sample-model"]]
        case "prompt.submit":
            if script == .failed { throw HermesError.notConnected }
            let task = Task {
                do { try await self.play() } catch {}
            }
            lock.withLock { turn = task }
            return ["status": "started"]
        case "session.interrupt":
            lock.withLock { turn }?.cancel()
            emit("message.complete", ["status": "interrupted"])
            return ["status": "interrupted"]
        default:
            return [:]
        }
    }

    func events() -> AsyncStream<GatewayEvent> {
        AsyncStream { continuation in lock.withLock { eventSinks.append(continuation) } }
    }

    func serverRequests() -> AsyncStream<ServerRequest> {
        AsyncStream { continuation in lock.withLock { requestSinks.append(continuation) } }
    }

    func stateUpdates() -> AsyncStream<GatewayState> {
        AsyncStream { continuation in continuation.yield(.connected(GatewayReady())) }
    }

    func respond(to request: ServerRequest, result: JSONValue) async throws {
        lock.withLock { waiting.removeValue(forKey: request.id) }?.resume(returning: result)
    }

    func reject(_ request: ServerRequest, message: String) async throws {
        lock.withLock { waiting.removeValue(forKey: request.id) }?.resume(returning: .null)
    }

    // MARK: The script

    private func play() async throws {
        emit("message.start", [:])
        emit("thinking.delta", ["text": "pondering…"])
        try await pause(0.8)
        try await write("The owner is asking about their own machine. ", as: "reasoning.delta")
        try await write("**Plan:** look at what ran, then answer briefly.", as: "reasoning.delta")
        try await pause(0.4)

        switch script {
        case .stream:
            try await tool("s1", "search_files", "Searching files", "🔎", preview: "runs this week", seconds: 1.2)
            try await tool("s2", "read_file", "Reading a file", "📖", preview: "~/.hermes/cron/output/latest.md", seconds: 0.4)
            emit("thinking.delta", ["text": "writing it up…"])
            try await write(MarkdownSamples.everything.replacingOccurrences(of: "#### Still streaming\n\n```json\n{\"status\": \"partial\",", with: "That is everything for this week."), as: "message.delta")

        case .approval:
            emit("tool.start", Self.toolStart("s1", "terminal", "Running a command", "💻", preview: "rm -rf ~/Library/Caches/hermes/tmp"))
            let answer = await ask("approval", [
                "kind": "command", "command": "rm -rf ~/Library/Caches/hermes/tmp",
                "description": "This command deletes files and folders without asking first.",
                "risk": "Deleted files do not go to the Trash.", "choices": ["once", "session", "always", "deny"], "tool_name": "terminal",
            ])
            try Task.checkCancellation()
            let allowed = answer["choice"].stringValue != "deny"
            emit("tool.complete", [
                "tool_id": "s1", "name": "terminal", "duration_s": 0.3,
                "result": allowed ? ["output": "removed 214 files"] : ["error": "The owner denied this command."],
            ])
            try await write(allowed ? "Done. I removed 214 temporary files and freed 1.3 GB." : "Understood, I left the temporary files alone.", as: "message.delta")

        case .clarify:
            let answer = await ask("clarify", [
                "questions": [
                    ["qid": "q1", "question": "Which calendar should the reminder go on?", "choices": ["Work", "Personal", "Family"]],
                    ["qid": "q2", "question": "Who should get it?", "choices": ["Just me", "The whole team", "Leadership"], "multi_select": true],
                    ["qid": "q3", "question": "Anything to add to the message?"],
                ]
            ])
            try Task.checkCancellation()
            let skipped = answer["outcome"].stringValue == "cancelled"
            try await write(skipped ? "No problem, I used my best guess and put it on your work calendar." : "Thanks. The reminder is set for Friday at 9:00 AM.", as: "message.delta")

        case .tools:
            emit("notice", ["message": "Compacted the earlier part of this thread to make room."])
            for (index, step) in ThreadsSamples.activityItems.enumerated() {
                guard let call = step.toolCall else { continue }
                emit("tool.start", Self.toolStart(call.callID, call.name, call.label, call.emoji, preview: call.preview))
                try await pause(0.25)
                if index == ThreadsSamples.activityItems.count - 1 {
                    emit("tool.progress", ["tool_id": .string(call.callID), "percent": 40, "message": "copying 480 of 1,204 files"])
                    try await pause(600)
                }
                emit("tool.complete", [
                    "tool_id": .string(call.callID), "name": .string(call.name), "duration_s": .number(call.durationSeconds ?? 0.5),
                    "result": call.status == .failed ? ["error": "No such file or directory"] : ["output": "02:14:07 backup finished, 1204 files copied"],
                ])
            }
        case .failed:
            break
        }

        emit("message.complete", [
            "status": "complete",
            "usage": ["model": "sample-model", "input": 18250, "output": 912, "total": 19162, "calls": 4, "context_used": 19162, "context_max": 200_000, "context_percent": 10],
        ])
    }

    private func tool(_ id: String, _ name: String, _ label: String, _ emoji: String, preview: String, seconds: Double) async throws {
        emit("tool.start", Self.toolStart(id, name, label, emoji, preview: preview))
        try await pause(seconds)
        emit("tool.complete", ["tool_id": .string(id), "name": .string(name), "duration_s": .number(seconds), "result": ["output": "3 matches"]])
    }

    private static func toolStart(_ id: String, _ name: String, _ label: String, _ emoji: String?, preview: String?) -> JSONValue {
        [
            "tool_id": .string(id), "name": .string(name), "args": ["query": .string(preview ?? name)],
            "labels": [["kind": "tool", "text": .string(label), "emoji": .string(emoji ?? ""), "preview": .string(preview ?? "")]],
        ]
    }

    /// Emits `text` a few characters at a time, the way a model streams.
    private func write(_ text: String, as type: String) async throws {
        var rest = Substring(text)
        while !rest.isEmpty {
            let chunk = rest.prefix(7)
            rest = rest.dropFirst(7)
            emit(type, ["text": .string(String(chunk))])
            try await pause(0.035)
        }
    }

    private func pause(_ seconds: Double) async throws {
        try await Task.sleep(for: .seconds(seconds))
    }

    private func emit(_ type: String, _ payload: JSONValue) {
        let event = GatewayEvent(type: type, sessionID: Self.runtimeID, payload: payload)
        for sink in lock.withLock({ eventSinks }) { sink.yield(event) }
    }

    /// Sends a question to the client and waits for its answer.
    private func ask(_ method: String, _ params: JSONValue) async -> JSONValue {
        let request = ServerRequest(id: "srq-\(UUID().uuidString)", method: method, sessionID: Self.runtimeID, params: params)
        return await withCheckedContinuation { continuation in
            lock.withLock { waiting[request.id] = continuation }
            for sink in lock.withLock({ requestSinks }) { sink.yield(request) }
        }
    }
}

// MARK: - Markdown check

/// `-debugRoute markdown`: the parser self-check result above a document that
/// uses every supported construct.
struct ThreadsMarkdownCheckView: View {
    private let failures = MarkdownBlockParser.selfCheckFailures()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                InlineBanner(
                    failures.isEmpty ? .success : .error,
                    failures.isEmpty ? "Parser self-check passed" : "\(failures.count) parser checks failed")
                ForEach(failures, id: \.self) { MonoBlock($0, wraps: true) }
                MarkdownText(MarkdownSamples.everything)
            }
            .padding(Layout.screenMargin)
        }
        // `-debugFlags tail` starts at the end, where the table and the code blocks are.
        .defaultScrollAnchor(ThreadsDebug.has("tail") ? .bottom : .top)
        .hermesScreenBackground()
        .navigationTitle("Markdown")
        .navigationBarTitleDisplayMode(.inline)
        .task { MarkdownBlockParser.selfCheck() }
    }
}
#endif
