import AgeEncrypt
import SwiftUI

struct KeysView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var pendingRemoval: AgeRecipient?
    @State private var showingScanner = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(model.recipients, id: \.self) { recipient in
                        VStack(alignment: .leading, spacing: 4) {
                            FingerprintText(recipient.fingerprint)
                            Text(recipient.string)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .swipeActions {
                            Button("Remove", role: .destructive) { pendingRemoval = recipient }
                        }
                    }
                } header: {
                    Text("Photos are encrypted to")
                } footer: {
                    Text("Compare each fingerprint with the one shown by `ecam key` on your computer. Every photo is encrypted to all keys listed here.")
                }

                Section {
                    Button("Add key") { showingScanner = true }
                }
            }
            .navigationTitle("Public keys")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showingScanner) {
                AddKeyView()
            }
            .confirmationDialog(
                "Remove this key?",
                isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
                titleVisibility: .visible,
                presenting: pendingRemoval
            ) { recipient in
                Button("Remove", role: .destructive) {
                    model.removeRecipient(recipient)
                    if model.recipients.isEmpty { dismiss() }
                }
            } message: { recipient in
                Text(model.recipients.count == 1
                     ? "This is your only key. You won't be able to take photos until you add another."
                     : "New photos will no longer be encrypted to \(recipient.fingerprint). Existing photos are unaffected.")
            }
        }
    }
}

struct FingerprintText: View {
    let fingerprint: String

    init(_ fingerprint: String) {
        self.fingerprint = fingerprint
    }

    var body: some View {
        Text(fingerprint)
            .font(.title3.monospaced().weight(.semibold))
            .accessibilityLabel("Fingerprint \(fingerprint.map { String($0) }.joined(separator: " "))")
    }
}
