import UIKit

/// Theme modes: the owner is comparing two complete looks before picking one.
///  - `.dusk`     — "Dusk & calm" (night sky, layered silhouettes, dark glass). docs/DESIGN.md §2.
///  - `.daylight` — "Daylight" (bright pastel sky, soft flat scenery, light glass — a native Apple-app feel). §8.
///
/// The toggle lives on the game picker (top right). Every screen reads `Theme.mode` / `Theme.P` when it builds its
/// art; texture caches include the mode, so switching never shows stale art. Games pick up the mode when a match
/// opens (no mid-game switching needed).
public enum ThemeMode: String, CaseIterable {
    case dusk
    case daylight
}

extension Theme {
    private static let modeKey = "gr.themeMode"
    private static var cachedMode: ThemeMode?

    /// Posted (on the main thread) after `mode` changes.
    public static let didChange = Notification.Name("GameRoomThemeDidChange")

    /// The current look. Persisted in `SharedDefaults` (App Group: the home-screen app's Settings and the Messages
    /// toggle change the same value; a pre-group choice in the standard defaults still counts until then).
    public static var mode: ThemeMode {
        get {
            if let o = sceneOverride { return o }
            if let m = cachedMode { return m }
            #if DEBUG
            // Lab / screenshots: `-themeMode daylight` forces a mode for this launch.
            if let forced = UserDefaults.standard.string(forKey: "themeMode"), let m = ThemeMode(rawValue: forced) {
                cachedMode = m
                return m
            }
            #endif
            let stored = SharedDefaults.store.string(forKey: modeKey) ?? UserDefaults.standard.string(forKey: modeKey)
            let m = stored.flatMap(ThemeMode.init(rawValue:)) ?? .dusk
            cachedMode = m
            return m
        }
        set {
            guard newValue != mode else { return }
            cachedMode = newValue
            SharedDefaults.store.set(newValue.rawValue, forKey: modeKey)
            NotificationCenter.default.post(name: didChange, object: nil)
        }
    }

    /// Re-reads the stored look (the other process may have changed it: call when the app / extension becomes
    /// active). Posts `didChange` if the visible mode changed.
    public static func reloadStoredMode() {
        guard cachedMode != nil else { return }
        let before = mode
        cachedMode = nil
        if mode != before { NotificationCenter.default.post(name: didChange, object: nil) }
    }

    /// While a game WITHOUT a Daylight look is on screen, the host forces Dusk so its chrome matches the scene.
    /// (`GamePlugin.supportsDaylight`). Owned by one host at a time.
    public private(set) static var sceneOverride: ThemeMode?
    private static var overrideOwner: ObjectIdentifier?

    public static func setSceneOverride(_ m: ThemeMode?, owner: AnyObject) {
        sceneOverride = m
        overrideOwner = m == nil ? nil : ObjectIdentifier(owner)
    }

    public static func clearSceneOverride(owner: ObjectIdentifier) {
        if overrideOwner == owner { sceneOverride = nil; overrideOwner = nil }
    }

    public static var isDay: Bool { mode == .daylight }

    /// Runs `body` drawing in look `m`, then restores any scene override (Lab galleries, tests, transcript bubbles).
    public static func withMode<T>(_ m: ThemeMode, _ body: () -> T) -> T {
        let saved = (sceneOverride, overrideOwner)
        sceneOverride = m
        defer { sceneOverride = saved.0; overrideOwner = saved.1 }
        return body()
    }

    /// The user's chosen look, ignoring a game's Dusk-only scene override (transcript bubbles in the same process).
    public static var userMode: ThemeMode {
        let saved = sceneOverride
        sceneOverride = nil
        defer { sceneOverride = saved }
        return mode
    }

    /// "Daylight" palette (pastel, bright, Apple-like). Same token names as `Theme.Dusk`.
    public enum Day {
        public static let skyTop = UIColor(hex: 0x9FD0F5)      // top of a clear sky
        public static let skyMid = UIColor(hex: 0xC9E6FA)
        public static let skyLow = UIColor(hex: 0xF3F8FC)      // hazy near the horizon
        public static let horizon = UIColor(hex: 0xFFE2C4)     // soft warm sun haze (use as a glow)
        public static let glow = UIColor(hex: 0xFFF4D6)        // sun disc / highlights
        public static let farHill = UIColor(hex: 0xB9D7E6)     // hazy blue distance
        public static let midHill = UIColor(hex: 0xA8D1B5)     // sage
        public static let nearHill = UIColor(hex: 0x86BE97)    // fresh green
        public static let forest = UIColor(hex: 0x5FA27C)
        public static let grass = UIColor(hex: 0x9BD0A2)
        public static let mist = UIColor(hex: 0xFFFFFF, alpha: 0.5)
        public static let ink = UIColor(hex: 0x1C1C1E)         // Apple label color
        public static let coral = UIColor(hex: 0xFF6B4A)
        public static let sky = UIColor(hex: 0x2F8CFF)
        public static let mint = UIColor(hex: 0x30C48D)
        public static let gold = UIColor(hex: 0xFFB020)
        public static let rose = UIColor(hex: 0xFF3B5C)
    }

    /// Semantic palette for the current mode. Prefer `Theme.P.x` in new art code so both themes work.
    public struct Palette {
        public let isLight: Bool
        public let skyTop, skyMid, skyLow, horizon, glow: UIColor
        public let farHill, midHill, nearHill, forest, grass, mist, ink: UIColor
        public let coral, sky, mint, gold, rose: UIColor
        /// Text on the background / on cards.
        public let text, textDim, textFaint: UIColor
        /// Glass card fill + hairline (SpriteKit approximations of the UIKit materials).
        public let card, cardEdge: UIColor
        /// UIKit material for chrome.
        public let blur: UIBlurEffect.Style
        /// Primary button fill + its text color.
        public let primary, onPrimary: UIColor

        public static let dusk = Palette(
            isLight: false,
            skyTop: Theme.Dusk.skyTop, skyMid: Theme.Dusk.skyMid, skyLow: Theme.Dusk.skyLow,
            horizon: Theme.Dusk.horizon, glow: Theme.Dusk.glow,
            farHill: Theme.Dusk.farHill, midHill: Theme.Dusk.midHill, nearHill: Theme.Dusk.nearHill,
            forest: Theme.Dusk.forest, grass: Theme.Dusk.grass, mist: Theme.Dusk.mist, ink: Theme.Dusk.ink,
            coral: Theme.Dusk.coral, sky: Theme.Dusk.sky, mint: Theme.Dusk.mint, gold: Theme.Dusk.gold, rose: Theme.Dusk.rose,
            text: .white, textDim: UIColor(white: 1, alpha: 0.7), textFaint: UIColor(white: 1, alpha: 0.45),
            card: UIColor(hex: 0x1B1938), cardEdge: UIColor(white: 1, alpha: 0.12),
            blur: .systemUltraThinMaterialDark, primary: .white, onPrimary: Theme.Dusk.ink)

        public static let day = Palette(
            isLight: true,
            skyTop: Theme.Day.skyTop, skyMid: Theme.Day.skyMid, skyLow: Theme.Day.skyLow,
            horizon: Theme.Day.horizon, glow: Theme.Day.glow,
            farHill: Theme.Day.farHill, midHill: Theme.Day.midHill, nearHill: Theme.Day.nearHill,
            forest: Theme.Day.forest, grass: Theme.Day.grass, mist: Theme.Day.mist, ink: Theme.Day.ink,
            coral: Theme.Day.coral, sky: Theme.Day.sky, mint: Theme.Day.mint, gold: Theme.Day.gold, rose: Theme.Day.rose,
            text: Theme.Day.ink, textDim: UIColor(hex: 0x1C1C1E, alpha: 0.62), textFaint: UIColor(hex: 0x1C1C1E, alpha: 0.38),
            card: UIColor(white: 1, alpha: 0.78), cardEdge: UIColor(white: 0, alpha: 0.07),
            blur: .systemThinMaterialLight, primary: Theme.Day.ink, onPrimary: .white)
    }

    /// The palette for the current mode.
    public static var P: Palette { isDay ? .day : .dusk }
}
