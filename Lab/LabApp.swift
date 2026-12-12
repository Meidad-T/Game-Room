import UIKit

/// Game Room Lab — a normal app for developing games without iMessage.
///
/// It runs the exact same host + packet path as the Messages extension: every "Pass" encodes the
/// turn into a signed message URL and the next player opens it like a received message.
///
/// Launch flags (pass after `xcrun simctl launch ... com.meidadtroper.gameroom.lab`):
///   -game <id>          open a new match of that game immediately
///   -auto YES           bots play every turn for both players (watch a whole match)
///   -autoLocal YES      bot plays only Player 1's turns
///   -autoTurns N        stop autoplay after N handed-over turns
///   -seed <hex>         fixed match seed (deterministic racks/winds)
///   -delay S            seconds between bot actions (default 0.6)
///   -selfTest YES       run every game's contract test at launch and print the reports
@main
final class LabAppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool { true }

    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let c = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        c.delegateClass = LabSceneDelegate.self
        return c
    }
}

final class LabSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let ws = scene as? UIWindowScene else { return }
        let w = UIWindow(windowScene: ws)
        w.rootViewController = LabRootViewController()
        w.makeKeyAndVisible()
        window = w
    }
}

struct LabFlags {
    let d = UserDefaults.standard
    var game: String? { d.string(forKey: "game") }
    var autoAll: Bool { d.bool(forKey: "auto") }
    var autoLocal: Bool { d.bool(forKey: "autoLocal") }
    var autoTurns: Int { d.object(forKey: "autoTurns") == nil ? Int.max : d.integer(forKey: "autoTurns") }
    var seed: MatchSeed? { d.string(forKey: "seed").flatMap { UInt64($0, radix: 16) }.map(MatchSeed.init) }
    var delay: Double { d.object(forKey: "delay") == nil ? 0.6 : d.double(forKey: "delay") }
    var selfTest: Bool { d.bool(forKey: "selfTest") }
}

final class LabRootViewController: UIViewController, MatchTransport {
    private let flags = LabFlags()
    private let players = ["lab-player-1", "lab-player-2"]
    private var current = 0
    private var host: UIViewController?
    private var handedOver = 0
    private let store = MatchStore(defaults: .standard, prefix: "lab.")

    override func viewDidLoad() {
        super.viewDidLoad()
        let bg = RoomBackgroundView(frame: view.bounds)
        bg.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(bg)

        let title = UILabel()
        title.text = "Game Room Lab"
        title.font = Theme.font(30, .black)
        title.textColor = .white
        let sub = UILabel()
        sub.text = "Pass & play on one phone — same engine as iMessage."
        sub.font = Theme.font(14, .semibold)
        sub.textColor = Theme.textDim
        let picker = GamePickerView(games: GameCatalog.all)
        picker.onPick = { [weak self] g in self?.startNewMatch(gameID: g.id) }
        for v in [title, sub, picker] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
            title.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            sub.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 2),
            sub.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            picker.topAnchor.constraint(equalTo: sub.bottomAnchor, constant: 14),
            picker.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            picker.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            picker.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        if !GameCatalog.problems.isEmpty { print("GAMEROOM-CATALOG-PROBLEMS:", GameCatalog.problems) }
        print("GAMEROOM-CATALOG:", GameCatalog.all.map(\.id))
        if flags.selfTest {
            DispatchQueue.global().async {
                for g in GameCatalog.all { print("GAMEROOM-SELFTEST:", g.selfTest()) }
            }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if let id = flags.game, host == nil, handedOver == 0 {
            store.reset()
            startNewMatch(gameID: id)
        }
    }

    private var hostOptions: HostOptions {
        var o = HostOptions()
        let autoOn = handedOver < flags.autoTurns
        if autoOn && (flags.autoAll || (flags.autoLocal && current == 0)) {
            o.autoplay = .localSeat
            o.autoSend = true
        }
        o.autoDelay = flags.delay
        return o
    }

    private func present(_ vc: UIViewController) {
        if let h = host { h.willMove(toParent: nil); h.view.removeFromSuperview(); h.removeFromParent() }
        addChild(vc)
        vc.view.frame = view.bounds
        vc.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(vc.view)
        vc.didMove(toParent: self)
        host = vc
    }

    // MARK: MatchTransport

    var localPlayerID: String { players[current] }
    var conversationKey: String { "lab" }
    var sendTitle: String { "Pass to Player \(2 - current)" }

    func displayName(seat: Seat, playerID: String, isLocal: Bool) -> String { "Player \(seat + 1)" }

    func deliver(_ turn: OutgoingTurn) {
        handedOver += 1
        store.confirmSent(turn.url)
        print("GAMEROOM-TURN: game=\(turn.gameID) moves=\(turn.moveCount) finished=\(turn.isFinished) urlLength=\(turn.url.absoluteString.count)")
        current = 1 - current
        let next = PassScreen(text: "Pass to Player \(current + 1)", image: turn.bubble.image) { [weak self] in
            guard let self, let game = GameCatalog.game(id: turn.gameID) else { return }
            self.present(game.makeHost(.open(turn.url), transport: self, store: self.store, options: self.hostOptions))
        }
        present(next)
        if flags.autoAll || (flags.autoLocal && current == 0) {
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0.3, flags.delay)) { next.proceed() }
        }
    }

    func closeGame() {
        if let h = host { h.willMove(toParent: nil); h.view.removeFromSuperview(); h.removeFromParent() }
        host = nil
    }

    func startNewMatch(gameID: String) {
        guard let game = GameCatalog.game(id: gameID) else { return }
        current = 0
        present(game.makeHost(.new(seed: flags.seed), transport: self, store: store, options: hostOptions))
    }
}

/// "Pass the phone" interstitial between turns.
private final class PassScreen: UIViewController {
    private let text: String
    private let image: UIImage?
    private let onGo: () -> Void
    private var went = false

    init(text: String, image: UIImage?, onGo: @escaping () -> Void) {
        self.text = text; self.image = image; self.onGo = onGo
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        let bg = RoomBackgroundView(frame: view.bounds)
        bg.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(bg)
        let bubble = UIImageView(image: image)
        bubble.layer.cornerRadius = 18
        bubble.layer.masksToBounds = true
        bubble.contentMode = .scaleAspectFill
        let label = UILabel()
        label.text = text
        label.font = Theme.font(28, .black)
        label.textColor = .white
        let button = PillButton(title: "I'm ready")
        button.addTarget(self, action: #selector(go), for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [bubble, label, button])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 22
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            bubble.widthAnchor.constraint(equalToConstant: 270), bubble.heightAnchor.constraint(equalToConstant: 180),
            button.widthAnchor.constraint(equalToConstant: 220), button.heightAnchor.constraint(equalToConstant: 56),
        ])
    }

    @objc private func go() { proceed() }

    func proceed() {
        guard !went else { return }
        went = true
        onGo()
    }
}
