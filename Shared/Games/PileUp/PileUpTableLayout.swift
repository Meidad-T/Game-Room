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


/// Where everything sits for one scene size and seat count (scene coordinates, y up). The table is a top-down card
/// table: the far seats sit on the upper rail (and down its sides when there are many), the draw + discard piles in
/// the lamp pool in the middle, my hand along the near rail. Pure math, no nodes.
struct PileUpTableLayout {
    struct SeatGeo {
        /// Plate center.
        var plate: CGPoint
        /// Direction the seat faces (toward the piles), radians.
        var facing: CGFloat
        /// Distance from the plate center to the near end of the fan of card backs (clears the name label).
        var fanStart: CGFloat
        /// Middle of the fan (flights land here; the turn light pool sits here).
        var fanCenter: CGPoint
        /// Where the turn arrow arrives for this seat (angle on the arrow track).
        var trackAngle: CGFloat
        /// Name label: offset from the plate and horizontal alignment (-1 left, 0 center, 1 right).
        var nameOffset: CGPoint
        var nameAlign: Int
        /// The widest the fan may spread (it gets tighter, never wider, so neighbours' fans don't collide).
        var fanMaxWidth: CGFloat
    }

    struct HandSlots {
        var points: [CGPoint] = []
        var rotations: [CGFloat] = []
        var z: [CGFloat] = []
        var scale: CGFloat = 1
        var rows = 0
    }

    let size: CGSize
    let area: CGRect
    /// Opponents in play order after me (the next seat sits on my left, so play runs clockwise).
    let others: [Seat]
    let seatGeo: [Seat: SeatGeo]
    let plateD: CGFloat
    let fanW: CGFloat
    let fanH: CGFloat
    let nameWidth: CGFloat
    /// The table for the backdrop texture (UIKit coordinates).
    let table: PileUpArt.TableSpec
    let pileW: CGFloat
    let pileH: CGFloat
    let center: CGPoint
    let deck: CGPoint
    let discard: CGPoint
    let chipD: CGFloat
    /// The current-color chip (resting on the discard's lower-left corner, like a marker on the wild).
    let colorChip: CGPoint
    /// Top-face center of the bottom chip of the pending stack tower (the pot, in the gap between the piles).
    let stackBase: CGPoint
    let handW: CGFloat
    let handH: CGFloat
    /// Center of the bottom hand row at full card size.
    let handBottomY: CGFloat
    /// The highest a lifted card's top edge may reach (below the prompt row).
    let handTopLimit: CGFloat
    let promptY: CGFloat
    let timerY: CGFloat
    let doneY: CGFloat
    let toastY: CGFloat
    /// The turn arrow's track: an egg around the piles (taller toward the far seats).
    let trackCenter: CGPoint
    let trackRX: CGFloat
    let trackRYTop: CGFloat
    let trackRYBottom: CGFloat
    /// My side (the near rail): the track angle and the center of my turn glow.
    static let meAngle = -CGFloat.pi / 2
    let meGlow: CGPoint

    init(size: CGSize, area: CGRect, seats: Int, me: Seat?) {
        self.size = size
        self.area = area
        let n = max(1, seats)
        if let me, me < n { others = (1..<n).map { (me + $0) % n } } else { others = Array(0..<n) }
        let k = max(1, others.count)
        let W = size.width, H = size.height, midX = area.midX
        let tall = area.height > 700, short = area.height < 600
        plateD = ((k <= 2 ? 54 : k == 3 ? 50 : k <= 5 ? 44 : 40) * (short ? 0.9 : 1)).rounded()
        fanW = ((k <= 2 ? 32 : k == 3 ? 29 : k <= 5 ? 25 : 22) * (short ? 0.92 : 1)).rounded()
        fanH = (fanW * 1.42).rounded()
        handW = min(92, max(62, (area.width * (short ? 0.19 : tall ? 0.21 : 0.2)).rounded()))
        handH = (handW * 1.42).rounded()
        pileW = min(120, max(70, (area.width * (short ? 0.22 : tall ? 0.29 : 0.25)).rounded()))
        pileH = (pileW * 1.42).rounded()
        let rail = min(22, max(15, (W * 0.05).rounded()))

        // The table: its top rail carries the far seats; my cards overlap the near rail.
        let topRail = area.maxY - plateD / 2 - 4
        let outer = CGRect(x: 4, y: area.minY + handH * 0.3, width: W - 8, height: topRail + rail / 2 - area.minY - handH * 0.3)
        let radius = min(outer.width / 2, outer.height / 2) * 0.94

        // Vertical bands: hand (room for ~2 rows) | prompt | piles | toast | far seats.
        let lift = handH * 0.12
        let handBottomY = area.minY + 8 + handH / 2
        let reserve = handBottomY + handH / 2 + lift + handH * (tall ? 0.42 : short ? 0.22 : 0.32)
        let nameGap: CGFloat = 17
        let topInner = topRail - plateD / 2 - 4 - nameGap - fanH - 6
        let low = reserve + 64 + pileH / 2, high = topInner - 26 - pileH / 2
        let cy = (low + (high - low) * (k <= 2 ? 0.4 : 0.2)).rounded()
        center = CGPoint(x: area.midX, y: cy)
        // Deck | the pot (the pending stack's chip tower, in the gap) | discard (the color chip rests on its corner).
        deck = CGPoint(x: area.midX - pileW * 0.76, y: cy)
        discard = CGPoint(x: area.midX + pileW * 0.76, y: cy)
        chipD = (pileW * 0.36).rounded()
        colorChip = CGPoint(x: discard.x - pileW * 0.24, y: cy - pileH * 0.3)
        stackBase = CGPoint(x: area.midX, y: cy - pileH * 0.16)
        trackCenter = center
        trackRX = max(pileW * 1.5, W / 2 - plateD * 0.5 - 40)
        trackRYTop = max(pileH * 0.8, topInner - 18 - cy)
        // Under the piles: the prompt and the timer, then the arrow's track (it rests right above my cards on my turn),
        // the Dump "Done" capsule under that.
        promptY = cy - pileH / 2 - 27
        timerY = promptY - 14
        trackRYBottom = pileH / 2 + 58
        doneY = cy - trackRYBottom - 26
        handTopLimit = cy - trackRYBottom - 10
        toastY = min(cy + pileH / 2 + 22, topInner - 8)
        meGlow = CGPoint(x: area.midX, y: handBottomY + handH * 0.62)
        nameWidth = k <= 3 ? 110 : max(52, min(86, W / CGFloat(k) + 6))

        // Seats along the rail's centerline, from the left side (above the piles) over the top to the right side.
        let C = outer.insetBy(dx: rail / 2, dy: rail / 2), rc = radius - rail / 2
        let arcY = C.maxY - rc
        let yLow = cy + pileH / 2 + 4
        let y0 = min(yLow, arcY)
        var line: [CGPoint] = []
        let steps = 48
        for i in 0...steps { line.append(CGPoint(x: C.minX, y: y0 + (arcY - y0) * CGFloat(i) / CGFloat(steps))) }
        for i in 1...steps {
            let a = CGFloat.pi - CGFloat.pi / 2 * CGFloat(i) / CGFloat(steps)
            line.append(CGPoint(x: C.minX + rc + rc * cos(a), y: arcY + rc * sin(a)))
        }
        for i in 0...steps {
            let a = CGFloat.pi / 2 - CGFloat.pi / 2 * CGFloat(i) / CGFloat(steps)
            line.append(CGPoint(x: C.maxX - rc + rc * cos(a), y: arcY + rc * sin(a)))
        }
        for i in 1...steps { line.append(CGPoint(x: C.maxX, y: arcY - (arcY - y0) * CGFloat(i) / CGFloat(steps))) }
        line = line.filter { $0.y >= yLow - 0.5 }
        var cum: [CGFloat] = [0]
        for i in 1..<max(1, line.count) { cum.append(cum[i - 1] + hypot(line[i].x - line[i - 1].x, line[i].y - line[i - 1].y)) }
        let total = cum.last ?? 0
        func point(at s: CGFloat) -> CGPoint {
            guard line.count > 1 else { return line.first ?? CGPoint(x: midX, y: topRail) }
            var i = 1
            while i < line.count - 1 && cum[i] < s { i += 1 }
            let a = line[i - 1], b = line[i], seg = max(0.001, cum[i] - cum[i - 1])
            let u = min(1, max(0, (s - cum[i - 1]) / seg))
            return CGPoint(x: a.x + (b.x - a.x) * u, y: a.y + (b.y - a.y) * u)
        }
        let frac: CGFloat = k == 1 ? 0 : k == 2 ? 0.42 : k == 3 ? 0.62 : k == 4 ? 0.8 : k == 5 ? 0.92 : 1
        let span = max(0, total - plateD * 1.4) * frac
        let d = plateD
        var geo: [Seat: SeatGeo] = [:]
        let focus = CGPoint(x: area.midX, y: cy + pileH * 0.5)
        for (i, seat) in others.enumerated() {
            let s = k == 1 ? total / 2 : total / 2 - span / 2 + span * CGFloat(i) / CGFloat(k - 1)
            var p = point(at: s)
            p.x = min(W - d / 2 - 3, max(d / 2 + 3, p.x))
            p.y = min(area.maxY - d / 2 - 2, p.y)
            let facing = p.y < focus.y + 4 ? (p.x < area.midX ? 0 : .pi) : atan2(focus.y - p.y, focus.x - p.x)
            let fanStart = d / 2 + 4 + nameGap * max(0, -sin(facing))
            let reach = fanStart + fanH * 0.55
            let fc = CGPoint(x: p.x + cos(facing) * reach, y: p.y + sin(facing) * reach)
            let ty = fc.y - cy
            let angle = atan2(ty / (ty >= 0 ? trackRYTop : trackRYBottom), (fc.x - area.midX) / trackRX)
            // Names sit under the plate; at the screen edges they align to the plate's outer side so they stay visible.
            var align = 0
            var nx: CGFloat = 0
            if p.x - nameWidth / 2 < 4 { align = -1; nx = max(4, p.x - d / 2) - p.x }
            if p.x + nameWidth / 2 > W - 4 { align = 1; nx = min(W - 4, p.x + d / 2) - p.x }
            geo[seat] = SeatGeo(plate: p, facing: facing, fanStart: fanStart, fanCenter: fc, trackAngle: angle,
                                nameOffset: CGPoint(x: nx, y: -d / 2 - 9), nameAlign: align, fanMaxWidth: fanW * 4.6)
        }
        for (i, seat) in others.enumerated() {
            guard let g = geo[seat] else { continue }
            var gapToNext = CGFloat.greatestFiniteMagnitude
            for j in [i - 1, i + 1] where j >= 0 && j < others.count {
                if let o = geo[others[j]] { gapToNext = min(gapToNext, hypot(o.fanCenter.x - g.fanCenter.x, o.fanCenter.y - g.fanCenter.y)) }
            }
            geo[seat]?.fanMaxWidth = max(fanW * 1.6, min(fanW * 4.6, gapToNext * 0.86))
        }
        seatGeo = geo
        table = PileUpArt.TableSpec(outer: CGRect(x: outer.minX, y: H - outer.maxY, width: outer.width, height: outer.height),
                                    radius: radius, rail: rail, lamp: CGPoint(x: midX, y: H - cy))
        self.handBottomY = handBottomY
    }

    // MARK: Hand

    /// Slots for `n` cards: one gently fanned row while they fit, then as many flat overlapping rows as needed (the
    /// bottom row in front, extras in the lower rows); cards shrink only if even tight rows can't fit under `topLimit`.
    func hand(_ n: Int, topLimit: CGFloat? = nil) -> HandSlots {
        var out = HandSlots()
        guard n > 0 else { return out }
        let limit = topLimit ?? handTopLimit
        let margin: CGFloat = 8
        let avail = area.width - margin * 2
        func capacity(_ w: CGFloat) -> Int { max(1, 1 + Int((avail - w) / (w * 0.44))) }
        var scale: CGFloat = 1
        for _ in 0..<6 {
            let w = handW * scale, h = handH * scale
            let rows = (n + capacity(w) - 1) / capacity(w)
            if rows == 1 { break }
            let room = limit - h * 0.12 - (area.minY + 8 + h)
            let need = CGFloat(rows - 1) * h * 0.3
            if room >= need { break }
            scale = max(0.55, scale * max(0.85, room / need))
            if scale <= 0.55 { break }
        }
        let w = handW * scale, h = handH * scale
        let rows = (n + capacity(w) - 1) / capacity(w)
        let bottomY = area.minY + 8 + h / 2
        let room = limit - h * 0.12 - (bottomY + h / 2)
        let rowStep = rows > 1 ? min(h * 0.56, max(h * 0.26, room / CGFloat(rows - 1))) : 0
        let base = n / rows, extra = n % rows
        for r in 0..<rows {
            let c = base + (r >= rows - extra ? 1 : 0)
            let y = bottomY + CGFloat(rows - 1 - r) * rowStep
            let step = c > 1 ? min(w * 0.7, (avail - w) / CGFloat(c - 1)) : 0
            let x0 = area.midX - (w + step * CGFloat(c - 1)) / 2 + w / 2
            let mid = CGFloat(c - 1) / 2
            let tilt = rows == 1 ? min(0.055, 0.34 / CGFloat(max(c, 1))) : 0
            let drop = rows == 1 ? min(7, CGFloat(c) * 1.2) : 0
            for i in 0..<c {
                let u = mid > 0 ? (CGFloat(i) - mid) / mid : 0
                out.points.append(CGPoint(x: x0 + CGFloat(i) * step, y: y - drop * u * u))
                out.rotations.append(-(CGFloat(i) - mid) * tilt)
                out.z.append(CGFloat(r) * 200 + CGFloat(i) * 10)
            }
        }
        out.scale = scale
        out.rows = rows
        return out
    }

    // MARK: Turn arrow

    func trackPoint(_ a: CGFloat) -> CGPoint {
        let ry = sin(a) >= 0 ? trackRYTop : trackRYBottom
        return CGPoint(x: trackCenter.x + trackRX * cos(a), y: trackCenter.y + ry * sin(a))
    }

    /// Outward unit normal of the track at angle `a`.
    private func trackNormal(_ a: CGFloat) -> CGVector {
        let ry = sin(a) >= 0 ? trackRYTop : trackRYBottom
        let n = CGVector(dx: cos(a) / trackRX, dy: sin(a) / ry)
        let len = max(0.000_001, hypot(n.dx, n.dy))
        return CGVector(dx: n.dx / len, dy: n.dy / len)
    }

    /// The turn arrow: a ribbon along the track from `tail` to `head` (radians, either direction) tapering toward the
    /// tail, ending in an arrowhead at `head`. `width` = ribbon width at the head. `hook` bends the last stretch
    /// outward by that many points, so the resting arrow points AT the player (their fan, or my cards). Scene coordinates.
    func arrowPath(tail: CGFloat, head: CGFloat, width: CGFloat, hook: CGFloat = 0) -> CGPath {
        let path = CGMutablePath()
        let span = head - tail
        guard abs(span) > 0.002 else { return path }
        let m = max(12, Int(abs(span) * 28))
        // Centerline, then normals from finite differences (the hook changes the direction near the head).
        let hookFrom = max(0, 1 - 0.42 / max(0.42, abs(span)))
        var c: [CGPoint] = []
        for j in 0...m {
            let u = CGFloat(j) / CGFloat(m), a = tail + span * u
            let p = trackPoint(a), n = trackNormal(a)
            let k = u > hookFrom ? pow((u - hookFrom) / (1 - hookFrom), 2) * hook : 0
            c.append(CGPoint(x: p.x + n.dx * k, y: p.y + n.dy * k))
        }
        func dir(_ j: Int) -> CGVector {
            let a = c[max(0, j - 1)], b = c[min(m, j + 1)]
            let len = max(0.000_001, hypot(b.x - a.x, b.y - a.y))
            return CGVector(dx: (b.x - a.x) / len, dy: (b.y - a.y) / len)
        }
        var left: [CGPoint] = [], right: [CGPoint] = []
        for j in 0...m {
            let u = CGFloat(j) / CGFloat(m), p = c[j], t = dir(j)
            let hw = width * (0.1 + 0.9 * pow(u, 0.75)) / 2
            left.append(CGPoint(x: p.x - t.dy * hw, y: p.y + t.dx * hw))
            right.append(CGPoint(x: p.x + t.dy * hw, y: p.y - t.dx * hw))
        }
        let p = c[m], t = dir(m)
        let hw = width * 1.3, hl = width * 2.2
        path.move(to: left[0])
        for q in left.dropFirst() { path.addLine(to: q) }
        path.addLine(to: CGPoint(x: p.x - t.dy * hw, y: p.y + t.dx * hw))
        path.addLine(to: CGPoint(x: p.x + t.dx * hl, y: p.y + t.dy * hl))
        path.addLine(to: CGPoint(x: p.x + t.dy * hw, y: p.y - t.dx * hw))
        for q in right.reversed() { path.addLine(to: q) }
        path.closeSubpath()
        return path
    }

    /// Track angle where the arrow arrives for `seat` (me = the near side).
    func trackAngle(_ seat: Seat, me: Seat?) -> CGFloat {
        if seat == me { return Self.meAngle }
        return seatGeo[seat]?.trackAngle ?? .pi / 2
    }
}
