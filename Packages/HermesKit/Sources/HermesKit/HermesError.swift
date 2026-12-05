import Foundation

/// Everything that can go wrong talking to a Hermes backend, phrased for the
/// person holding the phone: what happened, and what to do about it.
public enum HermesError: Error, Sendable, Hashable {
    /// The backend rejected the session token (HTTP 401/403, socket close 4401).
    case unauthorized
    /// The backend could not be reached at all. The associated text is the system's reason.
    case unreachable(String)
    /// The backend answered with a failure status.
    case http(status: Int, message: String)
    /// The backend answered, but not in a shape this app understands.
    case decoding(String)
    /// A JSON-RPC call over the live socket was refused.
    case rpc(code: Int, message: String)
    /// The live socket is not connected.
    case notConnected
    /// The backend took too long to answer.
    case timeout
    /// The change clashed with the current state (HTTP 409).
    case conflict(String)
    /// The request was cancelled before it finished.
    case cancelled
    /// The backend refused the socket because of the address used to reach it (close 4403).
    case hostRejected
}

extension HermesError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .unauthorized:
            "Your Mac didn't accept this phone's access code. Run “hermes-mobile pair” on the Mac and scan the new code."
        case .unreachable(let reason):
            reason.isEmpty
                ? "Can't reach Hermes on your Mac. Check that the Mac is awake and that this phone is on the same network or Tailscale."
                : "Can't reach Hermes on your Mac (\(reason)). Check that the Mac is awake and that this phone is on the same network or Tailscale."
        case .http(let status, let message):
            Self.refusal(message)
                ?? (message.isEmpty ? "Hermes couldn't do that (error \(status)). Try again." : "Hermes couldn't do that: \(message)")
        case .decoding(let detail):
            "Hermes sent something this app couldn't read. Update the app, or try again. (\(detail))"
        case .rpc(_, let message):
            message.isEmpty ? "Hermes refused that request. Try again." : "Hermes refused that request: \(message)"
        case .notConnected:
            "Not connected to Hermes right now. It will reconnect on its own; try again in a moment."
        case .timeout:
            "Hermes took too long to answer. Check the connection and try again."
        case .conflict(let message):
            Self.refusal(message)
                ?? (message.isEmpty
                    ? "That changed somewhere else in the meantime. Pull to refresh and try again."
                    : "Hermes couldn't do that right now: \(message)")
        case .cancelled:
            "Cancelled."
        case .hostRejected:
            "Your Mac refused the connection from this address. Run “hermes-mobile pair” on the Mac and scan the new code."
        }
    }

    /// The backend refuses some requests with a bare code instead of a sentence.
    /// This is the sentence for the codes a phone user can run into, nil for anything else.
    static func refusal(_ code: String) -> String? {
        switch code {
        case "session_busy":
            "That thread is in the middle of a turn. Wait for it to finish, or stop it, then try again."
        case "revision_conflict", "generation_conflict":
            "That thread changed somewhere else in the meantime. Pull to refresh and try again."
        case "request_failed", "invalid_params":
            "Hermes couldn't make that change. If you were renaming a thread, another thread may already have that title."
        case "not_found", "Session not found":
            "That thread no longer exists."
        case "storage_unavailable", "runtime_draining":
            "Hermes is busy or restarting. Try again in a moment."
        case "owner_unreachable", "session_authority_unavailable":
            "Hermes's gateway isn't answering right now. Try again in a moment."
        case "permission_denied", "profile_mismatch":
            "That thread belongs to a different profile, so it can't be changed from here."
        default:
            code.hasPrefix("owner_unavailable") ? "Hermes's gateway isn't answering right now. Try again in a moment." : nil
        }
    }

    /// True when retrying cannot help until the user re-pairs.
    public var needsRepairing: Bool {
        switch self {
        case .unauthorized, .hostRejected: true
        default: false
        }
    }

    /// True for failures of the network path itself, where an automatic retry is reasonable.
    public var isConnectivity: Bool {
        switch self {
        case .unreachable, .notConnected, .timeout: true
        default: false
        }
    }

    /// Wraps any thrown error, keeping a `HermesError` as it is.
    public static func wrap(_ error: any Error) -> HermesError {
        if let error = error as? HermesError { return error }
        if error is CancellationError { return .cancelled }
        if let error = error as? URLError {
            switch error.code {
            case .cancelled: return .cancelled
            case .timedOut: return .timeout
            case .userAuthenticationRequired: return .unauthorized
            default: return .unreachable(error.localizedDescription)
            }
        }
        if error is DecodingError { return .decoding(describe(decoding: error)) }
        return .unreachable(error.localizedDescription)
    }

    static func describe(decoding error: any Error) -> String {
        guard let error = error as? DecodingError else { return error.localizedDescription }
        func path(_ context: DecodingError.Context) -> String {
            let keys = context.codingPath.map(\.stringValue).joined(separator: ".")
            return keys.isEmpty ? context.debugDescription : "\(keys): \(context.debugDescription)"
        }
        switch error {
        case .typeMismatch(_, let context), .valueNotFound(_, let context), .dataCorrupted(let context):
            return path(context)
        case .keyNotFound(let key, let context):
            return "missing \(key.stringValue) at \(context.codingPath.map(\.stringValue).joined(separator: "."))"
        @unknown default:
            return error.localizedDescription
        }
    }
}
