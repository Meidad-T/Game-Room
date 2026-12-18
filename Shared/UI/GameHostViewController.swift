import UIKit
import SpriteKit

/// The full-screen game screen, shared by every game: SpriteKit stage + HUD + replay banner + panels.
/// Owns the turn flow so games never deal with messages, sending, replays or results.
final class GameHostViewController<P: GamePlugin>: UIViewController, LiveReceiving, LiveSendHinting {
    typealias R = P.Rules

    /// Owner token of the Dusk scene override (games without a Daylight look). Cleared when this host goes away.
    var themeOverrideToken: NSObject?

    deinit {
        if let t = themeOverrideToken { Theme.clearSceneOverride(owner: ObjectIdentifier(t)) }
        GameSound.stopMusic(fade: 0.3, owner: stage)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        liveTimer?.invalidate()
        liveTimer = nil
        if let t = themeOverrideToken { Theme.clearSceneOverride(owner: ObjectIdentifier(t)) }
        // The game screen went away: its music fades out (a stage never has to remember to stop it).
        GameSound.stopMusic(fade: 0.4, owner: stage)
        QuickSettings.dismiss(in: view)
    }

    private let session: GameSession<R>
    private let transport: MatchTransport
    private let options: HostOptions
    private let skView = GameSKView()
    private let stage: GameStage<R>
    private let hud = ScoreHUDView()
    private let banner = ReplayBanner()
    private let panel = ActionPanel()
    private var panelVisible = false
    private var started = false
    private var busy = false
    private var skipping = false
    private var names: [String] = []
    private var delivered = false
    private var bannerTop: NSLayoutConstraint!
    // Live play (docs/specs/LIVE_PLAY.md): turn clock, claim preview, packets waiting for an animation to end.
    private var isLive: Bool { P.descriptor.live != nil }
    private var liveTimer: Timer?
    private var liveQueue: [URL] = []
    private var lastTurnKey = ""
    /// A due timeout claim shown on the stage (post-timeout state) but not committed until the local player acts.
    private var claimPreview: LiveChain<R>.Claim?
    /// An opening or live replay is running (its moves animate one by one, with gaps where `busy` is false).
    private var inReplay = false
    private let liveToastView = LiveToastView()
    private let sendChip = LiveToastView()
    /// "My avatar" button for stages without the score bar (`hidesHUD`): opens the quick settings.
    private var quickButton: QuickSettingsAvatarButton?

    init(launch: MatchLaunch, transport: MatchTransport, store: MatchStore, options: HostOptions) {
        self.transport = transport
        self.options = options
        self.session = GameSession<R>.make(launch, descriptor: P.descriptor, transport: transport, store: store)
        self.stage = P.makeStage()
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: View

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.P.skyTop
        skView.ignoresSiblingOrder = true
        skView.preferredFramesPerSecond = 120
        skView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(skView)
        // In-game drags keep their touch: Messages' resize pan only gets it if the stage allows (see GameSKView).
        skView.allowsForeignGesture = { [weak self] p in self?.stage.allowsMessagesResize(fromViewPoint: p) ?? true }

        hud.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hud)
        banner.translatesAutoresizingMaskIntoConstraints = false
        banner.alpha = 0
        banner.skip.addTarget(self, action: #selector(skipReplay), for: .touchUpInside)
        view.addSubview(banner)
        panel.translatesAutoresizingMaskIntoConstraints = false
        panel.isHidden = true
        view.addSubview(panel)

        bannerTop = banner.topAnchor.constraint(equalTo: hud.topAnchor, constant: hud.coveredHeight + 2)
        NSLayoutConstraint.activate([
            skView.topAnchor.constraint(equalTo: view.topAnchor),
            skView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            skView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            skView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hud.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            hud.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hud.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bannerTop,
            banner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            panel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            panel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            // Sit close to the home indicator (6 pt above the safe area) but never nearer than 14 pt to the edge.
            panel.bottomAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -6),
            panel.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor, constant: -14),
            { let c = panel.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -14); c.priority = .defaultLow; return c }(),
        ])

        let seatCount = isLive ? session.record.players.count : P.descriptor.seats
        names = (0..<seatCount).map { seat in
            let id = seat < session.record.players.count ? session.record.players[seat] : ""
            let isLocal = seat == session.localSeat
            // A friend's chosen Game Room name beats the generic label ("Friend"); we stay "You".
            if !isLocal, let name = PlayerProfile(wire: session.displayProfile(for: seat)).name { return name }
            if isLive, !isLocal { return "Player \(seat + 1)" }   // N seats: "Friend" alone wouldn't tell them apart
            return transport.displayName(seat: seat, playerID: id, isLocal: isLocal)
        }
        hud.configure(names: names, localSeat: session.localSeat,
                      avatars: (0..<seatCount).map { avatarImage(seat: $0, diameter: ScoreHUDView.avatarDiameter) })
        var modified = session.senderLooksModified
        #if DEBUG
        modified = modified || UserDefaults.standard.bool(forKey: "uiWarn")   // Lab review flag
        #endif
        hud.showWarning(modified ? "Friend's device looks modified" : nil)
        // `hidesHUD`: no score bar; the warning badge and replay banner move up to the top.
        hud.barHidden = stage.hidesHUD
        hud.isUserInteractionEnabled = !stage.hidesHUD

        stage.localSeat = session.localSeat
        stage.playerNames = names
        stage.hostViewController = self
        stage.avatarProvider = { [weak self] seat, diameter in self?.avatarImage(seat: seat, diameter: diameter) }
        stage.submitHandler = { [weak self] move in self?.localMove(move) }
        stage.attachHandler = { [weak self] a in self?.session.attach(a) }
        if isLive { setUpLiveChrome() }
        setUpQuickSettings()
        GameSound.prepare()
    }

    // MARK: Quick settings (tap my avatar: Music / Sound effects / Haptics)

    private func setUpQuickSettings() {
        hud.onLocalAvatarTap = { [weak self] in self?.toggleQuickSettings() }
        stage.quickSettingsHandler = { [weak self] rect in
            guard let self else { return }
            let r = CGRect(x: rect.minX, y: self.view.bounds.height - rect.maxY, width: rect.width, height: rect.height)
            QuickSettings.toggle(in: self.view, below: r)
        }
        guard stage.hidesHUD, stage.quickSettingsButton != .hidden, let me = session.localSeat, me < names.count else { return }
        let b = QuickSettingsAvatarButton(avatar: avatarImage(seat: me, diameter: QuickSettingsAvatarButton.size - 6),
                                          name: names[me], color: Theme.seatColor(me))
        b.addTarget(self, action: #selector(quickButtonTapped), for: .touchUpInside)
        view.addSubview(b)
        quickButton = b
    }

    private func toggleQuickSettings() {
        guard let f = hud.localCircleFrame else { return }
        QuickSettings.toggle(in: view, below: hud.convert(f, to: view))
    }

    @objc private func quickButtonTapped() {
        guard let b = quickButton else { return }
        QuickSettings.toggle(in: view, below: b.frame)
    }

    private func layoutQuickButton() {
        guard let b = quickButton else { return }
        let s = QuickSettingsAvatarButton.size, safe = view.safeAreaInsets
        let center: CGPoint
        switch stage.quickSettingsButton {
        case .topLeading, .hidden: center = CGPoint(x: safe.left + 14 + s / 2, y: safe.top + 6 + s / 2)
        case .topTrailing: center = CGPoint(x: view.bounds.width - safe.right - 14 - s / 2, y: safe.top + 6 + s / 2)
        case .at(let p): center = CGPoint(x: p.x, y: view.bounds.height - p.y)
        }
        b.bounds = CGRect(x: 0, y: 0, width: s, height: s)
        b.center = center
        view.bringSubviewToFront(b)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        bannerTop.constant = hud.coveredHeight + 2
        stage.insets = UIEdgeInsets(top: view.safeAreaInsets.top + (stage.hidesHUD ? 0 : hud.coveredHeight), left: 0,
                                    bottom: view.safeAreaInsets.bottom + 8, right: 0)
        // Tell the stage where the score bar is (scene coordinates, y up) and which middle part is free.
        let hudFrame = CGRect(x: 0, y: view.safeAreaInsets.top, width: view.bounds.width, height: hud.coveredHeight)
        stage.hudBand = CGRect(x: hudFrame.minX, y: view.bounds.height - hudFrame.maxY, width: hudFrame.width, height: hudFrame.height)
        let slot = hud.centerSlot
        stage.hudCenterSlot = slot.isEmpty ? .zero : CGRect(x: slot.minX, y: view.bounds.height - (view.safeAreaInsets.top + slot.maxY),
                                                              width: slot.width, height: slot.height)
        layoutQuickButton()
        if !started, skView.bounds.width > 10 {
            started = true
            stage.size = skView.bounds.size
            skView.presentScene(stage)
            begin()
        }
    }

    /// A seat's circular avatar (their Game Room profile), nil if they have none.
    private func avatarImage(seat: Seat, diameter: CGFloat) -> UIImage? {
        guard seat >= 0, seat < max(P.descriptor.seats, session.record.players.count), diameter > 0 else { return nil }
        return AvatarRenderer.image(code: session.displayProfile(for: seat), diameter: diameter)
    }

    // MARK: Flow

    private func begin() {
        let from = session.replayFrom
        showState(at: from)
        if session.problem == nil, from < session.states.count - 1 {
            let mover = session.record.moves[from].s
            banner.setText("\(names[mover])'s turn")
            banner.setAccent(Theme.seatColor(mover))
            showBanner()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.replay(index: from) }
        } else {
            session.noteWatchedAll()   // nothing to replay: this phone has seen every move
            settle()
        }
    }

    private func showState(at index: Int) {
        let state = session.states[index]
        stage.shownState = state
        if stage.isSetUp { stage.show(state) }
        hud.update(R.scoreboard(of: state), active: R.phase(of: state).activeSeat)
    }

    /// Animates move `index` (states[index] -> states[index + 1]) and continues.
    private func replay(index: Int) {
        inReplay = index < session.states.count - 1
        guard index < session.states.count - 1 else {
            stage.speed = 1
            hideBanner()
            session.noteWatchedAll()   // replay finished (or skipped): the bubble may show the result now
            settle()
            return
        }
        if skipping {
            showState(at: session.states.count - 1)
            replay(index: session.states.count - 1)
            return
        }
        let entry = session.record.moves[index]
        let before = session.states[index], after = session.states[index + 1]
        busy = true
        runAnimation(entry.m, seat: entry.s, before: before, after: after, isReplay: true) { [weak self] in
            guard let self else { return }
            self.busy = false
            self.hud.update(R.scoreboard(of: after), active: R.phase(of: after).activeSeat)
            DispatchQueue.main.asyncAfter(deadline: .now() + (self.skipping ? 0 : 0.25)) { self.replay(index: index + 1) }
        }
    }

    @objc private func skipReplay() {
        skipping = true
        stage.speed = 8
    }

    private func runAnimation(_ move: R.Move, seat: Seat, before: R.State, after: R.State, isReplay: Bool,
                              completion: @escaping () -> Void) {
        var done = false
        stage.shownState = after
        stage.animate(move, by: seat, from: before, to: after, isReplay: isReplay) {
            guard !done else { return }
            done = true
            completion()
        }
    }

    private func localMove(_ move: R.Move) {
        if isLive { liveLocalMove(move); return }
        guard !busy, session.isLocalTurn else { return }
        guard let result = session.submit(move) else { return }
        busy = true
        stage.setInputEnabled(false)
        hidePanel()
        runAnimation(move, seat: result.seat, before: result.before, after: result.after, isReplay: false) { [weak self] in
            guard let self else { return }
            self.busy = false
            self.hud.update(R.scoreboard(of: result.after), active: R.phase(of: result.after).activeSeat)
            self.settle()
        }
    }

    /// Decides what the screen should offer now.
    private func settle() {
        let phase = session.phase
        hud.update(R.scoreboard(of: session.current), active: phase.activeSeat)

        if let problem = session.problem {
            stage.setInputEnabled(false)
            switch problem {
            case .stale:
                showPanel("Older move", "There's a newer move in this game. Open the latest message in the chat.",
                          style: .normal, eyebrow: P.descriptor.name, primary: ("Close", close))
            case .error(let e):
                showPanel(e.isTamper ? "Move rejected" : "Can't open game", e.description,
                          style: e.isTamper ? .warning : .normal, eyebrow: e.isTamper ? "Couldn't verify" : P.descriptor.name,
                          primary: ("Close", close))
            case .unreadable(let why):
                showPanel("Can't open game", why, style: .normal, eyebrow: P.descriptor.name, primary: ("Close", close))
            }
            return
        }
        if isLive { liveSettle(); return }

        if case .finished(let result) = phase {
            stage.setInputEnabled(false)
            let (title, style) = resultTitle(result)
            let (score, items) = scoreLine()
            if session.hasUnsentMoves && !delivered {
                showPanel(title, score, style: style, eyebrow: resultEyebrow(), scores: items,
                          primary: (transport.sendTitle, deliver))
                autoSendIfNeeded()
            } else {
                showPanel(title, score, style: style, eyebrow: resultEyebrow(), scores: items, primary: ("Rematch", rematch),
                          secondary: ("Close", close))
            }
            celebrateIfWon(result)
            return
        }

        if session.isLocalTurn {
            hidePanel()
            stage.setInputEnabled(true)
            autoMoveIfNeeded()
            return
        }

        stage.setInputEnabled(false)
        GameSound.stopMusic(fade: 1, owner: stage)   // my turn is over: the stage's music fades with it
        if session.hasUnsentMoves && !delivered {
            let (score, items) = scoreLine()
            showPanel("Turn complete", score, style: .normal, eyebrow: P.descriptor.name, scores: items,
                      primary: (transport.sendTitle, deliver))
            autoSendIfNeeded()
        } else if session.localSeat == nil {
            showPanel("Spectating", "This match is between other players.", style: .normal, eyebrow: P.descriptor.name,
                      primary: ("Close", close))
        } else {
            let waitingFor = phase.activeSeat.map { names[$0] } ?? "your friend"
            showPanel("Waiting for \(waitingFor)", "You'll get a message when it's your turn.", style: .normal,
                      eyebrow: P.descriptor.name, primary: ("Close", close))
        }
    }

    private func resultTitle(_ result: MatchResult) -> (String, ActionPanel.Style) {
        switch result {
        case .draw: return ("It's a draw", .normal)
        case .win(let s):
            if s == session.localSeat { return ("You win!", .win) }
            if session.localSeat == nil { return ("\(names[s]) wins", .normal) }
            return ("\(names[s]) wins", .lose)
        }
    }

    /// Result card eyebrow: my record in this game against this opponent, this match included ("5–3 vs Dana"),
    /// in the same one-line slot (the card doesn't grow). Spectators / no opponent / not counted: "Match over".
    private func resultEyebrow() -> String {
        guard let line = session.recordLine(), line.opponentSeat < names.count else { return "Match over" }
        return "\(line.record.short) vs \(names[line.opponentSeat])"
    }

    /// Plain fallback (status) or per-seat score items for the card's seat-colored score line.
    private func scoreLine() -> (String?, [ActionPanel.ScoreItem]?) {
        let b = R.scoreboard(of: session.current)
        guard b.lines.count >= 2, b.lines.contains(where: { !$0.score.isEmpty }) else { return (b.status, nil) }
        let items = b.lines.enumerated().map { seat, line in
            ActionPanel.ScoreItem(name: seat < names.count ? names[seat] : "Player \(seat + 1)", score: line.score,
                                  color: Theme.seatColor(seat))
        }
        return (nil, items)
    }

    private func deliver() {
        guard !delivered, let turn = session.outgoingTurn(names: names, iconDrawer: { P.drawIcon(in: $0, rect: $1) }) else { return }
        delivered = true
        hidePanel()
        session.markDelivered()
        transport.deliver(turn)
    }

    private func rematch() { transport.startNewMatch(gameID: P.descriptor.id) }
    private func close() { transport.closeGame() }

    // MARK: Automation (Lab)

    private func autoMoveIfNeeded() {
        guard options.autoplay == .localSeat else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + options.autoDelay) { [weak self] in
            guard let self, !self.busy else { return }
            if self.isLive {
                if self.claimPreview?.endsMatch == true { self.claimFinish(); return }
                guard self.session.isLocalTurn || self.claimPreview != nil, let move = self.session.liveBotMove() else { return }
                self.localMove(move)
                return
            }
            guard self.session.isLocalTurn, let move = self.session.botMove() else { return }
            self.localMove(move)
        }
    }

    private func autoSendIfNeeded() {
        guard options.autoSend else { return }
        #if DEBUG
        // Lab review flags: keep the Send card on screen (`-uiHoldTurn YES`) or the final result (`-uiHoldResult YES`).
        let d = UserDefaults.standard
        if session.phase.isFinished ? d.bool(forKey: "uiHoldResult") : d.bool(forKey: "uiHoldTurn") { return }
        #endif
        DispatchQueue.main.asyncAfter(deadline: .now() + options.autoDelay + 0.6) { [weak self] in self?.deliver() }
    }

    // MARK: Panel

    private var celebrated = false

    /// Once per result: the stage's music fades; a win gets the gold burst + success haptic + the `.win` fanfare, a
    /// loss the gentle `.lose` (stages that play their own: `playsResultSounds = false`). Spectators hear nothing.
    private func celebrateIfWon(_ result: MatchResult) {
        guard !celebrated else { return }
        celebrated = true
        GameSound.stopMusic(fade: 1.2, owner: stage)
        guard let me = session.localSeat, case .win(let s) = result else { return }
        let won = s == me
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, self.panelVisible else { return }
            if won {
                self.panel.celebrate()
                Haptics.notify(.success)
            }
            if self.stage.playsResultSounds { GameSound.play(won ? .win : .lose) }
        }
    }

    private func showPanel(_ title: String, _ subtitle: String?, style: ActionPanel.Style, eyebrow: String? = nil,
                           scores: [ActionPanel.ScoreItem]? = nil,
                           primary: (String, () -> Void)?, secondary: (String, () -> Void)? = nil) {
        let update = {
            self.panel.configure(title: title, subtitle: subtitle, style: style, eyebrow: eyebrow, scores: scores,
                                 primary: primary, secondary: secondary)
            // The card's height depends on its new content: resolve it now (before animating), or the
            // buttons can end up hanging below a card sized for the previous content.
            self.panel.setNeedsLayout()
            self.view.setNeedsLayout()
            self.view.layoutIfNeeded()
        }
        guard !panelVisible else {
            // Already on screen: cross-fade the content instead of re-entering.
            UIView.transition(with: panel, duration: 0.22, options: [.transitionCrossDissolve, .allowUserInteraction],
                              animations: update)
            return
        }
        UIView.performWithoutAnimation(update)
        panelVisible = true
        panel.isHidden = false
        panel.layer.removeAllAnimations()
        // Spring fade + scale + small rise (DESIGN.md §5) — no sliding in from off-screen.
        panel.alpha = 0
        panel.transform = CGAffineTransform(translationX: 0, y: 14).scaledBy(x: 0.96, y: 0.96)
        UIMotion.spring(0.55, delay: 0.08, damping: 0.82, velocity: 0.3, {
            self.panel.alpha = 1
            self.panel.transform = .identity
        })
    }

    private func hidePanel() {
        guard panelVisible else { return }
        panelVisible = false
        UIMotion.exit(panel) {
            if !self.panelVisible { self.panel.isHidden = true; self.panel.transform = .identity }
        }
    }

    // MARK: Replay banner

    private func showBanner() {
        banner.startPulse()
        banner.alpha = 0
        banner.transform = CGAffineTransform(translationX: 0, y: -6).scaledBy(x: 0.94, y: 0.94)
        UIMotion.spring(0.5, damping: 0.8, {
            self.banner.alpha = 1
            self.banner.transform = .identity
        })
    }

    private func hideBanner() {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "uiHoldBanner") { return }   // Lab review flag
        #endif
        UIMotion.exit(banner)
    }

    // MARK: Live play (docs/specs/LIVE_PLAY.md)

    var liveMatchID: String? { session.record.matchID == "invalid" ? nil : session.record.matchID }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if isLive { startLiveTimer() }
        GameSoundEngine.shared.resume()   // on screen = in the foreground (in case a resign/active pair was missed)
        #if DEBUG
        // Lab review flags: `-uiMusic quiz` (any GameMusicTrack, `-uiMusicIntensity 0.8`) plays a track on any game;
        // `-uiQuickSettings YES` opens the quick settings row once the screen is up.
        if let name = UserDefaults.standard.string(forKey: "uiMusic"), let track = GameMusicTrack(rawValue: name) {
            let raw = UserDefaults.standard.double(forKey: "uiMusicIntensity"), i = raw > 0 ? raw : 0.7
            GameSound.startMusic(track, intensity: i, owner: stage)
        }
        if UserDefaults.standard.bool(forKey: "uiQuickSettings") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                guard let self, QuickSettings.overlay(in: self.view) == nil else { return }
                if let b = self.quickButton { QuickSettings.toggle(in: self.view, below: b.frame) } else { self.toggleQuickSettings() }
            }
        }
        #endif
    }

    private func startLiveTimer() {
        guard liveTimer == nil else { return }
        liveTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            MainActor.assumeIsolated { self.liveTick() }
        }
    }

    private func setUpLiveChrome() {
        for v in [liveToastView, sendChip] {
            v.translatesAutoresizingMaskIntoConstraints = false
            v.alpha = 0
            view.addSubview(v)
        }
        sendChip.setText("Tap Send to share your move", symbol: "arrow.up.circle.fill")
        NSLayoutConstraint.activate([
            liveToastView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10),
            liveToastView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            liveToastView.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 16),
            sendChip.topAnchor.constraint(equalTo: liveToastView.bottomAnchor, constant: 8),
            sendChip.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            sendChip.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 16),
        ])
        startLiveTimer()
    }

    /// Settle for live games: no Send card (every move already went out), the table stays visible.
    private func liveSettle() {
        let phase = session.phase
        pushLiveTurn()
        if case .finished(let result) = phase {
            stage.setInputEnabled(false)
            let (title, style) = resultTitle(result)
            let (score, items) = scoreLine()
            showPanel(title, score, style: style, eyebrow: resultEyebrow(), scores: items, primary: ("Rematch", rematch),
                      secondary: ("Close", close))
            celebrateIfWon(result)
            processLiveQueue()
            return
        }
        if session.localSeat == nil {
            stage.setInputEnabled(false)
            if !panelVisible {
                showPanel("This game started without you", "You can watch it live.", style: .normal,
                          eyebrow: P.descriptor.name, primary: ("Close", close))
            }
        } else if claimPreview?.endsMatch != true {
            hidePanel()
        }
        let canAct = session.isLocalTurn || (claimPreview != nil && claimPreview?.endsMatch == false)
        stage.setInputEnabled(canAct && !busy)
        if canAct || claimPreview?.endsMatch == true { autoMoveIfNeeded() }
        processLiveQueue()
        liveTick()
    }

    /// Every half second: the turn clock for the stage, and a due claim for the local seat.
    private func liveTick() {
        guard isLive, session.problem == nil, started, !inReplay else { return }
        pushLiveTurn()
        guard !busy, claimPreview == nil, session.localSeat != nil, !session.isLocalTurn, !session.phase.isFinished,
              let claim = session.canClaim() else { return }
        claimPreview = claim
        let who = Self.list(claim.skipped.map { names[$0] })
        let info = LiveClaimInfo(skipped: claim.skipped, endsMatch: claim.endsMatch)
        if claim.endsMatch {
            stage.liveClaim = info
            stage.liveClaimChanged(info)
            showPanel("\(who) ran out of time", "Claim the turn to finish the game.", style: .normal,
                      eyebrow: P.descriptor.name, primary: ("Continue", claimFinish))
            autoMoveIfNeeded()
            return
        }
        // Preview the timeouts on the stage (not committed): my first action sends [timeouts..., move].
        busy = true
        stage.setInputEnabled(false)
        var before = session.current
        let steps = claim.entries.enumerated().map { j, e -> (R.Move, Seat, R.State, R.State) in
            defer { before = claim.states[j] }
            return (e.m, e.s, before, claim.states[j])
        }
        animateSteps(steps, isReplay: true) { [weak self] in
            guard let self else { return }
            self.busy = false
            guard self.claimPreview != nil else { self.settle(); return }
            if let me = self.session.localSeat, let live = P.descriptor.live {
                let deadline = Date().addingTimeInterval(TimeInterval(live.turnSeconds))
                self.lastTurnKey = "claim"
                self.stage.liveTurnSeat = me
                self.stage.liveDeadline = deadline
                self.stage.liveTurnChanged(seat: me, deadline: deadline)
            }
            self.stage.liveClaim = info
            self.stage.liveClaimChanged(info)
            self.toast("\(who) ran out of time — your turn")
            self.liveSettle()
        }
    }

    private func pushLiveTurn() {
        guard claimPreview == nil || lastTurnKey != "claim" else { return }
        let t = session.liveTurn()
        let key = "\(t?.seat ?? -1)|\(t.map { Int($0.deadline.timeIntervalSince1970 * 1000) } ?? 0)"
        guard key != lastTurnKey else { return }
        lastTurnKey = key
        stage.liveTurnSeat = t?.seat
        stage.liveDeadline = t?.deadline
        stage.liveTurnChanged(seat: t?.seat, deadline: t?.deadline)
    }

    private func cancelClaimPreview() {
        guard claimPreview != nil else { return }
        claimPreview = nil
        lastTurnKey = ""
        stage.liveClaim = nil
        stage.liveClaimChanged(nil)
        hidePanel()
    }

    private func liveLocalMove(_ move: R.Move) {
        guard !busy, session.isLocalTurn || (claimPreview != nil && claimPreview?.endsMatch == false) else { return }
        let previewed = claimPreview != nil
        guard let result = session.submitLive(move) else { return }
        if previewed { cancelClaimPreview() }
        liveDeliver()
        busy = true
        stage.setInputEnabled(false)
        hidePanel()
        // A previewed claim is already on the stage: animate only my move.
        let steps = (previewed ? Array(result.steps.suffix(1)) : result.steps).map { ($0.move, $0.seat, $0.before, $0.after) }
        animateSteps(steps, isReplay: false) { [weak self] in
            guard let self else { return }
            self.busy = false
            self.settle()
        }
    }

    /// The claim that ends the match by itself ("Continue").
    private func claimFinish() {
        guard !busy, claimPreview?.endsMatch == true, let result = session.submitClaim() else { return }
        cancelClaimPreview()
        liveDeliver()
        busy = true
        animateSteps(result.steps.map { ($0.move, $0.seat, $0.before, $0.after) }, isReplay: true) { [weak self] in
            guard let self else { return }
            self.busy = false
            self.settle()
        }
    }

    /// Auto-send (no Send card): the whole chain goes out right after every local entry.
    private func liveDeliver() {
        guard let turn = session.outgoingTurn(names: names, iconDrawer: { P.drawIcon(in: $0, rect: $1) }) else { return }
        session.markDelivered()
        transport.deliverNow(turn) { [weak self] ok in self?.setChip(self?.sendChip, visible: !ok) }
    }

    private func animateSteps(_ steps: [(R.Move, Seat, R.State, R.State)], isReplay: Bool, completion: @escaping () -> Void) {
        guard let first = steps.first else { completion(); return }
        runAnimation(first.0, seat: first.1, before: first.2, after: first.3, isReplay: isReplay) { [weak self] in
            guard let self else { return }
            self.hud.update(R.scoreboard(of: first.3), active: R.phase(of: first.3).activeSeat)
            self.animateSteps(Array(steps.dropFirst()), isReplay: isReplay, completion: completion)
        }
    }

    /// The container's own live packet (the start) could only be staged: the same "Tap Send" chip as my moves.
    func setSendHint(_ visible: Bool) { setChip(sendChip, visible: visible) }

    /// A packet for this match from another device (Messages `didReceive`, Lab bots).
    func receiveLive(_ url: URL) {
        guard isLive else { return }
        liveQueue.append(url)
        if !busy, !inReplay, started { processLiveQueue() }
    }

    private func processLiveQueue() {
        guard !busy, !inReplay, started, !liveQueue.isEmpty else { return }
        let url = liveQueue.removeFirst()
        switch session.integrate(url) {
        case .ignored:
            processLiveQueue()
        case .rejected(let e):
            if e.isTamper { toast("A move couldn't be verified") }
            processLiveQueue()
        case .extended(let from):
            cancelClaimPreview()
            stage.setInputEnabled(false)
            skipping = false
            stage.speed = 1
            showState(at: from)
            replay(index: from)
        case .adopted(_, let by):
            cancelClaimPreview()
            showState(at: session.states.count - 1)
            if by != session.localSeat, by < names.count { toast("\(names[by]) was first") }
            settle()
        }
    }

    private func toast(_ text: String) {
        stage.liveToast(text)
        guard !stage.drawsLiveToasts else { return }
        liveToastView.setText(text, symbol: nil)
        setChip(liveToastView, visible: true)
        let token = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { [weak self] in
            guard let self, self.liveToastView.text == token else { return }
            self.setChip(self.liveToastView, visible: false)
        }
    }

    private func setChip(_ chip: LiveToastView?, visible: Bool) {
        guard let chip, (chip.alpha > 0.5) != visible else { return }
        if visible {
            chip.alpha = 0
            chip.transform = CGAffineTransform(translationX: 0, y: -8).scaledBy(x: 0.96, y: 0.96)
            UIMotion.spring(0.5, damping: 0.8, { chip.alpha = 1; chip.transform = .identity })
        } else {
            UIMotion.spring(0.25, damping: 1, { chip.alpha = 0 })
        }
    }

    private static func list(_ names: [String]) -> String {
        switch names.count {
        case 0: return "Someone"
        case 1: return names[0]
        case 2: return "\(names[0]) and \(names[1])"
        default: return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        }
    }
}

/// Small glass capsule for live messages ("Dana was first") and the "Tap Send" fallback hint.
final class LiveToastView: UIView {
    private let glass = GlassView()
    private let label = UILabel()
    private let icon = UIImageView()
    private(set) var text = ""

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        glass.isCapsule = true
        glass.tintAlpha = 0.4
        label.font = Theme.pro(14, .semibold)
        label.textColor = Theme.P.text
        label.numberOfLines = 1
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.75
        icon.tintColor = Theme.P.mint
        icon.contentMode = .scaleAspectFit
        let row = UIStackView(arrangedSubviews: [icon, label])
        row.spacing = 7
        row.alignment = .center
        for v in [glass, row] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(glass)
        glass.content.addSubview(row)
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor), glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor), glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: glass.content.topAnchor, constant: 9),
            row.bottomAnchor.constraint(equalTo: glass.content.bottomAnchor, constant: -9),
            row.leadingAnchor.constraint(equalTo: glass.content.leadingAnchor, constant: 16),
            row.trailingAnchor.constraint(equalTo: glass.content.trailingAnchor, constant: -16),
            icon.widthAnchor.constraint(equalToConstant: 17), icon.heightAnchor.constraint(equalToConstant: 17),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func setText(_ text: String, symbol: String?) {
        self.text = text
        label.text = text
        icon.image = symbol.flatMap { UIImage(systemName: $0, withConfiguration: UIImage.SymbolConfiguration(weight: .semibold)) }
        icon.isHidden = symbol == nil
    }
}
