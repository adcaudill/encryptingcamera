import SwiftUI

struct CameraScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var flash = false
    /// Zoom factor when the current pinch began.
    @State private var pinchStartFactor: CGFloat?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            PreviewView(session: model.camera.session)
                .ignoresSafeArea()
                .opacity(model.cameraStatus == .running ? 1 : 0)
                .gesture(pinchToZoom)

            statusOverlay
                .upright(model.controlRotation, animated: !reduceMotion)

            // Shutter feedback. There is deliberately no image preview.
            Color.white
                .ignoresSafeArea()
                .opacity(flash ? 0.8 : 0)
                .allowsHitTesting(false)

            VStack(spacing: 16) {
                HStack {
                    settingsButton
                    Spacer()
                    keysButton
                }
                .padding(.horizontal, 20)
                if model.showKeyChanges, let changed = model.keyChangeDate {
                    KeyChangeNotice(
                        date: changed,
                        keyCount: model.recipients.count,
                        review: { model.activeSheet = .keys },
                        dismiss: { model.dismissKeyChangeNotice() }
                    )
                    .padding(.horizontal, 16)
                }
                Spacer()
                lensButtons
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

            switchCameraButton
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 32)
        .padding(.bottom, 24)
    }

    private var keysButton: some View {
        Button {
            model.activeSheet = .keys
        } label: {
            // The badge shows how many keys photos are encrypted to, so an
            // added key is visible where photos are taken (issue #7).
            ZStack(alignment: .topTrailing) {
                Image(systemName: "key")
                    .font(.title2)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(.black.opacity(0.35)))
                if model.showKeyChanges {
                    Text("\(model.recipients.count)")
                        .font(.caption2.bold().monospacedDigit())
                        .foregroundStyle(.black)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(.white, in: Capsule())
                        .offset(x: 4, y: -2)
                }
            }
            .upright(model.controlRotation, animated: !reduceMotion)
        }
        .foregroundStyle(.white)
        .accessibilityLabel(model.showKeyChanges ? "Public keys, \(model.recipients.count)" : "Public keys")
    }

    private var settingsButton: some View {
        Button {
            model.activeSheet = .settings
        } label: {
            Image(systemName: "gearshape")
                .font(.title2)
                .frame(width: 44, height: 44)
                .background(Circle().fill(.black.opacity(0.35)))
                .upright(model.controlRotation, animated: !reduceMotion)
        }
        .foregroundStyle(.white)
        .accessibilityLabel("Options")
    }

    @ViewBuilder
    private var switchCameraButton: some View {
        let state = model.cameraState
        let available = model.cameraStatus == .running && state?.canSwitchPosition == true
        Button {
            model.switchCamera()
        } label: {
            Image(systemName: "arrow.triangle.2.circlepath.camera")
                .font(.title)
                .frame(width: 56, height: 56)
                .upright(model.controlRotation, animated: !reduceMotion)
        }
        .disabled(!available || model.isSwitchingCamera)
        // Keep the slot so the shutter stays centered when switching isn't possible.
        .opacity(available ? 1 : 0)
        .accessibilityLabel(state?.position == .front ? "Switch to back camera" : "Switch to front camera")
        .accessibilityHidden(!available)
    }

    /// Lens buttons (e.g. 0.5, 1×, 3), shown when the active camera has more
    /// than one lens. The active button shows the current zoom, including
    /// values between lenses while pinching.
    @ViewBuilder
    private var lensButtons: some View {
        if model.cameraStatus == .running, let state = model.cameraState, state.lenses.options.count > 1 {
            let active = state.lenses.activeOption(for: state.zoomFactor)
            HStack(spacing: 6) {
                ForEach(state.lenses.options) { option in
                    let isActive = option == active
                    let value = isActive ? state.lenses.display(for: state.zoomFactor) : option.display
                    Button {
                        model.selectZoom(option)
                    } label: {
                        Text(LensOptions.label(value) + (isActive ? "×" : ""))
                            .font(.system(size: isActive ? 13 : 11, weight: .semibold).monospacedDigit())
                            .foregroundStyle(isActive ? .yellow : .white)
                            .frame(width: 38, height: 38)
                            .background(Circle().fill(.black.opacity(0.45)))
                            .upright(model.controlRotation, animated: !reduceMotion)
                    }
                    .accessibilityLabel("Zoom \(LensOptions.label(option.display)) times")
                    .accessibilityAddTraits(isActive ? .isSelected : [])
                }
            }
            .padding(4)
            .background(Capsule().fill(.black.opacity(0.25)))
        }
    }

    private var pinchToZoom: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                guard let state = model.cameraState else { return }
                let start = pinchStartFactor ?? state.zoomFactor
                pinchStartFactor = start
                model.setZoom(start * value.magnification)
            }
            .onEnded { _ in
                pinchStartFactor = nil
            }
    }
}

/// Shown on the camera screen after the keys change, until dismissed.
/// See `KeyChangeNoticeStore`.
private struct KeyChangeNotice: View {
    let date: Date
    let keyCount: Int
    let review: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "key.fill")
                .font(.body)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Keys changed \(date.formatted(date: .abbreviated, time: .shortened))")
                    .font(.subheadline.weight(.semibold))
                Text("Photos are now encrypted to \(keyCount) \(keyCount == 1 ? "key" : "keys"). If you didn't make this change, review them.")
                    .font(.footnote)
                Button("Review keys", action: review)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.yellow)
                    .padding(.top, 4)
            }
            Spacer(minLength: 0)
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.bold))
                    .frame(width: 28, height: 28)
            }
            .accessibilityLabel("Dismiss key change notice")
        }
        .foregroundStyle(.white)
        .padding(12)
        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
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
