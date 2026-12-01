import AgeEncrypt
import SwiftUI

/// Scan a public key QR code, then require the user to confirm its
/// fingerprint before it is used (guards against a substituted key).
struct AddKeyView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var scanned: AgeRecipient?
    @State private var scanError: String?
    @State private var confirmError: String?
    @State private var isConfirming = false
    @State private var cameraAvailable = true
    @State private var scanner: QRScanner?

    var body: some View {
        NavigationStack {
            Group {
                if let scanned {
                    confirm(scanned)
                } else {
                    scan
                }
            }
            .navigationTitle(scanned == nil ? "Scan public key" : "Confirm key")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .onAppear(perform: startScanning)
        .onDisappear { scanner?.stop() }
        // Run the camera only while the app is in the foreground. (The
        // privacy cover hides the screen from app-switcher snapshots either
        // way; see SceneDelegate.)
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                scanner?.stop()
            } else if scanned == nil {
                startScanning()
            }
        }
    }

    private var scan: some View {
        VStack(spacing: 16) {
            ZStack {
                if let scanner, cameraAvailable {
                    PreviewView(session: scanner.session)
                } else {
                    Color.black
                    Text("No camera available").foregroundStyle(.white)
                }
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(.white.opacity(0.8), lineWidth: 3)
                    .padding(48)
            }
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .padding()

            Text("On your computer, run `ecam key` and point the camera at the QR code.")
                .font(.callout)
                .multilineTextAlignment(.center)
                .padding(.horizontal)

            if let scanError {
                Text(scanError)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
            Spacer()
        }
    }

    private func confirm(_ recipient: AgeRecipient) -> some View {
        VStack(spacing: 24) {
            Text("Check that this fingerprint matches the one on your computer.")
                .multilineTextAlignment(.center)
                .padding(.top, 32)
            FingerprintText(recipient.fingerprint)
                .font(.largeTitle.monospaced().weight(.semibold))
                .padding()
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
            Text("If it doesn't match exactly, don't use this key: someone may have replaced the QR code.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
            if let confirmError {
                Text(confirmError)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }
            Button {
                confirm(adding: recipient)
            } label: {
                Text("Fingerprint matches").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(isConfirming)
            Button("Doesn't match", role: .destructive) {
                scanned = nil
                scanError = nil
                confirmError = nil
                startScanning()
            }
            .disabled(isConfirming)
        }
        .padding()
    }

    /// Adds the key after the device owner authenticates.
    private func confirm(adding recipient: AgeRecipient) {
        isConfirming = true
        confirmError = nil
        Task {
            defer { isConfirming = false }
            switch await model.addRecipient(recipient) {
            case .changed:
                dismiss()
            case .notAuthenticated:
                confirmError = "The key wasn't added. Adding a key requires your passcode, Face ID, or Touch ID."
            case .saveFailed:
                confirmError = "The key couldn't be saved. Please try again."
            }
        }
    }

    private func startScanning() {
        let scanner = self.scanner ?? QRScanner { code in handle(code) }
        self.scanner = scanner
        scanner.start { available in
            Task { @MainActor in cameraAvailable = available }
        }
    }

    private func handle(_ code: String) {
        guard scanned == nil else { return }
        do {
            let recipient = try AgeRecipient(code)
            if model.recipients.contains(recipient) {
                scanError = "This key is already set up."
                return
            }
            scanner?.stop()
            scanned = recipient
        } catch {
            scanError = message(for: error)
        }
    }

    private func message(for error: Error) -> String {
        switch error as? AgeError {
        case .unsupportedRecipientType(let hrp) where hrp == "age-secret-key-":
            "That's a secret key. Never show it to this phone. Use the QR code from `ecam key` instead."
        case .unsupportedRecipientType:
            "That key type isn't supported."
        case .invalidRecipient:
            "That QR code isn't a valid age public key."
        default:
            "That QR code couldn't be read as a public key."
        }
    }
}
