import UIKit
import SpriteKit

/// LAB-ONLY demo of a LIVE group game (docs/specs/LIVE_PLAY.md), hidden, never shipped (the Lab app only): seats take
/// turns adding 1–3 to a shared total, whoever reaches 30 wins; a timeout skips the seat (+1 strike), 3 strikes
/// remove it, the last seat standing wins. It exists so the core lobby / live host / timer hooks can be watched in
/// the Lab (`-game lab-count -labLobby 4`, `-labLive bots -labSeats 5 -labIdle 2`) and as a reference for live stages.
enum LabCountRules: GameRules {
    struct State: Codable, Equatable {
        var seats: Int
        var total = 0
        var turn = 0
        var strikes: [Int]
        var removed: [Bool]
        var winner: Int?
    }
    struct Move: Codable, Equatable {
        var n: Int
        var cl: Int?
    }
    static let target = 30

    static func newMatch(_ setup: MatchSetup) -> State {
        let n = max(1, min(8, setup.seats))
        return State(seats: n, strikes: Array(repeating: 0, count: n), removed: Array(repeating: false, count: n))
    }
    static func validate(_ move: Move, by seat: Seat, in s: State) -> MoveCheck {
        guard s.winner == nil, s.turn == seat, seat >= 0, seat < s.seats else { return .illegal("not your turn") }
        if let c = move.cl { return move.n == 0 && c >= 0 && c < s.seats && c != seat ? .ok : .illegal("bad timeout") }
        return (1...3).contains(move.n) ? .ok : .illegal("add 1 to 3")
    }
    static func apply(_ move: Move, by seat: Seat, to state: State) -> State {
        var s = state
        if move.cl != nil {
            s.strikes[seat] += 1
            if s.strikes[seat] >= 3 { s.removed[seat] = true }
        } else {
            s.strikes[seat] = 0
            s.total += move.n
            if s.total >= target { s.winner = seat; return s }
        }
        let active = (0..<s.seats).filter { !s.removed[$0] }
        if active.count <= 1 { s.winner = active.first ?? seat; return s }
        var next = seat
        repeat { next = (next + 1) % s.seats } while s.removed[next]
        s.turn = next
        return s
    }
    static func phase(of s: State) -> MatchPhase { s.winner.map { .finished(.win($0)) } ?? .turn(s.turn) }
    static func scoreboard(of s: State) -> Scoreboard {
        Scoreboard(lines: (0..<s.seats).map { .init(score: s.removed[$0] ? "Out" : "\(s.strikes[$0])/3") },
                   status: s.winner == nil ? "Total \(s.total) of \(target)" : "Total \(s.total)")
    }
    static func botMove(for seat: Seat, in s: State, rng: inout SeededRandom) -> Move {
        let need = target - s.total
        return Move(n: need <= 3 ? need : 1 + Int(rng.next() % 3))
    }
    static func timeoutMove(for seat: Seat, claimedBy: Seat) -> Move? { Move(n: 0, cl: claimedBy) }
    static func isTimeout(_ move: Move) -> Bool { move.cl != nil }
}

final class LabCountGame: NSObject, GamePlugin {
    typealias Rules = LabCountRules
    static let descriptor = GameDescriptor(id: "lab-count", name: "Count to 30", tagline: "Live group demo (Lab only)",
                                           category: .new, seats: 8, accent: 0x7FE0C2, sortKey: 999, isHidden: true,
                                           live: LivePlay(minSeats: 2, turnSeconds: 25))
    static var supportsDaylight: Bool { true }
    @MainActor static func makeStage() -> GameStage<LabCountRules> { LabCountStage() }
    @MainActor static func drawIcon(in ctx: CGContext, rect: CGRect) {
        FlatArt.sky(ctx, rect)
        let r = rect.width * 0.3
        let c = CGPoint(x: rect.midX, y: rect.midY)
        ctx.setStrokeColor(Theme.P.mint.cgColor)
        ctx.setLineWidth(rect.width * 0.07)
        ctx.setLineCap(.round)
        ctx.addArc(center: c, radius: r, startAngle: -.pi / 2, endAngle: .pi * 1.1, clockwise: false)
        ctx.strokePath()
        let s = "30" as NSString
        let attrs: [NSAttributedString.Key: Any] = [.font: Theme.digits(rect.width * 0.26, .heavy), .foregroundColor: Theme.P.text]
        let size = s.size(withAttributes: attrs)
        s.draw(at: CGPoint(x: c.x - size.width / 2, y: c.y - size.height / 2), withAttributes: attrs)
    }
}

/// The demo table: seats on an arc (avatar, name, strikes, a 25 s timer ring on whoever must act), the total in the
/// middle, +1 / +2 / +3 buttons when it's my turn (or my claim).
final class LabCountStage: GameStage<LabCountRules> {
    override var hidesHUD: Bool { true }
    private let total = SKLabelNode(fontNamed: Theme.skFontName(.heavy))
    private let caption = SKLabelNode(fontNamed: Theme.skFontName(.semibold))
    private var seatNodes: [SKNode] = []
    private var buttons: [SKShapeNode] = []
    private let timer = SKShapeNode()
    private var turnSeat: Seat?
    private var deadline: Date?

    override func setUp() {
        backgroundColor = Theme.P.skyTop
        total.fontSize = 96
        total.fontColor = Theme.P.text
        total.verticalAlignmentMode = .center
        caption.fontSize = 13
        caption.fontColor = Theme.P.textDim
        timer.lineWidth = 3
        timer.strokeColor = Theme.P.mint
        timer.lineCap = .round
        timer.zPosition = 3
        for n in [total, caption, timer] as [SKNode] { addChild(n) }
        for k in 1...3 {
            let b = SKShapeNode(rectOf: CGSize(width: 86, height: 56), cornerRadius: 28)
            b.name = "add\(k)"
            let l = SKLabelNode(fontNamed: Theme.skFontName(.bold))
            l.text = "+\(k)"
            l.fontSize = 24
            l.verticalAlignmentMode = .center
            l.name = b.name
            b.addChild(l)
            addChild(b)
            buttons.append(b)
        }
    }

    override func layoutStage() {
        let a = playArea
        total.position = CGPoint(x: a.midX, y: a.midY + 10)
        caption.position = CGPoint(x: a.midX, y: a.midY - 52)
        for (i, b) in buttons.enumerated() { b.position = CGPoint(x: a.midX + CGFloat(i - 1) * 100, y: a.minY + 70) }
        if let s = shownState { show(s) }
    }

    override func show(_ s: LabCountRules.State) {
        total.text = "\(s.total)"
        caption.attributedText = Theme.label(s.winner == nil ? "TOTAL · FIRST TO 30" : "FINAL TOTAL", size: 12, color: Theme.P.textDim)
        seatNodes.forEach { $0.removeFromParent() }
        seatNodes = (0..<s.seats).map { seat in
            let node = SKNode()
            let ring = SKShapeNode(circleOfRadius: 25)
            ring.strokeColor = color(for: seat)
            ring.lineWidth = s.turn == seat && s.winner == nil ? 3 : 1.5
            ring.fillColor = Theme.P.card
            node.addChild(ring)
            if let img = avatarImage(for: seat, diameter: 44) {
                node.addChild(SKSpriteNode(texture: SKTexture(image: img), size: CGSize(width: 44, height: 44)))
            }
            let name = SKLabelNode(fontNamed: Theme.skFontName(.semibold))
            name.text = seat < playerNames.count ? playerNames[seat] : "Player \(seat + 1)"
            name.fontSize = 12
            name.fontColor = Theme.P.textDim
            name.position = CGPoint(x: 0, y: -42)
            node.addChild(name)
            let strikes = SKLabelNode(fontNamed: Theme.skFontName(.bold))
            strikes.text = s.removed[seat] ? "Removed" : String(repeating: "•", count: s.strikes[seat])
            strikes.fontSize = 12
            strikes.fontColor = Theme.P.rose
            strikes.position = CGPoint(x: 0, y: -57)
            node.addChild(strikes)
            node.alpha = s.removed[seat] ? 0.35 : 1
            node.position = seatPosition(seat, of: s.seats)
            addChild(node)
            return node
        }
        updateButtons()
        drawTimer()
    }

    private func seatPosition(_ seat: Seat, of n: Int) -> CGPoint {
        let a = playArea
        let t = n == 1 ? 0.5 : CGFloat(seat) / CGFloat(n - 1)
        let angle = CGFloat.pi * (0.92 - 0.84 * t)
        return CGPoint(x: a.midX + cos(angle) * a.width * 0.4, y: a.maxY - 150 + sin(angle) * 90)
    }

    override func inputEnabledChanged() { updateButtons() }

    private func updateButtons() {
        for b in buttons {
            b.fillColor = isInputEnabled ? Theme.P.mint : Theme.P.card
            b.strokeColor = Theme.P.cardEdge
            (b.children.first as? SKLabelNode)?.fontColor = isInputEnabled ? Theme.Dusk.ink : Theme.P.textFaint
        }
    }

    override func liveTurnChanged(seat: Seat?, deadline: Date?) {
        turnSeat = seat
        self.deadline = deadline
        drawTimer()
    }

    private func drawTimer() {
        guard let seat = turnSeat, let d = deadline, let s = shownState, seat < s.seats else { timer.path = nil; return }
        let left = max(0, d.timeIntervalSinceNow) / 25
        let p = UIBezierPath(arcCenter: .zero, radius: 30, startAngle: .pi / 2, endAngle: .pi / 2 - CGFloat(left) * 2 * .pi, clockwise: false)
        timer.path = p.cgPath
        timer.position = seatPosition(seat, of: s.seats)
        timer.strokeColor = left < 0.25 ? Theme.P.rose : Theme.P.mint
    }

    override func update(_ currentTime: TimeInterval) { drawTimer() }

    override func animate(_ move: LabCountRules.Move, by seat: Seat, from before: LabCountRules.State, to after: LabCountRules.State,
                          isReplay: Bool, completion: @escaping () -> Void) {
        show(after)
        total.setScale(move.cl == nil ? 1.18 : 0.9)
        total.run(Motion.springScale(to: 1, duration: 0.5)) { completion() }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isInputEnabled, let t = touches.first else { return }
        let names = nodes(at: t.location(in: self)).compactMap(\.name)
        if let k = names.first(where: { $0.hasPrefix("add") }).flatMap({ Int($0.dropFirst(3)) }) {
            haptic()
            submit(.init(n: k))
        }
    }
}
