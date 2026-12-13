import UIKit
import SpriteKit

/// The full-screen game screen, shared by every game: SpriteKit stage + HUD + replay banner + panels.
/// Owns the turn flow so games never deal with messages, sending, replays or results.
final class GameHostViewController<P: GamePlugin>: UIViewController {
    typealias R = P.Rules

    private let session: GameSession<R>
    private let transport: MatchTransport
    private let options: HostOptions
    private let skView = SKView()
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
        view.backgroundColor = Theme.backgroundBottom
        skView.ignoresSiblingOrder = true
        skView.preferredFramesPerSecond = 120
        skView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(skView)

        hud.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hud)
        banner.translatesAutoresizingMaskIntoConstraints = false
        banner.alpha = 0
        banner.skip.addTarget(self, action: #selector(skipReplay), for: .touchUpInside)
        view.addSubview(banner)
        panel.translatesAutoresizingMaskIntoConstraints = false
        panel.isHidden = true
        view.addSubview(panel)

        NSLayoutConstraint.activate([
            skView.topAnchor.constraint(equalTo: view.topAnchor),
            skView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            skView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            skView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hud.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            hud.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hud.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            banner.topAnchor.constraint(equalTo: hud.bottomAnchor, constant: 4),
            banner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            panel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            panel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            panel.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
        ])

        names = (0..<P.descriptor.seats).map { seat in
            let id = seat < session.record.players.count ? session.record.players[seat] : ""
            let isLocal = seat == session.localSeat
            return transport.displayName(seat: seat, playerID: id, isLocal: isLocal)
        }
        hud.configure(names: names, localSeat: session.localSeat)
        hud.showWarning(session.senderLooksModified ? "⚠︎ Friend's device looks modified" : nil)

        stage.localSeat = session.localSeat
        stage.playerNames = names
        stage.hostViewController = self
        stage.submitHandler = { [weak self] move in self?.localMove(move) }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        stage.insets = UIEdgeInsets(top: view.safeAreaInsets.top + hud.coveredHeight, left: 0,
                                    bottom: view.safeAreaInsets.bottom + 8, right: 0)
        if !started, skView.bounds.width > 10 {
            started = true
            stage.size = skView.bounds.size
            skView.presentScene(stage)
            begin()
        }
    }

    // MARK: Flow

    private func begin() {
        let from = session.replayFrom
        showState(at: from)
        if session.problem == nil, from < session.states.count - 1 {
            let mover = session.record.moves[from].s
            banner.setText("\(names[mover])'s turn")
            UIView.animate(withDuration: 0.25) { self.banner.alpha = 1 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.replay(index: from) }
        } else {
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
        guard index < session.states.count - 1 else {
            stage.speed = 1
            UIView.animate(withDuration: 0.25) { self.banner.alpha = 0 }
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
                          style: .normal, primary: ("Close", close))
            case .error(let e):
                showPanel(e.isTamper ? "Move rejected" : "Can't open game", e.description,
                          style: e.isTamper ? .warning : .normal, primary: ("Close", close))
            case .unreadable(let why):
                showPanel("Can't open game", why, style: .normal, primary: ("Close", close))
            }
            return
        }

        if case .finished(let result) = phase {
            stage.setInputEnabled(false)
            let (title, style) = resultTitle(result)
            let score = scoreLine()
            if session.hasUnsentMoves && !delivered {
                showPanel(title, score, style: style, primary: (transport.sendTitle, deliver))
                autoSendIfNeeded()
            } else {
                showPanel(title, score, style: style, primary: ("Rematch", rematch), secondary: ("Close", close))
            }
            return
        }

        if session.isLocalTurn {
            hidePanel()
            stage.setInputEnabled(true)
            autoMoveIfNeeded()
            return
        }

        stage.setInputEnabled(false)
        if session.hasUnsentMoves && !delivered {
            showPanel("Turn complete!", scoreLine(), style: .normal, primary: (transport.sendTitle, deliver))
            autoSendIfNeeded()
        } else if session.localSeat == nil {
            showPanel("Spectating", "This match is between other players.", style: .normal, primary: ("Close", close))
        } else {
            let waitingFor = phase.activeSeat.map { names[$0] } ?? "your friend"
            showPanel("Waiting for \(waitingFor)", "You'll get a message when it's your turn.", style: .normal,
                      primary: ("Close", close))
        }
    }

    private func resultTitle(_ result: MatchResult) -> (String, ActionPanel.Style) {
        switch result {
        case .draw: return ("It's a draw!", .normal)
        case .win(let s):
            if s == session.localSeat { return ("You win! 🏆", .win) }
            if session.localSeat == nil { return ("\(names[s]) wins!", .normal) }
            return ("\(names[s]) wins", .lose)
        }
    }

    private func scoreLine() -> String? {
        let b = R.scoreboard(of: session.current)
        guard b.lines.count >= 2 else { return b.status }
        return b.lines.enumerated().map { "\(names[$0.offset]) \($0.element.score)" }.joined(separator: "  •  ")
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
            guard let self, !self.busy, self.session.isLocalTurn, let move = self.session.botMove() else { return }
            self.localMove(move)
        }
    }

    private func autoSendIfNeeded() {
        guard options.autoSend else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + options.autoDelay + 0.6) { [weak self] in self?.deliver() }
    }

    // MARK: Panel

    private func showPanel(_ title: String, _ subtitle: String?, style: ActionPanel.Style,
                           primary: (String, () -> Void)?, secondary: (String, () -> Void)? = nil) {
        panel.configure(title: title, subtitle: subtitle, style: style, primary: primary, secondary: secondary)
        // The card's height depends on its new content: resolve it now (before animating), or the
        // buttons can end up hanging below a card sized for the previous content.
        panel.setNeedsLayout()
        view.setNeedsLayout()
        view.layoutIfNeeded()
        guard !panelVisible else { return }
        panelVisible = true
        panel.isHidden = false
        panel.transform = CGAffineTransform(translationX: 0, y: 300)
        UIView.animate(withDuration: 0.45, delay: 0.1, usingSpringWithDamping: 0.82, initialSpringVelocity: 0.4) {
            self.panel.transform = .identity
        }
    }

    private func hidePanel() {
        guard panelVisible else { return }
        panelVisible = false
        UIView.animate(withDuration: 0.2, animations: { self.panel.transform = CGAffineTransform(translationX: 0, y: 300) }) { _ in
            if !self.panelVisible { self.panel.isHidden = true }
        }
    }
}
