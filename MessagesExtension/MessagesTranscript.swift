import UIKit
import Messages

// Live bubbles in Messages (FLOW lane). A message sent with `MSMessageLiveLayout` gets its own instance of
// MessagesViewController in TRANSCRIPT style (one per bubble on screen, plus the compose-field copy). Those
// instances never open a game or the picker: they draw a `LiveBubbleView` from a verified summary (cached by the
// packet tag, otherwise decoded off the main thread) and expand on tap.

/// One transcript bubble. Owned by a transcript-style MessagesViewController.
@MainActor
final class TranscriptBubbleController {
    let view = LiveBubbleView()
    private weak var owner: MSMessagesAppViewController?
    private var message: MSMessage?
    private var localID: UUID?
    private var url: URL?
    private var matchID: String?
    private var summary: LiveBubbleSummary?
    private var problem: LiveBubbleProblem?
    /// Bumped on every new message; late background results for an older one are dropped.
    private var generation = 0
    private var refreshQueued = false
    private var observers: [NSObjectProtocol] = []

    init(owner: MSMessagesAppViewController) {
        self.owner = owner
        view.frame = owner.view.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        owner.view.addSubview(view)
        view.onTap = { [weak self] in self?.tapped() }
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: MatchStore.didChange, object: nil, queue: .main) { [weak self] n in
            MainActor.assumeIsolated {
                guard let self else { return }
                let id = n.userInfo?["match"] as? String
                if id == nil || self.matchID == nil || id == self.matchID { self.scheduleRefresh() }
            }
        })
        for name in [Theme.didChange, ProfileStore.didChange, LiveBubbleDarwin.received] {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
                MainActor.assumeIsolated {
                    if n.name == LiveBubbleDarwin.received { Theme.reloadStoredMode() }
                    self?.scheduleRefresh()
                }
            })
        }
        LiveBubbleDarwin.observe()
    }

    deinit { observers.forEach { NotificationCenter.default.removeObserver($0) } }

    /// (Re)binds to the message this instance renders and draws it: cached summary at once, else a loading card and
    /// a background decode (full verification, `AnyGame.liveSummary`).
    func show(_ message: MSMessage?, conversation: MSConversation) {
        Theme.reloadStoredMode()
        let sameMessage = message?.url != nil && message?.url == url
        self.message = message
        localID = conversation.localParticipantIdentifier
        if #available(iOS 26.0, *), let owner, owner.messageCornerRadius > 0 {
            view.layer.cornerRadius = owner.messageCornerRadius
        }
        if sameMessage, summary != nil || problem != nil { render(animated: true); return }
        generation += 1
        summary = nil; problem = nil; matchID = nil
        url = message?.url
        guard let url else { problem = .unverifiable; render(); return }
        guard let id = MatchPacket.gameID(in: url), let game = GameCatalog.game(id: id) else {
            problem = .unknownGame; render(); return
        }
        matchID = MatchPacket.peek(url)?.matchID
        if let tag = MatchPacket.tag(in: url), let cached = MatchStore.shared.bubbleSummary(tag: tag), cached.gameID == id {
            summary = cached
            matchID = cached.matchID
            render()
            return
        }
        render()   // loading: icon + game name
        let gen = generation, gameID = game.id
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { () throws -> LiveBubbleSummary in
                guard let g = GameCatalog.game(id: gameID) else { throw MatchError.unknownGame(gameID) }
                return try g.liveSummary(for: url)
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, gen == self.generation else { return }
                    switch result {
                    case .success(let s):
                        self.summary = s
                        self.matchID = s.matchID
                        MatchStore.shared.saveBubbleSummary(s)
                    case .failure(let e):
                        self.problem = LiveBubbleProblem(e)
                    }
                    self.render(animated: true)
                }
            }
        }
    }

    /// My own message: staged in the compose field or sent from this phone. Messages' sender id decides (the packet's
    /// sender id is forgeable: a friend's packet naming me must not pass as mine).
    private var sentByMe: Bool {
        guard let message, let localID else { return false }
        return message.isPending || message.senderParticipantIdentifier == localID
    }

    private func scheduleRefresh() {
        guard !refreshQueued else { return }
        refreshQueued = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.refreshQueued = false
                // A summary may have been cached meanwhile (e.g. the expanded view opened this message).
                if self.summary == nil, self.problem == nil, let url = self.url, let tag = MatchPacket.tag(in: url),
                   let cached = MatchStore.shared.bubbleSummary(tag: tag) {
                    self.summary = cached
                    self.matchID = cached.matchID
                }
                self.render(animated: true)
            }
        }
    }

    private func render(animated: Bool = false) {
        let local = localID?.uuidString ?? "local"
        let store = MatchStore.shared
        let watched = matchID.map { store.watchedMoveCount(match: $0) } ?? 0
        let known = matchID.map { store.knownMoveCount(match: $0) } ?? 0
        let mine = sentByMe
        let game = (summary?.gameID ?? url.flatMap { MatchPacket.gameID(in: $0) }).flatMap { GameCatalog.game(id: $0) }
        // Score-attack games show the friend's score (and the result) right away instead of "Tap to watch".
        let reveal = game?.descriptor.revealsScoresInBubble == true
        let state = LiveBubbleState.resolve(summary, problem: problem, localPlayerID: local,
                                            watchedCount: reveal ? max(watched, summary?.moveCount ?? 0) : watched,
                                            knownCount: known, sentByMe: mine)
        let model = LiveBubbleModel.make(state, summary: summary, gameName: game?.descriptor.name ?? "Game Room",
                                         gameID: game?.id ?? "", localPlayerID: local,
                                         localProfile: ProfileStore.shared.wireProfile, sentByMe: mine)
        // The user's look, even while a Dusk-only game is open in the same process.
        Theme.withMode(Theme.userMode) {
            view.configure(model, game: game, animated: animated, celebrateTag: summary?.tag)
        }
        flowLog("transcript render \(state)", message, nil)
    }

    private func tapped() {
        guard let owner, let url = message?.url else { return }
        Haptics.impact(.light)
        LiveBubbleHandoff.save(url, isPending: message?.isPending == true)
        owner.requestPresentationStyle(.expanded)
    }
}

/// Fallback for a tap on a live bubble: the transcript instance leaves the URL here before asking to expand, in case
/// the expanded instance gets no `selectedMessage` (UNVERIFIED on device). Used once, within 10 s.
enum LiveBubbleHandoff {
    private static let key = "gr.handoff"

    /// `isPending`: the tapped bubble is my STAGED turn (compose field), so the expanded instance resumes it.
    static func save(_ url: URL, isPending: Bool) {
        UserDefaults.standard.set(["url": url.absoluteString, "at": Date().timeIntervalSince1970, "pending": isPending],
                                  forKey: key)
    }

    static func take() -> (url: URL, isPending: Bool)? {
        defer { clear() }
        guard let d = UserDefaults.standard.dictionary(forKey: key), let s = d["url"] as? String,
              let at = d["at"] as? Double, Date().timeIntervalSince1970 - at < 10, let url = URL(string: s) else { return nil }
        return (url, d["pending"] as? Bool ?? false)
    }

    static func clear() { UserDefaults.standard.removeObject(forKey: key) }
}

/// Cross-process nudge for transcript bubbles (in case Messages runs them in another extension process): the
/// expanded / compact instance posts a Darwin notification whenever the MatchStore changes.
enum LiveBubbleDarwin {
    static let received = Notification.Name("GameRoomLiveBubbleRemoteChange")
    private static let name = "com.meidadtroper.gameroom.bubbles" as CFString
    private static var observing = false
    private static var broadcaster: NSObjectProtocol?
    private static var postQueued = false

    static func observe() {
        guard !observing else { return }
        observing = true
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, _, _, _ in
            DispatchQueue.main.async { NotificationCenter.default.post(name: LiveBubbleDarwin.received, object: nil) }
        }, name, nil, .deliverImmediately)
    }

    /// Non-transcript instances: forward MatchStore changes (coalesced) to every process.
    static func startBroadcasting() {
        guard broadcaster == nil else { return }
        broadcaster = NotificationCenter.default.addObserver(forName: MatchStore.didChange, object: nil, queue: .main) { _ in
            guard !postQueued else { return }
            postQueued = true
            DispatchQueue.main.async {
                postQueued = false
                CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                                     CFNotificationName(name), nil, nil, true)
            }
        }
    }
}

extension MessagesViewController {
    /// How to open a tapped bubble. My STAGED turn (compose field, `isPending`) resumes its pending turn: no replay,
    /// the unsent-turn lock stays. My own SENT message confirms the send first (Messages may never have called
    /// `didStartSending`), so it never replays my own moves. Everything else opens normally. Without an MSMessage
    /// (the handoff fallback) nothing is confirmed: `isPending` comes from the handoff, and a sent turn of mine is
    /// reconciled by `GameSession.pendingContradicts` against the verified record.
    func flowLaunch(for message: MSMessage?, url: URL, handoffPending: Bool = false) -> MatchLaunch {
        let store = MatchStore.shared
        guard let peek = MatchPacket.peekDetails(url) else { return .open(url) }
        if message?.isPending == true || (message == nil && handoffPending) {
            if let p = store.pending(match: peek.matchID), let pu = URL(string: p.url),
               MatchPacket.peek(pu)?.moveCount == peek.moveCount {
                return .resume(p)
            }
            return .open(url)
        }
        if let message, isOwnMessage(message) { store.confirmSent(url) }
        return .open(url)
    }

    /// Sent by this phone: Messages' sender id equals mine. Never the packet's sender id (forgeable).
    func isOwnMessage(_ message: MSMessage) -> Bool {
        guard let conversation = activeConversation else { return false }
        return message.senderParticipantIdentifier == conversation.localParticipantIdentifier
    }

    /// The layout for an outgoing turn: live (each phone draws its own bubble, the spoiler-free template as the
    /// alternate) only in a 1:1 chat whose friend's app renders live bubbles, with the user's switch on; otherwise
    /// the template.
    func flowLayout(_ template: MSMessageTemplateLayout, for turn: OutgoingTurn) -> MSMessageLayout {
        let peer = MatchStore.shared.peerCapability(match: turn.matchID)
        guard LiveBubbles.usesLiveLayout(peerCapability: peer, remoteCount: remotePlayerIDs.count,
                                         enabled: LiveBubbleSettings.isEnabled) else { return template }
        return MSMessageLiveLayout(alternateLayout: template)
    }

    /// DEBUG diagnostics for the turn flow (which callbacks Messages really sends on a device).
    func flowLog(_ event: String, _ message: MSMessage?, _ conversation: MSConversation?) {
        #if DEBUG
        let conv = conversation ?? activeConversation
        let url = message?.url
        let peek = url.flatMap { MatchPacket.peekDetails($0) }
        let mine = message.map { m in conv.map { m.senderParticipantIdentifier == $0.localParticipantIdentifier } ?? false }
        let store = MatchStore.shared
        let known = peek.map { store.knownMoveCount(match: $0.matchID) }
        let watched = peek.map { store.watchedMoveCount(match: $0.matchID) }
        NSLog("GameRoom flow: \(event) style=\(presentationStyle.rawValue) pending=\(message?.isPending ?? false) "
              + "sentByMe=\(mine.map { "\($0)" } ?? "-") moves=\(peek.map { "\($0.moveCount)" } ?? "-") "
              + "known=\(known.map { "\($0)" } ?? "-") watched=\(watched.map { "\($0)" } ?? "-")")
        #endif
    }
}

extension TranscriptBubbleController {
    fileprivate func flowLog(_ event: String, _ message: MSMessage?, _ conversation: MSConversation?) {
        #if DEBUG
        (owner as? MessagesViewController)?.flowLog(event, message, conversation)
        #endif
    }
}
