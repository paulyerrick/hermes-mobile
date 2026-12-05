import HermesKit
import SwiftUI

/// Not paired: the pairing flow. Paired: the five tabs.
/// Pairing links (`hermesmobile://pair?…`) are handled here in both states.
struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pairing = PairingModel()

    var body: some View {
        ZStack {
            if app.isPaired {
                MainTabView()
                    .transition(.opacity)
            } else {
                PairingFlowView(pairing: pairing)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: app.isPaired)
        .onOpenURL { url in
            pairing.submit(url.absoluteString)
        }
        // A pairing link opened while already paired: test it in a sheet, and only
        // add the Mac (or renew the pairing of one already paired) once it has answered.
        .sheet(isPresented: rePairingIsPresented) {
            PairingProgressView(
                pairing: pairing,
                pairedAlready: app.pairedMacName(matching:),
                onScanAgain: { pairing.reset() },
                onFinish: { success in
                    app.completePairing(success)
                    pairing.reset()
                })
                .hermesScreenBackground()
                .presentationDragIndicator(.visible)
        }
    }

    private var rePairingIsPresented: Binding<Bool> {
        Binding(
            get: { app.isPaired && pairing.phase != .idle },
            set: { isPresented in
                if !isPresented { pairing.reset() }
            })
    }
}

#Preview("Not paired") {
    RootView()
        .environment(AppModel())
        .tint(.hermesAccent)
}
