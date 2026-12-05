import HermesKit
import SwiftUI

/// The connection test, in its three outcomes: checking, failed, connected.
/// Used full-screen while unpaired, and inside a sheet when a Mac is paired while
/// others already are.
struct PairingProgressView: View {
    let pairing: PairingModel
    /// While other Macs are paired: the name of the paired Mac a connection is
    /// a new pairing of (it takes that Mac's place), or nil for a Mac that is
    /// added beside them. Nil itself while nothing is paired yet.
    var pairedAlready: ((HermesConnection) -> String?)?
    /// Start over with the scanner (the code itself is the problem).
    let onScanAgain: () -> Void
    /// The user accepted a verified connection.
    let onFinish: (PairingProbe.Success) -> Void

    var body: some View {
        Group {
            switch pairing.phase {
            case .idle:
                Color.clear
            case .verifying(let connection):
                verifying(connection)
            case .failed(let problem):
                failed(problem)
            case .succeeded(let success):
                succeeded(success)
            }
        }
        .sensoryFeedback(trigger: pairing.phase) { _, phase in
            switch phase {
            case .succeeded: .success
            case .failed: .error
            default: nil
            }
        }
    }

    // MARK: Checking

    private func verifying(_ connection: HermesConnection) -> some View {
        PairingScaffold {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                ProgressView()
                    .controlSize(.large)
                    .frame(height: 56, alignment: .leading)
                Text("Connecting to \(connection.name)…")
                    .font(.hermesTitle)
                    .foregroundStyle(.hermesInk)
                    .accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(connection.baseURLs.count == 1 ? "Trying this address" : "Trying these addresses")
                        .font(.hermesSubheadline)
                        .foregroundStyle(.hermesInkSecondary)
                    ForEach(connection.baseURLs, id: \.self) { url in
                        Text(Self.display(url))
                            .font(.hermesMonoSmall)
                            .foregroundStyle(.hermesInkTertiary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } actions: {
            Button("Cancel") { pairing.reset() }
                .buttonStyle(.hermesSecondary)
        }
    }

    // MARK: Failed

    private func failed(_ problem: PairingProblem) -> some View {
        PairingScaffold {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                Image(systemName: problem.symbol)
                    .font(.system(size: 44, weight: .regular))
                    .foregroundStyle(problem.kind == .unauthorized || problem.kind == .invalidLink ? .hermesWarn : .hermesError)
                    .frame(height: 56, alignment: .leading)
                    .accessibilityHidden(true)
                Text(problem.title)
                    .font(.hermesTitle)
                    .foregroundStyle(.hermesInk)
                    .accessibilityAddTraits(.isHeader)
                Text(problem.message)
                    .font(.hermesCallout)
                    .foregroundStyle(.hermesInkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !problem.checks.isEmpty {
                    VStack(alignment: .leading, spacing: Spacing.md) {
                        SectionHeader(problem.checks.count == 1 ? "What to do" : "Check that")
                        ForEach(problem.checks, id: \.self) { check in
                            HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
                                Circle()
                                    .fill(.hermesAccent)
                                    .frame(width: 6, height: 6)
                                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 4 }
                                    .accessibilityHidden(true)
                                Text(check)
                                    .font(.hermesSubheadline)
                                    .foregroundStyle(.hermesInk)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(.top, Spacing.sm)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } actions: {
            if problem.canRetry {
                Button("Try again") { pairing.retry() }
                    .buttonStyle(.hermesPrimary)
                Button("Scan a different code", action: onScanAgain)
                    .buttonStyle(.hermesSecondary)
            } else {
                Button(action: onScanAgain) {
                    Label("Scan a new code", systemImage: "qrcode.viewfinder")
                }
                .buttonStyle(.hermesPrimary)
            }
            Button("Back") { pairing.reset() }
                .font(.hermesSubheadline.weight(.medium))
                .foregroundStyle(.hermesAccent)
                .frame(minHeight: Layout.minTapTarget)
        }
    }

    // MARK: Connected

    private func succeeded(_ success: PairingProbe.Success) -> some View {
        PairingScaffold {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 48, weight: .regular))
                    .foregroundStyle(.hermesOK)
                    .frame(height: 56, alignment: .leading)
                    .accessibilityHidden(true)
                Text("Connected to \(success.connection.name)")
                    .font(.hermesTitle)
                    .foregroundStyle(.hermesInk)
                    .accessibilityAddTraits(.isHeader)
                VStack(spacing: Spacing.md) {
                    Hairline()
                    KeyValueRow("Hermes", value: success.hermesVersion.map { "Version \($0)" } ?? "Running")
                    Hairline()
                    KeyValueRow("Address", value: Self.display(success.baseURL), monospaced: true)
                    Hairline()
                }
                .padding(.top, Spacing.sm)
                if let pairedAlready {
                    if let name = pairedAlready(success.connection) {
                        InlineBanner(.info, "\(name) is already paired", message: "Continuing renews its pairing with this code.")
                    } else {
                        InlineBanner(
                            .info, "Adds a Mac", message: "Its threads show up beside your other Macs’, and it becomes the Mac in use. You can switch in System.")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } actions: {
            Button("Continue") { onFinish(success) }
                .buttonStyle(.hermesPrimary)
        }
    }

    private static func display(_ url: URL) -> String {
        guard let host = url.host() else { return url.absoluteString }
        return url.port.map { "\(host):\($0)" } ?? host
    }
}
