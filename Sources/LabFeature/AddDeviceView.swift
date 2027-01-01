import Matter
import SwiftUI

#if os(iOS)
import Vision
import VisionKit
#endif

/// Adds a device from its code, typed or scanned.
struct AddDeviceView: View {
    var lab: Lab
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var name = ""
    @State private var problem: String?
    @State private var adding: Task<Void, Never>?
    @State private var isScanning = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Setup code", text: $code, prompt: Text("3497-011-2332 or MT:…"))
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("code")
                    #if os(iOS)
                    if DataScannerViewController.isSupported {
                        Button("Scan a QR code", systemImage: "qrcode.viewfinder") { isScanning = true }
                    }
                    #endif
                    TextField("Name", text: $name, prompt: Text("The product's own name"))
                } footer: {
                    Text(
                        "The device must be on your network already: this version has no Bluetooth setup. In the app that controls it now, turn on pairing mode and use the code it shows."
                    )
                }
                Section("Ready to be added") {
                    if lab.nearby.isEmpty {
                        LabeledContent("Searching the network…") { ProgressView().controlSize(.small) }
                    }
                    ForEach(lab.nearby, id: \.self) { node in
                        LabeledContent(node.name ?? "Device \(node.discriminator)") {
                            Text(
                                "vendor \(node.vendorID?.description ?? "?"), product \(node.productID?.description ?? "?")"
                            )
                        }
                    }
                }
                Section {
                    if let problem { Label(problem, systemImage: "xmark.octagon").foregroundStyle(.red) }
                    Label(
                        "Devices are accepted without checking that they are genuine.",
                        systemImage: "exclamationmark.shield"
                    )
                    .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .disabled(adding != nil)
            .navigationTitle("Add a device")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        adding?.cancel()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if adding == nil {
                        Button("Add", action: add).disabled(code.trimmingCharacters(in: .whitespaces).isEmpty)
                    } else {
                        ProgressView().controlSize(.small).accessibilityLabel("Adding the device")
                    }
                }
            }
        }
        .interactiveDismissDisabled(adding != nil)
        .task { await lab.search() }
        #if os(iOS)
        .sheet(isPresented: $isScanning) {
            CodeScanner { found in
                code = found
                isScanning = false
            }
            .ignoresSafeArea()
        }
        #else
        .frame(width: 480, height: 480)
        #endif
    }

    private func add() {
        problem = nil
        adding = Task {
            do {
                try await lab.add(code: code, name: name.trimmingCharacters(in: .whitespaces))
                dismiss()
            } catch { problem = explain(error) }
            adding = nil
        }
    }
}

#if os(iOS)
/// The camera, until it sees a Matter code.
private struct CodeScanner: UIViewControllerRepresentable {
    var found: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(found: found) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        if !scanner.isScanning { try? scanner.startScanning() }
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let found: (String) -> Void
        init(found: @escaping (String) -> Void) { self.found = found }

        func dataScanner(
            _ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]
        ) {
            for case .barcode(let code) in items {
                if let text = code.payloadStringValue, text.hasPrefix("MT:") { return found(text) }
            }
        }
    }
}
#endif
