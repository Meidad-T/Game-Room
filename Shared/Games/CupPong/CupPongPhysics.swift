import Foundation

// MARK: - World
//
// Units: meters, seconds, m/s. Seen from the THROWER's end of the table:
//   x = right, y = up (table top at y = 0), z = forward along the table (thrower's edge at z = 0).
// The target rack (the opponent's cups) stands at the far end. Both seats throw in their own frame, so the
// geometry is identical for both players.
// Everything here is DETERMINISTIC: plain Double + - * / and squareRoot(), DetMath for trig, a fixed 480 Hz
// step. `CupPongRules.apply` and `CupPongStage.animate` both call `CupPongPhysics.simulate`, so the animation
// always shows exactly the outcome the rules computed (on both phones).

/// One cup on the table: its slot id (see `CupPongPhysics.spot`) and the center of its base (m).
struct CupPongCupSpot: Equatable {
    var slot: Int
    var x: Double
    var z: Double
}

enum CupPongPhysics {
    // Simulation
    static let dt = 1.0 / 480.0
    /// Recorded frames are every `stepsPerFrame` steps (120 Hz).
    static let stepsPerFrame = 4
    static let frameRate = 120.0
    /// The outcome is decided within this time (a ball still bouncing around after it = miss).
    static let maxTime = 3.0
    static var maxSteps: Int { Int(maxTime / dt) }
    /// Visual tail simulated after the decision when `full` (ball settling in the cup / rolling away).
    static let madeTail = 0.6, missTail = 0.9
    static let gravity = 9.81

    // Table
    static let tableLength = 2.44
    static let tableHalfWidth = 0.305
    static let tableRestitution = 0.64
    static let tableFriction = 0.16
    /// Table impacts slower than this (m/s) stop bouncing: the ball rolls (and can no longer score).
    static let rollThreshold = 0.35
    static let rollDecel = 0.6
    /// Lawn under the table (visual only — the outcome is decided before the ball gets there).
    static let groundY = -0.76

    // Ball
    static let ballRadius = 0.02
    /// Where the ball leaves the hand: 0.35 m above the thrower's edge of the table.
    static let release = Vec3(0, 0.35, 0)

    // Cups: truncated cones, open at the top. The rim is a torus (centerline circle of `cupTopRadius`).
    static let cupTopRadius = 0.046
    static let cupBottomRadius = 0.032
    static let cupHeight = 0.12
    static let rimTube = 0.0025
    static let rimRestitution = 0.42
    static let rimFriction = 0.22
    static let wallRestitution = 0.38
    static let wallFriction = 0.25
    /// Liquid surface inside a cup (visual only: a made ball settles there).
    static let liquidY = 0.055

    // Rack geometry (cup centers)
    static let cupSpacing = 0.093
    static let rowSpacing = 0.093 * 0.8660254037844386
    /// Middle of the rack. Re-racked formations (3 / 2 / 1 cups) are centered on this depth.
    static let rackMidZ = 2.30

    /// Fixed positions of every slot:
    ///   0 1 2   back row (full rack)       10 11  triangle back (3 left)     20 21  pair (2 left)
    ///    3 4    middle row                   12   triangle front               30   single (1 left)
    ///     5     front (apex, toward the thrower)
    static func spot(_ slot: Int) -> CupPongCupSpot {
        let s = cupSpacing, row = rowSpacing, m = rackMidZ
        let xz: (Double, Double)
        switch slot {
        case 0: xz = (-s, m + row)
        case 1: xz = (0, m + row)
        case 2: xz = (s, m + row)
        case 3: xz = (-s / 2, m)
        case 4: xz = (s / 2, m)
        case 5: xz = (0, m - row)
        case 10: xz = (-s / 2, m + row / 2)
        case 11: xz = (s / 2, m + row / 2)
        case 12: xz = (0, m - row / 2)
        case 20: xz = (-s / 2, m)
        case 21: xz = (s / 2, m)
        case 30: xz = (0, m)
        default: xz = (0, m)
        }
        return CupPongCupSpot(slot: slot, x: xz.0, z: xz.1)
    }

    static let validSlots: Set<Int> = [0, 1, 2, 3, 4, 5, 10, 11, 12, 20, 21, 30]

    // MARK: Input mapping
    //
    // A flick picks a landing point on the rim plane (y = cupHeight): sideways from the stroke angle, depth from
    // the release speed. The ball then flies the arc (fixed elevation) through that point.

    static let launchElevation = 36.0 * DetMath.pi / 180.0
    static let sinElevation = DetMath.sin(launchElevation)
    static let cosElevation = DetMath.cos(launchElevation)
    /// Release speed (screen heights per second) that lands on the middle of the rack.
    static let idealFlick = 3.0
    static let powerMin = 0.1, powerMax = 5.0
    /// Depth (m) per unit of u = (p - 1) / (p + 1): p 0.8 ≈ front cup, p 1.25 ≈ back row.
    static let depthGain = 0.5
    /// Below this power the throw falls short quickly (lazy drags never reach the rack).
    static let weakPower = 0.5
    static let weakDrop = 2.2
    static let minDepth = 0.6
    /// Sideways landing offset (m) per unit of sx/sy. ≈ the on-screen direction toward a cup.
    static let lateralGain = 0.5
    static let maxSwipeRatio = 1.2

    /// Flick power: 1.0 = middle of the rack. `sx`, `sy` in 1/1000 screen heights, `ms` in milliseconds.
    static func power(sx: Int, sy: Int, ms: Int) -> Double {
        let len = (Double(sx) * Double(sx) + Double(sy) * Double(sy)).squareRoot() / 1000
        let speed = len / (Double(max(ms, 1)) / 1000)
        return DetMath.clamp(speed / idealFlick, powerMin, powerMax)
    }

    /// Landing depth (z on the rim plane) for a power.
    static func targetZ(power p: Double) -> Double {
        let u = (p - 1) / (p + 1)
        var z = rackMidZ + depthGain * u
        if p < weakPower { z -= weakDrop * (weakPower - p) }
        return z < minDepth ? minDepth : z
    }

    /// Inverse of `targetZ` inside the normal band (used by the bot and tests).
    static func power(forTargetZ z: Double) -> Double {
        let u = DetMath.clamp((z - rackMidZ) / depthGain, -0.9, 0.9)
        return (1 + u) / (1 - u)
    }

    /// Sideways landing offset (m) for a swipe.
    static func lateral(sx: Int, sy: Int) -> Double {
        DetMath.clamp(Double(sx) / Double(max(sy, 1)), -maxSwipeRatio, maxSwipeRatio) * lateralGain
    }

    /// Launch velocity whose arc passes through (x, cupHeight, z). Includes the half-step gravity correction so
    /// the semi-implicit integrator lands exactly on the analytic arc.
    static func launchVelocity(toward x: Double, _ z: Double) -> Vec3 {
        let d = (x * x + z * z).squareRoot()
        let dy = cupHeight - release.y
        let tanE = sinElevation / cosElevation
        let denom = 2 * cosElevation * cosElevation * (d * tanE - dy)
        let v = (gravity * d * d / denom).squareRoot()
        let vh = v * cosElevation
        return Vec3(x / d * vh, v * sinElevation + gravity * dt / 2, z / d * vh)
    }

    /// Aim assist ("forgiving but skillful"): a landing point within `assistRadius` of a standing cup's center is
    /// pulled toward it — the error shrinks to `assistKeep` at the center, untouched at the edge. Far misses stay misses.
    static let assistRadius = 0.075
    static let assistKeep = 0.4

    static func assisted(_ x: Double, _ z: Double, cups: [CupPongCupSpot]) -> (x: Double, z: Double) {
        var best = -1
        var bestD2 = assistRadius * assistRadius
        for (i, c) in cups.enumerated() {
            let ex = x - c.x, ez = z - c.z
            let d2 = ex * ex + ez * ez
            if d2 < bestD2 { bestD2 = d2; best = i }
        }
        guard best >= 0 else { return (x, z) }
        let c = cups[best]
        let k = assistKeep + (1 - assistKeep) * bestD2.squareRoot() / assistRadius
        return (c.x + (x - c.x) * k, c.z + (z - c.z) * k)
    }

    /// Raw landing point of a flick (before the aim assist).
    static func landing(sx: Int, sy: Int, ms: Int) -> (x: Double, z: Double) {
        (lateral(sx: sx, sy: sy), targetZ(power: power(sx: sx, sy: sy, ms: ms)))
    }

    static func launchVelocity(sx: Int, sy: Int, ms: Int, cups: [CupPongCupSpot]) -> Vec3 {
        let raw = landing(sx: sx, sy: sy, ms: ms)
        let t = assisted(raw.x, raw.z, cups: cups)
        return launchVelocity(toward: t.x, t.z)
    }

    // MARK: Simulation

    @inline(__always) static func onTable(_ p: Vec3) -> Bool {
        p.z >= 0 && p.z <= tableLength && p.x >= -tableHalfWidth && p.x <= tableHalfWidth
    }

    /// Outer radius of a cup at height y.
    @inline(__always) static func cupRadius(at y: Double) -> Double {
        cupBottomRadius + (cupTopRadius - cupBottomRadius) * DetMath.clamp(y / cupHeight, 0, 1)
    }

    static func simulate(_ move: CupPongRules.Move, cups: [CupPongCupSpot], full: Bool = true) -> CupPongShot {
        simulate(velocity: launchVelocity(sx: move.sx, sy: move.sy, ms: move.ms, cups: cups), cups: cups, full: full)
    }

    /// Simulates one throw at `cups`. `full == false` stops as soon as the outcome is decided (what `apply` uses);
    /// `full == true` also records 120 Hz frames and a short visual tail. The outcome is identical (tested).
    static func simulate(velocity v0: Vec3, cups: [CupPongCupSpot], full: Bool = true) -> CupPongShot {
        var shot = CupPongShot()
        var p = release, v = v0
        let r = ballRadius
        var decidedStep: Int? = nil
        var madeIndex: Int? = nil
        var lastTableStep = -1000
        var lastCupStep = Array(repeating: -1000, count: cups.count)
        var offEvent = false
        var groundHits = 0
        if full {
            shot.frames.reserveCapacity(maxSteps / stepsPerFrame + 200)
            shot.frames.append(p)
        }
        let limit = maxSteps + Int((full ? missTail : 0) / dt) + 4
        var step = 0

        func decide(_ s: Int) { if decidedStep == nil { decidedStep = s } }

        while step < limit {
            step += 1
            let prev = p

            if let mi = madeIndex {
                // Visual only: the ball drops into the cup and settles on the liquid.
                let c = cups[mi]
                v.y -= gravity * dt
                v.x *= 0.985
                v.z *= 0.985
                p += v * dt
                let dx = p.x - c.x, dz = p.z - c.z
                let hl = (dx * dx + dz * dz).squareRoot()
                let room = cupRadius(at: p.y) - r - 0.002
                if hl > room && hl > 1e-9 {
                    let ux = dx / hl, uz = dz / hl
                    p.x = c.x + ux * room
                    p.z = c.z + uz * room
                    let vr = v.x * ux + v.z * uz
                    if vr > 0 { v.x -= 1.4 * vr * ux; v.z -= 1.4 * vr * uz }
                }
                if p.y < liquidY {
                    p.y = liquidY
                    if v.y < 0 { v.y = -v.y * 0.12 }
                    v.x *= 0.9
                    v.z *= 0.9
                }
                if full && step % stepsPerFrame == 0 { shot.frames.append(p) }
                if let d = decidedStep, step - d >= Int(madeTail / dt) { break }
                continue
            }

            // Integrate (semi-implicit Euler).
            v.y -= gravity * dt
            p += v * dt

            // Table top (only from above: a ball that left the table edge falls past it).
            if p.y < r && prev.y >= r - 1e-9 && onTable(p) {
                p.y = r
                let vn = -v.y
                if vn > rollThreshold {
                    let impact = bounce(&v, normal: Vec3(0, 1, 0), restitution: tableRestitution, friction: tableFriction)
                    if impact > 0.15 && step - lastTableStep > 24 {
                        lastTableStep = step
                        shot.events.append(CupPongEvent(step: step, kind: .table, slot: nil, strength: impact, position: p))
                    }
                } else {
                    // Rolling: can no longer reach a cup mouth (cup walls only push a rolling ball down/out).
                    v.y = 0
                    let k = max(0, 1 - rollDecel * dt)
                    v.x *= k
                    v.z *= k
                    decide(step)
                }
            }

            // Lawn (visual tail only).
            if p.y < groundY + r {
                p.y = groundY + r
                if v.y < 0 { v.y = -v.y * 0.35 }
                v.x *= 0.6
                v.z *= 0.6
                groundHits += 1
            }

            // Cups: rim torus + outer wall (cone).
            for (i, c) in cups.enumerated() {
                let dx = p.x - c.x, dz = p.z - c.z
                let reach = cupTopRadius + r + rimTube + 0.01
                let hd2 = dx * dx + dz * dz
                guard hd2 < reach * reach, p.y < cupHeight + r + rimTube + 0.01, p.y > -r else { continue }
                let hl = hd2.squareRoot()
                let ux = hl > 1e-9 ? dx / hl : 1, uz = hl > 1e-9 ? dz / hl : 0
                // Rim.
                let q = Vec3(c.x + ux * cupTopRadius, cupHeight, c.z + uz * cupTopRadius)
                let w = p - q
                let dist = w.length
                let minD = r + rimTube
                if dist < minD && dist > 1e-9 {
                    let n = w / dist
                    p = q + n * minD
                    let impact = bounce(&v, normal: n, restitution: rimRestitution, friction: rimFriction)
                    if decidedStep == nil && impact > 0.15 && step - lastCupStep[i] > 24 {
                        lastCupStep[i] = step
                        shot.events.append(CupPongEvent(step: step, kind: .rim, slot: c.slot, strength: impact, position: p))
                    }
                }
                // Outer wall: segment (bottomRadius, 0) -> (topRadius, height) in the (radial, y) half-plane.
                let dx2 = p.x - c.x, dz2 = p.z - c.z
                let d = (dx2 * dx2 + dz2 * dz2).squareRoot()
                let sr = cupTopRadius - cupBottomRadius, sh = cupHeight
                let outside = (d - cupBottomRadius) * sh - p.y * sr > 0
                if outside && d > 1e-9 {
                    let t = DetMath.clamp(((d - cupBottomRadius) * sr + p.y * sh) / (sr * sr + sh * sh), 0, 1)
                    let ed = d - (cupBottomRadius + t * sr), ey = p.y - t * sh
                    let dd = (ed * ed + ey * ey).squareRoot()
                    if dd < r && dd > 1e-9 {
                        let nd = ed / dd, ny = ey / dd
                        let vx = dx2 / d, vz = dz2 / d
                        let n = Vec3(vx * nd, ny, vz * nd)
                        p += n * (r - dd)
                        let impact = bounce(&v, normal: n, restitution: wallRestitution, friction: wallFriction)
                        if decidedStep == nil && impact > 0.15 && step - lastCupStep[i] > 24 {
                            lastCupStep[i] = step
                            shot.events.append(CupPongEvent(step: step, kind: .wall, slot: c.slot, strength: impact, position: p))
                        }
                    }
                }
            }

            // Made: the ball's center drops through the rim plane inside a cup.
            if decidedStep == nil && prev.y >= cupHeight && p.y < cupHeight {
                let f = (prev.y - cupHeight) / (prev.y - p.y)
                let cx = prev.x + (p.x - prev.x) * f, cz = prev.z + (p.z - prev.z) * f
                for (i, c) in cups.enumerated() {
                    let ex = cx - c.x, ez = cz - c.z
                    if ex * ex + ez * ez < cupTopRadius * cupTopRadius {
                        madeIndex = i
                        shot.made = true
                        shot.slot = c.slot
                        shot.events.append(CupPongEvent(step: step, kind: .made, slot: c.slot, strength: -v.y, position: p))
                        decide(step)
                        break
                    }
                }
            }

            // Off the table: below the top, outside it.
            if p.y < -0.05 {
                if !offEvent {
                    offEvent = true
                    if decidedStep == nil {
                        shot.events.append(CupPongEvent(step: step, kind: .off, slot: nil, strength: 0, position: p))
                    }
                }
                decide(step)
            }
            if step >= maxSteps { decide(step) }

            if full && step % stepsPerFrame == 0 { shot.frames.append(p) }

            if let d = decidedStep {
                if !full { break }
                if madeIndex == nil && (step - d >= Int(missTail / dt) || groundHits > 240) { break }
            }
        }
        shot.decisionStep = decidedStep ?? step
        shot.steps = step
        return shot
    }

    /// Reflects the velocity component into a static surface, with Coulomb friction. Returns the impact speed.
    @inline(__always)
    private static func bounce(_ v: inout Vec3, normal n: Vec3, restitution e: Double, friction mu: Double) -> Double {
        let vn = v.dot(n)
        guard vn < 0 else { return 0 }
        let vt = v - n * vn
        let tl = vt.length
        let dTan = mu * (1 + e) * (-vn)
        let vtNew = tl > dTan && tl > 1e-12 ? vt * ((tl - dTan) / tl) : Vec3.zero
        v = vtNew - n * (vn * e)
        return -vn
    }
}

// MARK: - Shot result

enum CupPongEventKind: Int, Codable {
    case table, rim, wall, made, off
}

struct CupPongEvent: Equatable {
    /// 480 Hz step since release. Frame index = step / stepsPerFrame.
    var step: Int
    var kind: CupPongEventKind
    /// Cup slot for rim / wall / made.
    var slot: Int?
    /// Impact speed (m/s).
    var strength: Double
    var position: Vec3
    var frame: Int { step / CupPongPhysics.stepsPerFrame }
    var time: Double { Double(step) * CupPongPhysics.dt }
}

struct CupPongShot: Equatable {
    var made = false
    /// Slot of the cup the ball went into.
    var slot: Int?
    /// Step at which the outcome was final (make, ball rolling, off the table, or the time cap).
    var decisionStep = 0
    var steps = 0
    var events: [CupPongEvent] = []
    /// Ball center at 120 Hz, frames[0] = release (only with `full: true`).
    var frames: [Vec3] = []
    var decisionTime: Double { Double(decisionStep) * CupPongPhysics.dt }
    var duration: Double { Double(max(0, frames.count - 1)) / CupPongPhysics.frameRate }
}
