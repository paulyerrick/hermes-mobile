import Foundation
import HermesKit
import Observation

/// What went wrong while pairing, already phrased for the person holding the phone.
nonisolated struct PairingProblem: Equatable, Sendable {
    enum Kind: Sendable {
        case invalidLink, unreachable, unauthorized, notHermes, serverError
    }

    var kind: Kind
    var symbol: String
    var title: String
    var message: String
    /// Things worth checking, most likely first.
    var checks: [String] = []

    /// Whether trying the same code again could help.
    var canRetry: Bool {
        switch kind {
        case .unreachable, .serverError, .notHermes: true
        case .invalidLink, .unauthorized: false
        }
    }

    init(parseError: PairingLink.ParseError) {
        kind = .invalidLink
        symbol = "qrcode"
        title = "That code didn’t work"
        message = parseError.errorDescription ?? "That isn’t a Hermes Mobile pairing code."
    }

    init(failure: PairingProbe.Failure, macName: String) {
        switch failure {
        case .unreachable(let tried):
            kind = .unreachable
            symbol = "wifi.exclamationmark"
            title = "Can’t reach \(macName)"
            message = "Nothing answered at \(Self.list(tried))."
            checks = [
                "Tailscale is on, on this iPhone and on the Mac. At home, being on the same Wi-Fi works too.",
                "The Mac is awake.",
                "Hermes Mobile is running on the Mac. Running “hermes-mobile pair” again starts it.",
            ]
        case .unauthorized:
            kind = .unauthorized
            symbol = "key.slash"
            title = "This code no longer works"
            message = "\(macName) answered, but it didn’t accept this code’s access token. The token was probably replaced since the code was made."
            checks = ["Run “hermes-mobile pair” on the Mac and scan the new code."]
        case .notHermes(let baseURL):
            kind = .notHermes
            symbol = "questionmark.circle"
            title = "That isn’t Hermes"
            message = "Something answered at \(Self.display(baseURL)), but it isn’t a Hermes backend."
            checks = ["Run “hermes-mobile pair” on the Mac and scan the new code."]
        case .serverError(let baseURL, let status):
            kind = .serverError
            symbol = "exclamationmark.triangle"
            title = "Hermes had a problem"
            message = "\(macName) answered at \(Self.display(baseURL)) with an error (HTTP \(status))."
            checks = ["Wait a moment and try again. If it keeps happening, restart Hermes on the Mac."]
        }
    }

    private static func display(_ url: URL) -> String {
        guard let host = url.host() else { return url.absoluteString }
        return url.port.map { "\(host):\($0)" } ?? host
    }

    private static func list(_ urls: [URL]) -> String {
        ListFormatter.localizedString(byJoining: urls.map(display))
    }
}

/// Drives the pairing flow: link text in, a verified connection (or a clear problem) out.
@Observable
final class PairingModel {
    nonisolated enum Phase: Equatable, Sendable {
        case idle
        case verifying(HermesConnection)
        case failed(PairingProblem)
        case succeeded(PairingProbe.Success)
    }

    private(set) var phase: Phase = .idle

    private let probe: PairingProbe
    private var task: Task<Void, Never>?
    private var lastConnection: HermesConnection?

    init(probe: PairingProbe = .live) {
        self.probe = probe
    }

    /// Entry point for scanned, pasted and deep-linked text.
    func submit(_ linkText: String) {
        do {
            verify(try PairingLink.parse(linkText))
        } catch let error as PairingLink.ParseError {
            task?.cancel()
            phase = .failed(PairingProblem(parseError: error))
        } catch {
            task?.cancel()
            phase = .failed(PairingProblem(parseError: .notAPairingLink))
        }
    }

    /// Tests an already parsed connection.
    func verify(_ connection: HermesConnection) {
        task?.cancel()
        lastConnection = connection
        phase = .verifying(connection)
        task = Task { [probe] in
            // Hold the "connecting" state long enough to be read, so a fast
            // answer doesn't flash by.
            async let minimumDisplay: Void? = try? Task.sleep(for: .milliseconds(500))
            let result = await probe.verify(connection)
            _ = await minimumDisplay
            guard !Task.isCancelled else { return }
            switch result {
            case .success(let success): phase = .succeeded(success)
            case .failure(let failure): phase = .failed(PairingProblem(failure: failure, macName: connection.name))
            }
        }
    }

    /// Tries the last connection again (after an unreachable or server error).
    func retry() {
        if let lastConnection { verify(lastConnection) }
    }

    /// Cancels anything in flight and returns to the start.
    func reset() {
        task?.cancel()
        task = nil
        phase = .idle
    }
}
