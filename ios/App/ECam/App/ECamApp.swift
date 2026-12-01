import SwiftUI

@main
struct ECamApp: App {
    /// Installs SceneDelegate, which owns the app-switcher privacy cover.
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model: AppModel

    init() {
        do {
            _model = State(initialValue: AppModel(captureStore: try .documents()))
        } catch {
            // Documents always exists in an app container; failing here means
            // the container itself is broken.
            fatalError("Unable to open capture storage: \(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
        }
    }
}
