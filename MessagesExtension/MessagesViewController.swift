import UIKit
import Messages

/// The iMessage app. Compact = game picker; expanded = the game. Implements `MatchTransport`, so games
/// never import Messages.
final class MessagesViewController: MSMessagesAppViewController, MatchTransport {
    private let background = RoomBackgroundView()
    private var picker: GamePickerView?
    private var header: UIView?
    private var errorView: UIView?
    private var host: UIViewController?
    private var pendingLaunch: (AnyGame, MatchLaunch)?
    /// Session per match so a new turn replaces the old bubble (older ones collapse in the transcript).
    private var sessions: [String: MSSession] = [:]

    override func viewDidLoad() {
        super.viewDidLoad()
        background.frame = view.bounds
        background.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(background)
    }

    // MARK: Lifecycle

    override func willBecomeActive(with conversation: MSConversation) {
        super.willBecomeActive(with: conversation)
        if let message = conversation.selectedMessage, presentationStyle != .compact {
            open(message)
        } else {
            showPicker()
        }
    }

    override func didSelect(_ message: MSMessage, conversation: MSConversation) {
        super.didSelect(message, conversation: conversation)
        open(message)
    }

    override func willTransition(to presentationStyle: MSMessagesAppPresentationStyle) {
        super.willTransition(to: presentationStyle)
        if presentationStyle == .compact, host != nil { showPicker() }
    }

    override func didTransition(to presentationStyle: MSMessagesAppPresentationStyle) {
        super.didTransition(to: presentationStyle)
        if presentationStyle == .expanded, let (game, launch) = pendingLaunch {
            pendingLaunch = nil
            present(game, launch)
        }
    }

    override func didStartSending(_ message: MSMessage, conversation: MSConversation) {
        super.didStartSending(message, conversation: conversation)
        // Only now is the turn really out: clear the unsent-turn lock for this match.
        if let url = message.url { MatchStore.shared.confirmSent(url) }
    }

    // MARK: Screens

    private func showPicker() {
        removeHost()
        errorView?.removeFromSuperview(); errorView = nil
        isModalInPresentation = false
        guard picker == nil else { return }
        // Compact drawer: title + tiny subtitle above the game grid (shared with the Lab's `-uiDrawer` preview).
        let drawer = GameDrawerView(games: GameCatalog.visible)
        let p = drawer.picker
        p.onPick = { [weak self] game in self?.pick(game) }
        drawer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(drawer)
        NSLayoutConstraint.activate([
            drawer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            drawer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            drawer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            drawer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        picker = p
        header = drawer
    }

    private func removePicker() {
        picker?.removeFromSuperview(); picker = nil
        header?.removeFromSuperview(); header = nil
        errorView?.removeFromSuperview(); errorView = nil
    }

    private func removeHost() {
        guard let h = host else { return }
        h.willMove(toParent: nil)
        h.view.removeFromSuperview()
        h.removeFromParent()
        host = nil
    }

    private func pick(_ game: AnyGame) {
        // An unsent turn of this game in this chat must be finished first (no rerolling a bad turn).
        if let p = MatchStore.shared.unsentTurn(game: game.id, conversation: conversationKey) {
            launch(game, .resume(p))
        } else {
            launch(game, .new())
        }
    }

    private func open(_ message: MSMessage) {
        guard let url = message.url else { return }
        guard let id = MatchPacket.gameID(in: url), let game = GameCatalog.game(id: id) else {
            showError("This game needs a newer version of Game Room.")
            return
        }
        if let s = message.session, let matchID = matchID(url) { sessions[matchID] = s }
        launch(game, .open(url))
    }

    private func launch(_ game: AnyGame, _ launch: MatchLaunch) {
        if presentationStyle == .expanded {
            present(game, launch)
        } else {
            pendingLaunch = (game, launch)
            requestPresentationStyle(.expanded)
        }
    }

    private func present(_ game: AnyGame, _ launch: MatchLaunch) {
        // While a game is open, ask Messages not to swipe-dismiss us (game drags looked like a dismiss swipe).
        isModalInPresentation = true
        removePicker()
        removeHost()
        let vc = game.makeHost(launch, transport: self)
        addChild(vc)
        vc.view.frame = view.bounds
        vc.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(vc.view)
        vc.didMove(toParent: self)
        host = vc
    }

    private func showError(_ text: String) {
        removePicker(); removeHost()
        // Same calm look as the drawer: tracked-caps eyebrow + SF Pro message, centered.
        let eyebrow = UILabel()
        eyebrow.attributedText = Theme.label("Game Room", size: 11,
                                             color: Theme.pick(Theme.Dusk.glow.withAlphaComponent(0.85), Theme.Day.ink.withAlphaComponent(0.45)))
        let label = UILabel()
        label.text = text
        label.numberOfLines = 0
        label.textAlignment = .center
        label.font = Theme.pro(17, .semibold)
        label.textColor = Theme.pick(UIColor(white: 1, alpha: 0.85), Theme.Day.ink.withAlphaComponent(0.85))
        let stack = UIStackView(arrangedSubviews: [eyebrow, label])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        errorView = stack
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32),
        ])
        UIMotion.enter(stack)
    }

    private func matchID(_ url: URL) -> String? { MatchPacket.peek(url)?.matchID }

    // MARK: MatchTransport

    var localPlayerID: String { activeConversation?.localParticipantIdentifier.uuidString ?? "local" }
    var conversationKey: String { localPlayerID }
    var sendTitle: String { "Send" }

    func displayName(seat: Seat, playerID: String, isLocal: Bool) -> String { isLocal ? "You" : "Friend" }

    func deliver(_ turn: OutgoingTurn) {
        guard let conversation = activeConversation else { return }
        let session = sessions[turn.matchID] ?? MSSession()
        sessions[turn.matchID] = session
        let layout = MSMessageTemplateLayout()
        layout.image = turn.bubble.image
        layout.caption = turn.bubble.caption
        layout.subcaption = turn.bubble.subcaption
        layout.trailingCaption = turn.bubble.trailingCaption
        let message = MSMessage(session: session)
        message.url = turn.url
        message.layout = layout
        message.summaryText = turn.bubble.summary
        conversation.insert(message) { error in
            if let error { NSLog("GameRoom insert failed: \(error)") }
        }
        requestPresentationStyle(.compact)
    }

    func closeGame() { requestPresentationStyle(.compact) }

    func startNewMatch(gameID: String) {
        guard let game = GameCatalog.game(id: gameID) else { return }
        present(game, .new())
    }
}
