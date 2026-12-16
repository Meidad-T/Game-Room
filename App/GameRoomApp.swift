import UIKit

/// Game Room — the home-screen app. The games live in the Messages extension; this app welcomes you, shows how to
/// start a game in Messages, hosts the avatar builder and the settings (look, haptics). Everything it saves goes to
/// the shared App Group (`SharedDefaults`, `ProfileStore`), so Messages picks it up.
///
/// DEBUG launch flags (screenshots: real taps are not available in the simulator):
///   -appSheet avatar|settings   open the builder / the settings sheet at launch (`-uiAvatarTab hair` picks the tab)
///   -appHowStep N               freeze the how-to illustration on step N (0 chat, 1 + menu, 2 drawer, 3 sent)
///   -appScroll N                scroll the welcome screen down N points
///   -themeMode daylight         force a look for this launch; -avatarCode / -avatarName set my profile
///   -appRecords demo            show sample records + rivals (a separate demo book, never the real one)
@main
final class GameRoomAppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool { true }

    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let c = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        c.delegateClass = GameRoomSceneDelegate.self
        return c
    }
}

final class GameRoomSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let ws = scene as? UIWindowScene else { return }
        let w = UIWindow(windowScene: ws)
        w.backgroundColor = Theme.P.skyTop
        w.rootViewController = AppHomeViewController()
        w.makeKeyAndVisible()
        window = w
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        // Messages may have changed the look or my avatar meanwhile (shared App Group).
        Theme.reloadStoredMode()
        ProfileStore.shared.reloadFromStore()
        RecordBook.shared.reloadFromStore()   // records Messages counted meanwhile
    }
}

/// Small helpers the app's screens share.
enum AppUI {
    /// The home-screen icon (asset-catalog app icons load by their Info.plist file name), or nil.
    static let appIcon: UIImage? = {
        if let icons = Bundle.main.infoDictionary?["CFBundleIcons"] as? [String: Any],
           let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
           let files = primary["CFBundleIconFiles"] as? [String], let name = files.last,
           let img = UIImage(named: name) { return img }
        return UIImage(named: "AppIcon")
    }()

    static var version: String {
        let info = Bundle.main.infoDictionary
        let v = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let b = info?["CFBundleVersion"] as? String ?? "1"
        return "\(v) (\(b))"
    }

    /// Tracked-caps section label in the current look.
    static func eyebrow(_ text: String) -> UILabel {
        let l = UILabel()
        l.attributedText = Theme.label(text, size: 11, color: Theme.pick(UIColor(white: 1, alpha: 0.5), Theme.Day.ink.withAlphaComponent(0.45)))
        return l
    }

    /// Round glass icon button (gear, close).
    static func glassIconButton(_ symbol: String, side: CGFloat = 40, label: String) -> UIControl {
        let b = AppGlassIconButton(symbol: symbol, side: side)
        b.accessibilityLabel = label
        return b
    }
}

/// Glass circle with an SF Symbol and a spring press.
final class AppGlassIconButton: UIControl {
    private let glass = GlassView()
    private let icon = UIImageView()
    private let side: CGFloat

    init(symbol: String, side: CGFloat) {
        self.side = side
        super.init(frame: CGRect(x: 0, y: 0, width: side, height: side))
        glass.isCapsule = true
        glass.tintAlpha = 0.18
        glass.hairline = Theme.pick(UIColor(white: 1, alpha: 0.14), UIColor(white: 0, alpha: 0.08))
        glass.isUserInteractionEnabled = false
        icon.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: side * 0.4, weight: .semibold))
        icon.tintColor = Theme.pick(UIColor(white: 1, alpha: 0.85), Theme.Day.ink.withAlphaComponent(0.7))
        icon.contentMode = .center
        icon.isUserInteractionEnabled = false
        addSubview(glass)
        addSubview(icon)
        isAccessibilityElement = true
        accessibilityTraits = .button
        addTarget(self, action: #selector(down), for: [.touchDown, .touchDragEnter])
        addTarget(self, action: #selector(up), for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: CGSize { CGSize(width: side, height: side) }

    override func layoutSubviews() {
        super.layoutSubviews()
        glass.frame = bounds
        icon.frame = bounds
    }

    @objc private func down() { UIMotion.spring(0.3, damping: 0.8, { self.transform = CGAffineTransform(scaleX: 0.92, y: 0.92) }) }
    @objc private func up() { UIMotion.spring(0.45, damping: 0.55, { self.transform = .identity }) }
}
