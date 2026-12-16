import Foundation

/// Settings shared by the home-screen app and the Messages extension: the App Group defaults
/// (`group.com.meidadtroper.gameroom`) when the group container exists — both processes then read the same
/// values — otherwise this process's standard defaults (simulator builds without signing, the Lab).
/// (Foundation only, so Core types like `RecordBook` can use it.)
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
