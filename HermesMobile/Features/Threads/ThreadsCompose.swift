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
        fileprivate var number: Int
    }

    private(set) var request: Request?
    @ObservationIgnored private var count = 0

    func newThread(profile: String?) {
        count += 1
        request = Request(profile: profile, number: count)
    }

    /// The pending request, which is then forgotten.
    func take() -> Request? {
        defer { request = nil }
        return request
    }
}
