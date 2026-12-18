import UIKit

// `SharedDefaults` (the App Group store) lives in Shared/Core/SharedDefaults.swift. Music + sound effects switches:
// `GameSound.musicEnabled` / `GameSound.effectsEnabled` (Shared/UI/GameSound.swift).

/// Every haptic in Game Room's chrome goes through here so the Settings switch silences them all.
/// Games: use `GameStage.haptic(_:)` / `hapticNotify(_:)` / `hapticSelection()` (they route through here too).
public enum Haptics {
    private static let key = "gr.haptics"

    /// On by default. Persisted in `SharedDefaults` (the app's Settings switch reaches Messages). Changes post
    /// `GameSound.settingsDidChange` (the in-game quick settings and the app's switches stay in sync).
    public static var isEnabled: Bool {
        get { SharedDefaults.store.object(forKey: key) as? Bool ?? true }
        set {
            guard newValue != isEnabled else { return }
            SharedDefaults.store.set(newValue, forKey: key)
            GameSound.postChange()
        }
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
