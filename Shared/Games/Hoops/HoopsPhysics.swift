import Foundation

// MARK: - World
//
// Units: meters, seconds, m/s. Right-handed world seen from behind the shooter:
//   x = right, y = up (floor at y = 0), z = forward toward the hoop (shooter's release point at z = 0).
// Everything here is DETERMINISTIC: plain Double + - * / and squareRoot(), DetMath for trig, a fixed
// 240 Hz step. `HoopsRules.apply` and `HoopsStage.animate` both call `HoopsPhysics.simulate`, so the
// animation always shows exactly the outcome the rules computed (on both phones).

/// Physics + input mapping for Hoops. Pure Swift (Foundation only).
enum HoopsPhysics {
    // Simulation
    static let dt = 1.0 / 240.0
    /// Recorded frames are every `stepsPerFrame` steps (120 Hz).
    static let stepsPerFrame = 2
    static let frameRate = 120.0
    static let maxTime = 4.0
    static var maxSteps: Int { Int(maxTime / dt) }
    static let gravity = 9.81

    // Ball
    static let ballRadius = 0.12
    /// Where the ball leaves the hand.
    static let release = Vec3(0, 1.9, 0)

    // Rim: a torus, centerline circle of radius `rimRadius` around (hoopX, rimHeight, rimZ).
    static let rimHeight = 3.05
    static let rimZ = 4.3
    static let rimTube = 0.01
    /// Torus centerline radius. Inner edge = rimRadius - rimTube = 0.23.
    static let rimRadius = 0.24
    static let rimRestitution = 0.6
    static let rimFriction = 0.22

    // Backboard: thin rectangle in the plane z = boardZ, x in hoopX ± boardHalfWidth, y in boardBottom...boardTop.
    static let boardZ = rimZ + rimRadius + 0.15
    static let boardHalfWidth = 0.9
    static let boardBottom = 2.90
    static let boardTop = 3.95
    /// Painted target square (visual only): x ± targetHalfWidth, y targetBottom...targetTop.
    static let targetHalfWidth = 0.295
    static let targetBottom = rimHeight
    static let targetTop = rimHeight + 0.45
    static let boardRestitution = 0.74
    static let boardFriction = 0.15

    // Net (only slows/centers a ball that has been scored — it is mostly visual).
    static let netDepth = 0.42
    static let netBottomRadius = 0.15

    // Floor
    static let floorRestitution = 0.72
    static let floorFriction = 0.25

    // Input mapping (see `launchVelocity`)
    /// Launch elevation above horizontal.
    static let launchElevation = 58.0 * DetMath.pi / 180.0
    static let sinElevation = DetMath.sin(launchElevation)
    static let cosElevation = DetMath.cos(launchElevation)
    /// Release speed (screen heights per second) that gives the ideal power. Real thumb flicks on a phone measure
    /// roughly 2-9 screen heights/s at release, so the curve below is FLAT over that whole band.
    static let idealFlick = 3.0
    static let powerMin = 0.15, powerMax = 4.0
    /// u = (p - 1) / (p + 1) in (-1, 1). Harder flicks go only slightly deeper (`depthSlope`), so any confident flick
    /// reaches the rim and the skill is the DIRECTION (and timing on the moving hoop). Lazy swipes (p < weakPower)
    /// fall short fast.
    static let depthSlope = 0.03
    static let shortSlope = 0.045
    static let weakU = -0.5
    static let weakDrop = 0.9
    static let speedFactorMin = 0.6, speedFactorMax = 1.1
    /// Lateral aim at the rim distance (m) per unit of sx/sy.
    static let lateralGain = 1.5
    /// Soft dead zone (m): small sideways drift of a "straight" flick is mostly ignored.
    static let lateralDeadZone = 0.08
    static let maxSwipeRatio = 1.5
    /// The power curve targets a point this far past the rim center (slightly deep = more swishes).
    static let aimDepth = 0.02

    // MARK: Input -> launch

    /// Flick power: 1.0 = ideal. `sx`, `sy` in 1/1000 screen heights, `ms` in milliseconds.
    static func power(sx: Int, sy: Int, ms: Int) -> Double {
        let len = (Double(sx) * Double(sx) + Double(sy) * Double(sy)).squareRoot() / 1000
        let speed = len / (Double(max(ms, 1)) / 1000)
        return DetMath.clamp(speed / idealFlick, powerMin, powerMax)
    }

    /// Lateral aim offset (m) at the rim distance for a swipe.
    static func lateral(sx: Int, sy: Int) -> Double {
        let ratio = DetMath.clamp(Double(sx) / Double(max(sy, 1)), -maxSwipeRatio, maxSwipeRatio)
        let l0 = ratio * lateralGain
        let a = l0 < 0 ? -l0 : l0
        return l0 * a / (a + lateralDeadZone)
    }

    /// Inverse of `lateral` for a swipe ratio sx/sy (used by the bot and aim guides).
    static func swipeRatio(forLateral l: Double) -> Double {
        let a = l < 0 ? -l : l
        let l0 = (a + (a * a + 4 * a * lateralDeadZone).squareRoot()) / 2
        return DetMath.clamp((l < 0 ? -l0 : l0) / lateralGain, -maxSwipeRatio, maxSwipeRatio)
    }

    /// Speed multiplier for a power value.
    static func speedFactor(power p: Double) -> Double {
        let u = (p - 1) / (p + 1)
        var f = 1 + (u >= 0 ? depthSlope : shortSlope) * u
        if u < weakU { f -= weakDrop * (weakU - u) }
        return DetMath.clamp(f, speedFactorMin, speedFactorMax)
    }

    /// Launch speed that sends the ball through a point `distance` m away (horizontally) at rim height.
    static func idealSpeed(distance d: Double) -> Double {
        let dy = rimHeight - release.y
        let tanE = sinElevation / cosElevation
        let denom = 2 * cosElevation * cosElevation * (d * tanE - dy)
        return (gravity * d * d / denom).squareRoot()
    }

    /// Launch velocity for power `p` (1 = ideal) and lateral aim `l` (m at the rim distance).
    static func launchVelocity(power p: Double, lateral l: Double) -> Vec3 {
        let dxz = (l * l + rimZ * rimZ).squareRoot()
        let v = idealSpeed(distance: dxz + aimDepth) * speedFactor(power: p)
        let vh = v * cosElevation
        return Vec3(l / dxz * vh, v * sinElevation, rimZ / dxz * vh)
    }

    static func launchVelocity(sx: Int, sy: Int, ms: Int) -> Vec3 {
        launchVelocity(power: power(sx: sx, sy: sy, ms: ms), lateral: lateral(sx: sx, sy: sy))
    }

    // MARK: Simulation

    /// Simulates one shot. `startTime` = seconds since the ball became ready (move.t / 60): it places the
    /// moving hoop. `full == false` stops as soon as the outcome is final (made, or the ball touched the floor),
    /// which `apply` uses for speed; made/swish are identical either way (tested).
    static func simulate(velocity v0: Vec3, startTime: Double, motion: HoopsHoopMotion, full: Bool = true) -> HoopsShot {
        var shot = HoopsShot()
        var p = release, v = v0
        let r = ballRadius
        var inNet = false
        var wentUpThrough = false
        var touched = false
        // A make is "through" once the whole ball is below the rim; swish is decided then.
        var through = false
        var pendingSwish = false
        var lastRimEventStep = -1000, lastBoardEventStep = -1000
        var firstFloorStep: Int? = nil
        let steps = maxSteps
        if full { shot.frames.reserveCapacity(steps / stepsPerFrame + 2) }
        if full { shot.frames.append(HoopsFrame(ball: p, hoopX: motion.x(at: startTime))) }
        var step = 0
        while step < steps {
            step += 1
            let tau = startTime + Double(step) * dt
            let hx = motion.x(at: tau)
            let hvx = motion.vx(at: tau)
            let prev = p

            // Integrate (semi-implicit Euler).
            v.y -= gravity * dt
            if inNet {
                // The net grabs the ball: damp sideways motion relative to the hoop, center it, slow the drop a bit.
                let below = rimHeight - p.y
                if below > -r && below < netDepth + r {
                    let rx = v.x - hvx
                    v.x = hvx + rx * 0.94 + (hx - p.x) * 30 * dt
                    v.z = v.z * 0.94 + (rimZ - p.z) * 30 * dt
                    v.y *= 0.992
                }
            }
            p += v * dt

            // Rim (torus).
            do {
                let dx = p.x - hx, dz = p.z - rimZ
                let hl = (dx * dx + dz * dz).squareRoot()
                let q: Vec3 = hl > 1e-9
                    ? Vec3(hx + dx / hl * rimRadius, rimHeight, rimZ + dz / hl * rimRadius)
                    : Vec3(hx + rimRadius, rimHeight, rimZ)
                let w = p - q
                let dist = w.length
                let minD = r + rimTube
                if dist < minD && dist > 1e-9 {
                    let n = w / dist
                    p = q + n * minD
                    let impact = bounce(&v, normal: n, surfaceVX: hvx, restitution: rimRestitution, friction: rimFriction)
                    if impact > 0 {
                        if !shot.made { touched = true } else if !through { pendingSwish = false }
                        shot.rimHits += impact > 0.3 ? 1 : 0
                        if impact > 0.3 && step - lastRimEventStep > 30 {
                            lastRimEventStep = step
                            shot.events.append(HoopsEvent(step: step, kind: .rim, strength: impact, position: p))
                        }
                    }
                }
            }

            // Backboard (bounded rectangle; edges handled by the closest-point test).
            do {
                let q = Vec3(DetMath.clamp(p.x, hx - boardHalfWidth, hx + boardHalfWidth),
                             DetMath.clamp(p.y, boardBottom, boardTop), boardZ)
                let w = p - q
                let dist = w.length
                if dist < r && dist > 1e-9 {
                    let n = w / dist
                    p = q + n * r
                    let impact = bounce(&v, normal: n, surfaceVX: hvx, restitution: boardRestitution, friction: boardFriction)
                    if impact > 0 {
                        if !shot.made { touched = true } else if !through { pendingSwish = false }
                        if impact > 0.3 {
                            shot.boardHit = true
                            if step - lastBoardEventStep > 30 {
                                lastBoardEventStep = step
                                shot.events.append(HoopsEvent(step: step, kind: .board, strength: impact, position: p))
                            }
                        }
                    }
                }
            }

            // Floor.
            if p.y < r {
                p.y = r
                let impact = bounce(&v, normal: Vec3(0, 1, 0), surfaceVX: 0, restitution: floorRestitution, friction: floorFriction)
                if impact > 0.4 {
                    if firstFloorStep == nil { firstFloorStep = step }
                    shot.events.append(HoopsEvent(step: step, kind: .floor, strength: impact, position: p))
                } else if impact > 0, firstFloorStep == nil {
                    firstFloorStep = step
                }
            }

            // Rim plane crossings.
            if prev.y >= rimHeight && p.y < rimHeight || prev.y < rimHeight && p.y >= rimHeight {
                let f = (prev.y - rimHeight) / (prev.y - p.y)
                let cx = prev.x + (p.x - prev.x) * f - hx
                let cz = prev.z + (p.z - prev.z) * f - rimZ
                let inside = cx * cx + cz * cz < rimRadius * rimRadius
                if p.y < prev.y {
                    if inside && !shot.made && !wentUpThrough {
                        shot.made = true
                        pendingSwish = !touched
                        inNet = true
                    }
                } else if inside {
                    // Came up through the ring from below: can't count as a basket afterwards.
                    wentUpThrough = true
                }
            }
            if shot.made && !through && p.y < rimHeight - r - rimTube {
                through = true
                shot.swish = pendingSwish
                shot.makeStep = step
                shot.events.append(HoopsEvent(step: step, kind: .make, strength: shot.swish ? 1 : 0, position: p))
            }
            if inNet && p.y < rimHeight - netDepth - r * 2 { inNet = false }

            if full && step % stepsPerFrame == 0 {
                shot.frames.append(HoopsFrame(ball: p, hoopX: hx))
            }

            // Stop?
            let out = p.z > 9 || p.z < -4 || p.x > 7 || p.x < -7
            if out { break }
            if full {
                if let f = firstFloorStep, step - f >= Int(0.6 / dt) { break }
            } else if through || (!shot.made && firstFloorStep != nil) {
                break
            }
        }
        if shot.made && !through { shot.swish = pendingSwish; shot.makeStep = step }
        shot.steps = step
        return shot
    }

    static func simulate(_ move: HoopsRules.Move, motion: HoopsHoopMotion, full: Bool = true) -> HoopsShot {
        simulate(velocity: launchVelocity(sx: move.sx, sy: move.sy, ms: move.ms),
                 startTime: Double(move.t) / 60, motion: motion, full: full)
    }

    /// Reflects the velocity component into the surface (moving sideways at `surfaceVX`), with Coulomb friction.
    /// Returns the impact speed (0 if the ball was already separating).
    @inline(__always)
    private static func bounce(_ v: inout Vec3, normal n: Vec3, surfaceVX: Double, restitution e: Double, friction mu: Double) -> Double {
        let sv = Vec3(surfaceVX, 0, 0)
        let vr = v - sv
        let vn = vr.dot(n)
        guard vn < 0 else { return 0 }
        let vt = vr - n * vn
        let tl = vt.length
        let dTan = mu * (1 + e) * (-vn)
        let vtNew = tl > dTan && tl > 1e-12 ? vt * ((tl - dTan) / tl) : Vec3.zero
        v = sv + vtNew - n * (vn * e)
        return -vn
    }
}

// MARK: - Hoop motion

/// Side-to-side hoop motion (rim + board + net move together): x(τ) = amplitude · sin(phase + 2π τ / period).
/// τ = seconds since the ball became ready. The period is a whole number of 60 Hz ticks, so the motion repeats
/// exactly every `periodTicks` ticks — the stage may wrap its tick counter modulo `periodTicks`.
struct HoopsHoopMotion: Codable, Equatable {
    var amplitude: Double
    var periodTicks: Int
    var phase: Double

    static let still = HoopsHoopMotion(amplitude: 0, periodTicks: 180, phase: 0)
    var isMoving: Bool { amplitude > 0 }
    var omega: Double { DetMath.twoPi / (Double(periodTicks) / 60) }

    func x(at tau: Double) -> Double {
        amplitude > 0 ? amplitude * DetMath.sin(phase + omega * tau) : 0
    }

    func vx(at tau: Double) -> Double {
        amplitude > 0 ? amplitude * omega * DetMath.cos(phase + omega * tau) : 0
    }

    func x(atTick t: Int) -> Double { x(at: Double(t) / 60) }
}

// MARK: - Shot result

enum HoopsEventKind: Int, Codable {
    case rim, board, floor, make
}

struct HoopsEvent: Equatable {
    /// 240 Hz step index since release. Frame index = step / HoopsPhysics.stepsPerFrame. Time = step * dt.
    var step: Int
    var kind: HoopsEventKind
    /// Impact speed (m/s) for rim/board/floor; for `.make` 1 = swish, 0 = touched rim/board first.
    var strength: Double
    var position: Vec3
    var time: Double { Double(step) * HoopsPhysics.dt }
    var frame: Int { step / HoopsPhysics.stepsPerFrame }
}

struct HoopsFrame: Equatable {
    var ball: Vec3
    var hoopX: Double
}

struct HoopsShot: Equatable {
    var made = false
    /// Made without touching rim or board (decided once the whole ball is below the rim).
    var swish = false
    /// Step at which the made ball was completely through the rim (the `.make` event).
    var rimHits = 0
    var boardHit = false
    var makeStep: Int?
    var steps = 0
    var events: [HoopsEvent] = []
    /// Ball + hoop position at 120 Hz, frames[0] = release (only when simulated with `full: true`).
    var frames: [HoopsFrame] = []
    var duration: Double { Double(steps) * HoopsPhysics.dt }
}
