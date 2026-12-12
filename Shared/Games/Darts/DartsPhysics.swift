import Foundation

// Darts physics: board geometry, scoring, hand sway, scatter and the (cosmetic) flight path.
//
// UNITS: "board units". 1000 board units = radius of the OUTER edge of the double ring.
// x grows to the right, y grows UP (toward the 20), origin = bullseye. Time: hold ticks at 60 Hz.
//
// Everything that decides an outcome is pure Swift: integer geometry for rings, DetMath.atan2 for the
// segment angle, DetMath.sin for the sway curve and SeededRandom for every random parameter. The stage
// MUST call these same functions (sway(for:dart:), simulateThrow) so what it draws is what apply() scored.

/// Where a dart landed on the board.
struct DartsHit: Codable, Equatable {
    /// 1...20 for segments, 25 for the bull (inner or outer), 0 for a miss.
    var n: Int
    /// 0 = miss, 1 = single, 2 = double, 3 = triple. Inner bull = (25, 2), outer bull = (25, 1).
    var m: Int

    static let miss = DartsHit(n: 0, m: 0)

    var score: Int { n * m }
    var isMiss: Bool { m == 0 }
    var isBull: Bool { n == 25 && m == 2 }
    var isOuterBull: Bool { n == 25 && m == 1 }

    /// Short label for the scoreboard detail: "T20", "D3", "5", "BULL", "25", "0".
    var label: String {
        switch (n, m) {
        case (_, 0): return "0"
        case (25, 2): return "BULL"
        case (25, _): return "25"
        case (_, 3): return "T\(n)"
        case (_, 2): return "D\(n)"
        default: return "\(n)"
        }
    }

    /// Text for the score popup: "T20 • 60", "BULL!", "25", "D3 • 6", "MISS".
    var popup: String {
        switch (n, m) {
        case (_, 0): return "MISS"
        case (25, 2): return "BULL!"
        case (25, _): return "25"
        case (_, 3), (_, 2): return "\(label) • \(score)"
        default: return "\(n)"
        }
    }
}

/// Per-dart hand-sway curve. Built from the match seed + dart index, so both phones get the same one.
/// `offset(ticks:)` is what the stage adds to the finger aim live, and what apply() adds at release.
struct DartsSway: Equatable {
    // Settle-in: the reticle starts displaced (arm still rising) and glides onto the aim point.
    var settle: Vec2
    // Wobble: two sinusoids per axis (slow drift + faster tremor). Angular speeds in rad/tick.
    var wx1: Double, wx2: Double, px1: Double, px2: Double
    var wy1: Double, wy2: Double, py1: Double, py2: Double

    /// Wobble amplitude in board units after `h` ticks of holding (steady, then fatigue after ~2.5 s).
    static func amplitude(ticks h: Int) -> Double {
        let P = DartsPhysics.self
        let t = Double(max(0, h)) / P.tickRate
        guard t > P.fatigueStart else { return P.swayBase }
        let u = t - P.fatigueStart
        return min(P.swayMax, P.swayBase + P.fatigueLinear * u + P.fatigueQuad * u * u)
    }

    /// Settle-in weight: 1 at touch-down, eases to 0 at `settleTicks`.
    static func settleWeight(ticks h: Int) -> Double {
        let k = 1.0 - Double(max(0, h)) / Double(DartsPhysics.settleTicks)
        return k > 0 ? k * k * k : 0
    }

    /// Sway offset (board units) after holding for `h` ticks.
    func offset(ticks h: Int) -> Vec2 {
        let t = Double(max(0, h))
        let a = DartsSway.amplitude(ticks: h)
        let sx = 0.62 * DetMath.sin(wx1 * t + px1) + 0.38 * DetMath.sin(wx2 * t + px2)
        let sy = 0.62 * DetMath.sin(wy1 * t + py1) + 0.38 * DetMath.sin(wy2 * t + py2)
        return Vec2(sx * a, sy * a) + settle * DartsSway.settleWeight(ticks: h)
    }
}

/// Everything that happened to one throw (for apply() and for the stage's animation).
struct DartsThrow: Equatable {
    /// Finger aim point (from the move), board units.
    var aim: Vec2
    /// Hand sway at release.
    var sway: Vec2
    /// Small seeded release scatter.
    var scatter: Vec2
    /// Where the dart sticks (quantized to whole board units — scoring uses exactly this point).
    var x: Int
    var y: Int
    var hit: DartsHit
    var landing: Vec2 { Vec2(Double(x), Double(y)) }
    /// Point the reticle showed at release (aim + sway) — what the player saw.
    var reticle: Vec2 { aim + sway }
}

/// One sample of the (cosmetic, but deterministic) flight animation.
struct DartsFlightFrame: Equatable {
    /// 0 at release ... 1 at impact.
    var t: Double
    /// Fraction of the way from the launch point to the landing point (eased, 0...1).
    var progress: Double
    /// Extra upward lift of the arc, in board units (0 at both ends, peak `flightArc`).
    var lift: Double
    /// Draw scale relative to the stuck dart (starts big = near the camera, ends at 1).
    var scale: Double
    /// Nose-up pitch in radians for rendering (positive = nose up), turns nose-down near the end.
    var pitch: Double
}

enum DartsPhysics {
    // MARK: Board geometry (board units; 1000 = outer edge of the double ring)

    static let unitsPerRadius = 1000.0
    /// Segment numbers clockwise from the top.
    static let segments = [20, 1, 18, 4, 13, 6, 10, 15, 2, 17, 3, 19, 7, 16, 8, 11, 14, 9, 12, 5]
    static let bullRadius = 37          // inner bull (50): r <= 37
    static let outerBullRadius = 94     // outer bull (25): r <= 94
    static let trebleInner = 582        // treble ring: 582 <= r <= 629
    static let trebleOuter = 629
    static let doubleInner = 953        // double ring: 953 <= r <= 1000
    static let doubleOuter = 1000
    /// Cosmetic: outer edge of the black number band (darts beyond this hit the wall).
    static let boardEdge = 1320

    // MARK: Input limits (validated)

    static let maxAim = 1600
    static let minHold = 6
    static let maxHold = 1200

    // MARK: Sway / scatter tuning

    static let tickRate = 60.0
    /// Steady wobble amplitude (board units) for the first `fatigueStart` seconds.
    static let swayBase = 30.0
    static let fatigueStart = 2.5
    static let fatigueLinear = 16.0     // + units per second after fatigueStart
    static let fatigueQuad = 10.0       // + units per second^2 after fatigueStart
    static let swayMax = 280.0
    /// Settle-in: initial offset magnitude range and how long it takes to glide in.
    static let settleMin = 55.0
    static let settleMax = 100.0
    static let settleTicks = 36
    /// Slow drift / fast tremor frequencies (Hz).
    static let driftHz = (0.32, 0.55)
    static let tremorHz = (1.05, 1.60)
    /// Release scatter: triangular distribution in [-scatter, scatter] per axis.
    static let scatter = 20.0

    // MARK: Flight (cosmetic, for the stage)

    static let flightTicks = 18                 // 0.3 s at 60 Hz
    static let flightArc = 140.0                // board units of lift at the peak
    static let flightStartScale = 2.6

    // MARK: Random streams

    static func swayStream(_ dart: Int) -> UInt64 { 0xDA27_5A00_0000 &+ UInt64(dart) }
    static func scatterStream(_ dart: Int) -> UInt64 { 0xDA27_5C00_0000 &+ UInt64(dart) }

    // MARK: Scoring

    /// Scores a point in board units. Ring tests are exact integer comparisons on r^2.
    static func score(x: Int, y: Int) -> DartsHit {
        let r2 = x * x + y * y
        if r2 <= bullRadius * bullRadius { return DartsHit(n: 25, m: 2) }
        if r2 <= outerBullRadius * outerBullRadius { return DartsHit(n: 25, m: 1) }
        if r2 > doubleOuter * doubleOuter { return .miss }
        let n = segment(x: x, y: y)
        if r2 >= doubleInner * doubleInner { return DartsHit(n: n, m: 2) }
        if r2 >= trebleInner * trebleInner && r2 <= trebleOuter * trebleOuter { return DartsHit(n: n, m: 3) }
        return DartsHit(n: n, m: 1)
    }

    /// Segment number at a point (angle measured clockwise from straight up).
    static func segment(x: Int, y: Int) -> Int {
        let a = DetMath.atan2(Double(x), Double(y))           // 0 = up, +pi/2 = right
        let width = DetMath.twoPi / 20
        var i = Int(((a + width / 2) / width).rounded(.down))
        i = ((i % 20) + 20) % 20
        return segments[i]
    }

    /// Index (0...19, clockwise from the top) of segment number `n`.
    static func index(of n: Int) -> Int? { segments.firstIndex(of: n) }

    /// Center angle (radians, clockwise from up) of segment number `n`.
    static func angle(of n: Int) -> Double { Double(index(of: n) ?? 0) * DetMath.twoPi / 20 }

    /// A point (board units) at radius `r` on the center line of segment `n`.
    static func point(segment n: Int, radius r: Double) -> Vec2 {
        let a = angle(of: n)
        return Vec2(DetMath.sin(a) * r, DetMath.cos(a) * r)
    }

    /// Aim point for a specific bed: multiplier 3 = treble, 2 = double, 1 = big outer single, (25,2) bull.
    static func target(n: Int, m: Int) -> Vec2 {
        if n == 25 { return m == 2 ? .zero : Vec2(0, Double(bullRadius + outerBullRadius) / 2) }
        switch m {
        case 3: return point(segment: n, radius: Double(trebleInner + trebleOuter) / 2)
        case 2: return point(segment: n, radius: Double(doubleInner + doubleOuter) / 2)
        default: return point(segment: n, radius: Double(trebleOuter + doubleInner) / 2)
        }
    }

    // MARK: Sway + scatter

    /// The sway curve for the `dart`-th dart of the match (0-based, counts both players' darts).
    static func sway(seed: MatchSeed, dart: Int) -> DartsSway {
        var r = SeededRandom(seed: seed, stream: swayStream(dart))
        let tick = DetMath.twoPi / tickRate        // rad/tick for 1 Hz
        let mag = r.double(settleMin, settleMax)
        let dir = -DetMath.halfPi + r.jitter(0.9)  // mostly from below: the arm rising into the throw
        let settle = Vec2(DetMath.cos(dir) * mag, DetMath.sin(dir) * mag)
        return DartsSway(
            settle: settle,
            wx1: r.double(driftHz.0, driftHz.1) * tick, wx2: r.double(tremorHz.0, tremorHz.1) * tick,
            px1: r.double(0, DetMath.twoPi), px2: r.double(0, DetMath.twoPi),
            wy1: r.double(driftHz.0, driftHz.1) * tick, wy2: r.double(tremorHz.0, tremorHz.1) * tick,
            py1: r.double(0, DetMath.twoPi), py2: r.double(0, DetMath.twoPi))
    }

    /// Small release scatter for the `dart`-th dart (triangular, ±`scatter` per axis).
    static func scatter(seed: MatchSeed, dart: Int) -> Vec2 {
        var r = SeededRandom(seed: seed, stream: scatterStream(dart))
        let sx = (r.unit() + r.unit() - 1) * scatter
        let sy = (r.unit() + r.unit() - 1) * scatter
        return Vec2(sx, sy)
    }

    /// THE throw simulation. apply() uses it; the stage re-runs it to animate the same landing.
    static func simulateThrow(x: Int, y: Int, h: Int, seed: MatchSeed, dart: Int) -> DartsThrow {
        let aim = Vec2(Double(x), Double(y))
        let sw = sway(seed: seed, dart: dart).offset(ticks: h)
        let sc = scatter(seed: seed, dart: dart)
        let p = aim + sw + sc
        let lx = Int(p.x.rounded()), ly = Int(p.y.rounded())
        return DartsThrow(aim: aim, sway: sw, scatter: sc, x: lx, y: ly, hit: score(x: lx, y: ly))
    }

    // MARK: Flight path (cosmetic)

    /// Flight samples from release (t = 0) to impact (t = 1), `flightTicks + 1` frames at 60 Hz.
    static func flight() -> [DartsFlightFrame] {
        (0...flightTicks).map { flightFrame(t: Double($0) / Double(flightTicks)) }
    }

    /// One flight sample at normalized time `t` (0...1).
    static func flightFrame(t raw: Double) -> DartsFlightFrame {
        let t = DetMath.clamp(raw, 0, 1)
        // Fast out of the hand, slight drag before impact.
        let progress = 1 - (1 - t) * (1 - t) * (1 - 0.35 * t)
        let lift = 4 * t * (1 - t) * flightArc
        // Perspective: big near the camera, shrinking quickly then settling at 1.
        let k = 1 - progress
        let scale = 1 + (flightStartScale - 1) * k * k
        let pitch = 0.55 * (1 - 2 * t)
        return DartsFlightFrame(t: t, progress: progress, lift: lift, scale: scale, pitch: pitch)
    }
}
