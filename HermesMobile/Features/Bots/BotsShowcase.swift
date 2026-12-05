#if DEBUG
import Foundation
import HermesKit

/// The "showcase" data for the Bots tab (`sample/showcase[/…]`): one healthy bot on a good
/// day, for screenshots that are shown to other people. `BotsSampleBackend` serves it like
/// its other scenarios, so every control works on the made-up data and reaches no Mac.
///
/// The bot answers on Telegram and through webhooks and nowhere else. The channel list
/// has no iMessage or SMS entry at all, switched off or otherwise.
enum BotsShowcase {
    static let bot = BotProfile(
        name: "default", isDefault: true, model: "hermes-4-70b", provider: "mlx", skillCount: 31, gatewayRunning: true,
        description: "Keeps the studio’s inbox, calendar and ledger in order.",
        displayName: "Hermes Agent", botTitle: "Studio assistant")

    /// A reply in a thread and a scheduled job are under way.
    static let tasksInProgress = 2
    static let helpersWorking = 1

    static var channels: MessagingPlatformList {
        let platforms = [
            BotsSample.channel(
                "telegram", "Telegram", "Run Hermes from Telegram DMs, groups, and topics.", state: "connected", home: "Home",
                minutesAgo: 33_140,
                settings: [
                    BotsSample.setting("TELEGRAM_BOT_TOKEN", "Bot token created by @BotFather", required: true, redacted: "7391...Qk4T", secret: true),
                    BotsSample.setting("TELEGRAM_ALLOWED_USERS", "Comma-separated user IDs allowed to message the bot", redacted: "5120...7733"),
                    BotsSample.setting("TELEGRAM_HOME_CHANNEL", "Chat that receives scheduled results", redacted: "-100...4418", advanced: true),
                ]),
            BotsSample.channel(
                "webhook", "Webhooks", "Receive events from GitHub, GitLab, and other webhook sources.", state: "connected",
                minutesAgo: 33_140,
                settings: [
                    BotsSample.setting("WEBHOOK_SECRET", "Shared secret that callers sign their requests with", required: true, redacted: "whsec...9d2e", secret: true),
                ]),
            BotsSample.off("discord", "Discord", "Connect Hermes to Discord DMs, channels, and threads."),
            BotsSample.off("slack", "Slack", "Use Hermes from Slack via Socket Mode."),
            BotsSample.off("whatsapp", "WhatsApp", "Use Hermes through the bundled WhatsApp bridge."),
            BotsSample.off("signal", "Signal", "Connect through a signal-cli REST bridge."),
            BotsSample.off("matrix", "Matrix", "Use Hermes in Matrix rooms and direct messages."),
            BotsSample.off("email", "Email", "Talk to Hermes through an IMAP/SMTP mailbox."),
        ].joined(separator: ",")
        return BotsSample.decode(MessagingPlatformList.self, #"{"signature": "showcase", "platforms": [\#(platforms)], "available": []}"#)
    }

    /// Two routines for the showcase bot.
    static func routines(now: Date) -> [CronJob] {
        [
            CronJob(
                id: "s1", name: "Inbox triage", prompt: "Sort the studio inbox and flag what needs a reply.", scheduleExpression: "0 */2 * * *",
                nextRunAt: now.addingTimeInterval(3000), lastRunAt: now.addingTimeInterval(-4200), lastStatus: "ok", deliver: "telegram",
                profile: bot.name),
            CronJob(
                id: "s2", name: "Weekly invoice run", prompt: "Draft this week's invoices from the time sheets.", scheduleExpression: "0 16 * * 5",
                nextRunAt: now.addingTimeInterval(86_400 * 2), lastRunAt: now.addingTimeInterval(-86_400 * 5), lastStatus: "ok", profile: bot.name),
        ]
    }

    static let persona = """
    # Who you are

    You are the assistant for a small design studio. You are calm, exact and brief. Short sentences, plain words, no exclamation marks.

    ## How you work

    - Lead with the answer, then the one or two things behind it.
    - Ask before anything that sends, books, pays or deletes.
    - The Studio calendar is the real one. Check it before you promise a time.

    ## What you never do

    Never guess at a date, an amount or a name. Look it up, then answer.
    """

    /// What Hermes answers a stop with while the two tasks are under way.
    static let stopRefusal = """
    Refusing to stop the gateway: 2 live session(s) would be interrupted.
      • chat turn 7c4e1a pid 5127, running 1m 40s [model hermes-4-70b, tool web_search]
      • cron job 3b9d02 (Inbox triage) in-process, running 40s
      Let them finish, or interrupt them deliberately:
        POST /api/gateway/stop?interrupt=true   # interrupts 2 live session(s)
    """
}
#endif
