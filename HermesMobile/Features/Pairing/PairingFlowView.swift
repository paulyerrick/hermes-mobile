import HermesKit
import SwiftUI

/// The whole not-yet-paired experience: welcome, then scan / paste, then the
/// connection test, then into the app. `AddMacSheet` uses it too, to pair
/// another Mac beside the ones already paired.
struct PairingFlowView: View {
    let pairing: PairingModel
    /// True when other Macs are paired already and this one is added beside them.
    var isAddingMac = false
    /// Called once a verified Mac has been adopted.
    var onFinished: (() -> Void)?

    @Environment(AppModel.self) private var app
    @State private var sheet: PairingSheet?

    private enum PairingSheet: String, Identifiable {
        case scanner, paste
        var id: String { rawValue }
    }

    var body: some View {
        Group {
            if pairing.phase == .idle {
                PairingWelcomeView(isAddingMac: isAddingMac, onScan: { sheet = .scanner }, onPaste: { sheet = .paste })
            } else {
                PairingProgressView(
                    pairing: pairing,
                    pairedAlready: pairedAlready,
                    onScanAgain: {
                        pairing.reset()
                        sheet = .scanner
                    },
                    onFinish: { success in
                        app.completePairing(success)
                        pairing.reset()
                        onFinished?()
                    })
            }
        }
        .hermesScreenBackground()
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .scanner:
                QRScannerSheet(
                    onConnection: { connection in
                        self.sheet = nil
                        pairing.verify(connection)
                    },
                    onPasteInstead: { self.sheet = .paste })
            case .paste:
                PasteLinkSheet(initialText: Self.debugPasteText) { connection in
                    self.sheet = nil
                    pairing.verify(connection)
                }
            }
        }
        // A deep link can start pairing while a sheet is up; get out of its way.
        .onChange(of: pairing.phase) { _, phase in
            if phase != .idle { sheet = nil }
        }
        .task {
            #if DEBUG
            if !isAddingMac, let requested = DebugLaunchOptions.pairingSheet {
                sheet = PairingSheet(rawValue: requested)
            }
            #endif
        }
    }

    /// While adding a Mac: which paired Mac a scanned code is a new pairing of.
    private var pairedAlready: ((HermesConnection) -> String?)? {
        guard isAddingMac else { return nil }
        let app = app
        return { connection in app.pairedMacName(matching: connection) }
    }

    private static var debugPasteText: String {
        #if DEBUG
        DebugLaunchOptions.pasteText ?? ""
        #else
        ""
        #endif
    }
}

/// The first screen: what this is, and the two ways in.
struct PairingWelcomeView: View {
    /// Pairing another Mac beside those already paired: says that instead of introducing the app.
    var isAddingMac = false
    let onScan: () -> Void
    let onPaste: () -> Void

    @State private var showsHelp = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ZStack {
            PortalBackdropView()

            PairingScaffold {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    if isAddingMac {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Add another machine")
                                .font(.hermesLargeTitle)
                                .foregroundStyle(.hermesInk)
                                .accessibilityAddTraits(.isHeader)
                            Text("// PAIR MACHINE")
                                .font(.hermesMonoMicro)
                                .tracking(1.1)
                                .foregroundStyle(.hermesInkTertiary)
                        }
                    } else {
                        PortalWordmarkHeader(subtitle: "// NOUS RESEARCH")
                            .accessibilityAddTraits(.isHeader)
                    }
                    Text(isAddingMac
                        ? "Every machine runs its own Hermes agents. Pair another Mac and its agents and chats appear right beside your others."
                        : "Your Hermes agents, in your pocket: follow every chat, steer your agents, and inspect what they know.")
                        .font(dynamicTypeSize.isAccessibilitySize ? .hermesBody : .hermesCallout)
                        .foregroundStyle(.hermesInkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } actions: {
                Button(action: onScan) {
                    Label("Scan pairing code", systemImage: "qrcode.viewfinder")
                }
                .buttonStyle(.hermesPrimary)

                Button("Paste a link instead", action: onPaste)
                    .buttonStyle(.hermesSecondary)

                help
            }
        }
    }

    private var help: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Button {
                if reduceMotion {
                    showsHelp.toggle()
                } else {
                    withAnimation(.easeInOut(duration: 0.2)) { showsHelp.toggle() }
                }
            } label: {
                HStack(spacing: Spacing.sm) {
                    Text("How to get a code")
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(showsHelp ? 180 : 0))
                }
                .font(.hermesSubheadline.weight(.medium))
                .foregroundStyle(.hermesAccent)
                .frame(maxWidth: .infinity, minHeight: Layout.minTapTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(showsHelp ? "Expanded" : "Collapsed")

            if showsHelp {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    HelpStep(number: 1, text: isAddingMac ? "On the other Mac, open Terminal and run:" : "On your Mac, open Terminal and run:") {
                        MonoBlock("hermes-mobile pair")
                    }
                    HelpStep(number: 2, text: "Scan the code it shows with this iPhone.")
                    HelpStep(number: 3, text: "Away from home? Turn on Tailscale on the Mac and on this iPhone first.")
                }
                .transition(.opacity)
            }
        }
    }
}

private struct HelpStep<Detail: View>: View {
    let number: Int
    let text: String
    private let detail: Detail

    init(number: Int, text: String, @ViewBuilder detail: () -> Detail) {
        self.number = number
        self.text = text
        self.detail = detail()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
            Text("\(number)")
                .font(.hermesLabel)
                .monospacedDigit()
                .foregroundStyle(.hermesAccentStrong)
                .frame(minWidth: 22, minHeight: 22)
                .background(.hermesAccentSoft, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text(text)
                    .font(.hermesSubheadline)
                    .foregroundStyle(.hermesInkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                detail
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Step \(number). \(text)")
    }
}

extension HelpStep where Detail == EmptyView {
    init(number: Int, text: String) {
        self.init(number: number, text: text) { EmptyView() }
    }
}

/// Shared page layout for the pairing screens: content starts at the same
/// height on every step (so nothing jumps as the flow advances), actions rest
/// at the bottom, and the whole page scrolls once large type or a short screen
/// needs it.
struct PairingScaffold<Content: View, Actions: View>: View {
    private let content: Content
    private let actions: Actions

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(@ViewBuilder content: () -> Content, @ViewBuilder actions: () -> Actions) {
        self.content = content()
        self.actions = actions()
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    content
                        .padding(.top, dynamicTypeSize.isAccessibilitySize ? Spacing.lg : max(Spacing.xl, proxy.size.height * 0.14))
                    Spacer(minLength: dynamicTypeSize.isAccessibilitySize ? Spacing.xl : Spacing.xxl)
                    VStack(spacing: Spacing.md) {
                        actions
                    }
                }
                .padding(.horizontal, Spacing.xl)
                .padding(.bottom, Spacing.lg)
                .frame(maxWidth: Layout.readableWidth)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

#Preview("Welcome") {
    PairingWelcomeView(onScan: {}, onPaste: {})
        .hermesScreenBackground()
}
