import SwiftUI

struct CameraScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var flash = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            PreviewView(session: model.camera.session)
                .ignoresSafeArea()
                .opacity(model.cameraStatus == .running ? 1 : 0)

            statusOverlay
                .upright(model.controlRotation, animated: !reduceMotion)

            // Shutter feedback. There is deliberately no image preview.
            Color.white
                .ignoresSafeArea()
                .opacity(flash ? 0.8 : 0)
                .allowsHitTesting(false)

            VStack {
                Spacer()
                controls
            }
        }
        .onChange(of: model.shutterTick) {
            flash = true
            withAnimation(.easeOut(duration: 0.25)) { flash = false }
        }
    }

    @ViewBuilder
    private var statusOverlay: some View {
        switch model.cameraStatus {
        case .unauthorized:
            VStack(spacing: 12) {
                Text("Camera access is off")
                    .font(.headline)
                Text("Allow camera access in Settings to take encrypted photos.")
                    .font(.callout)
                    .multilineTextAlignment(.center)
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .buttonStyle(.borderedProminent)
            }
            .foregroundStyle(.white)
            .padding()
        case .unavailable:
            VStack(spacing: 12) {
                Text("No camera available")
                    .font(.headline)
                #if DEBUG && targetEnvironment(simulator)
                Button("Simulate capture") { model.simulateCapture() }
                    .buttonStyle(.borderedProminent)
                #endif
            }
            .foregroundStyle(.white)
        case .starting:
            ProgressView().tint(.white)
        case .running, .stopped:
            EmptyView()
        }
    }

    private var controls: some View {
        HStack {
            Button {
                model.activeSheet = .captures
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "lock.rectangle.stack")
                        .font(.title)
                        .frame(width: 56, height: 56)
                    if model.captureCount > 0 {
                        Text("\(model.captureCount)")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.red, in: Capsule())
                    }
                }
                .upright(model.controlRotation, animated: !reduceMotion)
            }
            .accessibilityLabel("Encrypted captures, \(model.captureCount)")

            Spacer()

            Button {
                model.capture()
            } label: {
                Circle()
                    .strokeBorder(.white, lineWidth: 4)
                    .background(Circle().fill(.white.opacity(0.9)).padding(8))
                    .frame(width: 76, height: 76)
            }
            .disabled(model.cameraStatus != .running)
            .opacity(model.cameraStatus == .running ? 1 : 0.4)
            .accessibilityLabel("Take encrypted photo")

            Spacer()

            Button {
                model.activeSheet = .keys
            } label: {
                Image(systemName: "key")
                    .font(.title)
                    .frame(width: 56, height: 56)
                    .upright(model.controlRotation, animated: !reduceMotion)
            }
            .accessibilityLabel("Public keys")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 32)
        .padding(.bottom, 24)
    }
}

private extension View {
    /// Rotates content in place so it stays upright as the phone turns, while
    /// its position in the portrait layout is unchanged.
    func upright(_ degrees: Double, animated: Bool) -> some View {
        rotationEffect(.degrees(degrees))
            .animation(animated ? .easeInOut(duration: 0.3) : nil, value: degrees)
    }
}
