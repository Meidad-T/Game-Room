import UIKit

/// Settings shared by the home-screen app and the Messages extension: the App Group defaults
/// (`group.com.meidadtroper.gameroom`) when the group container exists — both processes then read the same
/// values — otherwise this process's standard defaults (simulator builds without signing, the Lab).
public enum SharedDefaults {
    public static let appGroup = "group.com.meidadtroper.gameroom"

    public static let store: UserDefaults = {
        if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) != nil,
           let group = UserDefaults(suiteName: appGroup) { return group }
        return .standard
    }()

    /// True when `store` is the shared App Group (the app and Messages see the same settings).
    public static var isShared: Bool { store !== UserDefaults.standard }
}

/// Every haptic in Game Room's chrome goes through here so the Settings switch silences them all.
/// Games: use `GameStage.haptic(_:)` / `hapticNotify(_:)` / `hapticSelection()` (they route through here too).
public enum Haptics {
    private static let key = "gr.haptics"

    /// On by default. Persisted in `SharedDefaults` (the app's Settings switch reaches Messages).
    public static var isEnabled: Bool {
        get { SharedDefaults.store.object(forKey: key) as? Bool ?? true }
        set { SharedDefaults.store.set(newValue, forKey: key) }
    }

    public static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        guard isEnabled else { return }
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }

    public static func selection() {
        guard isEnabled else { return }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    public static func notify(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        guard isEnabled else { return }
        UINotificationFeedbackGenerator().notificationOccurred(type)
    }
}
