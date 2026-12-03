import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var model = model

        // iOS snapshots the UI for the app switcher once the scene resigns
        // active. SceneDelegate covers everything (including sheets) at that
        // point, and the camera is also stopped (see cameraShouldRun).
        Group {
            if model.recipients.isEmpty {
                SetupView()
            } else {
                CameraScreen()
            }
        }
        .sheet(item: $model.activeSheet) { sheet in
            switch sheet {
            case .keys: KeysView()
            case .captures: CapturesView()
            case .addKey: AddKeyView()
            case .settings: SettingsView()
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
