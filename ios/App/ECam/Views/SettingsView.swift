import SwiftUI

/// Options, and information about the app.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Shown when turning key changes off isn't confirmed.
    @State private var keyChangesError: String?
    @State private var isConfirming = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Show key changes", isOn: showKeyChanges)
                        .disabled(isConfirming)
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Shows how many keys photos are encrypted to, and a notice on the camera screen when keys are added or removed, so you'd notice if someone added their own key. Turning this off requires your passcode, Face ID, or Touch ID.")
                        if let keyChangesError {
                            Text(keyChangesError).foregroundStyle(.red)
                        }
                    }
                }

                Section {
                    Toggle("Hide capture times", isOn: hideCaptureTimes)
                } footer: {
                    Text("Gives every photo file the same date, so the files on this phone, and copies you move elsewhere, don't show when you took each photo. Turning this on also changes the photos already here, and their real dates can't be restored. The capture time is still inside each encrypted photo, and some system timestamps can't be changed.")
                }

                aboutSection
            }
            .navigationTitle("Options")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var showKeyChanges: Binding<Bool> {
        Binding(
            get: { model.showKeyChanges },
            set: { on in
                keyChangesError = nil
                isConfirming = true
                Task {
                    defer { isConfirming = false }
                    if !(await model.setShowKeyChanges(on)) {
                        keyChangesError = "Key changes are still shown. Turning this off requires your passcode, Face ID, or Touch ID."
                    }
                }
            }
        )
    }

    private var hideCaptureTimes: Binding<Bool> {
        Binding(get: { model.hideCaptureTimes }, set: { model.setHideCaptureTimes($0) })
    }

    // MARK: About

    private var aboutSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text("ECam").font(.title2.bold())
                    Spacer()
                    Text(Self.version)
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Text("ECam encrypts every photo the moment it's taken. This phone can't decrypt them; only the computer that holds your private key can.")
                    .font(.callout)
                Text("ECam has no analytics and never connects to the internet itself. The links below open in Safari.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)

            Link(destination: URL(string: "https://encryptingcamera.com/guide.html")!) {
                Label("Getting started", systemImage: "book")
            }
            Link(destination: URL(string: "https://encryptingcamera.com/security.html")!) {
                Label("How ECam protects you, and its limits", systemImage: "lock.shield")
            }
            Link(destination: URL(string: "https://github.com/adcaudill/encryptingcamera")!) {
                Label("Source code", systemImage: "chevron.left.forwardslash.chevron.right")
            }
            Link(destination: URL(string: "https://github.com/adcaudill/encryptingcamera/security/advisories/new")!) {
                Label("Report a security problem", systemImage: "exclamationmark.shield")
            }
        } header: {
            Text("About")
        } footer: {
            Text("ECam is free, open-source software under the MIT license. It hasn't had an independent security audit yet.")
        }
    }

    /// "Version 0.1.0 (1)", from the bundle.
    static var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let short = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        return "Version \(short) (\(build))"
    }
}
