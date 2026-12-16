import UIKit

/// DEBUG review screen (`-uiLiveBubbles YES`): real `LiveBubbleView`s for every state in the current look, each on a
/// Messages-like dark (left) and light (right) chat backdrop, built from fixture summaries with two avatars.
///   -uiLiveGame <id>     game to show (default four-in-a-row)
///   -uiLivePage N        page of states (1...3, five states each)
///   -uiLiveState <name>  one bubble at full size in a fake chat (unwatched, challenge, won, lost, ...)
/// Run with `-themeMode daylight` for the Daylight look.
final class LabLiveBubbleGallery: UIViewController {
    private let d = UserDefaults.standard
    private var game: AnyGame { GameCatalog.game(id: d.string(forKey: "uiLiveGame") ?? "four-in-a-row") ?? GameCatalog.all[0] }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        if let name = d.string(forKey: "uiLiveState"), let state = Self.state(named: name) {
            buildChat(state)
        } else {
            buildGallery(page: max(1, d.integer(forKey: "uiLivePage")))
        }
    }

    static func state(named n: String) -> LiveBubbleState? {
        LiveBubbleState.gallery.first { Self.label($0).lowercased() == n.lowercased() }
    }

    static func label(_ s: LiveBubbleState) -> String {
        switch s {
        case .problem(let p): return "problem-\(p)"
        default: return "\(s)"
        }
    }

    private func buildGallery(page: Int) {
        let perPage = 5
        let states = Array(LiveBubbleState.gallery.dropFirst((page - 1) * perPage).prefix(perPage))
        let halves = [UIView(), UIView()]
        halves[0].backgroundColor = .black
        halves[1].backgroundColor = UIColor(white: 0.96, alpha: 1)
        let title = UILabel()
        title.text = "Live bubbles · \(game.descriptor.name) · \(Theme.mode.rawValue) · page \(page)"
        title.font = Theme.pro(12, .semibold)
        title.textColor = UIColor(white: 0.6, alpha: 1)
        title.textAlignment = .center
        for v in halves + [title] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 2),
            title.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            halves[0].topAnchor.constraint(equalTo: view.topAnchor), halves[0].bottomAnchor.constraint(equalTo: view.bottomAnchor),
            halves[0].leadingAnchor.constraint(equalTo: view.leadingAnchor),
            halves[0].trailingAnchor.constraint(equalTo: view.centerXAnchor),
            halves[1].topAnchor.constraint(equalTo: view.topAnchor), halves[1].bottomAnchor.constraint(equalTo: view.bottomAnchor),
            halves[1].leadingAnchor.constraint(equalTo: view.centerXAnchor),
            halves[1].trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        view.bringSubviewToFront(title)
        for (col, half) in halves.enumerated() {
            let stack = UIStackView()
            stack.axis = .vertical
            stack.spacing = 6
            stack.alignment = .center
            stack.translatesAutoresizingMaskIntoConstraints = false
            half.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 24),
                stack.centerXAnchor.constraint(equalTo: half.centerXAnchor),
            ])
            for state in states {
                let cap = UILabel()
                cap.text = Self.label(state)
                cap.font = Theme.mono(10, .medium)
                cap.textColor = col == 0 ? UIColor(white: 1, alpha: 0.5) : UIColor(white: 0, alpha: 0.45)
                stack.addArrangedSubview(cap)
                let bubble = makeBubble(state, width: 182)
                stack.addArrangedSubview(bubble)
                stack.setCustomSpacing(16, after: bubble)
            }
        }
    }

    /// One bubble at real size in a fake chat (received on the left, a text bubble above for scale).
    private func buildChat(_ state: LiveBubbleState) {
        view.backgroundColor = Theme.pick(.black, .white)
        let text = UILabel()
        text.text = "  your move!  "
        text.font = .systemFont(ofSize: 17)
        text.textColor = Theme.pick(.white, .black)
        text.backgroundColor = Theme.pick(UIColor(white: 0.16, alpha: 1), UIColor(white: 0.91, alpha: 1))
        text.layer.cornerRadius = 17
        text.layer.masksToBounds = true
        let bubble = makeBubble(state, width: 262)
        for v in [text, bubble] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            text.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 120),
            text.heightAnchor.constraint(equalToConstant: 36),
            bubble.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            bubble.topAnchor.constraint(equalTo: text.bottomAnchor, constant: 8),
        ])
    }

    private func makeBubble(_ state: LiveBubbleState, width: CGFloat) -> LiveBubbleView {
        let f = Self.fixture(state, game: game)
        let resolved = LiveBubbleState.resolve(f.summary, problem: f.problem, localPlayerID: f.local, watchedCount: f.watched,
                                               knownCount: f.known, sentByMe: f.sentByMe)
        if resolved != state { print("GAMEROOM-LIVE-MISMATCH: fixture \(state) resolves to \(resolved)") }
        let model = LiveBubbleModel.make(resolved, summary: f.summary, gameName: game.descriptor.name, gameID: game.id,
                                         localPlayerID: f.local, localProfile: Self.myProfile, sentByMe: f.sentByMe)
        let v = LiveBubbleView()
        let size = LiveBubbleRenderer.fittingSize(CGSize(width: width, height: 400))
        v.translatesAutoresizingMaskIntoConstraints = false
        v.widthAnchor.constraint(equalToConstant: size.width).isActive = true
        v.heightAnchor.constraint(equalToConstant: size.height).isActive = true
        v.layer.cornerRadius = 18
        v.configure(model, game: game, animated: false, celebrateTag: "lab-\(state)")
        v.onTap = { print("GAMEROOM-LIVE-TAP: \(state)") }
        return v
    }

    // MARK: Fixtures

    static var myProfile: String {
        let w = ProfileStore.shared.wireProfile
        return w.isEmpty ? PlayerProfile(avatar: AvatarParts(code: "v1.bg5.b3.s8.e3.m2.h30.f2"), name: "Sam").wire : w
    }

    /// The Lab's fixed-random Player 2, named Dana.
    static var friendProfile: String {
        struct Fixed: RandomNumberGenerator { var r = SeededRandom(raw: 0x2A7A_7A12); mutating func next() -> UInt64 { r.next() } }
        var g = Fixed()
        return PlayerProfile(avatar: AvatarParts.random(using: &g), name: "Dana").wire
    }

    struct Fixture {
        var summary: LiveBubbleSummary?
        var problem: LiveBubbleProblem?
        var local = "me"
        var watched = 0
        var known = 0
        var sentByMe = false
    }

    /// Inputs that resolve to `state` (seat 0 = me unless noted, seat 1 = Dana).
    static func fixture(_ state: LiveBubbleState, game: AnyGame) -> Fixture {
        func s(players: [String] = ["me", "dana"], n: Int = 6, last: Seat? = 1, active: Seat? = 0, result: MatchResult? = nil,
               scores: [String] = ["3", "2"], sender: String = "dana") -> LiveBubbleSummary {
            LiveBubbleSummary(gameID: game.id, matchID: "lab-live", tag: "lab-\(state)", moveCount: n, players: players,
                              profiles: [myProfile, friendProfile], senderID: sender, senderCapability: 1, lastMover: last,
                              lastMoveIndex: [n - 2, n - 1], activeSeat: active, result: result, scores: scores, status: "Round 3")
        }
        switch state {
        case .loading: return Fixture()
        case .problem(let p): return Fixture(summary: s(), problem: p)
        case .unwatched: return Fixture(summary: s(), watched: 4, known: 6)
        case .challenge:
            var f = s(players: ["dana", ""], n: 1, last: 0, active: 1, scores: ["1", "0"])
            f.profiles = [friendProfile, ""]
            f.lastMoveIndex = [0, -1]
            return Fixture(summary: f)
        case .unwatchedFinished: return Fixture(summary: s(active: nil, result: .win(1)), watched: 4, known: 6)
        case .earlier: return Fixture(summary: s(n: 4), watched: 6, known: 6)
        case .yourTurn: return Fixture(summary: s(), watched: 6, known: 6)
        case .waiting: return Fixture(summary: s(last: 0, active: 1, sender: "me"), watched: 6, known: 6, sentByMe: true)
        case .won: return Fixture(summary: s(last: 0, active: nil, result: .win(0), scores: ["4", "3"], sender: "me"),
                                  watched: 6, known: 6, sentByMe: true)
        case .lost: return Fixture(summary: s(active: nil, result: .win(1), scores: ["2", "4"]), watched: 6, known: 6)
        case .draw: return Fixture(summary: s(active: nil, result: .draw, scores: ["3", "3"]), watched: 6, known: 6)
        case .spectating: return Fixture(summary: s(), local: "someone-else", watched: 6, known: 6)
        case .finishedSpectator: return Fixture(summary: s(active: nil, result: .win(1)), local: "someone-else", watched: 6, known: 6)
        }
    }
}
