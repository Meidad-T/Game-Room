import Foundation

/// Table geometry for 8 Ball. Units: meters. Origin = bottom-left corner of the playing surface
/// (the cushion nose lines), x across the table (0...width), y along it (0...length). Portrait:
/// the breaker shoots from the bottom (head) toward the rack at the top (foot).
enum EightBallTable {
    static let width = 1.27
    static let length = 2.54
    static let ballRadius = 0.028575
    static let ballCount = 16                 // 0 = cue, 1-7 solids, 8, 9-15 stripes

    /// Breaks are played from behind this line (y <= headString).
    static let headString = length * 0.25
    static let headSpot = Vec2(width * 0.5, length * 0.25)
    static let footSpot = Vec2(width * 0.5, length * 0.75)

    /// Rail cushions stop this far from a corner (along each rail): corner mouth = 0.085 * sqrt(2).
    static let cornerMouth = 0.085
    /// Half the side pocket opening (between the cushion noses).
    static let sideMouth = 0.068
    static let cornerCaptureRadius = 0.062
    static let sideCaptureRadius = 0.052
    /// Side capture circles sit this far behind the side-rail nose line.
    static let sideCaptureInset = 0.028

    /// Pocket indices: 0 bottom-left, 1 bottom-right, 2 left-middle, 3 right-middle, 4 top-left, 5 top-right.
    /// A ball is pocketed the moment its CENTER enters `pockets[k]` within `pocketRadius[k]`.
    static let pockets: [Vec2] = [
        Vec2(0, 0), Vec2(width, 0),
        Vec2(-sideCaptureInset, length * 0.5), Vec2(width + sideCaptureInset, length * 0.5),
        Vec2(0, length), Vec2(width, length),
    ]
    static let pocketRadius: [Double] = [cornerCaptureRadius, cornerCaptureRadius, sideCaptureRadius,
                                         sideCaptureRadius, cornerCaptureRadius, cornerCaptureRadius]
    /// Where to send an object ball to pot it (used by the bot; handy for UI hints).
    static let pocketAim: [Vec2] = [
        Vec2(0.004, 0.004), Vec2(width - 0.004, 0.004),
        Vec2(-0.012, length * 0.5), Vec2(width + 0.012, length * 0.5),
        Vec2(0.004, length - 0.004), Vec2(width - 0.004, length - 0.004),
    ]
    /// Unit vector pointing from the table into each pocket (pocket axis).
    static let pocketAxis: [Vec2] = [
        Vec2(-0.7071067811865476, -0.7071067811865476), Vec2(0.7071067811865476, -0.7071067811865476),
        Vec2(-1, 0), Vec2(1, 0),
        Vec2(-0.7071067811865476, 0.7071067811865476), Vec2(0.7071067811865476, 0.7071067811865476),
    ]

    /// Cushion segments (ball CENTER collides when it comes within `ballRadius` of a segment):
    /// 6 rail noses + 2 angled jaws per pocket.
    static let segments: [(Vec2, Vec2)] = makeSegments()

    private static func makeSegments() -> [(Vec2, Vec2)] {
        let W = width, L = length, m = cornerMouth, s = sideMouth
        var segs: [(Vec2, Vec2)] = [
            (Vec2(m, 0), Vec2(W - m, 0)),                       // bottom (head) rail
            (Vec2(m, L), Vec2(W - m, L)),                       // top (foot) rail
            (Vec2(0, m), Vec2(0, L * 0.5 - s)),                 // left rail, lower
            (Vec2(0, L * 0.5 + s), Vec2(0, L - m)),             // left rail, upper
            (Vec2(W, m), Vec2(W, L * 0.5 - s)),                 // right rail, lower
            (Vec2(W, L * 0.5 + s), Vec2(W, L - m)),             // right rail, upper
        ]
        // Corner jaws (defined for the bottom-left corner, mirrored to the others).
        let cj: [(Vec2, Vec2)] = [(Vec2(m, 0), Vec2(m - 0.047, -0.037)), (Vec2(0, m), Vec2(-0.037, m - 0.047))]
        for (fx, fy) in [(false, false), (true, false), (false, true), (true, true)] {
            for (a, b) in cj {
                func mir(_ p: Vec2) -> Vec2 { Vec2(fx ? W - p.x : p.x, fy ? L - p.y : p.y) }
                segs.append((mir(a), mir(b)))
            }
        }
        // Side jaws (left side pocket, mirrored to the right).
        let sj: [(Vec2, Vec2)] = [(Vec2(0, L * 0.5 - s), Vec2(-0.0495, L * 0.5 - s + 0.0242)),
                                  (Vec2(0, L * 0.5 + s), Vec2(-0.0495, L * 0.5 + s - 0.0242))]
        for fx in [false, true] {
            for (a, b) in sj {
                func mir(_ p: Vec2) -> Vec2 { Vec2(fx ? W - p.x : p.x, p.y) }
                segs.append((mir(a), mir(b)))
            }
        }
        return segs
    }

    /// Diamonds (sights) along the rails, in table coordinates on the nose lines — for the stage art.
    static var diamonds: [Vec2] {
        var d: [Vec2] = []
        for i in 1...3 { d.append(Vec2(width * Double(i) / 4, 0)); d.append(Vec2(width * Double(i) / 4, length)) }
        for i in [1, 2, 3, 5, 6, 7] { d.append(Vec2(0, length * Double(i) / 8)); d.append(Vec2(width, length * Double(i) / 8)) }
        return d
    }
}

/// Something that happened during a shot (for sounds, haptics, popups).
struct EightBallEvent: Equatable {
    enum Kind: Int { case cushion, ball, pocket }
    var kind: Kind
    /// Seconds since the cue strike (multiple of the sim step).
    var t: Double
    /// The ball (for `.ball`: the lower-numbered one).
    var a: Int
    /// `.ball`: the other ball; `.pocket`: pocket index; `.cushion`: segment index.
    var b: Int
    /// Impact speed (m/s) — use it for volume / haptic strength.
    var speed: Double
}

/// Everything a shot produced. `apply` uses the result; the stage plays `frames`.
struct EightBallOutcome {
    /// Final ball positions (pocketed balls keep the point where they were captured).
    var positions: [Vec2]
    var onTable: [Bool]
    /// Balls pocketed during the shot, in order, with their pocket.
    var pocketed: [(ball: Int, pocket: Int)]
    /// First object ball the cue ball touched (nil = no contact).
    var firstContact: Int?
    /// Some ball touched a cushion after the first contact.
    var railAfterContact: Bool
    var events: [EightBallEvent]
    /// Ball positions every `EightBallPhysics.frameDt` seconds (only when recording). frames[0] = start.
    var frames: [[Vec2]]
    /// Simulated seconds until everything stopped.
    var duration: Double
    var steps: Int
}

/// Deterministic 2D pool physics. Fixed time step, scalar Double math only (`+ - * / sqrt`), balls
/// processed in index order, collisions resolved in a fixed order — bit-identical on every device.
///
/// Model: each ball has a velocity v and a "roll velocity" w (its spin expressed as the velocity it
/// would roll with). While v != w the ball slides: friction pulls v toward w (and w toward v at 5/2
/// the rate, solid sphere) until it rolls at (5v + 2w) / 7. Rolling balls decelerate by
/// rollDecel + rollDrag * speed. Ball-ball collisions are instantaneous, frictionless, equal mass
/// (restitution `ballRestitution`) and do not change w; that's what makes the cue ball follow
/// (natural roll) or draw back (backspin) after contact. Cushions reflect v and w.
enum EightBallPhysics {
    static let dt = 1.0 / 480.0
    /// Frames are recorded every `frameEvery` steps (60 fps).
    static let frameEvery = 8
    static let frameDt = dt * Double(frameEvery)
    static let maxCueSpeed = 6.0
    /// The break is struck harder: break cue speed = p / 1000 * maxCueSpeed * breakBoost.
    static let breakBoost = 1.5
    /// Safety clamp (no tunneling: 9.5 m/s * dt = 19.8 mm < ball radius; 2x that < ball diameter).
    static let maxSpeed = 9.5
    static let rollDecel = 0.3          // m/s^2
    static let rollDrag = 0.18          // 1/s
    static let slideFriction = 2.0      // m/s^2 (mu_slide * g)
    static let ballRestitution = 0.95
    static let cushionRestitution = 0.8
    static let cushionTangentKeep = 0.94
    static let stopSpeed = 0.004
    static let collisionPasses = 4
    static let maxSteps = 480 * 16

    /// Spin input -100...100 (nil = natural roll) -> initial roll velocity as a multiple of the cue speed.
    /// 0 = natural roll (w = v), +100 = strong follow (w = 1.6 v), -100 = strong draw (w = -1.2 v).
    static func spinFactor(_ s: Int?) -> Double {
        guard let s, s != 0 else { return 1 }
        let k = Double(s) / 100
        return s > 0 ? 1 + 0.6 * k : 1 + 2.2 * k
    }

    /// Runs one shot to completion. `aim` must be a unit vector; `speed` in m/s.
    static func simulate(positions: [Vec2], onTable: [Bool], aim: Vec2, speed: Double, spin: Double,
                         recordFrames: Bool) -> EightBallOutcome {
        let n = EightBallTable.ballCount
        let R = EightBallTable.ballRadius, R2 = R * R, D = 2 * R, D2 = D * D
        let W = EightBallTable.width, L = EightBallTable.length
        let near = R + 0.07
        let dt = self.dt

        var out = EightBallOutcome(positions: positions, onTable: onTable, pocketed: [], firstContact: nil,
                                   railAfterContact: false, events: [], frames: [], duration: 0, steps: 0)

        // Ball buffer: 8 doubles per ball: px py vx vy wx wy on moving
        var buf = [Double](repeating: 0, count: n * 8)
        for i in 0..<n {
            buf[i * 8] = positions[i].x
            buf[i * 8 + 1] = positions[i].y
            buf[i * 8 + 6] = onTable[i] ? 1 : 0
        }
        let v0 = min(max(speed, 0), maxSpeed)
        buf[2] = aim.x * v0; buf[3] = aim.y * v0
        buf[4] = aim.x * v0 * spin; buf[5] = aim.y * v0 * spin
        buf[7] = onTable[0] && v0 > 0 ? 1 : 0

        // Segment buffer: ax ay bx by ux uy len
        let segList = EightBallTable.segments
        var seg = [Double](repeating: 0, count: segList.count * 7)
        for (k, s) in segList.enumerated() {
            let dx = s.1.x - s.0.x, dy = s.1.y - s.0.y
            let len = (dx * dx + dy * dy).squareRoot()
            seg[k * 7] = s.0.x; seg[k * 7 + 1] = s.0.y; seg[k * 7 + 2] = s.1.x; seg[k * 7 + 3] = s.1.y
            seg[k * 7 + 4] = dx / len; seg[k * 7 + 5] = dy / len; seg[k * 7 + 6] = len
        }
        let segCount = segList.count
        var pk = [Double](repeating: 0, count: 6 * 3)
        for k in 0..<6 {
            pk[k * 3] = EightBallTable.pockets[k].x; pk[k * 3 + 1] = EightBallTable.pockets[k].y
            pk[k * 3 + 2] = EightBallTable.pocketRadius[k] * EightBallTable.pocketRadius[k]
        }

        var events: [EightBallEvent] = []
        var pocketed: [(ball: Int, pocket: Int)] = []
        var frames: [[Vec2]] = []
        var firstContact = -1
        var railAfter = false
        var steps = 0

        func snapshot(_ b: UnsafeMutablePointer<Double>) -> [Vec2] {
            var f = [Vec2](repeating: .zero, count: n)
            for i in 0..<n { f[i] = Vec2(b[i * 8], b[i * 8 + 1]) }
            return f
        }

        seg.withUnsafeMutableBufferPointer { segBuf in
        pk.withUnsafeMutableBufferPointer { pkBuf in
        buf.withUnsafeMutableBufferPointer { ballBuf in
            let b = ballBuf.baseAddress!, sg = segBuf.baseAddress!, pp = pkBuf.baseAddress!
            if recordFrames { frames.append(snapshot(b)) }
            let f = slideFriction * dt
            while steps < maxSteps {
                steps += 1
                let t = Double(steps) * dt
                var anyMoving = false

                // 1) Friction + integrate.
                for i in 0..<n {
                    let o = i * 8
                    if b[o + 7] == 0 { continue }
                    var vx = b[o + 2], vy = b[o + 3], wx = b[o + 4], wy = b[o + 5]
                    let sx = vx - wx, sy = vy - wy
                    let slip2 = sx * sx + sy * sy
                    if slip2 > 1e-12 {
                        let slip = slip2.squareRoot()
                        if slip <= 3.5 * f {
                            let rx = (5 * vx + 2 * wx) / 7, ry = (5 * vy + 2 * wy) / 7
                            vx = rx; vy = ry; wx = rx; wy = ry
                        } else {
                            let ux = sx / slip, uy = sy / slip
                            vx -= ux * f; vy -= uy * f
                            wx += ux * 2.5 * f; wy += uy * 2.5 * f
                        }
                    }
                    let sp2 = vx * vx + vy * vy
                    if sp2 > 0 {
                        let sp = sp2.squareRoot()
                        var ns = sp - (rollDecel + rollDrag * sp) * dt
                        if ns > maxSpeed { ns = maxSpeed }
                        if ns <= 0 { vx = 0; vy = 0 } else { vx *= ns / sp; vy *= ns / sp }
                    }
                    let ws2 = wx * wx + wy * wy
                    if ws2 > 0 {
                        let ws = ws2.squareRoot()
                        let nw = ws - (rollDecel + rollDrag * ws) * dt
                        if nw <= 0 { wx = 0; wy = 0 } else { wx *= nw / ws; wy *= nw / ws }
                    }
                    let st2 = stopSpeed * stopSpeed
                    if vx * vx + vy * vy < st2 && wx * wx + wy * wy < st2 {
                        b[o + 2] = 0; b[o + 3] = 0; b[o + 4] = 0; b[o + 5] = 0; b[o + 7] = 0
                        continue
                    }
                    b[o + 2] = vx; b[o + 3] = vy; b[o + 4] = wx; b[o + 5] = wy
                    b[o] += vx * dt; b[o + 1] += vy * dt
                    anyMoving = true
                }
                if !anyMoving { break }

                // 2) Cushions + pockets (only near the rails).
                for i in 0..<n {
                    let o = i * 8
                    if b[o + 7] == 0 { continue }
                    let x = b[o], y = b[o + 1]
                    if x > near && x < W - near && y > near && y < L - near { continue }
                    for k in 0..<segCount {
                        let so = k * 7
                        let ax = sg[so], ay = sg[so + 1], ux = sg[so + 4], uy = sg[so + 5], len = sg[so + 6]
                        let px = b[o] - ax, py = b[o + 1] - ay
                        var along = px * ux + py * uy
                        if along < 0 { along = 0 } else if along > len { along = len }
                        let qx = px - along * ux, qy = py - along * uy
                        let d2 = qx * qx + qy * qy
                        if d2 >= R2 || d2 == 0 { continue }
                        let d = d2.squareRoot()
                        let nx = qx / d, ny = qy / d
                        let vx = b[o + 2], vy = b[o + 3]
                        let vn = vx * nx + vy * ny
                        if vn >= 0 { continue }
                        var back = (R - d) / -vn
                        if back > dt { back = dt }
                        b[o] -= vx * back; b[o + 1] -= vy * back
                        // Reflect v (restitution on the normal part, a little loss on the tangent part).
                        let tvx = vx - vn * nx, tvy = vy - vn * ny
                        let nvx = tvx * cushionTangentKeep - cushionRestitution * vn * nx
                        let nvy = tvy * cushionTangentKeep - cushionRestitution * vn * ny
                        let wx = b[o + 4], wy = b[o + 5]
                        let wn = wx * nx + wy * ny
                        let twx = wx - wn * nx, twy = wy - wn * ny
                        // Mirror the spin the same way, so a rolling ball keeps rolling.
                        b[o + 4] = twx * cushionTangentKeep - cushionRestitution * wn * nx
                        b[o + 5] = twy * cushionTangentKeep - cushionRestitution * wn * ny
                        b[o + 2] = nvx; b[o + 3] = nvy
                        b[o] += nvx * back; b[o + 1] += nvy * back
                        if firstContact >= 0 { railAfter = true }
                        events.append(EightBallEvent(kind: .cushion, t: t, a: i, b: k, speed: -vn))
                    }
                    // Pockets.
                    for k in 0..<6 {
                        let dx = b[o] - pp[k * 3], dy = b[o + 1] - pp[k * 3 + 1]
                        if dx * dx + dy * dy < pp[k * 3 + 2] {
                            let sp = (b[o + 2] * b[o + 2] + b[o + 3] * b[o + 3]).squareRoot()
                            b[o + 2] = 0; b[o + 3] = 0; b[o + 4] = 0; b[o + 5] = 0; b[o + 6] = 0; b[o + 7] = 0
                            pocketed.append((i, k))
                            events.append(EightBallEvent(kind: .pocket, t: t, a: i, b: k, speed: sp))
                            break
                        }
                    }
                    // Safety net: a ball that somehow escaped the table drops into the nearest pocket.
                    if b[o + 6] != 0 && (b[o] < -0.09 || b[o] > W + 0.09 || b[o + 1] < -0.09 || b[o + 1] > L + 0.09) {
                        let k = nearestPocket(Vec2(b[o], b[o + 1]))
                        b[o + 2] = 0; b[o + 3] = 0; b[o + 4] = 0; b[o + 5] = 0; b[o + 6] = 0; b[o + 7] = 0
                        pocketed.append((i, k))
                        events.append(EightBallEvent(kind: .pocket, t: t, a: i, b: k, speed: 0))
                    }
                }

                // 3) Ball-ball collisions, fixed pair order. Extra passes (only while something
                //    collided) let a hit travel through a frozen cluster within one step, like it does
                //    in a real rack.
                var pass = 0
                var collided = true
                while collided && pass < collisionPasses {
                pass += 1
                collided = false
                for i in 0..<(n - 1) {
                    let o = i * 8
                    if b[o + 6] == 0 { continue }
                    for j in (i + 1)..<n {
                        let q = j * 8
                        if b[q + 6] == 0 { continue }
                        if b[o + 7] == 0 && b[q + 7] == 0 { continue }
                        let dx = b[q] - b[o], dy = b[q + 1] - b[o + 1]
                        if dx >= D || dx <= -D || dy >= D || dy <= -D { continue }
                        let d2 = dx * dx + dy * dy
                        if d2 >= D2 { continue }
                        let ux = b[q + 2] - b[o + 2], uy = b[q + 3] - b[o + 3]
                        let du = dx * ux + dy * uy
                        if du >= 0 { continue }   // already separating
                        // Back both balls up to the moment of contact so the contact normal is exact.
                        let uu = ux * ux + uy * uy
                        var back = 0.0
                        if uu > 0 {
                            let disc = du * du - uu * (d2 - D2)
                            back = (du + (disc > 0 ? disc.squareRoot() : 0)) / uu
                            if back < 0 { back = 0 } else if back > dt { back = dt }
                        }
                        b[o] -= b[o + 2] * back; b[o + 1] -= b[o + 3] * back
                        b[q] -= b[q + 2] * back; b[q + 1] -= b[q + 3] * back
                        let cx = b[q] - b[o], cy = b[q + 1] - b[o + 1]
                        let cl = (cx * cx + cy * cy).squareRoot()
                        let nx = cl > 0 ? cx / cl : 1, ny = cl > 0 ? cy / cl : 0
                        let vrel = (b[q + 2] - b[o + 2]) * nx + (b[q + 3] - b[o + 3]) * ny
                        if vrel < 0 {
                            let jn = (1 + ballRestitution) * 0.5 * vrel
                            b[o + 2] += jn * nx; b[o + 3] += jn * ny
                            b[q + 2] -= jn * nx; b[q + 3] -= jn * ny
                            b[o + 7] = 1; b[q + 7] = 1
                            collided = true
                            if i == 0 && firstContact < 0 { firstContact = j }
                            events.append(EightBallEvent(kind: .ball, t: t, a: i, b: j, speed: -vrel))
                        }
                        b[o] += b[o + 2] * back; b[o + 1] += b[o + 3] * back
                        b[q] += b[q + 2] * back; b[q + 1] += b[q + 3] * back
                    }
                }
                }

                if recordFrames && steps % frameEvery == 0 { frames.append(snapshot(b)) }
            }

            // Balls that stopped behind a nose line (hanging in a throat) fall in.
            for i in 0..<n where b[i * 8 + 6] != 0 {
                let x = b[i * 8], y = b[i * 8 + 1]
                if x < 0 || x > W || y < 0 || y > L {
                    let k = nearestPocket(Vec2(x, y))
                    b[i * 8 + 6] = 0
                    pocketed.append((i, k))
                    events.append(EightBallEvent(kind: .pocket, t: Double(steps) * dt, a: i, b: k, speed: 0))
                }
            }
            if recordFrames { frames.append(snapshot(b)) }
            for i in 0..<n {
                out.positions[i] = Vec2(b[i * 8], b[i * 8 + 1])
                out.onTable[i] = b[i * 8 + 6] != 0
            }
        }
        }
        }
        out.pocketed = pocketed
        out.firstContact = firstContact >= 0 ? firstContact : nil
        out.railAfterContact = railAfter
        out.events = events
        out.frames = frames
        out.steps = steps
        out.duration = Double(steps) * dt
        return out
    }

    static func nearestPocket(_ p: Vec2) -> Int {
        var best = 0, bestD = Double.infinity
        for k in 0..<6 {
            let d = (EightBallTable.pockets[k] - p).lengthSquared
            if d < bestD { bestD = d; best = k }
        }
        return best
    }
}

/// What the aim guide shows: where the cue ball would first touch something along the aim line.
struct EightBallAimPreview: Equatable {
    /// Cue ball center at the moment of contact (the "ghost ball").
    var ghost: Vec2
    /// Object ball hit first (nil = the cue ball reaches a cushion first).
    var ball: Int?
    /// Object ball direction right after contact (unit). Draw it SHORT.
    var objectDir: Vec2?
    /// Cue ball direction right after contact, before spin bends it (unit; nil for a full hit). Draw it SHORT.
    var cueDir: Vec2?
}

extension EightBallPhysics {
    /// Straight-line cast of the cue ball along `aim` (unit) — pure geometry for the aim guide and the bot.
    static func aimPreview(positions: [Vec2], onTable: [Bool], cue: Vec2, aim: Vec2) -> EightBallAimPreview {
        let R = EightBallTable.ballRadius, D = 2 * R
        var bestT = Double.infinity
        var hit: Int? = nil
        for i in 1..<EightBallTable.ballCount where onTable[i] {
            let m = cue - positions[i]
            let b = m.dot(aim)
            let c = m.lengthSquared - D * D
            if c > 0 && b > 0 { continue }          // ball is behind us
            let disc = b * b - c
            if disc < 0 { continue }
            let t = -b - disc.squareRoot()
            if t >= -1e-9 && t < bestT { bestT = t; hit = i }
        }
        // Cushion (ball-center rectangle) along the ray.
        var wallT = Double.infinity
        let W = EightBallTable.width, L = EightBallTable.length
        if aim.x > 1e-12 { wallT = min(wallT, (W - R - cue.x) / aim.x) }
        if aim.x < -1e-12 { wallT = min(wallT, (R - cue.x) / aim.x) }
        if aim.y > 1e-12 { wallT = min(wallT, (L - R - cue.y) / aim.y) }
        if aim.y < -1e-12 { wallT = min(wallT, (R - cue.y) / aim.y) }
        wallT = max(0, wallT)
        guard let ball = hit, bestT <= wallT else {
            return EightBallAimPreview(ghost: cue + aim * wallT, ball: nil, objectDir: nil, cueDir: nil)
        }
        let ghost = cue + aim * max(0, bestT)
        let n = (positions[ball] - ghost).normalized
        let tangent = aim - n * aim.dot(n)
        return EightBallAimPreview(ghost: ghost, ball: ball, objectDir: n,
                                   cueDir: tangent.length > 1e-3 ? tangent.normalized : nil)
    }
}
