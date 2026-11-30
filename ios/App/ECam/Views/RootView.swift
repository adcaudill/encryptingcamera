import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var model = model

        ZStack {
            if model.recipients.isEmpty {
                SetupView()
            } else {
                CameraScreen()
            }

            // iOS snapshots the UI for the app switcher when the scene resigns
            // active. Cover everything so the snapshot never contains camera
            // content (the camera is also stopped; see cameraShouldRun).
            if scenePhase != .active {
                PrivacyCover()
            }
        }
        .sheet(item: $model.activeSheet) { sheet in
            switch sheet {
            case .keys: KeysView()
            case .captures: CapturesView()
            case .addKey: AddKeyView()
            }
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(
                get: { model.alertMessage != nil },
                set: { if !$0 { model.alertMessage = nil } }
            ),
            presenting: model.alertMessage
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { message in
            Text(message)
        }
        .onChange(of: cameraShouldRun, initial: true) { _, run in
            model.setCameraActive(run)
        }
        .onChange(of: scenePhase) { _, phase in
            // Captures may have been moved or deleted via the Files app.
            if phase == .active { model.refreshCaptures() }
        }
    }

    private var cameraShouldRun: Bool {
        scenePhase == .active && !model.recipients.isEmpty && model.activeSheet == nil
    }
}

struct PrivacyCover: View {
    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            Image(systemName: "lock.fill")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
        }
    }
}
