import Foundation

/// The 8 Ball bot: ghost-ball aiming at a clear (ball, pocket) pair, power from distance, a little
/// aim noise so it misses believably, ball-in-hand placement behind its chosen shot, and a safety
/// (direct hit or one-rail kick) when nothing is on.
enum EightBallBot {
    typealias R = EightBallRules
    typealias T = EightBallTable

    /// Aim noise (radians, uniform +-). Lower = stronger bot.
    static let aimNoise = 0.0045
    /// Speed the object ball should still have when it reaches the pocket.
    static let arriveSpeed = 0.45

    struct Plan {
        var target: Int
        var pocket: Int
        var aim: Vec2          // cue -> ghost ball, unit
        var cut: Double        // cos of the cut angle
        var dCue: Double
        var dObj: Double
        var score: Double
    }

    static func move(for seat: Seat, in state: R.State, rng: inout SeededRandom) -> R.Move {
        if state.isBreak { return breakShot(state, rng: &rng) }
        let onEight = R.isOnEight(seat, state)
        let targets = onEight ? [8] : R.targets(for: seat, in: state)

        var placed: Vec2? = nil
        var plan: Plan? = nil
        if state.bih != 0, let best = bestPlacement(targets: targets, state: state, rng: &rng) {
            placed = best.0
            plan = best.1
        }
        var view = state
        if let p = placed { view.pos[0] = p; view.on[0] = true }
        if plan == nil {
            let plans = shotPlans(cue: view.pos[0], targets: targets, state: view).sorted { $0.score > $1.score }
            if !plans.isEmpty {
                // Usually the best shot, sometimes the second best (people don't always see the best one).
                let i = plans.count > 1 && rng.chance(0.2) ? 1 : 0
                plan = plans[i]
            }
        }

        var move: R.Move
        if let plan {
            let spin: Int? = plan.cut > 0.97 ? -35 : (plan.cut > 0.9 ? -15 : nil)
            let roll = EightBallPhysics.spinFactor(spin)
            let e = EightBallPhysics.ballRestitution
            let vObj = speedFor(distance: plan.dObj, roll: 0, endSpeed: arriveSpeed)
            let vImpact = min(EightBallPhysics.maxCueSpeed, vObj / (max(plan.cut, 0.2) * (1 + e) / 2))
            var v = speedFor(distance: max(0, plan.dCue), roll: roll, endSpeed: vImpact) * 1.06
            v *= 1 + rng.jitter(0.06)
            let noise = rng.jitter(aimNoise) * (1 + 0.6 * plan.dCue)
            move = makeMove(aim: rotate(plan.aim, noise), speed: v)
            move.s = spin
            move.k = onEight ? plan.pocket : nil
        } else {
            move = safety(targets: targets, state: view, rng: &rng)
            if onEight { move.k = nearestPocket(to: view.pos[8]) }
        }
        if let p = placed {
            move.bx = Fixed.q(p.x, 10_000)
            move.by = Fixed.q(p.y, 10_000)
        }
        if case .illegal = R.validate(move, by: seat, in: state) {
            // Should not happen; fall back to the simplest legal shot from where the cue ball is.
            var m = makeMove(aim: (state.pos[8] - state.pos[0]).normalized, speed: 3)
            if onEight { m.k = nearestPocket(to: state.pos[8]) }
            return m
        }
        return move
    }

    // MARK: Break

    static func breakShot(_ state: R.State, rng: inout SeededRandom) -> R.Move {
        var apex = 1, best = Double.infinity
        for i in 1..<T.ballCount where state.on[i] {
            let d = (state.pos[i] - T.footSpot).lengthSquared
            if d < best { best = d; apex = i }
        }
        let cue = Vec2(T.width / 2 + rng.jitter(0.22), T.headString - 0.002 - rng.unit() * 0.05)
        let dir = rotate((state.pos[apex] - cue).normalized, rng.jitter(0.004))
        var m = makeMove(aim: dir, speed: EightBallPhysics.maxCueSpeed * rng.double(0.9, 1.0))
        m.s = -40   // stun-ish: keep the cue ball out of the pack
        if R.placementProblem(cue, kitchen: true, in: state) == nil {
            m.bx = Fixed.q(cue.x, 10_000)
            m.by = Fixed.q(cue.y, 10_000)
        } else {
            m = makeMove(aim: (state.pos[apex] - state.pos[0]).normalized, speed: EightBallPhysics.maxCueSpeed * 0.95)
            m.s = -40
        }
        return m
    }

    // MARK: Shot finding

    static func shotPlans(cue: Vec2, targets: [Int], state: R.State) -> [Plan] {
        var plans: [Plan] = []
        let D = 2 * T.ballRadius
        for t in targets where state.on[t] {
            let b = state.pos[t]
            for k in 0..<6 {
                let aimPt = T.pocketAim[k]
                let toPocket = aimPt - b
                let dObj = toPocket.length
                guard dObj > 1e-6 else { continue }
                let dir = toPocket / dObj
                let approach = dir.dot(T.pocketAxis[k])
                let side = k == 2 || k == 3
                if approach < (side ? 0.62 : 0.5) { continue }
                let ghost = b - dir * D
                guard insideInner(ghost) else { continue }
                let toGhost = ghost - cue
                let dCue = toGhost.length
                guard dCue > 0.01 else { continue }
                let aim = toGhost / dCue
                let cut = aim.dot(dir)
                if cut < 0.25 { continue }
                guard pathClear(cue, ghost, ignoring: [0, t], state: state),
                      pathClear(b, aimPt, ignoring: [0, t], state: state),
                      railFree(from: b, to: aimPt, pocket: k) else { continue }
                let pocketEase = side ? (approach - 0.5) * 2 : (approach - 0.3) * 1.4
                let score = cut * cut * min(1, pocketEase) / (0.25 + 0.45 * dCue + dObj)
                plans.append(Plan(target: t, pocket: k, aim: aim, cut: cut, dCue: dCue, dObj: dObj, score: score))
            }
        }
        return plans
    }

    /// Ball in hand: put the cue ball a comfortable distance behind the best (ball, pocket) line.
    static func bestPlacement(targets: [Int], state: R.State, rng: inout SeededRandom) -> (Vec2, Plan)? {
        var best: (Vec2, Plan)? = nil
        let D = 2 * T.ballRadius
        for t in targets where state.on[t] {
            let b = state.pos[t]
            for k in 0..<6 {
                let dir = (T.pocketAim[k] - b).normalized
                let ghost = b - dir * D
                for angle in [0.18, -0.18, 0.35, -0.35, 0.05] {
                    for dist in [0.22, 0.38, 0.55] {
                        let back = rotate(-dir, angle)
                        let p = ghost + back * dist
                        guard R.placementProblem(p, kitchen: state.bih == 2, in: state) == nil else { continue }
                        var view = state
                        view.pos[0] = p
                        view.on[0] = true
                        if let plan = shotPlans(cue: p, targets: [t], state: view).first(where: { $0.pocket == k }),
                           plan.score > (best?.1.score ?? 0) {
                            best = (p, plan)
                        }
                    }
                }
            }
        }
        _ = rng
        return best
    }

    /// No pot on: hit one of our balls directly (full ball, medium pace), else try a one-rail kick.
    static func safety(targets: [Int], state: R.State, rng: inout SeededRandom) -> R.Move {
        let cue = state.pos[0]
        let D = 2 * T.ballRadius
        var options: [(Double, Vec2)] = []
        for t in targets where state.on[t] {
            let to = state.pos[t] - cue
            let d = to.length
            guard d > 1e-6 else { continue }
            let contact = state.pos[t] - to / d * D
            if pathClear(cue, contact, ignoring: [0, t], state: state) { options.append((d, to / d)) }
        }
        if let pick = options.min(by: { $0.0 < $1.0 }) {
            // Full hit: the object ball must still reach a cushion (else it's a foul).
            let ball = cue + pick.1 * pick.0
            let toRail = distanceToRail(from: ball, dir: pick.1)
            let e = EightBallPhysics.ballRestitution
            let vObj = speedFor(distance: toRail + 0.1, roll: 0, endSpeed: 0.25)
            let vImpact = vObj / ((1 + e) / 2)
            let speed = min(4.5, speedFor(distance: max(0, pick.0 - D), roll: 1, endSpeed: vImpact) * 1.1)
            return makeMove(aim: rotate(pick.1, rng.jitter(aimNoise)), speed: speed * (1 + rng.jitter(0.08)))
        }
        // One-rail kick: mirror the target across each rail's ball-center line and aim at the mirror.
        let Rb = T.ballRadius
        for t in targets where state.on[t] {
            let b = state.pos[t]
            let rails: [(Bool, Double)] = [(true, Rb), (true, T.width - Rb), (false, Rb), (false, T.length - Rb)]
            for (vertical, c) in rails {
                let m = vertical ? Vec2(2 * c - b.x, b.y) : Vec2(b.x, 2 * c - b.y)
                let to = m - cue
                let along = vertical ? to.x : to.y
                guard abs(along) > 1e-6 else { continue }
                let u = ((vertical ? c - cue.x : c - cue.y)) / along
                guard u > 0.05, u < 0.95 else { continue }
                let hit = cue + to * u
                guard pathClear(cue, hit, ignoring: [0], state: state),
                      pathClear(hit, b, ignoring: [0, t], state: state) else { continue }
                return makeMove(aim: rotate(to.normalized, rng.jitter(aimNoise * 2)),
                                speed: min(5.0, speedFor(distance: to.length + 1.2, roll: 1, endSpeed: 0)))
            }
        }
        let anyBall = (1..<T.ballCount).first { state.on[$0] } ?? 8
        return makeMove(aim: (state.pos[anyBall] - cue).normalized, speed: 3)
    }

    // MARK: Geometry

    static func pathClear(_ a: Vec2, _ b: Vec2, ignoring: [Int], state: R.State) -> Bool {
        let D = 2 * T.ballRadius
        let ab = b - a
        let len2 = ab.lengthSquared
        for i in 0..<T.ballCount where state.on[i] && !ignoring.contains(i) {
            let p = state.pos[i]
            var u = len2 > 0 ? (p - a).dot(ab) / len2 : 0
            u = max(0, min(1, u))
            let q = a + ab * u
            if (p - q).lengthSquared < (D - 0.001) * (D - 0.001) { return false }
        }
        return true
    }

    /// The object ball's straight path to the pocket doesn't scrape a cushion on the way.
    static func railFree(from a: Vec2, to b: Vec2, pocket: Int) -> Bool {
        let len = (b - a).length
        let n = max(2, Int(len / 0.01))
        let c = T.pockets[pocket], rc = T.pocketRadius[pocket] + T.ballRadius * 0.6
        for i in 0...n {
            let p = a + (b - a) * (Double(i) / Double(n))
            if insideInner(p) { continue }
            if (p - c).length < rc { return true }
            return false
        }
        return true
    }

    /// Distance from `p` along `dir` until a ball center would touch a rail.
    static func distanceToRail(from p: Vec2, dir: Vec2) -> Double {
        let r = T.ballRadius
        var best = 10.0
        if dir.x > 1e-9 { best = min(best, (T.width - r - p.x) / dir.x) }
        if dir.x < -1e-9 { best = min(best, (r - p.x) / dir.x) }
        if dir.y > 1e-9 { best = min(best, (T.length - r - p.y) / dir.y) }
        if dir.y < -1e-9 { best = min(best, (r - p.y) / dir.y) }
        return max(0, best)
    }

    static func insideInner(_ p: Vec2) -> Bool {
        let r = T.ballRadius
        return p.x >= r && p.x <= T.width - r && p.y >= r && p.y <= T.length - r
    }

    static func nearestPocket(to p: Vec2) -> Int {
        var best = 0, d = Double.infinity
        for k in 0..<6 {
            let dd = (T.pocketAim[k] - p).lengthSquared
            if dd < d { d = dd; best = k }
        }
        return best
    }

    static func rotate(_ v: Vec2, _ a: Double) -> Vec2 {
        let c = DetMath.cos(a), s = DetMath.sin(a)
        return Vec2(v.x * c - v.y * s, v.x * s + v.y * c)
    }

    static func makeMove(aim: Vec2, speed: Double) -> R.Move {
        let a = aim.normalized
        var dx = Fixed.q(a.x, 10_000), dy = Fixed.q(a.y, 10_000)
        if dx == 0 && dy == 0 { dx = 0; dy = 10_000 }
        let p = max(40, min(1000, Fixed.q(speed / EightBallPhysics.maxCueSpeed, 1000)))
        return R.Move(dx: dx, dy: dy, p: p)
    }

    // MARK: Pace (coarse version of the physics friction model; the bot only needs estimates)

    static func travel(speed: Double, roll: Double, endSpeed: Double, maxDistance: Double) -> Double {
        let P = EightBallPhysics.self
        let dt = 1.0 / 120
        var v = speed, w = speed * roll, x = 0.0
        let f = P.slideFriction * dt
        for _ in 0..<(120 * 16) {
            let s = v - w
            if s != 0 {
                if abs(s) <= 3.5 * f { let r = (5 * v + 2 * w) / 7; v = r; w = r }
                else { let u: Double = s > 0 ? 1 : -1; v -= u * f; w += u * 2.5 * f }
            }
            let av = abs(v), nv = av - (P.rollDecel + P.rollDrag * av) * dt
            v = nv <= 0 ? 0 : v * (nv / av)
            let aw = abs(w), nw = aw - (P.rollDecel + P.rollDrag * aw) * dt
            w = nw <= 0 ? 0 : w * (nw / aw)
            if v <= max(endSpeed, 0.004) { break }
            x += v * dt
            if x > maxDistance { break }
        }
        return x
    }

    static func speedFor(distance: Double, roll: Double, endSpeed: Double) -> Double {
        var lo = endSpeed, hi = EightBallPhysics.maxCueSpeed
        if travel(speed: hi, roll: roll, endSpeed: endSpeed, maxDistance: distance + 1) < distance { return hi }
        for _ in 0..<14 {
            let mid = (lo + hi) / 2
            if travel(speed: mid, roll: roll, endSpeed: endSpeed, maxDistance: distance + 1) < distance { lo = mid } else { hi = mid }
        }
        return hi
    }
}
