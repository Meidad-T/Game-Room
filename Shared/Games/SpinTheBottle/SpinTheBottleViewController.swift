import UIKit

/// Root of Spin the Bottle: holds the model (saved after every change), the shared top bar and one screen at a
/// time (intro -> setup -> play). Sheets and alerts (Players, rename) are presented from here.
final class SpinTheBottleViewController: UIViewController {
    enum Screen: Equatable { case intro, setup, play }

    private let context: PartyContext
    private(set) var model: SpinTheBottleModel
    private var rng: SeededRandom
    private let background = RoomBackgroundView()
    private var topBar = SpinTheBottleTopBar()
    private(set) var screen: Screen = .intro
    private var screenView: UIView?
    private(set) weak var setup: SpinTheBottleSetupView?
    private(set) weak var play: SpinTheBottlePlayView?
    private var observers: [NSObjectProtocol] = []
    /// A game from earlier (players added) was loaded: the intro offers "Continue".
    private(set) var hasSavedGame: Bool
    private var avatarCache: (key: String, image: UIImage?)?
    #if DEBUG
    private var demoStarted = false
    #endif

    init(context: PartyContext) {
        self.context = context
        let saved = SpinTheBottleSave.load()
        model = saved ?? SpinTheBottleModel()
        hasSavedGame = !(saved?.players.isEmpty ?? true)
        rng = SeededRandom(raw: UInt64.random(in: 0...UInt64.max))
        super.init(nibName: nil, bundle: nil)
        #if DEBUG
        if let seed = UserDefaults.standard.string(forKey: "spinSeed").flatMap(UInt64.init) { rng = SeededRandom(raw: seed) }
        #endif
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.P.skyTop
        background.frame = view.bounds
        background.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(background)
        installTopBar()
        let nc = NotificationCenter.default
        // Messages may suspend us without removing the screen (lock, app switch): keep the save fresh.
        for name in [Notification.Name.NSExtensionHostWillResignActive, UIApplication.willResignActiveNotification] {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.save() })
        }
        observers.append(nc.addObserver(forName: Theme.didChange, object: nil, queue: .main) { [weak self] _ in
            self?.themeChanged()
        })
        show(.intro, animated: false)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        #if DEBUG
        if !demoStarted {
            demoStarted = true
            runDemoIfAsked()
        }
        #endif
    }

    /// Removed by the container (Messages collapsed, Lab picker): save and drop anything floating on top.
    override func willMove(toParent parent: UIViewController?) {
        super.willMove(toParent: parent)
        guard parent == nil else { return }
        GameSound.stopMusic(fade: 0.4, owner: self)
        save()
        view.endEditing(true)
        presentedViewController?.dismiss(animated: false)
    }

    private func installTopBar() {
        topBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(topBar)
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            topBar.heightAnchor.constraint(equalToConstant: SpinTheBottleTopBar.height),
        ])
        topBar.close.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
    }

    // MARK: Screens

    func show(_ s: Screen, animated: Bool = true) {
        view.endEditing(true)
        let old = screenView
        let new: UIView
        switch s {
        case .intro:
            new = SpinTheBottleIntroView(game: self)
            topBar.configure(title: nil, accessory: nil)
        case .setup:
            let v = SpinTheBottleSetupView(game: self)
            setup = v
            new = v
            topBar.configure(title: nil, accessory: nil)
        case .play:
            let v = SpinTheBottlePlayView(game: self)
            play = v
            new = v
            topBar.configure(title: nil, accessory: v.playersButton)
        }
        screen = s
        screenView = new
        new.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(new, belowSubview: topBar)
        NSLayoutConstraint.activate([
            new.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            new.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            new.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            new.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        view.layoutIfNeeded()
        if animated, let old {
            old.isUserInteractionEnabled = false
            UIMotion.exit(old) { old.removeFromSuperview() }
            UIMotion.enter(new, rise: 12)
        } else {
            old?.removeFromSuperview()
        }
        if s == .play { play?.didAppear() }
        updateMusic()
        UIAccessibility.post(notification: .screenChanged, argument: new)
    }

    /// The "party" track: upbeat while players gather (intro, setup), a soft bed at the table (truths and dares are
    /// read out loud). Stopped when the game is closed (here and by the containers).
    private func updateMusic() {
        GameSound.startMusic(.party, intensity: screen == .play ? 0.22 : 0.6, owner: self)
    }

    /// The look changed (Lab sun/moon): rebuild the chrome and the current screen in the new palette.
    private func themeChanged() {
        view.backgroundColor = Theme.P.skyTop
        topBar.removeFromSuperview()
        topBar = SpinTheBottleTopBar()
        installTopBar()
        show(screen, animated: false)
    }

    @objc private func closeTapped() {
        Haptics.impact(.light)
        GameSound.play(.tap)
        save()
        view.endEditing(true)
        context.close()
    }

    // MARK: Model

    /// Changes the model and saves it.
    @discardableResult
    func update<T>(_ change: (inout SpinTheBottleModel) -> T) -> T {
        let r = change(&model)
        save()
        return r
    }

    /// Changes the model with the game's random stream (targets, landing angles, draws) and saves it.
    @discardableResult
    func updateWithRandom<T>(_ change: (inout SpinTheBottleModel, inout SeededRandom) -> T) -> T {
        let r = change(&model, &rng)
        save()
        return r
    }

    private func save() {
        if model.players.isEmpty, !model.started { SpinTheBottleSave.clear() } else { SpinTheBottleSave.save(model) }
    }

    /// The phone owner's Game Room name: prefilled on the first card.
    var ownerName: String? {
        let n = SpinTheBottleModel.clean(ProfileStore.shared.displayName ?? "", max: SpinTheBottleModel.maxNameLength)
        return n.isEmpty ? nil : n
    }

    /// The owner's avatar on their own seat (matched by name); everyone else gets their initial.
    func avatar(for p: SpinTheBottlePlayer) -> UIImage? {
        guard let me = ownerName, me.lowercased() == p.name.lowercased(), let parts = ProfileStore.shared.avatar else { return nil }
        let key = ProfileStore.shared.wireProfile
        if let c = avatarCache, c.key == key { return c.image }
        let img = AvatarRenderer.image(parts, diameter: 56)
        avatarCache = (key, img)
        return img
    }

    /// "Dana, Sam +3" for the intro's Continue button.
    var savedPlayersSummary: String {
        let names = model.players.prefix(2).map(\.name).joined(separator: ", ")
        let more = model.players.count - 2
        return more > 0 ? "\(names) +\(more)" : names
    }

    // MARK: Flow

    /// Intro "Start" (no saved game) or "New Game": an empty table, straight to the first card.
    func startNewGame() {
        model = SpinTheBottleModel()
        hasSavedGame = false
        SpinTheBottleSave.clear()
        show(.setup)
        focusFirstCardSoon()
    }

    /// Intro "Continue": back to the table, or to the card being written.
    func continueSavedGame() {
        if model.started, model.canPlay {
            show(.play)
        } else {
            show(.setup)
            focusFirstCardSoon()
        }
    }

    func beginPlay() {
        update { m in
            m.started = true
            m.setupCursor = m.players.count
            if m.spinner.flatMap(m.index(of:)) == nil { m.spinner = m.players.first?.id }
        }
        hasSavedGame = true
        show(.play)
    }

    /// Out of cards -> Play Again: same people and seats, everyone writes a fresh truth and dare.
    func playAgain() {
        update { $0.playAgainSamePlayers() }
        show(.setup)
        focusFirstCardSoon()
    }

    /// Players sheet "Add Player": the same entry card, then "Back to Game".
    func addPlayerFromSheet() {
        update { $0.setupCursor = $0.players.count }
        show(.setup, animated: false)
        focusFirstCardSoon()
    }

    /// The Players sheet changed seats, names or the deck.
    func playersChanged() {
        play?.playersChanged()
    }

    private func focusFirstCardSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, self.screen == .setup, self.presentedViewController == nil,
                  self.setup?.entry.nameField.text?.isEmpty ?? false else { return }
            self.setup?.focusName()
        }
    }

    // MARK: Sheets and alerts

    /// Presents from the top-most controller (an alert over the Players sheet) in the current look.
    func presentThemed(_ vc: UIViewController) {
        vc.overrideUserInterfaceStyle = Theme.isDay ? .light : .dark
        var top: UIViewController = self
        while let p = top.presentedViewController, !p.isBeingDismissed { top = p }
        top.present(vc, animated: true)
    }

    /// A small name alert. `validate` returns a problem to show (the alert comes back with it) or nil when saved.
    func askName(title: String, current: String?, message: String? = nil, _ validate: @escaping (String) -> String?) {
        let a = UIAlertController(title: title, message: message, preferredStyle: .alert)
        a.addTextField { f in
            f.text = current
            f.placeholder = "Name"
            f.autocapitalizationType = .words
            f.autocorrectionType = .no
            f.spellCheckingType = .no
            f.clearButtonMode = .whileEditing
            f.returnKeyType = .done
        }
        a.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        let save = UIAlertAction(title: "Save", style: .default) { [weak self, weak a] _ in
            let text = a?.textFields?.first?.text ?? ""
            guard let problem = validate(text) else { return }
            Haptics.notify(.warning)
            DispatchQueue.main.async { self?.askName(title: title, current: text, message: problem, validate) }
        }
        a.addAction(save)
        a.preferredAction = save
        presentThemed(a)
    }

    func presentPlayers() {
        guard presentedViewController == nil else { return }
        let nav = UINavigationController(rootViewController: SpinTheBottlePlayersViewController(game: self))
        nav.modalPresentationStyle = .pageSheet
        if let sheet = nav.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = 28
        }
        presentThemed(nav)
    }

    /// Players sheet "New Game" (after confirming): forget everyone and start at the first card.
    func newGameFromSheet() {
        dismiss(animated: true)
        startNewGame()
    }
}

// MARK: - DEBUG Lab flags

#if DEBUG
extension SpinTheBottleViewController {
    private static let demoNames = ["Dana", "Sam", "Alex", "Noa", "Maya", "Leo", "Ivy", "Omar", "Zoe", "Ben", "Tal", "Kai"]

    /// `-spinDemo intro|setup|play|spin|reveal|truth|dare|players|deckEnd|auto`, `-spinPlayers N` (2...12),
    /// `-spinFreeze 0..1` (stop a spin at that fraction), `-spinSeed N`. Documented in NOTES.md.
    fileprivate func runDemoIfAsked() {
        let d = UserDefaults.standard
        guard let demo = d.string(forKey: "spinDemo") else { return }
        let asked = d.integer(forKey: "spinPlayers")
        let n = max(SpinTheBottleModel.minPlayers, min(SpinTheBottleModel.maxPlayers, asked == 0 ? 5 : asked))
        let freeze = d.object(forKey: "spinFreeze") == nil ? nil : max(0, min(1, d.double(forKey: "spinFreeze")))
        if demo == "intro" {
            if asked > 0 { seedDemo(players: n, started: true) } else { update { $0 = SpinTheBottleModel() }; hasSavedGame = false }
            show(.intro, animated: false)
            return
        }
        if demo == "setup" {
            seedDemo(players: asked == 0 ? 2 : n, started: false)
            show(.setup, animated: false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.setup?.focusName() }
            return
        }
        seedDemo(players: n, started: true)
        if demo == "deckEnd" { update { m in m.used = Set(m.cards.map(\.id)) } }
        show(.play, animated: false)
        guard let play else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self, weak play] in
            guard let self, let play else { return }
            switch demo {
            case "spin": play.demoSpin(freeze: freeze ?? 0.35)
            case "play": break   // idle table, hint showing
            case "reveal": play.demoLand()
            case "truth", "dare", "deckEnd":
                play.demoLand()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    let i = self.model.spinnerIndex
                    let kind: SpinTheBottleKind = demo == "truth" ? .truth : .dare
                    if demo == "deckEnd" { play.showOutOfCards(i, kind) } else { play.showCard(i, kind) }
                }
            case "players": self.presentPlayers()
            case "auto": play.demoAutoStep()
            default: break
            }
        }
    }

    /// `n` demo players with their own truths and dares (borrowed from the starter deck).
    private func seedDemo(players n: Int, started: Bool) {
        var m = SpinTheBottleModel()
        let truths = SpinTheBottleDeck.cards(.truth), dares = SpinTheBottleDeck.cards(.dare)
        for i in 0..<n {
            m.addPlayer(name: Self.demoNames[i], truth: truths[(i * 7) % truths.count].text, dare: dares[(i * 5) % dares.count].text)
        }
        m.setupCursor = m.players.count
        m.started = started
        if started {
            m.spins = 3
            m.spinner = m.players[min(1, n - 1)].id
            m.players[0].timesChosen = 1
        }
        update { $0 = m }
        hasSavedGame = true
    }
}
#endif
