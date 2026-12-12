#if DEBUG
import Foundation
import HermesKit

/// The "showcase" set: one made-up install on a good day, for pictures of the app
/// that can be shown to other people. It is separate from `ThreadsSamples`, whose
/// rows exist to exercise edge cases.
///
/// Nothing here comes from a real install and nothing here reaches a Mac. The
/// list is fixed, every request goes to `ThreadsShowcaseBackend` (which answers on
/// the phone) and every thread talks to `ThreadsShowcaseTransport` (a script).
/// Edits made on a showcase screen last until the app is closed.
///
/// The routes are listed in `ThreadsDebug`. Times are worked out from the moment
/// of launch, so the list looks fresh whenever it is photographed.
nonisolated enum ThreadsShowcase {
    static let agentName = "Hermes Agent"
    static let model = "hermes-4-70b"

    /// What the model menu lists on the showcase install.
    static let modelOptions: JSONValue = [
        "model": .string(model), "provider": "mlx",
        "providers": [
            ["slug": "mlx", "name": "On this Mac", "authenticated": true, "models": [.string(model), "qwen3-32b", "gpt-oss-20b"]],
            ["slug": "openrouter", "name": "OpenRouter", "authenticated": true,
             "models": ["anthropic/claude-sonnet-4.5", "openai/gpt-5", "google/gemini-2.5-pro"]],
        ],
    ]

    /// The `/` menu on the showcase install, filtered by what is typed.
    static func slashCompletions(for text: String) -> JSONValue {
        let commands: [(String, String)] = [
            ("/model", "Switch the model this thread runs on"), ("/compress", "Summarise earlier turns to free up context"),
            ("/retry", "Run the last message again"), ("/undo", "Take back the last exchange"),
            ("/skills", "List the skills this agent can use"), ("/personality", "Change how the agent talks"),
            ("/plan", "Plan before doing"), ("/goal", "Set a goal the agent works toward"),
        ]
        let typed = text.lowercased()
        let items = commands.filter { $0.0.hasPrefix(typed) }.map { command, meta -> JSONValue in
            ["text": .string(command), "display": .string(command), "meta": .string(meta), "kind": "command"]
        }
        return ["items": .array(items), "replace_from": 1]
    }

    /// True when the launch route has `showcase` in it, whichever tab the route was
    /// meant for, so every tab shows the same made-up install in one launch.
    static let isActive = DebugLaunchOptions.routeParts.contains { $0.contains("showcase") }

    /// `-debugFlags settled`: the dinner thread shows its finished reply at once.
    static let isSettled = (UserDefaults.standard.string(forKey: "debugFlags") ?? "")
        .split(separator: ",").contains { $0.trimmingCharacters(in: .whitespaces) == "settled" }

    nonisolated enum Key: String, Sendable {
        case weekly, dinner, invoices, briefing, update, deploy, passport, triage, inquiry, desks, flights, competitors, offsite
    }

    /// One thread: its list row and the conversation stored for it.
    nonisolated struct Entry: Sendable {
        var key: Key
        var summary: SessionSummary
        var lines: [Line]
    }

    nonisolated enum Line: Sendable {
        case user(String)
        case steps([Step])
        case reply(String)
    }

    /// One tool call, in the words the chat shows for it.
    nonisolated struct Step: Sendable {
        var id: String
        var name: String
        var label: String
        var emoji: String
        var hint = ""
        var arguments: JSONValue = [:]
        /// Nil for a call that has not answered yet.
        var result: String?
        var seconds = 1.0
    }

    static let profiles: [BotProfile] = [
        BotProfile(
            name: "default", isDefault: true, model: model, provider: "nous", skillCount: 14, gatewayRunning: true,
            description: "Primary orchestrator", displayName: "Orchestrator",
            uiMeta: ["hermes-bots": ["color": "blue", "shape": "orb:30"]]
        ),
        BotProfile(
            name: "finance", isDefault: false, model: "claude-sonnet-4-5", provider: "anthropic", skillCount: 6, gatewayRunning: true,
            description: "Invoices, ledger & spend", displayName: "Finance Agent",
            uiMeta: ["hermes-bots": ["color": "green", "shape": "orb:114"]]
        ),
        BotProfile(
            name: "research", isDefault: false, model: "hermes-4-405b", provider: "nous", skillCount: 9, gatewayRunning: true,
            description: "Web & competitor briefs", displayName: "Research Agent",
            uiMeta: ["hermes-bots": ["color": "violet", "shape": "orb:77"]]
        ),
    ]

    static let entries: [Entry] = makeEntries(now: Date())

    static var threads: [SessionSummary] { entries.map(\.summary) }

    static func thread(_ key: Key) -> SessionSummary? {
        entries.first { $0.key == key }?.summary
    }

    /// The showcase thread a row stands for: by id, or by title for a row another
    /// tab's showcase set hands over (a scheduled job's run, say).
    static func entry(matching thread: SessionSummary) -> Entry? {
        entries.first { $0.summary.id == thread.id }
            ?? entries.first { $0.summary.displayTitle.caseInsensitiveCompare(thread.displayTitle) == .orderedSame }
    }

    // MARK: Chats

    /// Stands in for the paired Mac. Its requests never leave the phone.
    static let client: HermesClient = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ThreadsShowcaseBackend.self]
        let address = URL(string: "http://showcase.invalid") ?? URL(fileURLWithPath: "/")
        return HermesClient(
            connection: HermesConnection(name: "Studio", baseURLs: [address], token: ""), baseURL: address,
            urlSession: URLSession(configuration: configuration))
    }()

    @MainActor private static var chats: [String: ChatSession] = [:]

    /// The live controller for a showcase thread. The same object comes back for
    /// the same thread, as `AppModel.chat(for:)` does for real ones.
    @MainActor static func chat(for thread: SessionSummary) -> ThreadsOpenedChat {
        let entry = entry(matching: thread)
        let summary = entry?.summary ?? thread
        if let chat = chats[summary.id] { return ThreadsOpenedChat(chat: chat, summary: summary) }

        let script: ThreadsShowcaseTransport.Script =
            switch entry?.key {
            case .dinner: .dinner(settled: isSettled)
            case .invoices: .invoices
            default: .quiet
            }
        let chat = ChatSession(
            client: client, transport: ThreadsShowcaseTransport(script: script), storedSessionID: summary.id,
            profile: summary.profile, title: summary.displayTitle, followLive: script != .quiet)
        chats[summary.id] = chat
        return ThreadsOpenedChat(chat: chat, summary: summary)
    }

    /// A new, empty thread. Whatever is sent to it gets a short scripted answer.
    @MainActor static func newChat(profile: String? = nil) -> ChatSession {
        ChatSession(client: client, transport: ThreadsShowcaseTransport(script: .quiet), storedSessionID: nil, profile: profile)
    }

    /// True while a row's thread is being worked on: as the list says until the
    /// thread has been opened, and as its script says from then on.
    @MainActor static func isWorking(_ thread: SessionSummary) -> Bool {
        guard let chat = chats[thread.id] else { return thread.isActive }
        // Read first, so a row that asks before the thread has attached still follows it.
        let isStreaming = chat.isStreaming
        return chat.isAttached ? isStreaming : thread.isActive
    }

    // MARK: The list

    private static func makeEntries(now: Date) -> [Entry] {
        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: now)
        let sinceMidnight = now.timeIntervalSince(startOfToday)

        // Earlier today. Just after midnight there is little of today to go back
        // into, so each thread takes a share of what there is and the order holds.
        func today(minutesAgo: Double, share: Double) -> Date {
            now.addingTimeInterval(-min(minutesAgo * 60, sinceMidnight * share))
        }
        func daysAgo(_ days: Int, hour: Int, minute: Int) -> Date {
            let day = calendar.date(byAdding: .day, value: -days, to: startOfToday) ?? now.addingTimeInterval(-86_400 * Double(days))
            return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
        }
        // The last time a schedule came round: 7:00 AM, or Friday at 3:00 PM.
        func latest(hour: Int, weekday: Int? = nil) -> Date {
            let time = DateComponents(hour: hour, minute: 0, second: 0, weekday: weekday)
            return calendar.nextDate(after: now, matching: time, matchingPolicy: .nextTime, direction: .backward) ?? daysAgo(1, hour: hour, minute: 0)
        }

        return [
            entry(.weekly, "gui", "Weekly review", "5c81e0", profile: "default", lastActive: daysAgo(2, hour: 17, minute: 10), tokens: (18_420, 612), pinned: true, lines: weekly),
            entry(
                .dinner, "telegram", "Dinner for six on Friday", "a41f7c", profile: "default", lastActive: today(minutesAgo: 2, share: 0.05),
                tokens: (0, 0), isWorking: !isSettled, turnTakes: 0, stillToCome: (1, dinnerSteps.count), lines: dinner),
            entry(
                .invoices, "gui", "Invoice follow-ups", "09d3b6", profile: "finance", lastActive: today(minutesAgo: 24, share: 0.2),
                tokens: (9_870, 344), isWorking: true, stillToCome: (1, 0), lines: invoices),
            entry(.update, "gui", "Draft the Q4 client update", "e7702a", profile: "default", lastActive: today(minutesAgo: 95, share: 0.4), tokens: (12_660, 705), lines: update),
            entry(.briefing, "cron", "Morning briefing", "3fb2c8", profile: "default", lastActive: latest(hour: 7).addingTimeInterval(70), tokens: (7_215, 388), unread: true, lines: briefing),
            entry(.deploy, "tui", "Why did the site deploy fail?", "b60e94", profile: "default", lastActive: today(minutesAgo: 265, share: 0.8), tokens: (15_930, 421), lines: deploy),
            entry(.passport, "telegram", "Passport renewal: what do I need?", "71ac05", profile: "research", lastActive: daysAgo(1, hour: 18, minute: 20), tokens: (5_480, 296), lines: passport),
            entry(.triage, "cron", "Inbox triage", "c2d87e", profile: "default", lastActive: daysAgo(1, hour: 16, minute: 2), tokens: (11_340, 187), lines: triage),
            entry(.inquiry, "webhook", "New website inquiry", "8e15f3", profile: "finance", lastActive: daysAgo(1, hour: 11, minute: 6), tokens: (3_910, 233), lines: inquiry),
            entry(.desks, "gui", "Compare three standing desks", "d94a61", profile: "finance", lastActive: daysAgo(3, hour: 14, minute: 15), tokens: (21_050, 498), lines: desks),
            entry(.flights, "telegram", "Flights for the conference", "4b7e29", profile: "research", lastActive: daysAgo(5, hour: 9, minute: 40), tokens: (16_775, 352), lines: flights),
            entry(.competitors, "cron", "Competitor watch", "f03c5d", profile: "research", lastActive: latest(hour: 15, weekday: 6).addingTimeInterval(140), tokens: (24_310, 367), lines: competitors),
            entry(.offsite, "gui", "Plan the studio offsite", "26b9ae", profile: "default", lastActive: daysAgo(12, hour: 10, minute: 30), tokens: (8_640, 540), lines: offsite),
        ]
    }

    /// - Parameters:
    ///   - mark: the end of the thread's id, which starts with the time it began, as Hermes's own ids do.
    ///   - turnTakes: seconds between the owner's message and the end of the reply.
    ///   - stillToCome: what the thread's script adds to `lines` when it plays, so the counts are the finished thread's.
    private static func entry(
        _ key: Key, _ source: String, _ title: String, _ mark: String, profile: String = "default", lastActive: Date, tokens: (input: Int, output: Int),
        pinned: Bool = false, unread: Bool = false, isWorking: Bool = false, turnTakes: Double = 75,
        stillToCome: (messages: Int, toolCalls: Int) = (0, 0), lines: [Line]
    ) -> Entry {
        let started = lastActive.addingTimeInterval(-turnTakes)
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyyMMdd_HHmmss"

        var messages = stillToCome.messages
        var toolCalls = stillToCome.toolCalls
        var preview: String?
        for line in lines {
            switch line {
            case .user(let text):
                messages += 1
                if preview == nil { preview = text }
            case .reply:
                messages += 1
            case .steps(let steps):
                toolCalls += steps.count
            }
        }
        let summary = SessionSummary(
            id: "\(stamp.string(from: started))_\(mark)", source: source, title: title, preview: preview, model: model,
            profile: profile, startedAt: started, lastActive: lastActive, messageCount: messages, toolCallCount: toolCalls,
            inputTokens: tokens.input, outputTokens: tokens.output, pinned: pinned, unread: unread, isActive: isWorking)
        return Entry(key: key, summary: summary, lines: lines)
    }

    // MARK: The dinner thread (its reply streams in)

    private static let dinner: [Line] = [
        .user("Need a quiet table for six on Friday evening, near the conference hotel. Client dinner.")
    ]

    static let dinnerSteps: [Step] = [
        Step(
            id: "dinner-1", name: "restaurant_finder", label: "Searching for restaurants", emoji: "🔎", hint: "quiet",
            arguments: ["near": "conference hotel", "party": 6, "when": "Friday evening", "noise": "quiet"],
            result: "8 places within a 10 minute walk. 3 are rated quiet and can seat six at one table.", seconds: 1.4),
        Step(
            id: "dinner-2", name: "calendar_events", label: "Checking your calendar", emoji: "📅", hint: "Friday",
            arguments: ["day": "Friday", "from": "5:00 PM"],
            result: "Friday: Brand systems panel, 5:30 to 6:30 PM. Nothing after it.", seconds: 0.6),
        Step(
            id: "dinner-3", name: "maps_walking_time", label: "Checking walking distance", emoji: "🗺️",
            arguments: ["from": "conference hotel", "to": ["Alder & Rye", "The Copper Fig", "Hollis Yard"]],
            result: "Alder & Rye: 6 min\nThe Copper Fig: 9 min\nHollis Yard: 4 min", seconds: 0.9),
    ]

    static let dinnerReply = """
        Three quiet places near the hotel can seat six on Friday:

        1. **Alder & Rye**, 7:30 PM, 6 min walk. Private back room, and the kitchen can keep shellfish off the table.
        2. **The Copper Fig**, 7:00 PM, 9 min walk. Corner booth, calm on Fridays, long wine list.
        3. **Hollis Yard**, 8:15 PM, 4 min walk. Closest, but the main room gets loud after nine.

        I would book **Alder & Rye**. It is the quietest, and 7:30 leaves an hour after your panel. Shall I reserve it?
        """

    /// What every other message sent on a showcase screen is answered with.
    static let acknowledgement = "On it. I will message you here when it is done."

    // MARK: The invoice thread (it waits for approval)

    static let invoiceSendStep = Step(
        id: "invoices-3", name: "send_email", label: "Sending email", emoji: "✉️", hint: "3 reminders",
        arguments: ["from": "studio address", "drafts": 3], result: nil, seconds: 1.2)

    private static let invoices: [Line] = [
        .user("Three invoices are past due. Draft a polite reminder for each and send them."),
        .steps([
            Step(
                id: "invoices-1", name: "stripe_invoices", label: "Checking Stripe", emoji: "💳", hint: "invoices past due",
                arguments: ["status": "open", "past_due": true], result: "3 open invoices past due, $7,010 in total."),
            Step(
                id: "invoices-2", name: "draft_email", label: "Drafting emails", emoji: "✍️", hint: "3 reminders",
                arguments: ["tone": "short, polite, no exclamation marks", "count": 3], result: "3 drafts saved in Mail."),
        ]),
        .reply("Three invoices are past net 15, **$7,010** in total. I drafted a short reminder for each in your usual tone, with a link to pay."),
        .steps([invoiceSendStep]),
    ]

    /// What the approval panel shows for the three reminders.
    static let invoiceApproval: JSONValue = [
        "request_id": "invoice-reminders", "kind": "send", "tool_name": "send_email", "choices": ["once", "deny"],
        "description": "Send three payment reminders from the studio address. Each one is short, in your tone, and links to its invoice.",
        "command": """
            Halden Pryce      $4,200  12 days late
            Tamsin Bakery     $1,850   9 days late
            Northfold Cycles    $960   6 days late
            """,
    ]

    static let invoiceSentReply = "Sent. All three reminders went out from the studio address. I will check Stripe on Monday and tell you who has paid."
    static let invoiceHeldReply = "Understood, nothing was sent. The three drafts are still in Mail if you want to change them."

    // MARK: The other threads (each one finished exchange)

    private static let weekly: [Line] = [
        .user("What did we get done this week, and what slipped?"),
        .steps([
            Step(id: "weekly-1", name: "read_file", label: "Reading the task board", emoji: "📋", result: "14 tasks closed, 3 carried over."),
            Step(id: "weekly-2", name: "calendar_events", label: "Checking your calendar", emoji: "📅", hint: "next week", result: "9 events next week. Wednesday morning is free."),
        ]),
        .reply("""
            **Done this week**

            - Sent the Q4 proposal to Halden Pryce
            - Closed 14 tasks, 9 of them client work
            - Cleared the inbox to zero twice

            **Slipped**

            - The case study draft, now due Tuesday
            - Three invoices that are past net 15

            Next week is lighter. I blocked Wednesday morning for the case study.
            """),
    ]

    private static let update: [Line] = [
        .user("Start from last quarter's update and keep it to one page. Lead with the bakery rebrand."),
        .steps([
            Step(id: "update-1", name: "read_file", label: "Reading a file", emoji: "📖", hint: "Q3 client update", result: "One page, four sections."),
            Step(id: "update-2", name: "read_file", label: "Reading the ledger", emoji: "📒", hint: "this quarter", result: "11 projects delivered, 2 in progress."),
        ]),
        .reply("""
            A first draft is in your Documents folder. It keeps last quarter's four sections:

            1. **What shipped.** 11 projects, with the Tamsin Bakery rebrand as the lead story.
            2. **What is next.** Two projects that run into the new year.
            3. **Studio news.** The conference talk and the new case study.
            4. **Dates.** Closed for the last week of the year.

            It comes to 310 words. The opening paragraph is the part most worth your eye.
            """),
    ]

    private static let briefing: [Line] = [
        .user("Put together today's briefing: calendar, inbox, weather and anything due."),
        .steps([
            Step(id: "briefing-1", name: "calendar_events", label: "Checking your calendar", emoji: "📅", hint: "today", result: "3 events today."),
            Step(id: "briefing-2", name: "mail_search", label: "Checking mail", emoji: "✉️", hint: "since yesterday", result: "17 new messages, 4 need a reply."),
            Step(id: "briefing-3", name: "weather", label: "Checking the weather", emoji: "🌤️", result: "Clear, high of 61."),
        ]),
        .reply("""
            Good morning. Here is today:

            - **9:30** Team standup
            - **11:00** Call with Halden Pryce about the rebrand
            - **2:00** Design review for the Q4 client update

            **Inbox:** 4 need a reply, the rest are sorted.
            **Due today:** nothing, but three invoices are past net 15.
            **Weather:** clear, high of 61, no rain.
            """),
    ]

    private static let deploy: [Line] = [
        .user("The build passed but the deploy step exited with code 1. What happened?"),
        .steps([
            Step(id: "deploy-1", name: "read_file", label: "Reading a file", emoji: "📖", hint: "deploy.log", result: "Error: SITE_TOKEN is not set (exit code 1)"),
            Step(id: "deploy-2", name: "terminal", label: "Running a command", emoji: "💻", hint: "npm run deploy", result: "Deployed in 48s."),
        ]),
        .reply("""
            The deploy step could not find `SITE_TOKEN`. The secret was renamed on Tuesday, so the old name in the workflow no longer resolves.

            ```yaml
            env:
              SITE_TOKEN: ${{ secrets.SITE_DEPLOY_TOKEN }}
            ```

            I updated the workflow and ran the deploy again. It went through in 48 seconds and the site is live.
            """),
    ]

    private static let passport: [Line] = [
        .user("Mine expires in four months. What do I need to send, and how long does it take?"),
        .steps([
            Step(id: "passport-1", name: "web_search", label: "Searching the web", emoji: "🌐", hint: "passport renewal", result: "Official guidance found."),
        ]),
        .reply("""
            You can renew by mail. You need:

            - Your current passport
            - One recent photo, taken in the last six months
            - The renewal form, signed
            - The fee, by check

            Routine service takes six to eight weeks, so sending it this month leaves plenty of room. I put the form in your Documents folder and added a reminder for Monday.
            """),
    ]

    private static let triage: [Line] = [
        .user("Sort new mail into reply, read later and archive. Flag anything urgent."),
        .steps([
            Step(id: "triage-1", name: "mail_search", label: "Checking mail", emoji: "✉️", hint: "last 2 hours", result: "23 new messages."),
        ]),
        .reply("""
            Sorted 23 new messages: 4 to reply to, 7 to read later, 12 archived. Nothing urgent.

            One to look at first: Halden Pryce asked to move Thursday's call to 2:00.
            """),
    ]

    private static let inquiry: [Line] = [
        .user("A new message came in through the website contact form."),
        .steps([
            Step(id: "inquiry-1", name: "draft_email", label: "Drafting emails", emoji: "✍️", hint: "1 reply", result: "1 draft saved in Mail."),
        ]),
        .reply("""
            A bakery in the old town is asking about a brand refresh. They have about **$8,000** to spend and want to start next month, which fits the studio's usual work.

            I drafted a reply that offers a call on Tuesday or Wednesday. It is in Mail, ready for you to read.
            """),
    ]

    private static let desks: [Line] = [
        .user("We need new desks for the studio, under $700 each. Which three are worth a look?"),
        .steps([
            Step(id: "desks-1", name: "web_search", label: "Searching the web", emoji: "🌐", hint: "standing desks", result: "12 desks under $700 found, 3 short-listed."),
        ]),
        .reply("""
            | Desk | Price | Best for |
            | --- | --- | --- |
            | Fjell 140 | $529 | Quiet motor |
            | Arbor Lift | $649 | Solid oak top |
            | Kestrel Two | $689 | Tall people |

            The **Fjell 140** is the one I would buy. It is the cheapest, and it was the steadiest at full height in the reviews.
            """),
    ]

    private static let flights: [Line] = [
        .user("Book me to the conference and back. Aisle seat, no red-eyes."),
        .steps([
            Step(id: "flights-1", name: "trip_planner", label: "Searching for flights", emoji: "✈️", hint: "daytime only", result: "2 daytime options with an aisle seat."),
        ]),
        .reply("""
            Two daytime options have an aisle seat:

            1. **Leaves 10:40 AM**, one stop, 11h 20m, seat 14C, $742
            2. **Leaves 8:15 AM**, one stop, 12h 05m, seat 9D, $688

            The first lands in time for dinner and leaves the next morning free. Say the word and I will hold it until tomorrow.
            """),
    ]

    private static let competitors: [Line] = [
        .user("Check the three studios on the watch list for new work, price changes and hiring."),
        .steps([
            Step(id: "watch-1", name: "web_search", label: "Searching the web", emoji: "🌐", hint: "3 studio sites", result: "2 changes since last Friday."),
        ]),
        .reply("""
            Two changes since last Friday:

            - One studio published a case study for a coffee roaster, with packaging and a new site
            - Another is hiring a motion designer, its first in two years

            No price changes. I added both to the watch notes.
            """),
    ]

    private static let offsite: [Line] = [
        .user("Eight of us, one day, some time next month. Somewhere we can think."),
        .steps([
            Step(id: "offsite-1", name: "calendar_events", label: "Checking your calendar", emoji: "📅", hint: "next month", result: "The 16th and the 23rd are free for everyone."),
        ]),
        .reply("""
            **The 16th** works for all eight. A simple day:

            - **9:30** Coffee, then a look back at the year
            - **11:00** Two working sessions on what to change
            - **1:00** Lunch somewhere quiet, with no shellfish on the menu
            - **2:30** A walk, then plans for the first quarter

            I can book a room and lunch once you pick the neighborhood.
            """),
    ]
}

// MARK: - The stored conversations, as the Mac would send them

nonisolated extension ThreadsShowcase {
    /// Answers a request the way Hermes's own service would, from the showcase set.
    static func answer(to request: URLRequest) -> (status: Int, body: JSONValue) {
        let notFound: (Int, JSONValue) = (404, ["detail": "Not found."])
        guard let url = request.url else { return notFound }
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.count >= 3, parts[0] == "api", parts[1] == "sessions" else { return notFound }

        if parts[2] == "search" {
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "q" }?.value ?? ""
            return (200, ["results": .array(searchHits(for: query))])
        }
        guard let entry = entries.first(where: { $0.summary.id == parts[2] }) else { return notFound }
        switch (parts.count > 3 ? parts[3] : nil, request.httpMethod ?? "GET") {
        case ("messages", _):
            let rows = storedRows(for: entry)
            return (200, [
                "session_id": .string(entry.summary.id), "messages": .array(rows),
                "pagination": ["limit": 500, "offset": 0, "order": "latest", "returned": .number(Double(rows.count))],
            ])
        case ("mutation-snapshot", _):
            return (200, ["exists": true, "runtime_revision": 1, "runtime_generation": 1])
        case (nil, "PATCH"), (nil, "DELETE"):
            // An edit to a showcase thread changes nothing anywhere; the screen keeps its own copy.
            return (200, ["ok": true])
        default:
            return notFound
        }
    }

    /// The thread's rows in the shape of `GET /api/sessions/{id}/messages`.
    private static func storedRows(for entry: Entry) -> [JSONValue] {
        var rows: [JSONValue] = []
        let started = entry.summary.startedAt ?? Date()
        let ended = entry.summary.lastActive ?? started
        func row(_ fields: [String: JSONValue], at index: Int) {
            // The owner's message opens the thread and the last line closes it.
            let share = entry.lines.count > 1 ? Double(index) / Double(entry.lines.count - 1) : 0
            var fields = fields
            fields["id"] = .number(Double(rows.count + 1))
            fields["timestamp"] = .number(started.timeIntervalSince1970 + ended.timeIntervalSince(started) * share)
            rows.append(.object(fields))
        }

        for (index, line) in entry.lines.enumerated() {
            switch line {
            case .user(let text):
                row(["role": "user", "content": .string(text)], at: index)
            case .reply(let text):
                row(["role": "assistant", "content": .string(text)], at: index)
            case .steps(let steps):
                var labels: [String: JSONValue] = [:]
                for step in steps {
                    labels[step.id] = [["kind": "tool", "text": .string(step.label), "emoji": .string(step.emoji), "preview": .string(step.hint)]]
                }
                row([
                    "role": "assistant", "content": "", "tool_call_labels": .object(labels),
                    "tool_calls": .array(steps.map { step -> JSONValue in
                        ["id": .string(step.id), "function": ["name": .string(step.name), "arguments": step.arguments]]
                    }),
                ], at: index)
                for step in steps {
                    guard let result = step.result else { continue }
                    row(["role": "tool", "tool_call_id": .string(step.id), "tool_name": .string(step.name), "content": .string(result)], at: index)
                }
            }
        }
        return rows
    }

    /// One hit per thread whose conversation contains `query`, in the shape of `GET /api/sessions/search`.
    private static func searchHits(for query: String) -> [JSONValue] {
        guard let query = query.threadsTrimmed, query.count >= 2 else { return [] }
        return entries.compactMap { entry in
            for line in entry.lines {
                let text: String
                switch line {
                // The words as they read on screen, without the Markdown marks around them.
                case .user(let words), .reply(let words): text = words.replacing(/\*\*|`|(?m)^(- |\d+\. |\| )/, with: "")
                case .steps: continue
                }
                guard let match = text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) else { continue }
                let before = text[..<match.lowerBound].suffix(40)
                let after = text[match.upperBound...].prefix(80)
                return ["id": .string(entry.summary.id), "snippet": .string("...\(before)>>>\(text[match])<<<\(after)...")]
            }
            return nil
        }
    }

    /// A reply cut into the pieces it streams in as: whole words, with a bold
    /// name or a list number never split from what follows, so the reply reads
    /// cleanly at whatever moment it is photographed.
    static func pieces(of text: String) -> [String] {
        var pieces: [String] = []
        var current = ""
        var boldIsOpen = false
        for word in text.split(separator: " ", omittingEmptySubsequences: false) {
            current += current.isEmpty ? String(word) : " " + word
            if word.components(separatedBy: "**").count.isMultiple(of: 2) { boldIsOpen.toggle() }
            // "1." or "-" at the start of a line: the item's words come with it.
            let lineStart = word.split(whereSeparator: \.isNewline).last ?? word
            let number = lineStart.dropLast()
            let isListMarker = lineStart == "-" || (lineStart.hasSuffix(".") && !number.isEmpty && number.allSatisfy(\.isNumber))
            if boldIsOpen || isListMarker { continue }
            pieces.append(current)
            current = ""
        }
        if !current.isEmpty { pieces.append(current) }
        // Each piece but the first brings the space that came before it.
        return pieces.enumerated().map { $0.offset == 0 ? $0.element : " " + $0.element }
    }
}

/// Answers every request the showcase client makes, on the phone. With this in
/// the session's protocol list nothing is ever sent anywhere.
nonisolated final class ThreadsShowcaseBackend: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let answer = ThreadsShowcase.answer(to: request)
        let body = (try? JSONEncoder().encode(answer.body)) ?? Data("{}".utf8)
        if let url = request.url,
           let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])
        {
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        }
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

// MARK: - A scripted backend

/// Stands in for the live socket on a showcase thread, the way
/// `ThreadsSampleTransport` does for the sample threads. It plays to a clock:
/// each step happens at a set time after the thread is opened, so a picture
/// taken at a chosen moment always shows the same thing.
nonisolated final class ThreadsShowcaseTransport: GatewayTransport, @unchecked Sendable {
    nonisolated enum Script: Sendable, Hashable {
        /// The reply is being written as the thread is opened (`settled`: it is already finished).
        case dinner(settled: Bool)
        /// The turn is waiting for the owner's approval.
        case invoices
        /// Nothing is running.
        case quiet
    }

    /// When the dinner reply starts, after the thread is opened, and how long it takes.
    static let dinnerStartsAfter = 1.5
    static let dinnerTakes = 7.0

    private let script: Script
    private let runtimeID = "showcase-\(UUID().uuidString)"
    private let lock = NSLock()
    private var eventSinks: [AsyncStream<GatewayEvent>.Continuation] = []
    private var turn: Task<Void, Never>?
    /// The scripted turn has not been played yet (it plays once, when the thread is first opened).
    private var isWaitingToPlay = true
    private var isAwaitingApproval: Bool

    init(script: Script) {
        self.script = script
        isAwaitingApproval = script == .invoices
    }

    func call(_ method: String, _ params: JSONValue, timeout: TimeInterval) async throws -> JSONValue {
        switch method {
        case "session.resume", "session.create":
            var isRunning = lock.withLock { isAwaitingApproval }
            if case .dinner(let settled) = script, lock.withLock({ isWaitingToPlay }) {
                isRunning = true
                play { try await self.playDinner(settled: settled) }
            }
            lock.withLock { isWaitingToPlay = false }
            return ["session_id": .string(runtimeID), "running": .bool(isRunning), "info": ["model": .string(ThreadsShowcase.model)]]
        case "approval.pending":
            let isAwaiting = lock.withLock { isAwaitingApproval }
            return ["approvals": isAwaiting ? [ThreadsShowcase.invoiceApproval] : []]
        case "approval.respond":
            guard lock.withLock({ isAwaitingApproval }) else { return [:] }
            lock.withLock { isAwaitingApproval = false }
            let isAllowed = params["choice"].stringValue != "deny"
            play { try await self.finishInvoices(sending: isAllowed) }
            return ["status": "ok"]
        case "image.attach_bytes":
            let name = params["filename"].stringValue ?? "picture.png"
            return ["attached": true, "path": .string("/showcase/images/\(name)"), "text": .string("[User attached image: \(name)]")]
        case "file.attach":
            let name = params["name"].stringValue ?? "file"
            return ["attached": true, "name": .string(name), "ref_text": .string("@file:attachments/\(name)"), "uploaded": true]
        case "prompt.submit":
            play { try await self.acknowledge() }
            return ["status": "started"]
        case "session.interrupt":
            lock.withLock { turn }?.cancel()
            emit("message.complete", ["status": "interrupted"])
            return ["status": "interrupted"]
        case "model.options":
            return ThreadsShowcase.modelOptions
        case "config.set":
            let value = params["value"].stringValue ?? ThreadsShowcase.model
            let model = String(value.split(separator: " ").first ?? Substring(ThreadsShowcase.model))
            emit("session.info", ["model": .string(model)])
            return ["key": "model", "value": .string(model)]
        case "complete.slash":
            return ThreadsShowcase.slashCompletions(for: params["text"].stringValue ?? "/")
        case "slash.exec":
            let command = params["command"].stringValue ?? ""
            return ["output": .string("Sample data: /\(command) would run on your Mac.")]
        default:
            return [:]
        }
    }

    func events() -> AsyncStream<GatewayEvent> {
        AsyncStream { continuation in lock.withLock { eventSinks.append(continuation) } }
    }

    func serverRequests() -> AsyncStream<ServerRequest> {
        AsyncStream { _ in }
    }

    func stateUpdates() -> AsyncStream<GatewayState> {
        AsyncStream { continuation in continuation.yield(.connected(GatewayReady())) }
    }

    func respond(to request: ServerRequest, result: JSONValue) async throws {}

    func reject(_ request: ServerRequest, message: String) async throws {}

    // MARK: The scripts

    /// Three tool calls, then the answer. Every step has its own moment on the
    /// clock, so a slow frame early on does not move the ones after it.
    private func playDinner(settled: Bool) async throws {
        let clock = ContinuousClock()
        let opened = clock.now
        func wait(until seconds: Double) async throws {
            if !settled { try await clock.sleep(until: opened.advanced(by: .seconds(seconds))) }
        }

        var moment = Self.dinnerStartsAfter
        for step in ThreadsShowcase.dinnerSteps {
            try await wait(until: moment)
            emit("tool.start", Self.toolStart(step))
            moment += step.seconds
            try await wait(until: moment)
            emit("tool.complete", Self.toolComplete(step))
            moment += 0.1
        }

        let end = Self.dinnerStartsAfter + Self.dinnerTakes
        let pieces = ThreadsShowcase.pieces(of: ThreadsShowcase.dinnerReply)
        let writingTime = end - 0.1 - moment
        for (index, piece) in pieces.enumerated() {
            try await wait(until: moment + writingTime * Double(index) / Double(pieces.count))
            emit("message.delta", ["text": .string(piece)])
        }
        try await wait(until: end)
        emit("message.complete", ["status": "complete", "usage": Self.usage(input: 6_412, output: 164)])
    }

    private func finishInvoices(sending: Bool) async throws {
        let step = ThreadsShowcase.invoiceSendStep
        if sending { try await Task.sleep(for: .seconds(step.seconds)) }
        emit("tool.complete", [
            "tool_id": .string(step.id), "name": .string(step.name), "duration_s": sending ? .number(step.seconds) : .null,
            "result": sending ? "Sent 3 emails." : ["error": "Not sent. You declined."],
        ])
        try await write(sending ? ThreadsShowcase.invoiceSentReply : ThreadsShowcase.invoiceHeldReply)
        emit("message.complete", ["status": "complete", "usage": Self.usage(input: 10_240, output: 371)])
    }

    private func acknowledge() async throws {
        emit("message.start", [:])
        try await Task.sleep(for: .seconds(0.9))
        try await write(ThreadsShowcase.acknowledgement)
        emit("message.complete", ["status": "complete", "usage": Self.usage(input: 6_840, output: 14)])
    }

    /// Emits `text` a few words a second, the way a model streams.
    private func write(_ text: String) async throws {
        for piece in ThreadsShowcase.pieces(of: text) {
            emit("message.delta", ["text": .string(piece)])
            try await Task.sleep(for: .seconds(0.05))
        }
    }

    private func play(_ script: @escaping @Sendable () async throws -> Void) {
        let task = Task {
            do { try await script() } catch {}
        }
        lock.withLock { turn = task }
    }

    private static func toolStart(_ step: ThreadsShowcase.Step) -> JSONValue {
        [
            "tool_id": .string(step.id), "name": .string(step.name), "args": step.arguments,
            "labels": [["kind": "tool", "text": .string(step.label), "emoji": .string(step.emoji), "preview": .string(step.hint)]],
        ]
    }

    private static func toolComplete(_ step: ThreadsShowcase.Step) -> JSONValue {
        ["tool_id": .string(step.id), "name": .string(step.name), "duration_s": .number(step.seconds), "result": .string(step.result ?? "")]
    }

    private static func usage(input: Int, output: Int) -> JSONValue {
        let total = input + output
        return [
            "model": .string(ThreadsShowcase.model), "input": .number(Double(input)), "output": .number(Double(output)),
            "total": .number(Double(total)), "calls": 4, "context_used": .number(Double(total)), "context_max": 131_072,
            "context_percent": .number((Double(total) / 131_072 * 100).rounded()),
        ]
    }

    private func emit(_ type: String, _ payload: JSONValue) {
        let event = GatewayEvent(type: type, sessionID: runtimeID, payload: payload)
        for sink in lock.withLock({ eventSinks }) { sink.yield(event) }
    }
}
#endif
