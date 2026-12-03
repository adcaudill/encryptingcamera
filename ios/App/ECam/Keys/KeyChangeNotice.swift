import Foundation

/// Remembers when the configured keys last changed, until the user dismisses
/// the notice shown on the camera screen.
///
/// Adding a key leaves the user's own key working, so nothing else on the
/// phone would reveal it (THREAT_MODEL.md, "Key substitution attacker"). The
/// notice makes a change visible where photos are taken. Someone who can
/// change keys can also dismiss it, so it mostly helps when the phone is
/// handed back; `ecam decrypt`'s recipient check is the backstop.
///
/// Stored in UserDefaults: only a date, nothing secret or image-derived, and
/// deleted with the app.
struct KeyChangeNoticeStore {
    private let defaults: UserDefaults
    private let key = "keyChangeNoticeDate"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// When the keys changed, if the notice hasn't been dismissed.
    func load() -> Date? {
        defaults.object(forKey: key) as? Date
    }

    func save(_ date: Date?) {
        if let date {
            defaults.set(date, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
}
