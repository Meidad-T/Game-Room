import UIKit
import Messages
import CryptoKit

/// The iMessage app. Compact = game picker; expanded = the game. Implements `MatchTransport`, so games
/// never import Messages.
final class MessagesViewController: MSMessagesAppViewController, MatchTransport {
    private let background = RoomBackgroundView()
    private var picker: GamePickerView?
    private var header: UIView?
    private var errorView: UIView?
    private var host: UIViewController?
    private var pendingLaunch: (AnyGame, MatchLaunch)?
    /// Whether the bubble the user tapped (conversation.selectedMessage) was already opened this activation.
    private var selectedHandled = false
    /// Session per match so a new turn replaces the old bubble (older ones collapse in the transcript).
    private var sessions: [String: MSSession] = [:]
    /// The avatar builder waits for the expanded view (a sheet doesn't fit the compact drawer).
    private var avatarPending = false
    /// We expanded only for the builder: collapse back to the drawer when it closes.
    private var expandedForAvatar = false
    /// Transcript style (a live bubble in the chat): the bubble this instance draws. Never a game or the picker.
    private var transcript: TranscriptBubbleController?
    /// Last opened bubble URL (willBecomeActive + didSelect can both deliver the same tap).
    private var lastOpen: (url: String, at: Date)?
    /// The chat the game on screen was opened in (a re-activation in the same chat keeps a live screen).
    private var hostChatKey: String?
    /// `observedLivePackets` cache: the last selected-message URL looked at and its match id.
    private var observedCache: (url: String, matchID: String?)?

    override func viewDidLoad() {
        super.viewDidLoad()
        background.frame = view.bounds
        background.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(background)
    }

    // MARK: Lifecycle

    override func willBecomeActive(with conversation: MSConversation) {
        super.willBecomeActive(with: conversation)
        flowLog("willBecomeActive", conversation.selectedMessage, conversation)
        // A live bubble in the transcript: draw it, nothing else (no game, no picker, no profile reload storm).
        if presentationStyle == .transcript {
            background.removeFromSuperview()
            transcript = transcript ?? TranscriptBubbleController(owner: self)
            transcript?.show(conversation.selectedMessage, conversation: conversation)
            return
        }
        LiveBubbleDarwin.startBroadcasting()
        // The home-screen app may have changed the look or my avatar since we last ran (shared App Group).
        Theme.reloadStoredMode()
        ProfileStore.shared.reloadFromStore()
        // A tapped game bubble ALWAYS opens its match — even when Messages starts us compact and expands a moment
        // later (launch() asks for expanded and presents once the transition lands). Showing the picker here was
        // the "opens the game menu instead of my turn" bug.
        selectedHandled = false
        if keepLiveScreen(for: conversation) { return }
        if let message = conversation.selectedMessage, message.url != nil {
            selectedHandled = true
            open(message)
        } else if let handoff = LiveBubbleHandoff.take() {
            // Expanded from a live bubble without a selected message (fallback): open that bubble's match.
            selectedHandled = true
            open(url: handoff.url, message: nil, handoffPending: handoff.isPending)
        } else {
            showPicker()
        }
    }

    override func didBecomeActive(with conversation: MSConversation) {
        super.didBecomeActive(with: conversation)
        GameSoundEngine.shared.resume()   // the music a kept screen asked for comes back (see willResignActive)
        // LIVE: catch up on anything that arrived while we weren't active (no didReceive then).
        if let live = host as? LiveReceiving, live.liveMatchID != nil { live.refreshLive() }
    }

    /// LIVE: Messages re-activated us (e.g. back from another app) while our lobby / match is still up in this same
    /// chat. Keep it and catch up (the selected message too, if it's this match) instead of rebuilding the screen or
    /// showing the picker. Returns true if it kept the screen.
    private func keepLiveScreen(for conversation: MSConversation) -> Bool {
        guard presentationStyle == .expanded, let live = host as? LiveHostViewController, let id = live.liveMatchID,
              hostChatKey == Self.chatKey(of: conversation) else { return false }
        let selected = conversation.selectedMessage
        if let url = selected?.url, matchID(url) != id { return false }
        selectedHandled = true
        if let s = selected?.session { sessions[id] = s }
        LiveDiagnostics.shared.note("re-activated: kept \(LiveDiagnostics.tag(id)), catching up")
        if let url = selected?.url { live.receiveLive(url) }
        live.refreshLive()
        return true
    }

    private static func chatKey(of conversation: MSConversation) -> String {
        RecordBook.chatKey(local: conversation.localParticipantIdentifier.uuidString,
                           remotes: conversation.remoteParticipantIdentifiers.map(\.uuidString))
    }

    override func didSelect(_ message: MSMessage, conversation: MSConversation) {
        super.didSelect(message, conversation: conversation)
        flowLog("didSelect", message, conversation)
        selectedHandled = true
        open(message)
    }

    override func willTransition(to presentationStyle: MSMessagesAppPresentationStyle) {
        super.willTransition(to: presentationStyle)
        if presentationStyle == .compact, presentedViewController is AvatarBuilderViewController {
            expandedForAvatar = false
            dismiss(animated: false)
        }
        // A party game's own sheet (Players) must not float over the drawer.
        if presentationStyle == .compact, host != nil, presentedViewController != nil { dismiss(animated: false) }
        if presentationStyle == .compact, host != nil { showPicker() }
    }

    override func didTransition(to presentationStyle: MSMessagesAppPresentationStyle) {
        super.didTransition(to: presentationStyle)
        if presentationStyle == .expanded, avatarPending {
            avatarPending = false
            presentAvatarBuilder()
        } else if presentationStyle == .expanded, let (game, launch) = pendingLaunch {
            pendingLaunch = nil
            present(game, launch)
        } else if presentationStyle == .expanded, host == nil, !selectedHandled,
                  let message = activeConversation?.selectedMessage, message.url != nil {
            // Messages expanded us for a tapped bubble without telling us first: open that match.
            selectedHandled = true
            open(message)
        } else if presentationStyle == .expanded, host == nil, let handoff = LiveBubbleHandoff.take() {
            selectedHandled = true
            open(url: handoff.url, message: nil, handoffPending: handoff.isPending)
        }
    }

    /// LIVE: a message from another instance of this extension arrived while we're open in this chat. If it belongs
    /// to the lobby / match on screen, the host integrates it (docs/specs/LIVE_PLAY.md §4). Otherwise it is KEPT
    /// (lobby union / match inbox in the store) so that screen picks it up when it opens or polls — this may also be a
    /// transcript instance or a moment before the screen is up. Every arrival is noted in the hidden live diagnostics.
    override func didReceive(_ message: MSMessage, conversation: MSConversation) {
        super.didReceive(message, conversation: conversation)
        flowLog("didReceive", message, conversation)
        let live = host as? LiveReceiving
        let screenID = live?.liveMatchID
        let route = LiveInbox.route(message.url, screenMatchID: screenID, store: MatchStore.shared)
        let what = "didReceive \(LiveDiagnostics.describe(message.url)) · session \(sessionTag(message.session))"
        switch route {
        case .screen:
            LiveDiagnostics.shared.note(what + " → screen")
            if let id = screenID, let s = message.session { sessions[id] = s }
            if let url = message.url { live?.receiveLive(url) }
        case .kept(let why):
            LiveDiagnostics.shared.note(what + " → kept: " + why)
            if let url = message.url, let id = matchID(url), let s = message.session { sessions[id] = s }
        case .dropped(let why):
            LiveDiagnostics.shared.note(what + " → dropped: " + why)
        }
    }

    override func didStartSending(_ message: MSMessage, conversation: MSConversation) {
        super.didStartSending(message, conversation: conversation)
        flowLog("didStartSending", message, conversation)
        // Only now is the turn really out: clear the unsent-turn lock for this match.
        if let url = message.url { MatchStore.shared.confirmSent(url) }
    }

    override func didCancelSending(_ message: MSMessage, conversation: MSConversation) {
        super.didCancelSending(message, conversation: conversation)
        flowLog("didCancelSending", message, conversation)
    }

    override func willResignActive(with conversation: MSConversation) {
        super.willResignActive(with: conversation)
        flowLog("willResignActive", conversation.selectedMessage, conversation)
        // Closed / another chat or iMessage app (Messages itself stays active, so no host-resign note): the music fades
        // and the sound engine pauses now — the process may linger in the background.
        GameSoundEngine.shared.suspend()
    }

    /// Live bubbles have one fixed 3:2 size for every state (Messages can't be asked to re-measure later).
    override func contentSizeThatFits(_ size: CGSize) -> CGSize {
        presentationStyle == .transcript ? LiveBubbleRenderer.fittingSize(size) : super.contentSizeThatFits(size)
    }

    // MARK: Screens

    private func showPicker() {
        removeHost()
        defer { refreshDrawerRivalry() }
        errorView?.removeFromSuperview(); errorView = nil
        isModalInPresentation = false
        guard picker == nil else { return }
        // Compact drawer: title + tiny subtitle above the game grid (shared with the Lab's `-uiDrawer` preview).
        let drawer = GameDrawerView(games: GameCatalog.visible)
        let p = drawer.picker
        p.onPick = { [weak self] game in self?.pick(game) }
        drawer.avatarButton.addTarget(self, action: #selector(openAvatarBuilder), for: .touchUpInside)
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

    /// Drawer header: my record with the people in this chat + their faces. Runs every time the drawer shows,
    /// also when it's reused after Messages switched chats.
    private func refreshDrawerRivalry() {
        (header as? GameDrawerView)?.setRivalry(DrawerRivalry.make(book: MatchStore.shared.records, chat: chatKey,
                                                                   remotes: remotePlayerIDs))
    }

    @objc private func openAvatarBuilder() {
        guard presentedViewController == nil else { return }
        if presentationStyle == .expanded {
            presentAvatarBuilder()
        } else {
            avatarPending = true
            expandedForAvatar = true
            requestPresentationStyle(.expanded)
        }
    }

    private func presentAvatarBuilder() {
        guard presentedViewController == nil else { return }
        let builder = AvatarBuilderViewController.sheet { [weak self] _ in
            guard let self, self.expandedForAvatar else { return }
            self.expandedForAvatar = false
            if self.host == nil { self.requestPresentationStyle(.compact) }
        }
        present(builder, animated: true)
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
        GameSound.stopMusic(fade: 0.4)   // party screens too (game hosts already stop their stage's music)
    }

    private func pick(_ game: AnyGame) {
        if game.isLocalOnly { launch(game, .new()); return }   // party game: one phone, no turns to resume
        // An unsent turn of this game in this chat must be finished first (no rerolling a bad turn).
        if let p = MatchStore.shared.unsentTurn(game: game.id, conversation: conversationKey) {
            launch(game, .resume(p))
        } else {
            launch(game, .new())
        }
    }

    private func open(_ message: MSMessage) {
        guard let url = message.url else { return }
        open(url: url, message: message)
    }

    private func open(url: URL, message: MSMessage?, handoffPending: Bool = false) {
        guard let id = MatchPacket.gameID(in: url), let game = GameCatalog.game(id: id), game.kind == .match else {
            showError("This game needs a newer version of Game Room.")
            return
        }
        LiveBubbleHandoff.clear()
        if host != nil, let last = lastOpen, last.url == url.absoluteString, Date().timeIntervalSince(last.at) < 2 { return }
        lastOpen = (url.absoluteString, Date())
        if let s = message?.session, let matchID = matchID(url) { sessions[matchID] = s }
        if game.isLive {
            LiveDiagnostics.shared.note("open \(LiveDiagnostics.describe(url)) · session \(sessionTag(message?.session))")
        }
        openedMessageSenderID = message.flatMap { remoteSenderID(of: $0) }
        launch(game, flowLaunch(for: message, url: url, handoffPending: handoffPending))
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
        let vc = game.isLocalOnly ? game.makePartyScreen(PartyContext(close: { [weak self] in self?.closeGame() }))
                                  : game.makeHost(launch, transport: self)
        addChild(vc)
        vc.view.frame = view.bounds
        vc.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(vc.view)
        vc.didMove(toParent: self)
        host = vc
        hostChatKey = activeConversation.map(Self.chatKey(of:))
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
    /// One key per chat. (The local participant id is the same in EVERY chat on a device, so keying unsent turns
    /// by it resumed — and sent — chat A's unsent turn in chat B.) Old pending turns saved under the old key just
    /// stop matching in the picker; tapping their bubble still restores them (`GameSession` finds them by match id).
    var conversationKey: String { chatKey }
    /// Hash of my id + this chat's sorted remote ids (stable on this device, separates 1:1 and group chats).
    var chatKey: String { RecordBook.chatKey(local: localPlayerID, remotes: remotePlayerIDs) }
    /// This device's ids for the others in the chat — per contact, the same in a 1:1 chat and in a group.
    var remotePlayerIDs: [String] { activeConversation?.remoteParticipantIdentifiers.map(\.uuidString) ?? [] }
    /// Who sent the bubble being opened (remote id; nil when it's mine). Set in `open(_:)`.
    private(set) var openedMessageSenderID: String?

    private func remoteSenderID(of message: MSMessage) -> String? {
        let id = message.senderParticipantIdentifier.uuidString
        return id == localPlayerID || !remotePlayerIDs.contains(id) ? nil : id
    }

    var sendTitle: String { "Send" }

    /// LIVE poll: the selected message, if it's a packet of `match` (Messages may refresh it when the session's
    /// bubble updates). Cached per URL, so an unchanged selection costs a string compare.
    func observedLivePackets(match: String) -> [URL] {
        guard let url = activeConversation?.selectedMessage?.url else { return [] }
        let key = url.absoluteString
        if observedCache?.url != key { observedCache = (key, matchID(url)) }
        return observedCache?.matchID == match ? [url] : []
    }

    /// Short tag of an MSSession (hash of its archived form), to compare sessions across sends / receives / phones.
    private func sessionTag(_ session: MSSession?) -> String {
        guard let session else { return "none" }
        guard let data = try? NSKeyedArchiver.archivedData(withRootObject: session, requiringSecureCoding: true) else { return "?" }
        return SHA256.hash(data: data).prefix(3).map { String(format: "%02X", $0) }.joined()
    }

    func displayName(seat: Seat, playerID: String, isLocal: Bool) -> String { isLocal ? "You" : "Friend" }

    /// The message for a turn, in the match's session (one bubble per match that keeps updating). Without a session
    /// on record (e.g. opened through the live-bubble handoff), the selected bubble's session is reused when it's the
    /// same match, so a join doesn't start a second bubble.
    private func makeMessage(_ turn: OutgoingTurn) -> MSMessage {
        let selected = activeConversation?.selectedMessage
        let session = sessions[turn.matchID]
            ?? selected.flatMap { m in m.url.flatMap(matchID) == turn.matchID ? m.session : nil }
            ?? MSSession()
        sessions[turn.matchID] = session
        let layout = MSMessageTemplateLayout()
        layout.image = turn.bubble.image
        layout.caption = turn.bubble.caption
        layout.subcaption = turn.bubble.subcaption
        layout.trailingCaption = turn.bubble.trailingCaption
        let message = MSMessage(session: session)
        message.url = turn.url
        // Lobby packets always use the template (no verified summary exists for a lobby).
        message.layout = turn.isLobby ? layout : flowLayout(layout, for: turn)
        message.summaryText = turn.bubble.summary
        message.accessibilityLabel = turn.bubble.accessibilityLabel
        return message
    }

    func deliver(_ turn: OutgoingTurn) {
        guard let conversation = activeConversation else { return }
        let message = makeMessage(turn)
        // Media of the turn (e.g. a voice recording) goes first, then the game message as always.
        sendAttachments(turn.attachments, in: conversation) {
            conversation.insert(message) { error in
                if let error { NSLog("GameRoom insert failed: \(error)") }
            }
        }
        requestPresentationStyle(.compact)
    }

    /// Sends each attachment as its own message (`sendAttachment`); if Messages refuses (no recent touch), it is
    /// staged in the compose field instead (`insertAttachment`). `then` runs on the main queue after the last one.
    private func sendAttachments(_ items: [TurnAttachment], in conversation: MSConversation, then: @escaping () -> Void) {
        guard let a = items.first else { then(); return }
        let rest = Array(items.dropFirst())
        conversation.sendAttachment(a.fileURL, withAlternateFilename: a.filename) { error in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let error else { self.sendAttachments(rest, in: conversation, then: then); return }
                    NSLog("GameRoom attachment send failed (\(error)); staging it instead")
                    conversation.insertAttachment(a.fileURL, withAlternateFilename: a.filename) { e in
                        if let e { NSLog("GameRoom attachment insert failed: \(e)") }
                        DispatchQueue.main.async { MainActor.assumeIsolated { self.sendAttachments(rest, in: conversation, then: then) } }
                    }
                }
            }
        }
    }

    /// LIVE: send without the compose field (every action is a tap, so Messages' "recent touch" rule holds). We stay
    /// expanded. If Messages refuses, the message is staged in the field instead and the host shows "Tap Send".
    func deliverNow(_ turn: OutgoingTurn, completion: @escaping (Bool) -> Void) {
        let what = "send \(LiveDiagnostics.describe(turn.url))"
        guard let conversation = activeConversation else {
            LiveDiagnostics.shared.note(what + " FAILED: no conversation")
            completion(false)
            return
        }
        let message = makeMessage(turn)
        let session = sessionTag(message.session)
        if !turn.attachments.isEmpty { sendAttachments(turn.attachments, in: conversation) {} }
        conversation.send(message) { error in
            let code = (error as NSError?)?.code
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let code {
                        NSLog("GameRoom send failed (\(code)); staging it instead")
                        LiveDiagnostics.shared.note(what + " FAILED (\(code)) → staged · session \(session)")
                        conversation.insert(message) { e in if let e { NSLog("GameRoom insert failed: \(e)") } }
                        completion(false)
                    } else {
                        LiveDiagnostics.shared.note(what + " ok · session \(session)")
                        MatchStore.shared.confirmSent(turn.url)
                        completion(true)
                    }
                }
            }
        }
    }

    func closeGame() { requestPresentationStyle(.compact) }

    func startNewMatch(gameID: String) {
        guard let game = GameCatalog.game(id: gameID), game.kind == .match else { return }
        present(game, .new())
    }
}
