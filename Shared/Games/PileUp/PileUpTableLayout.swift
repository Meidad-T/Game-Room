import UIKit
import SpriteKit

/// Card id -> face, hand sorting and the table geometry for one scene size / seat arrangement (pure math, no nodes).
enum PileUpLook {
    /// The face of card `id`; wilds show `chosen` (nil = unpicked wheel / grey Dump).
    static func face(_ id: Int, chosen: Int? = nil) -> PileUpFace? {
        guard let c = PileUpCards.card(id) else { return nil }
        switch c.kind {
        case .number: return .number(c.value, color: c.color)
        case .skip: return .skip(color: c.color)
        case .reverse: return .reverse(color: c.color)
        case .draw: return .draw(c.value, color: c.color)
        case .wild: return .wild(chosen: chosen)
        case .wildDraw: return .wildDraw(chosen: chosen)
        case .dump: return .dump(filled: chosen)
        }
    }

    /// Display order of a hand: by color (coral, sun, leaf, sky), then numbers, actions, draw cards; wilds last.
    static func sorted(_ hand: [Int]) -> [Int] {
        func key(_ id: Int) -> (Int, Int, Int, Int) {
            guard let c = PileUpCards.card(id) else { return (9, 0, 0, id) }
            let group = c.isWild ? 4 : c.color
            return (group, c.kind.rawValue, c.value, id)
        }
        return hand.sorted { key($0) < key($1) }
    }

    /// A stable small tilt / offset for a card on the discard pile (so the pile looks hand-placed, never random).
    static func pilePose(_ id: Int, depth: Int) -> (dx: CGFloat, dy: CGFloat, rot: CGFloat) {
        let h = (id &* 2_654_435_761) & 0xFFFF
        let rot = (CGFloat(h % 23) - 11) * 0.016
        let dx = CGFloat((h >> 5) % 7) - 3
        let dy = CGFloat((h >> 9) % 5) - 2
        return depth == 0 ? (dx * 0.5, dy * 0.5, rot * 0.6) : (dx * 1.6, dy * 1.6, rot * 1.4)
    }
}

/// Where everything sits for one scene size (scene coordinates, y up).
struct PileUpTableLayout {
    let size: CGSize
    let area: CGRect
    /// Opponent seats left -> right along the top arc (the next seat in play order is on the left).
    let others: [Seat]
    let chipD: CGFloat
    let chipSpacing: CGFloat
    let seatPoints: [Seat: CGPoint]
    let arcBottom: CGFloat
    let pileW: CGFloat
    let pileH: CGFloat
    let center: CGPoint
    let deck: CGPoint
    let discard: CGPoint
    let handW: CGFloat
    let handH: CGFloat
    let handY: CGFloat
    let timerY: CGFloat
    let doneY: CGFloat
    let statusY: CGFloat
    let toastY: CGFloat
    /// Direction-arrow ellipse radii around the piles.
    let arrowsR: CGFloat
    let arrowsRY: CGFloat
    /// Felt oval for `PileUpArt.table` (UIKit coordinates).
    let felt: CGRect

    init(size: CGSize, area: CGRect, seats: Int, me: Seat?) {
        self.size = size
        self.area = area
        let n = max(1, seats)
        if let me, me < n { others = (1..<n).map { (me + $0) % n } } else { others = Array(0..<n) }
        let k = max(1, others.count)
        let W = area.width, top = area.maxY
        let tall = area.height > 700
        let short = area.height < 560
        // Opponent chips: as big as the row allows.
        let rowW = W - 16
        let spacing = k <= 2 ? min(150, rowW / 2) : rowW / CGFloat(k)
        var d: CGFloat = k <= 3 ? 54 : k <= 5 ? 48 : 44
        d = min(d, spacing - 12)
        if tall { d += 4 }
        if short { d *= 0.9 }
        chipD = d.rounded()
        chipSpacing = spacing
        let depth: CGFloat = k <= 2 ? 10 : tall ? 34 : 24
        let topY = top - 10 - chipD / 2
        var pts: [Seat: CGPoint] = [:]
        for (i, seat) in others.enumerated() {
            let x: CGFloat
            if k == 1 { x = area.midX } else if k == 2 { x = area.midX + (i == 0 ? -1 : 1) * spacing * 0.55 } else {
                x = area.minX + 8 + (CGFloat(i) + 0.5) * spacing
            }
            let u = (x - area.midX) / (W / 2)
            pts[seat] = CGPoint(x: x, y: topY - depth * u * u)
        }
        seatPoints = pts
        arcBottom = topY - chipD / 2 - 40 - (k <= 2 ? depth * 0.3 : depth)
        // My hand.
        handW = min(80, max(56, (W * (tall ? 0.18 : 0.165)).rounded()))
        handH = (handW * 1.42).rounded()
        handY = area.minY + 16 + handH / 2 + (tall ? 18 : 4)
        timerY = handY + handH / 2 + handH * 0.12 + 16
        doneY = timerY + 26
        // The center: deck + discard between the arc and the hand.
        let spanTop = arcBottom - 30, spanBottom = doneY + 26
        let room = max(120, spanTop - spanBottom)
        pileW = min(96, max(54, min((W * (tall ? 0.22 : 0.2)).rounded(), (room - 70) / 2)))
        pileH = (pileW * 1.42).rounded()
        let cy = (spanTop + spanBottom) / 2 + pileH * 0.08
        center = CGPoint(x: area.midX, y: cy)
        deck = CGPoint(x: area.midX - pileW * 0.86, y: cy)
        discard = CGPoint(x: area.midX + pileW * 0.86, y: cy)
        arrowsR = min(W * 0.44, pileW * 2.3)
        arrowsRY = pileH * 0.7
        statusY = cy - arrowsRY - 14
        toastY = min(arcBottom - 4, cy + arrowsRY + 22)
        // Felt: the opponents sit on its top edge, the hand overlaps its bottom edge.
        let feltTopY = topY + chipD * 0.1, feltBottomY = handY - handH * 0.1
        let fw = size.width * 1.4
        felt = CGRect(x: (size.width - fw) / 2, y: size.height - feltTopY, width: fw, height: feltTopY - feltBottomY)
    }

    /// The radius of the current-color ring around the discard pile.
    var ringRadius: CGFloat { pileH * 0.66 }

    // MARK: Hand

    struct Fan {
        var points: [CGPoint]
        var rotations: [CGFloat]
        /// > 0 when the hand is wider than the screen (horizontal scroll range).
        var scrollMax: CGFloat
    }

    /// Fan slots for `n` cards (hand-layer coordinates = scene coordinates before scrolling).
    func fan(_ n: Int) -> Fan {
        guard n > 0 else { return Fan(points: [], rotations: [], scrollMax: 0) }
        let margin: CGFloat = 12
        let avail = area.width - margin * 2
        let maxStep = handW * 0.64, minStep = handW * 0.42
        var step = n > 1 ? min(maxStep, (avail - handW) / CGFloat(n - 1)) : 0
        var scroll: CGFloat = 0
        if n > 1 && step < minStep {
            step = minStep
            scroll = handW + step * CGFloat(n - 1) - avail
        }
        let total = handW + step * CGFloat(n - 1)
        let x0 = scroll > 0 ? area.minX + margin + handW / 2 : area.midX - total / 2 + handW / 2
        let mid = CGFloat(n - 1) / 2
        let tilt = scroll > 0 ? 0 : min(0.07, 0.42 / CGFloat(max(n, 1)))
        let drop = scroll > 0 ? 0 : min(14, CGFloat(n) * 1.6)
        var pts: [CGPoint] = [], rots: [CGFloat] = []
        for i in 0..<n {
            let u = mid > 0 ? (CGFloat(i) - mid) / mid : 0
            pts.append(CGPoint(x: x0 + CGFloat(i) * step, y: handY - drop * u * u))
            rots.append(-(CGFloat(i) - mid) * tilt)
        }
        return Fan(points: pts, rotations: rots, scrollMax: scroll)
    }

    /// The touch zone of the hand (for scrolling and Messages' resize gesture).
    var handZone: CGRect {
        CGRect(x: area.minX, y: area.minY, width: area.width, height: handY + handH * 0.75 - area.minY)
    }
}
