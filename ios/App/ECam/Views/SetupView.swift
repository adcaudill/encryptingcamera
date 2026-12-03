import SwiftUI

/// Shown until at least one public key is configured. No photos can be taken
/// without a key, so there is never an unencrypted fallback.
struct SetupView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: "lock.doc")
                .font(.system(size: 64))
                .foregroundStyle(.tint)
            Text("Set up your key")
                .font(.largeTitle.bold())
            VStack(alignment: .leading, spacing: 12) {
                Label("Photos are encrypted the moment they're taken.", systemImage: "camera")
                Label("This phone can't decrypt them. Only your computer can.", systemImage: "iphone.slash")
                Label("On your computer, run `ecam init`, then `ecam key` to show a QR code.", systemImage: "desktopcomputer")
            }
            .font(.callout)
            .padding(.horizontal)
            Spacer()
            Button {
                model.activeSheet = .addKey
            } label: {
                Text("Scan public key")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.horizontal)
            Button("Options and about") {
                model.activeSheet = .settings
            }
            .font(.callout)
        }
        .padding(.bottom)
    }
}
