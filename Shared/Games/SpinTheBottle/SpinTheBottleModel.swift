import Foundation

/// Truth or dare.
enum SpinTheBottleKind: String, Codable, CaseIterable {
    case truth, dare
    var title: String { self == .truth ? "Truth" : "Dare" }
}

/// One truth or dare: written by a player (`author` = their id) or from the starter deck (`author == nil`).
struct SpinTheBottleCard: Codable, Equatable, Hashable {
    var id: String
    var kind: SpinTheBottleKind
    var text: String
    var author: Int?
    var isStarter: Bool { author == nil }
}

struct SpinTheBottlePlayer: Codable, Equatable {
    var id: Int
    var name: String
    /// Index into the 12-colour seat palette; kept for the whole game (`SpinTheBottleArt.seatColor`).
    var color: Int
    var timesChosen = 0
}

/// The whole game, pure Foundation (unit tested). Players in seating order (seat 0 at the bottom of the table,
/// then clockwise = to the left), their cards, which cards were used, and who spins.
/// Randomness comes from an injected `SeededRandom`, so tests are deterministic.
struct SpinTheBottleModel: Codable, Equatable {
    static let schemaVersion = 1
    static let maxPlayers = 12
    static let minPlayers = 2
    static let maxNameLength = 20
    static let maxCardLength = 140
    static let colorCount = 12

    enum AddProblem: Error, Equatable { case emptyName, duplicateName, tableFull }

    /// Result of a card draw. `reshuffled` = every card of that kind had been used, so they came back in.
    struct Draw: Equatable {
        var card: SpinTheBottleCard
        var reshuffled: Bool
    }

    var schema = schemaVersion
    var players: [SpinTheBottlePlayer] = []
    /// Player-written cards (the starter deck lives in `SpinTheBottleDeck`).
    var cards: [SpinTheBottleCard] = []
    /// Ids of cards already played (player and starter cards).
    var used: Set<String> = []
    /// Never the same card twice in a row (even right after a reshuffle).
    var lastCard: String?
    /// Player id of who spins next (nil = the first player).
    var spinner: Int?
    /// Who spun before the current spinner: slightly less likely to be picked (no ping-pong).
    var previousSpinner: Int?
    var spins = 0
    var mixStarters = false
    /// "Keep Going" was chosen on the out-of-cards card.
    var keepGoing = false
    /// Begin was tapped (the table is in play).
    var started = false
    /// Which player the setup card is for: `players.count` = a new player; lower = rewriting (Play Again).
    var setupCursor = 0
    /// Where the bottle rests (radians, screen angle).
    var bottleAngle = 0.0
    var nextPlayerID = 1
    var nextCardID = 1
    /// Player id the bottle landed on whose truth or dare isn't done yet: reopening the game shows their card again
    /// (the reveal survives Close, a collapse or a relaunch). nil = the table is ready for the next spin.
    var pendingReveal: Int?

    // MARK: Players

    /// Trims, drops control characters, collapses whitespace and caps the length (characters).
    static func clean(_ raw: String, max: Int) -> String {
        var out = ""
        var lastWasSpace = true
        for ch in raw.prefix(max * 4) {
            if ch.unicodeScalars.contains(where: isDropped) { continue }
            if ch.isWhitespace || ch.isNewline {
                if !lastWasSpace { out.append(" ") }
                lastWasSpace = true
            } else {
                out.append(ch)
                lastWasSpace = false
            }
            if out.count >= max { break }
        }
        while out.last == " " { out.removeLast() }
        return out
    }

    /// Invisible control and format scalars (e.g. bidi overrides) drop their whole character; newlines become spaces,
    /// and the joiners and tags inside emoji (👩‍🦰, 🏳️‍🌈, subdivision flags) stay.
    private static func isDropped(_ s: Unicode.Scalar) -> Bool {
        switch s.properties.generalCategory {
        case .control: return !CharacterSet.newlines.contains(s)
        case .format: return s.value != 0x200D && !(0xE0020...0xE007F).contains(s.value)
        default: return false
        }
    }

    func isNameTaken(_ name: String, except id: Int? = nil) -> Bool {
        let key = Self.clean(name, max: Self.maxNameLength).lowercased()
        return players.contains { $0.id != id && $0.name.lowercased() == key }
    }

    func index(of id: Int) -> Int? { players.firstIndex { $0.id == id } }

    func player(_ id: Int) -> SpinTheBottlePlayer? { players.first { $0.id == id } }

    /// Seat of the next spinner.
    var spinnerIndex: Int { spinner.flatMap(index(of:)) ?? 0 }

    var canPlay: Bool { players.count >= Self.minPlayers }

    /// The lowest colour nobody at the table uses.
    func freeColor() -> Int {
        let taken = Set(players.map(\.color))
        return (0..<Self.colorCount).first { !taken.contains($0) } ?? players.count % Self.colorCount
    }

    @discardableResult
    mutating func addPlayer(name raw: String, truth: String = "", dare: String = "") -> Result<SpinTheBottlePlayer, AddProblem> {
        let name = Self.clean(raw, max: Self.maxNameLength)
        guard !name.isEmpty else { return .failure(.emptyName) }
        guard players.count < Self.maxPlayers else { return .failure(.tableFull) }
        guard !isNameTaken(name) else { return .failure(.duplicateName) }
        let p = SpinTheBottlePlayer(id: nextPlayerID, name: name, color: freeColor())
        nextPlayerID += 1
        players.append(p)
        setCards(of: p.id, truth: truth, dare: dare)
        return .success(p)
    }

    /// The setup card's "Next Person": a new player, or (after Play Again) the player under `setupCursor`.
    @discardableResult
    mutating func commitEntry(name raw: String, truth: String, dare: String) -> Result<SpinTheBottlePlayer, AddProblem> {
        guard setupCursor < players.count else {
            let r = addPlayer(name: raw, truth: truth, dare: dare)
            setupCursor = players.count
            return r
        }
        let id = players[setupCursor].id
        let name = Self.clean(raw, max: Self.maxNameLength)
        guard !name.isEmpty else { return .failure(.emptyName) }
        guard !isNameTaken(name, except: id) else { return .failure(.duplicateName) }
        players[setupCursor].name = name
        setCards(of: id, truth: truth, dare: dare)
        setupCursor += 1
        return .success(players[setupCursor - 1])
    }

    /// One truth and one dare per person: replaces what they wrote before. Empty text = no card.
    mutating func setCards(of author: Int, truth: String, dare: String) {
        cards.removeAll { $0.author == author }
        for (kind, raw) in [(SpinTheBottleKind.truth, truth), (.dare, dare)] {
            let text = Self.clean(raw, max: Self.maxCardLength)
            guard !text.isEmpty else { continue }
            cards.append(SpinTheBottleCard(id: "c\(nextCardID)", kind: kind, text: text, author: author))
            nextCardID += 1
        }
    }

    @discardableResult
    mutating func rename(_ id: Int, to raw: String) -> AddProblem? {
        guard let i = index(of: id) else { return nil }
        let name = Self.clean(raw, max: Self.maxNameLength)
        guard !name.isEmpty else { return .emptyName }
        guard !isNameTaken(name, except: id) else { return .duplicateName }
        players[i].name = name
        return nil
    }

    /// Removes a player (their cards stay in the pool). Removing the spinner passes the spin clockwise.
    @discardableResult
    mutating func remove(_ id: Int) -> Bool {
        guard let i = index(of: id) else { return false }
        let wasSpinner = players[i].id == (spinner ?? players.first?.id)
        players.remove(at: i)
        if i < setupCursor { setupCursor -= 1 }
        setupCursor = min(setupCursor, players.count)
        if previousSpinner == id { previousSpinner = nil }
        if pendingReveal == id { pendingReveal = nil }
        if wasSpinner { spinner = players.isEmpty ? nil : players[i % players.count].id }
        return true
    }

    mutating func move(from: Int, to: Int) {
        guard players.indices.contains(from), players.indices.contains(to), from != to else { return }
        let p = players.remove(at: from)
        players.insert(p, at: to)
    }

    func counts(for id: Int) -> (truths: Int, dares: Int) {
        let mine = cards.filter { $0.author == id }
        return (mine.filter { $0.kind == .truth }.count, mine.filter { $0.kind == .dare }.count)
    }

    // MARK: Spinning

    /// Who the bottle will point at (seat index), chosen BEFORE it moves. Never the spinner; people picked less
    /// often are much more likely (0.3 per extra pick), and whoever spun before the spinner gets ×0.5 (3+ players).
    func chooseTarget(using rng: inout SeededRandom) -> Int {
        guard players.count >= 2 else { return 0 }
        let s = spinnerIndex
        let candidates = players.indices.filter { $0 != s }
        let fewest = candidates.map { players[$0].timesChosen }.min() ?? 0
        let weights = candidates.map { i -> Double in
            var w = pow(0.3, Double(players[i].timesChosen - fewest))
            if players.count >= 3, players[i].id == previousSpinner { w *= 0.5 }
            return w
        }
        var x = rng.unit() * weights.reduce(0, +)
        for (k, i) in candidates.enumerated() {
            x -= weights[k]
            if x < 0 { return i }
        }
        return candidates[candidates.count - 1]
    }

    /// Where the bottle stops for seat `index`: near its centre (never ambiguously between two seats).
    func landingAngle(for index: Int, using rng: inout SeededRandom) -> Double {
        let n = max(players.count, 1)
        return SpinTheBottleSpin.seatAngle(index, of: n) + rng.jitter(0.3 * Double.pi / Double(n))
    }

    /// The bottle stopped on seat `index`: they were chosen and spin next.
    mutating func land(on index: Int, angle: Double) {
        guard players.indices.contains(index) else { return }
        players[index].timesChosen += 1
        previousSpinner = players.indices.contains(spinnerIndex) ? players[spinnerIndex].id : nil
        spinner = players[index].id
        spins += 1
        bottleAngle = SpinTheBottleSpin.normalized(angle)
        pendingReveal = players[index].id
    }

    // MARK: Cards

    private func isAvailable(_ c: SpinTheBottleCard) -> Bool { !used.contains(c.id) && c.id != lastCard }

    /// Starter cards of a kind, minus any a player already wrote word for word (Suggest inserts starter text).
    func starterPool(_ kind: SpinTheBottleKind) -> [SpinTheBottleCard] {
        let written = Set(cards.map { $0.text.lowercased() })
        return SpinTheBottleDeck.cards(kind).filter { !written.contains($0.text.lowercased()) }
    }

    /// Cards of `kind` written by someone other than `chosen`.
    func friendCards(_ kind: SpinTheBottleKind, for chosen: Int) -> [SpinTheBottleCard] {
        cards.filter { $0.kind == kind && $0.author != chosen }
    }

    /// Every card friends wrote of this kind has been played: show the "All cards played" card first.
    func needsOutOfCards(_ kind: SpinTheBottleKind, for chosen: Int) -> Bool {
        guard !keepGoing else { return false }
        let friends = friendCards(kind, for: chosen)
        return !friends.isEmpty && !friends.contains(where: isAvailable)
    }

    /// Unplayed player-written cards of a kind.
    func remaining(_ kind: SpinTheBottleKind) -> Int { cards.filter { $0.kind == kind && isAvailable($0) }.count }

    private func candidate(_ kind: SpinTheBottleKind, for chosen: Int, using rng: inout SeededRandom) -> SpinTheBottleCard? {
        let friends = cards.filter { $0.kind == kind && $0.author != chosen && isAvailable($0) }
        let starters = starterPool(kind).filter(isAvailable)
        let own = cards.filter { $0.kind == kind && $0.author == chosen && isAvailable($0) }
        if mixStarters {
            let pool = friends.map { ($0, 1.0) } + starters.map { ($0, 0.6) }
            if !pool.isEmpty {
                var x = rng.unit() * pool.reduce(0) { $0 + $1.1 }
                for (c, w) in pool {
                    x -= w
                    if x < 0 { return c }
                }
                return pool[pool.count - 1].0
            }
            return own.isEmpty ? nil : rng.pick(own)
        }
        for tier in [friends, starters, own] where !tier.isEmpty { return rng.pick(tier) }
        return nil
    }

    /// Draws a card for the chosen player: friends' cards first (never your own while theirs remain), then the
    /// starter deck, then your own; no repeats until a kind is used up, then it reshuffles.
    mutating func draw(_ kind: SpinTheBottleKind, for chosen: Int, using rng: inout SeededRandom) -> Draw {
        var reshuffled = false
        var pick = candidate(kind, for: chosen, using: &rng)
        if pick == nil {
            let ids = Set((cards + SpinTheBottleDeck.all).filter { $0.kind == kind }.map(\.id))
            used.subtract(ids)
            reshuffled = true
            pick = candidate(kind, for: chosen, using: &rng)
        }
        let card = pick ?? (cards.filter { $0.kind == kind } + starterPool(kind)).first ?? SpinTheBottleDeck.cards(kind)[0]
        used.insert(card.id)
        lastCard = card.id
        return Draw(card: card, reshuffled: reshuffled)
    }

    /// Players sheet "Reshuffle cards": every card can come up again.
    mutating func reshuffle() {
        used = []
        lastCard = nil
    }

    /// Play Again: same players, seats and colours; fresh cards, counts and marks; setup walks through everyone.
    mutating func playAgainSamePlayers() {
        cards = []
        used = []
        lastCard = nil
        for i in players.indices { players[i].timesChosen = 0 }
        spinner = nil
        previousSpinner = nil
        spins = 0
        keepGoing = false
        started = false
        setupCursor = 0
        pendingReveal = nil
    }
}

/// Saves the game in the extension's own defaults (truths and dares never leave this phone or reach the App
/// Group). A save older than 12 hours, or from another schema, is dropped.
enum SpinTheBottleSave {
    static let key = "stb.game.v1"
    static let maxAge: TimeInterval = 12 * 60 * 60

    private struct Envelope: Codable {
        var savedAt: Date
        var model: SpinTheBottleModel
    }

    static func load(defaults: UserDefaults = .standard, now: Date = Date()) -> SpinTheBottleModel? {
        guard let data = defaults.data(forKey: key) else { return nil }
        guard let env = try? JSONDecoder().decode(Envelope.self, from: data),
              env.model.schema == SpinTheBottleModel.schemaVersion,
              now.timeIntervalSince(env.savedAt) < maxAge, env.savedAt.timeIntervalSince(now) < 60 else {
            clear(defaults: defaults)
            return nil
        }
        return env.model
    }

    static func save(_ model: SpinTheBottleModel, defaults: UserDefaults = .standard, now: Date = Date()) {
        guard let data = try? JSONEncoder().encode(Envelope(savedAt: now, model: model)) else { return }
        defaults.set(data, forKey: key)
    }

    static func clear(defaults: UserDefaults = .standard) { defaults.removeObject(forKey: key) }
}
