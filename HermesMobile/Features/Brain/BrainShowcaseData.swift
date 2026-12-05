#if DEBUG
import Foundation
import HermesKit

/// The "showcase" data set for the Brain tab (`sample/showcase/…`): what a well-run
/// agent knows about the person it works for, for screenshots that are shown to other
/// people. The person runs a small design studio and travels now and then.
///
/// Every word is made up and nothing is read from or written to a Mac. Times are worked
/// out from now, so "Changed 2 days ago" is true whenever the picture is taken.
nonisolated enum BrainShowcaseData {
    /// What the agent is called on these screens, instead of the paired Mac's name for it.
    /// The same as the showcase bot on the Bots tab, so the tabs agree.
    static let agentName = "Hermes Agent"

    // MARK: Memories

    /// What the agent knows about its owner, newest first, and the skills each one bears on.
    private static let facts: [(fingerprint: String, text: String, skills: [String])] = [
        ("5c1f0a9e2b01", "Flights: Aisle seat, no red-eyes. Leaves a day early rather than land late.",
         ["trip-planner", "flight-watch"]),
        ("5c1f0a9e2b02", "Allergic to shellfish. Keep it out of every restaurant shortlist and recipe.", ["restaurant-finder"]),
        ("5c1f0a9e2b03", "Invoices go out net 15. Remind politely at day 16 and firmly at day 30.", ["invoice-chaser", "ledger-entry"]),
        ("5c1f0a9e2b04", "Team standup is at 9:30 on weekdays. Nothing gets booked over it.", ["standup-digest", "calendar-prep"]),
        ("5c1f0a9e2b05", "Writing style: Short sentences. No exclamation marks. Plain words over clever ones.",
         ["brand-voice", "client-update-writer", "reply-drafts"]),
        ("5c1f0a9e2b06", "Client dinners: Quiet restaurants where everyone can hear. Tables for 7:30.",
         ["restaurant-finder"]),
        ("5c1f0a9e2b07", "Fiscal year: The studio’s starts in July. Quarters follow from there.", ["ledger-entry"]),
        ("5c1f0a9e2b08", "Mornings: Reads the briefing over coffee at 7:00. No calls before 9:00.", ["calendar-prep"]),
        ("5c1f0a9e2b09", "Hotels: Walking distance from the venue beats a nicer room further out.", ["trip-planner"]),
    ]

    /// The notes Hermes keeps for itself, newest first.
    private static let notes: [(fingerprint: String, text: String, skills: [String])] = [
        ("9d3e7b4a6c01", "Site deploys: The build fails when an image is over 5 MB. Compress images first, then push.",
         ["site-deploys", "image-compress"]),
        ("9d3e7b4a6c02", "Ledger layout: One sheet per fiscal year, one row per invoice. Receipts go on the second tab.",
         ["ledger-entry", "receipt-filer", "invoice-chaser"]),
        ("9d3e7b4a6c03", "Calendars: The Studio calendar is the real one. The personal one only mirrors it.",
         ["calendar-prep"]),
        ("9d3e7b4a6c04", "Printer: The driver needs a restart after the Mac sleeps, before anything prints.",
         ["mac-maintenance"]),
        ("9d3e7b4a6c05", "Stripe payouts land two business days after the charge. Match them on the payout id, not the amount.",
         ["stripe-payouts", "ledger-entry"]),
    ]

    static var graphJSON: String {
        let now = Date.now.timeIntervalSince1970
        // The Mac reports one time per kind of memory: when its file last changed.
        let factsChanged = Int(now - 2 * 86_400 - 5 * 3600)
        let notesChanged = Int(now - 5 * 3600 - 20 * 60)
        var memory: [[String: Any]] = []
        var nodes: [[String: Any]] = []
        var edges: [[String: String]] = []

        func add(_ entries: [(fingerprint: String, text: String, skills: [String])], source: String, changed: Int) {
            for (index, entry) in entries.enumerated() {
                let title = entry.text.count > 80 ? String(entry.text.prefix(80)) + "…" : entry.text
                // The first entry is the newest: the list sorts by time.
                let timestamp = changed - index
                let id = "memory:\(source):\(memory.count):\(entry.fingerprint)"
                memory.append([
                    "source": source, "timestamp": timestamp, "title": title, "body": entry.text, "fingerprint": entry.fingerprint,
                ])
                nodes.append([
                    "id": id, "label": title, "kind": "memory", "memorySource": source, "timestamp": timestamp,
                    "category": "memory", "useCount": 0, "state": "active", "createdBy": "memory", "pinned": false,
                ])
                edges += entry.skills.map { ["source": id, "target": $0] }
            }
        }
        add(notes, source: "memory", changed: notesChanged)
        add(facts, source: "profile", changed: factsChanged)

        for skill in skills {
            var node: [String: Any] = [
                "id": skill.name, "label": skill.name, "kind": "skill", "timestamp": Int(now) - 30 * 86_400,
                "category": skill.category, "useCount": skill.used, "state": "active", "pinned": false,
            ]
            if let createdBy = skill.writtenBy.createdBy { node["createdBy"] = createdBy }
            nodes.append(node)
        }
        return json(["nodes": nodes, "edges": edges, "clusters": [], "memory": memory, "stats": [:] as [String: Any]])
    }

    static let memorySummaryJSON = #"{"active": "", "providers": [], "builtin_files": {"memory": 2386, "user": 1912}}"#

    // MARK: Skills

    private nonisolated enum WrittenBy: Sendable {
        /// Came with Hermes.
        case bundled
        /// Installed from the skills hub.
        case hub
        /// Hermes wrote it on its own initiative: the ones marked "Self-taught".
        case hermes
        /// Hermes wrote it when asked to learn something: "Taught by you".
        case hermesWhenAsked

        var provenance: String {
            switch self {
            case .bundled: "bundled"
            case .hub: "hub"
            case .hermes, .hermesWhenAsked: "agent"
            }
        }

        /// What the learning record says, which is what decides the mark.
        var createdBy: String? {
            switch self {
            case .hermes: "agent"
            case .hermesWhenAsked: "learn"
            case .bundled, .hub: nil
            }
        }
    }

    private nonisolated struct ShowcaseSkill: Sendable {
        var name: String
        var category: String
        var writtenBy: WrittenBy
        var used: Int
        var description: String

        init(_ name: String, _ category: String, _ writtenBy: WrittenBy, _ used: Int, _ description: String) {
            self.name = name
            self.category = category
            self.writtenBy = writtenBy
            self.used = used
            self.description = description
        }
    }

    /// 31 skills, 7 of them self-taught, all switched on.
    private static let skills: [ShowcaseSkill] = [
        ShowcaseSkill("email-triage", "email", .bundled, 412, "Sort the inbox and draft the easy replies."),
        ShowcaseSkill("reply-drafts", "email", .hub, 96, "Draft replies in your voice and hold them for approval."),
        ShowcaseSkill("newsletter-digest", "email", .hub, 18, "The week’s newsletters as five things worth reading."),

        ShowcaseSkill("meeting-notes", "productivity", .bundled, 236, "Turn a recording or rough notes into decisions, owners and next steps."),
        ShowcaseSkill("calendar-prep", "productivity", .hub, 108, "Who is coming, what was agreed and the link to join."),
        ShowcaseSkill("pdf", "productivity", .bundled, 71, "Read, split, merge, fill and sign PDF files."),
        ShowcaseSkill("standup-digest", "productivity", .hermes, 67, "Yesterday’s changes in three lines for the 9:30 standup."),
        ShowcaseSkill("spreadsheets", "productivity", .bundled, 58, "Read and edit spreadsheets, formulas included."),
        ShowcaseSkill("reminders", "productivity", .bundled, 43, "Set, list and clear reminders."),

        ShowcaseSkill("invoice-chaser", "finance", .hermes, 148, "Find invoices past net 15 and draft a reminder for each client."),
        ShowcaseSkill("ledger-entry", "finance", .hermes, 117, "Add an invoice, payment or receipt to the studio ledger."),
        ShowcaseSkill("receipt-filer", "finance", .hermes, 52, "Read a receipt from a photo or email and file it by month."),
        ShowcaseSkill("stripe-payouts", "finance", .hub, 39, "Match Stripe payouts to the charges they cover."),
        ShowcaseSkill("quote-builder", "finance", .hermesWhenAsked, 21, "Turn a project brief into a quote at the studio’s day rates."),

        ShowcaseSkill("trip-planner", "travel", .hub, 131, "Plan a trip end to end: flights, hotel and a daily outline."),
        ShowcaseSkill("restaurant-finder", "travel", .hermes, 94, "Shortlist quiet restaurants, check for allergens, hold a table."),
        ShowcaseSkill("maps-and-routes", "travel", .bundled, 46, "Find places, routes and travel times."),
        ShowcaseSkill("flight-watch", "travel", .hub, 33, "Watch a booked flight for delays and gate changes."),

        ShowcaseSkill("web-research", "research", .bundled, 88, "Research a question on the web and report back with sources."),
        ShowcaseSkill("competitor-watch", "research", .hermes, 29, "Check the watch list for new work, prices and job posts."),
        ShowcaseSkill("reading-list", "research", .hub, 12, "Keep a reading list and bring one back when there is time."),

        ShowcaseSkill("brand-voice", "writing", .hermesWhenAsked, 54, "Write the way the studio writes: short, plain and calm."),
        ShowcaseSkill("proofreader", "writing", .bundled, 41, "Check a draft for typos, doubled words and house style."),
        ShowcaseSkill("client-update-writer", "writing", .hermes, 37, "Draft a client update from the week’s notes."),

        ShowcaseSkill("site-deploys", "web", .hub, 16, "Deploy the studio website and read the log if it fails."),
        ShowcaseSkill("image-compress", "web", .bundled, 14, "Resize and compress images for the web."),

        ShowcaseSkill("backup-check", "system", .hub, 61, "Confirm last night’s backup finished and the archive opens."),
        ShowcaseSkill("hermes-agent", "system", .bundled, 24, "Use, configure and extend Hermes Agent."),
        ShowcaseSkill("mac-maintenance", "system", .bundled, 9, "Check disk space, pending updates and login items on the Mac."),

        ShowcaseSkill("telegram-formatting", "messaging", .bundled, 31, "Format replies so they read well in Telegram."),
        ShowcaseSkill("voice-notes", "messaging", .hub, 27, "Transcribe a voice note and act on what it asks."),
    ]

    static var skillsJSON: String {
        json(skills.map { skill -> [String: Any] in
            [
                "name": skill.name, "description": skill.description, "category": skill.category,
                "provenance": skill.writtenBy.provenance, "usage": skill.used, "enabled": true, "locked": false,
            ]
        })
    }

    /// A skill's file: its settings block, then the instructions Hermes follows.
    static func skillFile(named name: String) throws -> String {
        guard let skill = skills.first(where: { $0.name == name }) else {
            throw HermesError.http(status: 404, message: "Skill '\(name)' not found")
        }
        let author: String? =
            switch skill.writtenBy {
            case .hermes, .hermesWhenAsked: "Hermes"
            case .bundled: "Hermes Agent"
            case .hub: nil
            }
        var settings = [
            "name: \(skill.name)",
            "description: \"\(skill.description)\"",
            "version: 1.\(skill.used % 6 + 1).\(skill.used % 4)",
        ]
        if let author { settings.append("author: \(author)") }
        settings.append("platforms: [macos]")
        return """
            ---
            \(settings.joined(separator: "\n"))
            ---

            # \(BrainNaming.readable(skill.name))

            \(instructions[skill.name] ?? plainInstructions)
            """
    }

    /// What a skill's file says when it has nothing of its own to add.
    private static let plainInstructions = """
        ## When to use

        When it is asked for by name, or when a scheduled job calls for it.

        ## Steps

        1. Gather what is needed before starting.
        2. Do the work one step at a time and check each result.
        3. Report back in a few lines: what was done and what needs a decision.

        ## Rules

        - Show a draft before anything is sent.
        - If something is missing, say so instead of guessing.
        """

    private static let instructions: [String: String] = [
        "invoice-chaser": """
            Use this every Monday morning, or when asked who still owes the studio.

            ## Steps

            1. Open this fiscal year’s sheet in the ledger and read every row with nothing under **paid on**.
            2. Work out how many days each invoice is past its net 15 terms.
            3. Draft a reminder for each client: polite at day 16, firmer at day 30.
            4. Send the list for approval. Nothing goes to a client until it is approved.

            ## What I have learned

            - Two clients pay on the last Friday of the month whatever the terms say. Do not chase them before then.
            - Match payments on the Stripe payout id, not the amount. Two invoices can share an amount.
            """,
        "ledger-entry": """
            Use this whenever money moves: an invoice goes out, a payment lands or a receipt arrives.

            ## Steps

            1. Find this fiscal year’s sheet. The year starts in July.
            2. One row per invoice: date, client, project, amount, paid on.
            3. Receipts go on the second tab with date, vendor, amount and category.
            4. Read the row back after writing it and check that the totals still add up.

            ## What I have learned

            - Never overwrite a row. Add a correction under it and say why.
            """,
        "restaurant-finder": """
            Use this for client dinners and for any booking of more than four people.

            ## Steps

            1. Ask how many people, which evening and which part of town, unless the request already says.
            2. Shortlist three places that take bookings and are quiet enough to talk.
            3. Read each menu for shellfish, and say so plainly if a kitchen cannot keep it out.
            4. Hold a table for 7:30 when one is free and send the three options with the hold.

            ## What I have learned

            - Places with a separate back room are the quiet ones. Ask for it by name.
            """,
        "standup-digest": """
            Use this on weekday mornings, before the 9:30 standup.

            ## Steps

            1. Read yesterday’s threads, the calendar and what changed in the project folders.
            2. Write three lines: done, doing next, and anything in the way.
            3. Send it by 9:15 so there is time to change a line.
            """,
    ]

    // MARK: Connections

    static let serversJSON = """
        [
          {"name": "calendar", "transport": "stdio", "command": "/opt/homebrew/bin/calendar-mcp", "enabled": true, "source": "config"},
          {"name": "mail", "transport": "stdio", "command": "/opt/homebrew/bin/mail-mcp", "enabled": true, "source": "config"},
          {"name": "maps", "transport": "stdio", "command": "/opt/homebrew/bin/maps-mcp", "enabled": true, "source": "config"},
          {"name": "stripe", "transport": "http", "url": "https://mcp.stripe.com", "auth": "oauth", "enabled": true, "source": "config"}
        ]
        """

    private static func json(_ value: Any) -> String {
        (try? JSONSerialization.data(withJSONObject: value)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }
}
#endif
