import Foundation
import Observation

/// Lets a screen outside the thread list ask it to start a new thread. The
/// detail column's placeholder uses it: the list owns the one piece of
/// navigation state, so the placeholder asks rather than opening anything itself.
@MainActor @Observable
final class ThreadsCompose {
    static let shared = ThreadsCompose()

    struct Request: Equatable {
        /// The bot the thread is with; nil for the Mac's own.
        var profile: String?
        /// The Mac the thread is on; nil for the active one.
        var instanceID: UUID?
        fileprivate var number: Int
    }

    private(set) var request: Request?
    @ObservationIgnored private var count = 0

    func newThread(profile: String?, instanceID: UUID? = nil) {
        count += 1
        request = Request(profile: profile, instanceID: instanceID, number: count)
    }

    /// The pending request, which is then forgotten.
    func take() -> Request? {
        defer { request = nil }
        return request
    }
}

/// One place a new thread can start: a Mac, and on a Mac with several bots, a bot.
struct ThreadsComposeTarget: Identifiable, Hashable {
    var instanceID: UUID?
    var macName: String
    var profile: String?
    var botName: String?

    var id: String { "\(instanceID?.uuidString ?? "-")/\(profile ?? "-")" }

    /// For a flat list of choices (a confirmation dialog): the bot, and the Mac
    /// when there are several.
    func title(namingMac: Bool) -> String {
        switch (botName, namingMac) {
        case (let bot?, true): "\(bot) on \(macName)"
        case (let bot?, false): bot
        case (nil, _): macName
        }
    }
}
