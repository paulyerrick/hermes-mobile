import AVFoundation
import HermesKit
import SwiftUI
import UIKit
import Vision
import VisionKit

/// Scans the pairing QR code, and says plainly what to do when the camera
/// can't be used (no permission, or a device/simulator without a scanner).
struct QRScannerSheet: View {
    let onConnection: (HermesConnection) -> Void
    let onPasteInstead: () -> Void

    private enum Availability {
        case checking, ready, unsupported, denied
    }

    @State private var availability: Availability = .checking
    @State private var rejection: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            Group {
                switch availability {
                case .checking:
                    LoadingView("Starting the camera…")
                case .ready:
                    scanner
                case .unsupported:
                    fallback(
                        symbol: "camera.metering.unknown",
                        title: "Scanning isn’t available here",
                        message: "This device can’t scan codes with its camera. You can paste the pairing link instead.",
                        showsSettings: false)
                case .denied:
                    fallback(
                        symbol: "camera.fill",
                        title: "Hermes can’t use the camera",
                        message: "Allow camera access in Settings to scan the code, or paste the pairing link instead.",
                        showsSettings: true)
                }
            }
            .hermesScreenBackground()
            .navigationTitle("Scan pairing code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .task { await resolveAvailability() }
    }

    // MARK: Camera

    private var scanner: some View {
        QRScannerRepresentable(onCode: handle)
            .ignoresSafeArea(edges: .bottom)
            .overlay(alignment: .top) {
                if let rejection {
                    InlineBanner(.warning, "Not a Hermes pairing code", message: rejection)
                        .padding(Spacing.lg)
                        .transition(.opacity)
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: Spacing.md) {
                    Text("Point the camera at the code on your Mac’s screen.")
                        .font(.hermesSubheadline)
                        .foregroundStyle(.hermesInk)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Paste a link instead", action: onPasteInstead)
                        .buttonStyle(.hermesSecondary)
                }
                .padding(Spacing.lg)
                .frame(maxWidth: .infinity)
                .background(.hermesBackground)
            }
    }

    private func handle(_ payload: String) {
        do {
            onConnection(try PairingLink.parse(payload))
        } catch {
            // Keep scanning: the camera may simply have caught some other code.
            rejection = (error as? PairingLink.ParseError)?.errorDescription ?? "Scan the code that “hermes-mobile pair” shows on your Mac."
        }
    }

    // MARK: No camera

    private func fallback(symbol: String, title: String, message: String, showsSettings: Bool) -> some View {
        PairingScaffold {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                Image(systemName: symbol)
                    .font(.system(size: 44, weight: .regular))
                    .foregroundStyle(.hermesInkTertiary)
                    .frame(height: 56, alignment: .leading)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.hermesTitle)
                    .foregroundStyle(.hermesInk)
                    .accessibilityAddTraits(.isHeader)
                Text(message)
                    .font(.hermesCallout)
                    .foregroundStyle(.hermesInkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } actions: {
            Button("Paste a link instead", action: onPasteInstead)
                .buttonStyle(.hermesPrimary)
            if showsSettings {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .buttonStyle(.hermesSecondary)
            }
        }
    }

    private func resolveAvailability() async {
        guard DataScannerViewController.isSupported else {
            availability = .unsupported
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            availability = .ready
        case .notDetermined:
            availability = await AVCaptureDevice.requestAccess(for: .video) ? .ready : .denied
        default:
            availability = .denied
        }
    }
}

/// VisionKit's live scanner, limited to QR codes.
private struct QRScannerRepresentable: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCode: onCode)
    }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .balanced,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false,
            isPinchToZoomEnabled: true,
            isGuidanceEnabled: true,
            isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        context.coordinator.onCode = onCode
        if !scanner.isScanning {
            try? scanner.startScanning()
        }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var onCode: (String) -> Void
        private var lastPayload: String?
        private var lastDelivery = Date.distantPast

        init(onCode: @escaping (String) -> Void) {
            self.onCode = onCode
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            addedItems.forEach(deliver)
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didTapOn item: RecognizedItem) {
            deliver(item)
        }

        private func deliver(_ item: RecognizedItem) {
            guard case .barcode(let barcode) = item, let payload = barcode.payloadStringValue else { return }
            // The scanner reports the same code again as it moves in frame.
            let now = Date()
            if payload == lastPayload, now.timeIntervalSince(lastDelivery) < 2 { return }
            lastPayload = payload
            lastDelivery = now
            onCode(payload)
        }
    }
}

#Preview("QRScannerSheet") {
    QRScannerSheet(onConnection: { _ in }, onPasteInstead: {})
}
