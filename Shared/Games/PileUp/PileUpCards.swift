import Foundation

/// Pile Up — the card model (pure, UI-free). See docs/specs/PILE_UP.md.
///
/// 123 cards, each identified by a stable Int id (the only thing a Move ever carries):
///   ids   0..<108  four colors x 27: per color `0` x1, `1`-`9` x2, Skip x2, Reverse x2, `+2` x2, `+4` x1, `+6` x1
///   ids 108..<112  Wild x4 (pick a color)
///   ids 112..<116  `+8` wild x4 (pick a color, draw card)
///   ids 116..<123  Dump x7 (wild, pick a color, then shed every card of that color)
/// Colors: 0 coral red, 1 sun yellow, 2 leaf green, 3 sky blue. Wild cards have color -1.

/// What a card does.
enum PileUpKind: Int, Codable, CaseIterable {
    case number = 0
    case skip
    case reverse
    /// Colored draw card: `value` is 2, 4 or 6.
    case draw
    case wild
    /// The `+8` wild draw card (`value` 8).
    case wildDraw
    case dump
}

struct PileUpCard: Equatable {
    let id: Int
    let kind: PileUpKind
    /// 0...3, or -1 for the three wild kinds.
    let color: Int
    /// Number 0...9 for `.number`, draw amount for `.draw` / `.wildDraw`, 0 otherwise.
    let value: Int

    var isWild: Bool { kind == .wild || kind == .wildDraw || kind == .dump }
    /// The amount this card adds to a pending stack (0 = not a draw card).
    var drawValue: Int { kind == .draw || kind == .wildDraw ? value : 0 }
    var isDrawCard: Bool { drawValue > 0 }

    /// Same symbol = same number, or the same colored action (Skip/Reverse/+2/+4/+6). Wilds never match by symbol
    /// (they are playable anyway).
    func sameSymbol(as other: PileUpCard) -> Bool {
        guard !isWild, !other.isWild, kind == other.kind else { return false }
        return kind == .skip || kind == .reverse || value == other.value
    }

    /// Short debug/accessibility label, e.g. "coral 7", "sky +4", "+8", "Dump".
    var label: String {
        let c = color >= 0 ? PileUpCards.colorNames[color] + " " : ""
        switch kind {
        case .number: return c + "\(value)"
        case .skip: return c + "Skip"
        case .reverse: return c + "Reverse"
        case .draw: return c + "+\(value)"
        case .wild: return "Wild"
        case .wildDraw: return "+8"
        case .dump: return "Dump"
        }
    }
}

enum PileUpCards {
    static let count = 123
    static let colorCount = 4
    static let perColor = 27
    static let handSize = 7
    static let colorNames = ["coral", "sun", "leaf", "sky"]

    static let firstWild = 108
    static let firstWildDraw = 112
    static let firstDump = 116

    /// Every card, indexed by id (`all[id].id == id`).
    static let all: [PileUpCard] = (0..<count).map(make)

    /// The card for `id`, or nil for any out-of-range Int (never traps on hostile input).
    static func card(_ id: Int) -> PileUpCard? {
        guard id >= 0, id < count else { return nil }
        return all[id]
    }

    private static func make(_ id: Int) -> PileUpCard {
        if id >= firstDump { return PileUpCard(id: id, kind: .dump, color: -1, value: 0) }
        if id >= firstWildDraw { return PileUpCard(id: id, kind: .wildDraw, color: -1, value: 8) }
        if id >= firstWild { return PileUpCard(id: id, kind: .wild, color: -1, value: 0) }
        let color = id / perColor, i = id % perColor
        switch i {
        case 0: return PileUpCard(id: id, kind: .number, color: color, value: 0)
        case 1...18: return PileUpCard(id: id, kind: .number, color: color, value: (i + 1) / 2)
        case 19, 20: return PileUpCard(id: id, kind: .skip, color: color, value: 0)
        case 21, 22: return PileUpCard(id: id, kind: .reverse, color: color, value: 0)
        case 23, 24: return PileUpCard(id: id, kind: .draw, color: color, value: 2)
        case 25: return PileUpCard(id: id, kind: .draw, color: color, value: 4)
        default: return PileUpCard(id: id, kind: .draw, color: color, value: 6)
        }
    }

    /// Ids of the cards matching a description (handy for tests and Lab scenes), in id order.
    static func ids(_ kind: PileUpKind, color: Int? = nil, value: Int? = nil) -> [Int] {
        all.filter { $0.kind == kind && (color == nil || $0.color == color) && (value == nil || $0.value == value) }
            .map(\.id)
    }

    /// The full deck shuffled from the match seed (stream 0). Array END = top of the pile.
    static func shuffledDeck(seed: MatchSeed) -> [Int] {
        var deck = Array(0..<count)
        var rng = SeededRandom(seed: seed, stream: 0)
        rng.shuffle(&deck)
        return deck
    }
}
