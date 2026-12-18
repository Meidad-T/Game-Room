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
///   -uiBubbles YES      show a gallery of every game's message bubble (mid-game + final) for review
///   -uiLiveBubbles YES  live-bubble gallery (every state on dark/light chat backdrops; see LabLiveBubbles.swift)
///   -uiPass YES         show the "pass the phone" screen with a sample bubble
///   -uiDrawer YES       preview the iMessage drawer (compact view) as a bottom sheet
///   -labReplay YES      separate match store per player (like two phones): every hand-over replays the turn
///   -uiHoldTurn / -uiHoldResult / -uiHoldBanner / -uiWarn YES   keep the Send card / result card / replay banner
///                       / warning badge on screen for review (DEBUG host flags)
///   -labFrame WxH       host screens in a centered WxH rect (e.g. 375x667 = iPhone SE) — DEBUG
///   -labTopInset N      extra top safe-area inset (the Messages header in the expanded view) — DEBUG
///   -themeMode daylight force a look for this launch (dusk | daylight) — DEBUG; the sun/moon toggle persists it
///   -uiAvatar YES       open the avatar builder sheet at launch (`-uiAvatarTab hair` picks the tab: body | shirt |
///                       eyes | mouth | hair | facialHair | background)
///   -avatarCode <code>  set my avatar for this launch (e.g. v1.bg5.b3.s8.e3.m2.h30.f2), `-avatarName Dana` my name — DEBUG
///   -labAvatar2 YES     Player 2 sends a different (fixed random) avatar, so two-phone replays show two avatars
///   -labSeats N         LIVE games (docs/specs/LIVE_PLAY.md): start with N seats at once (no lobby). Alone = pass & play
///                       on this phone (the phone is passed whenever another seat must act); with -labLive bots = vs bots
///   -labLobby N         LIVE games: open the lobby; N simulated friends (bots) join one by one, then play vs bots
///                       (tap Start; -auto YES starts once all joined and plays your seat too)
///   -labLive bots       LIVE games: every other seat is a bot "device" (own store, ~0.3–0.7 s network delay, 0.8–1.8 s
///                       thinking) so the live UI can be watched; -labIdle K makes bot K (1 = first bot) never act
///                       (watch timer rings, claims, "ran out of time", removal after 3 timeouts)
///   -labSendFails YES   LIVE games: every auto-send "fails" (Messages staged it): the lobby / game show "Tap Send"
///   -uiLiveDiagnostics YES  LIVE games: open the hidden delivery diagnostics panel (normally: triple-tap the top) — DEBUG
///   -uiRivalry YES      records preview — DEBUG. With -uiDrawer: the drawer header with a 1:1 record + face
///                       (`group` = a group chat, `new` = known friend, no games yet, `long` = a long name). With
///                       -game: Player 1 starts with a 5–3-ish history vs Player 2 (result card eyebrow, pre-filled seat)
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
    var uiBubbles: Bool { d.bool(forKey: "uiBubbles") }
    var uiLiveBubbles: Bool { d.bool(forKey: "uiLiveBubbles") }
    var uiPass: Bool { d.bool(forKey: "uiPass") }
    var uiDrawer: Bool { d.bool(forKey: "uiDrawer") }
    var labReplay: Bool { d.bool(forKey: "labReplay") }
    var uiAvatar: Bool { d.bool(forKey: "uiAvatar") }
    var uiAvatarTab: AvatarParts.Part? { d.string(forKey: "uiAvatarTab").flatMap(AvatarParts.Part.init(rawValue:)) }
    var labAvatar2: Bool { d.bool(forKey: "labAvatar2") }
    var uiRivalry: String? { d.string(forKey: "uiRivalry") }
    var labSeats: Int? { d.object(forKey: "labSeats") == nil ? nil : d.integer(forKey: "labSeats") }
    var labLobby: Int? { d.object(forKey: "labLobby") == nil ? nil : d.integer(forKey: "labLobby") }
    var labLiveBots: Bool { d.string(forKey: "labLive")?.lowercased() == "bots" || labLobby != nil }
    var labIdle: Int? { d.object(forKey: "labIdle") == nil ? nil : d.integer(forKey: "labIdle") }
    var labSendFails: Bool { d.bool(forKey: "labSendFails") }
}

final class LabRootViewController: UIViewController, MatchTransport {
    let flags = LabFlags()
    var players = ["lab-player-1", "lab-player-2"]
    var current = 0
    private(set) var host: UIViewController?
    private var handedOver = 0
    let sharedStore = MatchStore(defaults: .standard, prefix: "lab.")
    /// LIVE games against bot devices (`-labLobby N`, `-labLive bots`).
    var liveNet: LabLiveNetwork?
    /// `-labSeats N` pass & play of a live game: every lab player gets their own (fixed random) face + name.
    var livePassAndPlay = false
    /// `-labReplay YES`: one store per player, like two phones — each hand-over replays the friend's turn.
    private let playerStores = [MatchStore(defaults: .standard, prefix: "lab.p1."), MatchStore(defaults: .standard, prefix: "lab.p2.")]
    var store: MatchStore { flags.labReplay && current < 2 ? playerStores[current] : sharedStore }
    private let homeEyebrow = UILabel()
    private let homeTitle = UILabel()
    private let homeSub = UILabel()
    private var themeObserver: NSObjectProtocol?
    private var openedAvatarOnce = false

    /// Home header colors for the current look (the picker and background re-render themselves).
    private func applyHomeColors() {
        homeEyebrow.attributedText = Theme.label("Developer Lab", size: 11,
                                                 color: Theme.pick(Theme.Dusk.glow.withAlphaComponent(0.85), Theme.Day.ink.withAlphaComponent(0.45)))
        homeTitle.textColor = Theme.P.text
        homeSub.textColor = Theme.pick(UIColor(white: 1, alpha: 0.6), Theme.Day.ink.withAlphaComponent(0.6))
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let bg = RoomBackgroundView(frame: view.bounds)
        bg.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(bg)

        let eyebrow = homeEyebrow, title = homeTitle, sub = homeSub
        title.text = "Game Room"
        title.font = Theme.pro(34, .bold)
        sub.text = "Pass & play on one phone — same engine as iMessage."
        sub.font = Theme.pro(15, .regular)
        sub.numberOfLines = 2
        applyHomeColors()
        themeObserver = NotificationCenter.default.addObserver(forName: Theme.didChange, object: nil, queue: .main) { [weak self] _ in
            self?.applyHomeColors()
        }
        let toggle = ThemeToggle()
        let avatar = AvatarButton(side: 44)
        avatar.addTarget(self, action: #selector(openAvatarBuilder), for: .touchUpInside)
        let picker = GamePickerView(games: GameCatalog.all)
        picker.onPick = { [weak self] g in self?.startNewMatch(gameID: g.id) }
        for v in [eyebrow, title, sub, picker, toggle, avatar] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        NSLayoutConstraint.activate([
            toggle.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            toggle.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            avatar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 18),
            avatar.centerYAnchor.constraint(equalTo: title.centerYAnchor, constant: -7),
            avatar.widthAnchor.constraint(equalToConstant: 44),
            avatar.heightAnchor.constraint(equalToConstant: 44),
            eyebrow.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 18),
            eyebrow.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            title.topAnchor.constraint(equalTo: eyebrow.bottomAnchor, constant: 2),
            title.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 12),
            title.trailingAnchor.constraint(lessThanOrEqualTo: toggle.leadingAnchor, constant: -10),
            sub.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 4),
            sub.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            sub.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -20),
            picker.topAnchor.constraint(equalTo: sub.bottomAnchor, constant: 12),
            picker.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            picker.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            picker.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        if !GameCatalog.problems.isEmpty { print("GAMEROOM-CATALOG-PROBLEMS:", GameCatalog.problems) }
        print("GAMEROOM-CATALOG:", GameCatalog.all.map(\.id))
        if flags.selfTest {
            DispatchQueue.global().async {
                for g in GameCatalog.matchGames { print("GAMEROOM-SELFTEST:", g.selfTest()) }
            }
        }
    }

    @objc private func openAvatarBuilder() {
        guard presentedViewController == nil else { return }
        present(AvatarBuilderViewController.sheet(initialTab: flags.uiAvatarTab ?? .body), animated: true)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if flags.uiAvatar, host == nil, !openedAvatarOnce {
            openedAvatarOnce = true
            openAvatarBuilder()
            return
        }
        if flags.uiBubbles, host == nil {
            present(LabBubbleGallery())
            return
        }
        if flags.uiDrawer, host == nil {
            present(LabDrawerPreview())
            return
        }
        if flags.uiLiveBubbles, host == nil {
            present(LabLiveBubbleGallery())
            return
        }
        if flags.uiPass, host == nil, let g = GameCatalog.game(id: flags.game ?? "four-in-a-row"), g.kind == .match {
            let bubble = BubbleRenderer.alternate(descriptor: g.descriptor, finished: false, senderName: "Player 1",
                                                  iconDrawer: { g.drawIcon(in: $0, rect: $1) })
            present(PassScreen(text: "Pass to Player 2", image: bubble.image) {})
            return
        }
        if let id = flags.game, host == nil, handedOver == 0 {
            sharedStore.reset()
            playerStores.forEach { $0.reset() }
            seedRivalryDemoIfNeeded(game: id)
            startNewMatch(gameID: id)
        }
    }

    var hostOptions: HostOptions {
        var o = HostOptions()
        let autoOn = handedOver < flags.autoTurns
        if autoOn && (flags.autoAll || (flags.autoLocal && current == 0)) {
            o.autoplay = .localSeat
            o.autoSend = true
        }
        o.autoDelay = flags.delay
        return o
    }

    func present(_ vc: UIViewController) {
        if let h = host { h.willMove(toParent: nil); h.view.removeFromSuperview(); h.removeFromParent(); GameSound.stopMusic(fade: 0.4) }
        addChild(vc)
        vc.view.frame = view.bounds
        vc.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        #if DEBUG
        applyDebugFrame(vc)
        #endif
        view.addSubview(vc.view)
        vc.didMove(toParent: self)
        host = vc
    }

    #if DEBUG
    /// `-labFrame 375x667` hosts the screen in a centered rect of that size (hairline outline) to check small
    /// phones; `-labTopInset 70` adds a top safe-area inset, like the Messages header in the expanded view.
    private func applyDebugFrame(_ vc: UIViewController) {
        let d = UserDefaults.standard
        let top = CGFloat(d.double(forKey: "labTopInset"))
        if top > 0 { vc.additionalSafeAreaInsets.top = top }
        guard let spec = d.string(forKey: "labFrame") else { return }
        let parts = spec.lowercased().split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2, parts[0] > 100, parts[1] > 100 else { return }
        let size = CGSize(width: min(parts[0], view.bounds.width), height: min(parts[1], view.bounds.height))
        vc.view.frame = CGRect(x: (view.bounds.width - size.width) / 2, y: (view.bounds.height - size.height) / 2,
                               width: size.width, height: size.height)
        vc.view.autoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin, .flexibleTopMargin, .flexibleBottomMargin]
        vc.view.clipsToBounds = true
        vc.view.layer.borderWidth = 1
        vc.view.layer.borderColor = UIColor(white: 1, alpha: 0.35).cgColor
    }
    #endif

    // MARK: MatchTransport

    var localPlayerID: String { players[current] }
    var conversationKey: String { "lab" }
    /// A 1:1 chat: each player's only "remote" is the other one. Only Player 1's point of view is recorded (both
    /// players share this device), into the Lab stores' own books (`lab.rec.`, `lab.p1.rec.`).
    var remotePlayerIDs: [String] {
        if let net = liveNet { return net.botIDs }
        if players.count > 2 { return players.filter { $0 != localPlayerID } }
        return ["lab-remote-\(2 - current)"]
    }
    var openedMessageSenderID: String? { liveNet == nil && players.count == 2 ? "lab-remote-\(2 - current)" : nil }
    var countsRecords: Bool { current == 0 }
    var sendTitle: String { "Pass to Player \(2 - current)" }

    func displayName(seat: Seat, playerID: String, isLocal: Bool) -> String { "Player \(seat + 1)" }

    /// Both Lab players share this device's profile; `-labAvatar2 YES` gives Player 2 its own (fixed random) avatar.
    var localProfileCode: String {
        if livePassAndPlay, current > 0 { return LabLiveNetwork.profile(index: current, name: "Player \(current + 1)") }
        if current == 1, flags.labAvatar2 {
            // Display-only, so a stdlib generator over SeededRandom is fine here (never do this in game rules).
            struct Fixed: RandomNumberGenerator { var r = SeededRandom(raw: 0x2A7A_7A12); mutating func next() -> UInt64 { r.next() } }
            var g = Fixed()
            return PlayerProfile(avatar: AvatarParts.random(using: &g), name: nil).wire
        }
        return ProfileStore.shared.wireProfile
    }

    func deliver(_ turn: OutgoingTurn) {
        handedOver += 1
        store.confirmSent(turn.url)
        print("GAMEROOM-TURN: game=\(turn.gameID) moves=\(turn.moveCount) finished=\(turn.isFinished) urlLength=\(turn.url.absoluteString.count)")
        for a in turn.attachments {   // the Lab has no chat: attachments are only logged
            let bytes = (try? FileManager.default.attributesOfItem(atPath: a.fileURL.path)[.size] as? Int) ?? -1
            print("GAMEROOM-ATTACH: game=\(turn.gameID) file=\(a.filename) bytes=\(bytes)")
        }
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

    /// LIVE games: bots get the packet (`-labLive bots` / `-labLobby N`); in pass & play the phone is passed only when
    /// another seat must act now (multi-move turns stay with the same player).
    func deliverNow(_ turn: OutgoingTurn, completion: @escaping (Bool) -> Void) {
        guard let game = GameCatalog.game(id: turn.gameID), game.isLive else { deliver(turn); completion(true); return }
        LiveDiagnostics.shared.note("send \(LiveDiagnostics.describe(turn.url)) \(flags.labSendFails ? "FAILED → staged (lab)" : "ok")")
        completion(!flags.labSendFails)
        store.confirmSent(turn.url)
        print("GAMEROOM-LIVE: game=\(turn.gameID) moves=\(turn.moveCount) lobby=\(turn.isLobby) finished=\(turn.isFinished) urlLength=\(turn.url.absoluteString.count)")
        if let net = liveNet { net.hostSent(turn.url); return }
        guard let next = turn.activePlayerID, next != localPlayerID, let seat = players.firstIndex(of: next) else { return }
        handedOver += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            guard let self else { return }
            self.current = seat
            let pass = PassScreen(text: "Pass to Player \(seat + 1)", image: turn.bubble.image) { [weak self] in
                guard let self else { return }
                self.present(game.makeHost(.open(turn.url), transport: self, store: self.store, options: self.hostOptions))
            }
            self.present(pass)
            if self.flags.autoAll { DispatchQueue.main.asyncAfter(deadline: .now() + max(0.3, self.flags.delay)) { pass.proceed() } }
        }
    }

    func closeGame() {
        if let h = host { h.willMove(toParent: nil); h.view.removeFromSuperview(); h.removeFromParent(); GameSound.stopMusic(fade: 0.4) }
        host = nil
    }

    /// `-uiRivalry YES` with `-game`: Player 1 starts with a history vs Player 2 (and knows Player 2's face).
    private func seedRivalryDemoIfNeeded(game: String) {
        #if DEBUG
        guard flags.uiRivalry != nil else { return }
        let saved = current
        current = 1
        let p2 = localProfileCode
        current = saved
        RecordDemo.seedLab(store.records, game: game, player2Profile: p2)   // Player 1's store (current == 0)
        #endif
    }

    func startNewMatch(gameID: String) {
        guard let game = GameCatalog.game(id: gameID) else { return }
        if game.isLocalOnly { present(game.makePartyScreen(PartyContext(close: { [weak self] in self?.closeGame() }))); return }
        current = 0
        livePassAndPlay = false
        if game.isLive { startLive(game); return }
        liveNet?.stop()
        liveNet = nil
        players = ["lab-player-1", "lab-player-2"]
        present(game.makeHost(.new(seed: flags.seed), transport: self, store: store, options: hostOptions))
    }
}

/// "Pass the phone" interstitial between turns.
private final class PassScreen: UIViewController {
    private let text: String
    private let image: UIImage?
    private let onGo: () -> Void
    private var went = false
    private let stack = UIStackView()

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

        let card = UIView()
        card.layer.shadowColor = UIColor.black.cgColor
        card.layer.shadowOpacity = Theme.pick(0.35, 0.12)
        card.layer.shadowRadius = 22
        card.layer.shadowOffset = CGSize(width: 0, height: 12)
        let bubble = UIImageView(image: image)
        bubble.layer.cornerRadius = 22
        bubble.layer.cornerCurve = .continuous
        bubble.layer.masksToBounds = true
        bubble.layer.borderWidth = 0.75
        bubble.layer.borderColor = Theme.pick(UIColor(white: 1, alpha: 0.14), UIColor(white: 0, alpha: 0.06)).cgColor
        bubble.contentMode = .scaleAspectFill
        bubble.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(bubble)

        let eyebrow = UILabel()
        eyebrow.attributedText = Theme.label("Turn sent", size: 11, color: Theme.pick(UIColor(white: 1, alpha: 0.55), Theme.P.textFaint))
        let label = UILabel()
        label.text = text
        label.font = Theme.pro(28, .bold)
        label.textColor = Theme.P.text
        let sub = UILabel()
        sub.text = "Hand the phone over — no peeking."
        sub.font = Theme.pro(15, .regular)
        sub.textColor = Theme.pick(UIColor(white: 1, alpha: 0.6), Theme.Day.ink.withAlphaComponent(0.6))
        let button = PillButton(title: "I'm Ready")
        button.addTarget(self, action: #selector(go), for: .touchUpInside)

        for v in [card, eyebrow, label, sub, button] as [UIView] { stack.addArrangedSubview(v) }
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 8
        stack.setCustomSpacing(36, after: card)
        stack.setCustomSpacing(36, after: sub)
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -10),
            card.widthAnchor.constraint(equalToConstant: 300), card.heightAnchor.constraint(equalToConstant: 200),
            bubble.topAnchor.constraint(equalTo: card.topAnchor), bubble.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            bubble.leadingAnchor.constraint(equalTo: card.leadingAnchor), bubble.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            button.widthAnchor.constraint(equalToConstant: 240), button.heightAnchor.constraint(equalToConstant: 54),
        ])
        card.layer.shadowPath = UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: 300, height: 200), cornerRadius: 22).cgPath
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        for (i, v) in stack.arrangedSubviews.enumerated() { UIMotion.enter(v, rise: 12, delay: 0.04 * Double(i)) }
    }

    @objc private func go() { proceed() }

    func proceed() {
        guard !went else { return }
        went = true
        onGo()
    }
}

/// DEBUG review screen (`-uiBubbles YES`): every game's bubble, mid-game and final, as friends see them.
private final class LabBubbleGallery: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let bg = RoomBackgroundView(frame: view.bounds)
        bg.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(bg)
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 14
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -20),
            stack.centerXAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerXAnchor),
        ])
        for g in GameCatalog.matchGames {
            let row = UIStackView()
            row.spacing = 12
            stack.addArrangedSubview(row)
            for finished in [false, true] {
                // The spoiler-free template every viewer sees (each phone's live bubble: `-uiLiveBubbles YES`).
                let c = BubbleRenderer.alternate(descriptor: g.descriptor, finished: finished, senderName: "Dana",
                                                 iconDrawer: { g.drawIcon(in: $0, rect: $1) })
                let iv = UIImageView(image: c.image)
                iv.layer.cornerRadius = 18
                iv.layer.cornerCurve = .continuous
                iv.layer.masksToBounds = true
                iv.translatesAutoresizingMaskIntoConstraints = false
                iv.widthAnchor.constraint(equalToConstant: 174).isActive = true
                iv.heightAnchor.constraint(equalToConstant: 116).isActive = true
                row.addArrangedSubview(iv)
            }
        }
    }
}

/// DEBUG review screen (`-uiDrawer YES`): the Messages compact drawer at its real height, over a fake chat.
private final class LabDrawerPreview: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        let chat = UILabel()
        chat.text = "Messages"
        chat.font = Theme.pro(17, .semibold)
        chat.textColor = UIColor(white: 1, alpha: 0.4)
        view.backgroundColor = Theme.pick(UIColor.black, UIColor(white: 0.95, alpha: 1))
        let sheet = UIView()
        sheet.layer.cornerRadius = 12
        sheet.layer.cornerCurve = .continuous
        sheet.clipsToBounds = true
        let bg = RoomBackgroundView()
        let drawer = GameDrawerView(games: GameCatalog.visible)
        drawer.avatarButton.addTarget(self, action: #selector(openAvatar), for: .touchUpInside)
        #if DEBUG
        drawer.setRivalry(Self.demoRivalry(UserDefaults.standard.string(forKey: "uiRivalry")))
        #endif
        for v in [chat, sheet] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        for v in [bg, drawer] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; sheet.addSubview(v) }
        NSLayoutConstraint.activate([
            chat.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            chat.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 120),
            sheet.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            sheet.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            sheet.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            sheet.heightAnchor.constraint(equalToConstant: 336),
            bg.topAnchor.constraint(equalTo: sheet.topAnchor), bg.bottomAnchor.constraint(equalTo: sheet.bottomAnchor),
            bg.leadingAnchor.constraint(equalTo: sheet.leadingAnchor), bg.trailingAnchor.constraint(equalTo: sheet.trailingAnchor),
            drawer.topAnchor.constraint(equalTo: sheet.topAnchor), drawer.bottomAnchor.constraint(equalTo: sheet.bottomAnchor),
            drawer.leadingAnchor.constraint(equalTo: sheet.leadingAnchor), drawer.trailingAnchor.constraint(equalTo: sheet.trailingAnchor),
        ])
    }

    @objc private func openAvatar() { present(AvatarBuilderViewController.sheet(), animated: true) }

    #if DEBUG
    /// `-uiRivalry YES | group | new | long` — sample drawer headers from a demo record book.
    static func demoRivalry(_ kind: String?) -> DrawerRivalry? {
        guard let kind else { return nil }
        switch kind.lowercased() {
        case "group":
            return DrawerRivalry.make(book: RecordDemo.book(), chat: RecordDemo.groupChat, remotes: RecordDemo.groupRemotes)
        case "new":
            let book = RecordDemo.book()
            book.reset()
            book.notePlayers(players: ["demo-me", "demo-dana"], profiles: ["", RecordDemo.profile("Dana", seed: 0x2A7A_7A12)],
                             local: "demo-me", chat: RecordDemo.chat, remotes: [RecordDemo.remote], senderRemote: nil,
                             senderPlayer: nil, holdsSeat: true)
            return DrawerRivalry.make(book: book, chat: RecordDemo.chat, remotes: [RecordDemo.remote])
        case "long":
            return DrawerRivalry.make(book: RecordDemo.book(friendName: "Alexandria Montgomery"), chat: RecordDemo.chat,
                                      remotes: [RecordDemo.remote])
        default:
            return DrawerRivalry.make(book: RecordDemo.book(), chat: RecordDemo.chat, remotes: [RecordDemo.remote])
        }
    }
    #endif
}
