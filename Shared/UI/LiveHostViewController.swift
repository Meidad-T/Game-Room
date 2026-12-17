import UIKit

/// The container a LIVE game opens in (docs/specs/LIVE_PLAY.md): the lobby first (`LobbyViewController`), then
/// the game host (`GameHostViewController`) once the match has started. It routes launches and live packets:
///  - `.new` -> a fresh lobby hosted by me, sent at once;
///  - `.open(lobby packet)` -> that lobby (merged into the store), or the game if this device already knows the start;
///  - `.open(match packet)` / `.resume` -> the game;
///  - `receiveLive`: lobby packets update the lobby; the start (or any chain) of this match opens the game; packets
///    for the open game go to it.
/// Delivery robustness (docs/specs/LIVE_PLAY.md §4): while on screen it also polls every 2 s (`refreshLive`) — the
/// store's lobby union / inbox and what the transport can see (Messages: the selected message) — so a missed
/// `didReceive` costs at most a couple of seconds. Triple-tap the top for the hidden diagnostics panel.
@MainActor
final class LiveHostViewController: UIViewController, LiveReceiving, UIGestureRecognizerDelegate {
    typealias MakeGame = @MainActor (MatchLaunch, MatchTransport, MatchStore, HostOptions) -> UIViewController
    typealias Start = @MainActor (LiveLobby, MatchTransport, MatchStore) -> OutgoingTurn?

    private let descriptor: GameDescriptor
    private let launch: MatchLaunch
    private let transport: MatchTransport
    private let store: MatchStore
    private let options: HostOptions
    private let makeGame: MakeGame
    private let start: Start
    private let icon: (CGContext, CGRect) -> Void
    private var lobbyVC: LobbyViewController?
    private var child: UIViewController?
    private var pendingSend: OutgoingTurn?
    private var appeared = false
    private(set) var liveMatchID: String?
    /// The 2 s catch-up poll (main run loop, common modes), alive only while this screen is up.
    private var pollTimer: Timer?
    /// Hashes of packet URLs already integrated (poll candidates are fed once).
    private var fed: [Int] = []
    private weak var diagnosticsView: LiveDiagnosticsView?
    static let pollInterval: TimeInterval = 2
    /// Height (from the top of the view) where a triple tap opens the diagnostics: the lobby title / the game's top.
    static let diagnosticsBand: CGFloat = 160

    init(descriptor: GameDescriptor, launch: MatchLaunch, transport: MatchTransport, store: MatchStore, options: HostOptions,
         makeGame: @escaping MakeGame, start: @escaping Start, icon: @escaping (CGContext, CGRect) -> Void) {
        self.descriptor = descriptor; self.launch = launch; self.transport = transport; self.store = store
        self.options = options; self.makeGame = makeGame; self.start = start; self.icon = icon
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The game host once the match is on screen (nil while the lobby shows).
    var gameHost: UIViewController? { lobbyVC == nil ? child : nil }
    /// The lobby screen while it shows (nil once the game is on screen).
    var lobbyScreen: LobbyViewController? { lobbyVC }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.P.skyTop
        let triple = UITapGestureRecognizer(target: self, action: #selector(toggleDiagnostics))
        triple.numberOfTapsRequired = 3
        triple.cancelsTouchesInView = false
        triple.delaysTouchesBegan = false
        triple.delaysTouchesEnded = false
        triple.delegate = self
        view.addGestureRecognizer(triple)
        switch launch {
        case .new(let opts, let seed):
            let lobby = LiveLobbyFlow.create(descriptor, transport: transport, store: store, options: opts, seed: seed)
            showLobby(lobby)
            pendingSend = LiveLobbyFlow.turn(lobby, descriptor: descriptor, transport: transport, iconDrawer: icon)
        case .open(let url):
            markFed(url)   // the bubble that opened us (often still the selected message the poll looks at)
            switch LiveLobby.kind(of: url) {
            case .lobby(let id)?:
                if let chain = store.liveChainURL(match: id) { showGame(.open(chain)) }
                else if let lobby = LiveLobbyFlow.receive(url, descriptor: descriptor, store: store) { showLobby(lobby) }
                else { showGame(.open(url)) }   // unreadable: the game host shows why
            default:
                showGame(.open(url))
            }
        case .resume:
            showGame(launch)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        appeared = true
        // The new lobby goes out as soon as the screen is up (Messages needs us visible to send without the field).
        if let t = pendingSend { pendingSend = nil; send(t) }
        startPolling()
        refreshLive()
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "uiLiveDiagnostics"), !isShowingDiagnostics { toggleDiagnostics() }   // Lab review flag
        #endif
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        stopPolling()
    }

    // MARK: Screens

    private func showLobby(_ lobby: LiveLobby) {
        liveMatchID = lobby.matchID
        let vc = LobbyViewController(descriptor: descriptor, lobby: lobby, transport: transport, store: store, icon: icon)
        vc.onJoin = { [weak self] in self?.join() }
        vc.onStart = { [weak self] in self?.startMatch() }
        vc.onCancel = { [weak self] in self?.cancel() }
        vc.onClose = { [weak self] in self?.transport.closeGame() }
        embed(vc)
        lobbyVC = vc
        autoIfNeeded()
    }

    private func showGame(_ launch: MatchLaunch) {
        let vc = makeGame(launch, transport, store, options)
        lobbyVC = nil
        embed(vc)
        liveMatchID = (vc as? LiveReceiving)?.liveMatchID ?? liveMatchID
    }

    private func embed(_ vc: UIViewController) {
        if let old = child {
            old.willMove(toParent: nil)
            old.view.removeFromSuperview()
            old.removeFromParent()
        }
        addChild(vc)
        vc.view.frame = view.bounds
        vc.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(vc.view)
        vc.didMove(toParent: self)
        child = vc
        if let d = diagnosticsView { view.bringSubviewToFront(d) }
        if appeared { UIMotion.enter(vc.view, rise: 0, scale: 0.98) }
    }

    // MARK: Lobby actions

    private func join() {
        guard let lobby = lobbyVC?.lobby, !lobby.cancelled else { return }
        let merged = LiveLobbyFlow.join(lobby, transport: transport, store: store)
        lobbyVC?.update(merged)
        if let t = LiveLobbyFlow.turn(merged, descriptor: descriptor, transport: transport, iconDrawer: icon) { send(t) }
    }

    private func startMatch() {
        guard let lobby = lobbyVC?.lobby, let turn = start(store.mergeLiveLobby(lobby), transport, store) else { return }
        showGame(.open(turn.url))
        send(turn)   // after the game is up, so a "Tap Send" hint lands on the screen that stays
    }

    private func cancel() {
        guard let lobby = lobbyVC?.lobby, let c = LiveLobbyFlow.cancel(lobby, transport: transport, store: store) else { return }
        lobbyVC?.update(c)
        if let t = LiveLobbyFlow.turn(c, descriptor: descriptor, transport: transport, iconDrawer: icon) { send(t) }
        transport.closeGame()
    }

    /// Lobby packets (join / start / cancel). If Messages could only stage it, the lobby says "Tap Send to share" —
    /// otherwise the others would wait for a join that never left this phone.
    private func send(_ turn: OutgoingTurn) {
        transport.deliverNow(turn) { [weak self] ok in (self?.child as? LiveSendHinting)?.setSendHint(!ok) }
    }

    /// Lab automation (`-auto YES`): join at once; the host starts once everyone in the chat has joined.
    private func autoIfNeeded() {
        guard options.autoplay == .localSeat, let vc = lobbyVC else { return }
        let lobby = vc.lobby
        if !lobby.contains(transport.localPlayerID) {
            DispatchQueue.main.asyncAfter(deadline: .now() + options.autoDelay) { [weak self] in self?.join() }
        } else if lobby.host == transport.localPlayerID,
                  lobby.members.count >= min(descriptor.seats, transport.remotePlayerIDs.count + 1),
                  descriptor.seatRange.contains(min(lobby.members.count, descriptor.seats)) {
            DispatchQueue.main.asyncAfter(deadline: .now() + options.autoDelay + 0.8) { [weak self] in self?.lobbyVC?.autoTapStart() }
        }
    }

    // MARK: LiveReceiving

    func receiveLive(_ url: URL) {
        markFed(url)
        let log = LiveDiagnostics.shared
        switch LiveLobby.kind(of: url) {
        case .lobby(let id)? where id == liveMatchID:
            guard let vc = lobbyVC else { log.note("  lobby ignored: game on screen"); return }
            switch LiveLobbyFlow.receipt(url, descriptor: descriptor, store: store) {
            case .merged(let merged):
                let before = vc.lobby.members.count
                if vc.update(merged) {
                    log.note("  lobby updated: \(merged.members.count) in (was \(before))")
                    autoIfNeeded()
                } else {
                    log.note("  lobby unchanged (\(merged.members.count) in)")
                }
            case .started:
                log.note("  lobby ignored: started here")
            case .unreadable(let e):
                log.note("  lobby unreadable: \(e)")
            }
        case .match(let id)? where id == liveMatchID:
            if lobbyVC != nil {
                log.note("  start arrived: opening the game")
                showGame(.open(url))   // the start (or a later chain): spectators get "This game started without you"
            } else {
                (child as? LiveReceiving)?.receiveLive(url)
            }
        case let other:
            log.note("  ignored: \(other == nil ? "unreadable" : "another match") (screen \(LiveDiagnostics.tag(liveMatchID)))")
        }
    }

    /// Catch up on anything a missed `didReceive` would have brought (poll tick, re-activation, appearing): the
    /// store's lobby union (other instances / processes merge into it), the match's inbox candidate, and what the
    /// transport can see (Messages: the selected message). Idempotent and cheap when nothing changed.
    func refreshLive() {
        guard let id = liveMatchID else { return }
        if let vc = lobbyVC {
            if let chain = store.liveChainURL(match: id), !wasFed(chain) {
                LiveDiagnostics.shared.note("poll: \(LiveDiagnostics.tag(id)) started here → game")
                markFed(chain)
                showGame(.open(chain))
                return
            }
            if let stored = store.liveLobby(match: id), stored != vc.lobby {
                let merged = store.mergeLiveLobby(vc.lobby)
                if vc.update(merged) {
                    LiveDiagnostics.shared.note("poll: store lobby → \(merged.members.count) in")
                    autoIfNeeded()
                }
            }
        }
        var candidates = transport.observedLivePackets(match: id)
        if let inbox = store.liveInboxURL(match: id) { candidates.append(inbox) }
        for url in candidates where !wasFed(url) {
            LiveDiagnostics.shared.note("poll hit: \(LiveDiagnostics.describe(url))")
            receiveLive(url)
            guard liveMatchID == id else { return }
        }
    }

    private func startPolling() {
        guard pollTimer == nil else { return }
        let t = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            MainActor.assumeIsolated {
                guard self.view.window != nil else { self.stopPolling(); return }
                self.refreshLive()
            }
        }
        t.tolerance = 0.3
        RunLoop.main.add(t, forMode: .common)
        pollTimer = t
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    var isPolling: Bool { pollTimer != nil }

    private func wasFed(_ url: URL) -> Bool { fed.contains(url.absoluteString.hashValue) }

    private func markFed(_ url: URL) {
        let h = url.absoluteString.hashValue
        guard !fed.contains(h) else { return }
        fed.append(h)
        if fed.count > 48 { fed.removeFirst(fed.count - 48) }
    }

    // MARK: Diagnostics (hidden)

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        touch.location(in: view).y < view.safeAreaInsets.top + Self.diagnosticsBand
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    @objc func toggleDiagnostics() {
        if let d = diagnosticsView, d.superview != nil { d.removeFromSuperview(); diagnosticsView = nil; return }
        let d = LiveDiagnosticsView()
        d.header = { [weak self] in
            guard let self else { return "" }
            let screen = self.lobbyVC != nil ? "lobby" : "game"
            return "me \(LiveDiagnostics.tag(self.transport.localPlayerID)) · \(screen) \(LiveDiagnostics.tag(self.liveMatchID))"
                + " · poll \(self.isPolling ? "on" : "off")"
        }
        d.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(d)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            d.topAnchor.constraint(equalTo: safe.topAnchor, constant: 8),
            d.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
            d.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -12),
            d.bottomAnchor.constraint(lessThanOrEqualTo: safe.bottomAnchor, constant: -12),
        ])
        diagnosticsView = d
        UIMotion.enter(d, rise: -8)
    }

    var isShowingDiagnostics: Bool { diagnosticsView?.superview != nil }
}

/// A live screen (lobby or game) that shows "Tap Send to share" while Messages could only stage our last packet.
@MainActor
protocol LiveSendHinting: AnyObject {
    func setSendHint(_ visible: Bool)
}

extension LobbyViewController: LiveSendHinting {}
