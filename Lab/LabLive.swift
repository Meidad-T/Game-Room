import UIKit

/// LIVE games in the Lab (docs/specs/LIVE_PLAY.md): `-labSeats N` pass & play, `-labLobby N` / `-labLive bots`
/// against bot "devices" that each have their own MatchStore and talk to this phone through a fake network
/// (delays, reordering) — the same packets, lobby union, integration and fork choice as real phones.
extension LabRootViewController {
    func startLive(_ game: AnyGame) {
        liveNet?.stop()
        liveNet = nil
        let d = game.descriptor
        if flags.labLiveBots {
            players = ["lab-player-1"]
            let bots = flags.labLobby ?? (min(d.seats, max(d.seatRange.lowerBound, flags.labSeats ?? 4)) - 1)
            let net = LabLiveNetwork(game: game, count: max(1, min(bots, d.seats - 1)), idle: flags.labIdle, root: self)
            liveNet = net
            if flags.labLobby != nil {
                present(game.makeHost(.new(seed: flags.seed), transport: self, store: store, options: hostOptions))
            } else {
                let lobby = net.fullLobby(host: self, store: store, seed: flags.seed)
                guard let turn = game.liveStart(lobby, transport: self, store: store) else { return }
                net.hostSent(turn.url)
                present(game.makeHost(.open(turn.url), transport: self, store: store, options: hostOptions))
            }
            return
        }
        // Pass & play: N lab players on this phone, started at once (lobby order = Player 1, 2, ...).
        let n = min(d.seatRange.upperBound, max(d.seatRange.lowerBound, flags.labSeats ?? 2))
        players = (1...n).map { "lab-player-\($0)" }
        livePassAndPlay = true
        var lobby = LiveLobbyFlow.create(d, transport: self, store: store, seed: flags.seed)
        for i in 1..<n {
            lobby.join(.init(id: players[i], profile: LabLiveNetwork.profile(index: i, name: "Player \(i + 1)"),
                             joinedAt: lobby.created + i))
        }
        lobby = store.mergeLiveLobby(lobby)
        guard let turn = game.liveStart(lobby, transport: self, store: store) else { return }
        present(game.makeHost(.open(turn.url), transport: self, store: store, options: hostOptions))
    }
}

@MainActor
final class LabLiveNetwork {
    static let names = ["Dana", "Sam", "Lee", "Mia", "Noor", "Kai", "Ivy"]

    /// A fixed random avatar per lab seat/bot (display only, so a stdlib generator over SeededRandom is fine here).
    static func profile(index: Int, name: String?) -> String {
        struct Fixed: RandomNumberGenerator { var r: SeededRandom; mutating func next() -> UInt64 { r.next() } }
        var g = Fixed(r: SeededRandom(raw: 0x2A7A_7A12 &+ UInt64(index) &* 0x9E37_79B9))
        return PlayerProfile(avatar: AvatarParts.random(using: &g), name: name).wire
    }

    let game: AnyGame
    private(set) var bots: [LiveBotDriver] = []
    private var profiles: [String] = []
    var botIDs: [String] { bots.map(\.playerID) }
    weak var root: LabRootViewController?
    private var timer: Timer?
    private var joinsScheduled = false
    private var latestLobby: URL?

    init(game: AnyGame, count: Int, idle: Int?, root: LabRootViewController) {
        self.game = game
        self.root = root
        for i in 0..<count {
            let store = MatchStore(defaults: .standard, prefix: "lab.bot\(i + 1).")
            store.reset()
            let profile = Self.profile(index: i + 1, name: Self.names[i % Self.names.count])
            guard let bot = game.makeLiveBot(playerID: "lab-bot-\(i + 1)", profile: profile, store: store) else { continue }
            bot.isIdle = idle == i + 1
            bots.append(bot)
            profiles.append(profile)
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func stop() { timer?.invalidate(); timer = nil }

    /// A lobby with this phone (host) and every bot already joined.
    func fullLobby(host: MatchTransport, store: MatchStore, seed: MatchSeed?) -> LiveLobby {
        var lobby = LiveLobbyFlow.create(game.descriptor, transport: host, store: store, seed: seed)
        for (i, b) in bots.enumerated() { lobby.join(.init(id: b.playerID, profile: profiles[i], joinedAt: lobby.created + 1 + i)) }
        return store.mergeLiveLobby(lobby)
    }

    /// This phone sent a packet: every bot gets it after a short network delay. A new lobby makes the bots join one by one.
    func hostSent(_ url: URL) {
        if case .lobby? = LiveLobby.kind(of: url) { latestLobby = url; scheduleJoins() }
        for b in bots { later { b.receive(url) } }
    }

    private func scheduleJoins() {
        guard !joinsScheduled else { return }
        joinsScheduled = true
        for (i, b) in bots.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4 + 1.1 * Double(i)) { [weak self] in
                guard let self, let url = self.latestLobby, let t = b.join(url) else { return }
                self.botSent(t.url, from: b)
            }
        }
    }

    private func botSent(_ url: URL, from bot: LiveBotDriver) {
        if case .lobby? = LiveLobby.kind(of: url) { latestLobby = url }
        print("GAMEROOM-LIVE-BOT: \(bot.playerID) sent \(url.absoluteString.count) chars")
        for b in bots where b !== bot { later { b.receive(url) } }
        later { [weak self] in (self?.root?.host as? LiveReceiving)?.receiveLive(url) }
    }

    private func later(_ f: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + Double.random(in: 0.3...0.7), execute: f)
    }

    private func tick() {
        let now = Date()
        for b in bots { if let t = b.step(now: now) { botSent(t.url, from: b) } }
    }
}
