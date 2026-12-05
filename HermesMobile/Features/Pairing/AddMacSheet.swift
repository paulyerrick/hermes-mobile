import SwiftUI

/// Pairs another Mac while others are paired: the same scan / paste / test steps
/// as the first pairing, in a sheet. The new Mac is added beside the others and
/// becomes the one in use; a Mac that is already paired takes the new pairing.
struct AddMacSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var pairing = PairingModel()

    var body: some View {
        NavigationStack {
            PairingFlowView(pairing: pairing, isAddingMac: true, onFinished: { dismiss() })
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") {
                            pairing.reset()
                            dismiss()
                        }
                    }
                }
        }
        .presentationDragIndicator(.visible)
    }
}
