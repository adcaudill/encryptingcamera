import SwiftUI
import UIKit

/// Installs `SceneDelegate` for every scene. SwiftUI still creates and owns
/// the app's window; it forwards scene callbacks to this delegate too.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

/// Covers the whole scene whenever it isn't active, so app-switcher
/// snapshots never contain camera content (THREAT_MODEL.md, G1).
///
/// The cover is a separate window above everything else, including sheets
/// (such as the QR scanner's live preview) and alerts. A view inside the
/// SwiftUI hierarchy can't do this: sheets are presented above it. The
/// cover is shown synchronously in `sceneWillResignActive`, before iOS
/// takes the snapshot, rather than on a later SwiftUI update.
@MainActor
final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    private var cover: UIWindow?

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        window.windowLevel = .alert + 1
        let host = UIHostingController(rootView: PrivacyCover())
        host.view.backgroundColor = .systemBackground
        window.rootViewController = host
        // Scenes connect inactive; stay covered until the first activation.
        window.isHidden = false
        cover = window
    }

    func sceneWillResignActive(_ scene: UIScene) {
        cover?.isHidden = false
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        cover?.isHidden = true
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        cover = nil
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
        .accessibilityHidden(true)
    }
}
