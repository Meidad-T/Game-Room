import UIKit

/// The container a LIVE game opens in (docs/specs/LIVE_PLAY.md): the lobby first (`LobbyViewController`), then
/// the game host (`GameHostViewController`) once the match has started. It routes launches and live packets:
///  - `.new` -> a fresh lobby hosted by me, sent at once;
///  - `.open(lobby packet)` -> that lobby (merged into the store), or the game if this device already knows the start;
///  - `.open(match packet)` / `.resume` -> the game;
///  - `receiveLive`: lobby packets update the lobby; the start (or any chain) of this match opens the game; packets
///    for the open game go to it.
@MainActor
final class LiveHostViewController: UIViewController, LiveReceiving {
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

    init(descriptor: GameDescriptor, launch: MatchLaunch, transport: MatchTransport, store: MatchStore, options: HostOptions,
         makeGame: @escaping MakeGame, start: @escaping Start, icon: @escaping (CGContext, CGRect) -> Void) {
        self.descriptor = descriptor; self.launch = launch; self.transport = transport; self.store = store
        self.options = options; self.makeGame = makeGame; self.start = start; self.icon = icon
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The game host once the match is on screen (nil while the lobby shows).
    var gameHost: UIViewController? { lobbyVC == nil ? child : nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.P.skyTop
        switch launch {
        case .new(let opts, let seed):
            let lobby = LiveLobbyFlow.create(descriptor, transport: transport, store: store, options: opts, seed: seed)
            showLobby(lobby)
            pendingSend = LiveLobbyFlow.turn(lobby, descriptor: descriptor, transport: transport, iconDrawer: icon)
        case .open(let url):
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
        send(turn)
        showGame(.open(turn.url))
    }

    private func cancel() {
        guard let lobby = lobbyVC?.lobby, let c = LiveLobbyFlow.cancel(lobby, transport: transport, store: store) else { return }
        lobbyVC?.update(c)
        if let t = LiveLobbyFlow.turn(c, descriptor: descriptor, transport: transport, iconDrawer: icon) { send(t) }
        transport.closeGame()
    }

    private func send(_ turn: OutgoingTurn) {
        transport.deliverNow(turn) { _ in }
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
        switch LiveLobby.kind(of: url) {
        case .lobby(let id)? where id == liveMatchID:
            guard let vc = lobbyVC, let merged = LiveLobbyFlow.receive(url, descriptor: descriptor, store: store) else { return }
            vc.update(merged)
            autoIfNeeded()
        case .match(let id)? where id == liveMatchID:
            if lobbyVC != nil {
                showGame(.open(url))   // the start (or a later chain): spectators get "This game started without you"
            } else {
                (child as? LiveReceiving)?.receiveLive(url)
            }
        default:
            break
        }
    }
}
