import Foundation

// Darts physics: board geometry, scoring, the flick -> landing mapping, scatter and the (cosmetic) flight path.
//
// UNITS: "board units". 1000 board units = radius of the OUTER edge of the double ring.
// x grows to the right, y grows UP (toward the 20), origin = bullseye.
// A throw is a FLICK: the release-velocity vector (sx, sy) in 1/1000 of the scene height over `ms` milliseconds
// (the stage always sends the vector over the last 80 ms). Its slope sx/sy aims sideways, its speed
// |(sx, sy)| / ms (screen heights per second) aims up/down: a medium flick hits the bull, harder goes up toward
// the 20, softer drops low.
//
// Everything that decides an outcome is pure Swift: integer geometry for rings, DetMath.atan2 for the
// segment angle, + - * / squareRoot for the flick mapping and SeededRandom for the scatter. The stage MUST call
// these same functions (simulateThrow via DartsRules.simulate) so what it draws is what apply() scored.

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

/// Everything that happened to one throw (for apply() and for the stage's animation).
struct DartsThrow: Equatable {
    /// Release speed of the flick, screen heights per second.
    var speed: Double
    /// Sideways slope of the stroke (dx / dy), clamped to ±`maxRatio`.
    var ratio: Double
    /// Where the flick sends the dart before the scatter (board units).
    var aim: Vec2
    /// Small seeded release scatter.
    var scatter: Vec2
    /// Where the dart sticks (quantized to whole board units — scoring uses exactly this point).
    var x: Int
    var y: Int
    var hit: DartsHit
    var landing: Vec2 { Vec2(Double(x), Double(y)) }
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

    /// Sideways swipe component (1/1000 scene height), + = right.
    static let sxRange = -1500...1500
    /// Upward swipe component (1/1000 scene height); must go up.
    static let syRange = 30...1500
    /// Duration the swipe vector was measured over (ms). The stage always sends `flickMs`.
    static let msRange = 20...1500
    /// Fastest finger: 20 screen heights per second (|(sx, sy)| / ms <= 20).
    static let maxFlickSpeed = 20
    /// The stage measures the release velocity over this window and sends it as (sx, sy, ms = flickMs).
    static let flickMs = 80

    // MARK: Flick -> aim mapping (changing any of these changes outcomes: bump rulesVersion)

    /// Release speed (screen heights / s) that lands on the bull's height.
    static let idealSpeed = 3.0
    /// Vertical reach: y = u * gainY (outer-double radii) with u = (p - 1) / (p + 1), p = speed / idealSpeed.
    static let gainY = 2.0
    /// Sideways reach: x = (sx / sy) * gainX (outer-double radii). ~5 degrees of stroke angle ≈ one segment at T20.
    static let gainX = 2.0
    /// Slope clamp (≈ 39 degrees off vertical): keeps even wild flicks on screen (|x| <= 1.6 radii).
    static let maxRatio = 0.8
    /// Vertical clamp (radii) — only reachable with forged slow durations; keeps landings near the board.
    static let maxDrop = 1.6
    /// Release scatter: triangular distribution in [-scatter, scatter] per axis (board units, 2% of the radius).
    static let scatter = 20.0

    // MARK: Flight (cosmetic, for the stage)

    static let tickRate = 60.0
    static let flightTicks = 18                 // 0.3 s at 60 Hz
    static let flightArc = 140.0                // board units of lift at the peak
    /// Largest draw scale of the dart in hand / at release, relative to a stuck dart (near the camera).
    static let flightStartScale = 1.6

    // MARK: Random streams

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

    // MARK: Flick + scatter

    /// Where a flick sends the dart (board units), before the scatter.
    /// `speed` = |(sx, sy)| / ms in screen heights per second, `ratio` = clamp(sx / sy).
    static func aim(sx: Int, sy: Int, ms: Int) -> (aim: Vec2, speed: Double, ratio: Double) {
        let fx = Double(sx), fy = Double(max(1, sy)), t = Double(max(1, ms))
        let ratio = DetMath.clamp(fx / fy, -maxRatio, maxRatio)
        let speed = (fx * fx + fy * fy).squareRoot() / t
        let p = speed / idealSpeed
        let u = (p - 1) / (p + 1)
        let x = ratio * gainX
        let y = DetMath.clamp(u * gainY, -maxDrop, maxDrop)
        return (Vec2(x * unitsPerRadius, y * unitsPerRadius), speed, ratio)
    }

    /// The flick (slope, release speed in screen heights / s) whose noise-free aim is `target` (board units).
    /// Exact inverse of `aim` inside the reachable range.
    static func flick(toward target: Vec2) -> (ratio: Double, speed: Double) {
        let ratio = DetMath.clamp(target.x / unitsPerRadius / gainX, -maxRatio, maxRatio)
        let u = DetMath.clamp(target.y / unitsPerRadius / gainY, -0.95, 0.95)
        let p = (1 + u) / (1 - u)
        return (ratio, p * idealSpeed)
    }

    /// Quantized, always-valid swipe (sx, sy, ms = flickMs) for a stroke slope and release speed (screen heights / s).
    static func swipe(ratio: Double, speed: Double) -> (sx: Int, sy: Int, ms: Int) {
        let ms = flickMs
        let r = DetMath.clamp(ratio.isFinite ? ratio : 0, -maxRatio, maxRatio)
        let s = DetMath.clamp(speed.isFinite ? speed : idealSpeed, 0, Double(maxFlickSpeed))
        let len = s * Double(ms)
        let dy = len / (1 + r * r).squareRoot()
        return clampSwipe(sx: r * dy, sy: dy, ms: ms)
    }

    /// Rounds a swipe vector (1/1000 scene heights) into the validated ranges, scaling it down if it is faster
    /// than a finger. Used by the stage (real flicks) and the bot.
    static func clampSwipe(sx rawX: Double, sy rawY: Double, ms: Int) -> (sx: Int, sy: Int, ms: Int) {
        let t = min(msRange.upperBound, max(msRange.lowerBound, ms))
        var x = rawX.isFinite ? DetMath.clamp(rawX, Double(sxRange.lowerBound), Double(sxRange.upperBound)) : 0
        var y = rawY.isFinite ? DetMath.clamp(rawY, Double(syRange.lowerBound), Double(syRange.upperBound))
                              : Double(syRange.lowerBound)
        let maxLen = Double(maxFlickSpeed * t)
        let len = (x * x + y * y).squareRoot()
        if len > maxLen { x *= maxLen / len; y *= maxLen / len }
        var sx = Int(x.rounded()), sy = max(syRange.lowerBound, Int(y.rounded()))
        // Rounding may poke just past the finger limit: trim the larger component (all values <= 1500 here).
        let lim2 = maxFlickSpeed * t * maxFlickSpeed * t
        while sx * sx + sy * sy > lim2 {
            if sy > syRange.lowerBound && sy >= Int(sx.magnitude) { sy -= 1 } else if sx != 0 { sx += sx > 0 ? -1 : 1 } else { break }
        }
        return (sx, sy, t)
    }

    /// Small release scatter for the `dart`-th dart (triangular, ±`scatter` per axis).
    static func scatter(seed: MatchSeed, dart: Int) -> Vec2 {
        var r = SeededRandom(seed: seed, stream: scatterStream(dart))
        let sx = (r.unit() + r.unit() - 1) * scatter
        let sy = (r.unit() + r.unit() - 1) * scatter
        return Vec2(sx, sy)
    }

    /// THE throw simulation. apply() uses it; the stage re-runs it to animate the same landing.
    /// `dart` = darts thrown in the match so far (selects the scatter stream).
    static func simulateThrow(sx: Int, sy: Int, ms: Int, seed: MatchSeed, dart: Int) -> DartsThrow {
        let a = aim(sx: sx, sy: sy, ms: ms)
        let sc = scatter(seed: seed, dart: dart)
        let p = a.aim + sc
        let lx = Int(p.x.rounded()), ly = Int(p.y.rounded())
        return DartsThrow(speed: a.speed, ratio: a.ratio, aim: a.aim, scatter: sc, x: lx, y: ly, hit: score(x: lx, y: ly))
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
