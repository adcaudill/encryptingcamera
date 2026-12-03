import Foundation

/// The user's options, stored in UserDefaults (nothing secret or
/// image-derived; deleted with the app).
struct SettingsStore {
    private let defaults: UserDefaults

    private enum Key {
        static let showKeyChanges = "showKeyChanges"
        static let hideCaptureTimes = "hideCaptureTimes"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Show the key count on the camera screen, and a notice when keys
    /// change. On by default.
    var showKeyChanges: Bool {
        get { defaults.object(forKey: Key.showKeyChanges) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: Key.showKeyChanges) }
    }

    /// Give captures a fixed file date instead of their capture time. Off by
    /// default.
    var hideCaptureTimes: Bool {
        get { defaults.object(forKey: Key.hideCaptureTimes) as? Bool ?? false }
        nonmutating set { defaults.set(newValue, forKey: Key.hideCaptureTimes) }
    }
}
