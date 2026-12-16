import Foundation
import CoreGraphics

/// Pure spin math (no UIKit, unit tested): seat geometry, the deceleration curve that lands EXACTLY on a target
/// chosen in advance, and the flick tracker. Angles are UIKit screen angles: 0 = right, +π/2 = down, positive =
/// clockwise on screen. Nothing here is replayed on another phone, so plain Foundation math is fine.
enum SpinTheBottleSpin {
    static let twoPi = 2 * Double.pi
    /// Curve exponent p: speed ω(t) = ω₀ (1 − t/T)^p, angle θ(t) = θ₀ + Θ (1 − (1 − t/T)^(p+1)).
    static let exponent = 2.2
    /// Allowed spin durations (seconds) and the flick speeds we accept (rad/s).
    static let durations: ClosedRange<Double> = 3.4...6.8
    static let speeds: ClosedRange<Double> = 10...24
    /// Reduce Motion: short and calm.
    static let reducedDuration = 1.8
    static let reducedExponent = 1.6

    /// One spin from `start` to `start + total` in `duration` seconds.
    struct Plan: Equatable {
        var start: Double
        /// Signed total angle Θ (sign = direction).
        var total: Double
        var duration: Double
        var exponent: Double

        var end: Double { start + total }
        var direction: Double { total >= 0 ? 1 : -1 }

        func angle(at t: Double) -> Double {
            guard duration > 0 else { return end }
            let u = min(max(t / duration, 0), 1)
            return start + total * (1 - pow(1 - u, exponent + 1))
        }

        /// Signed angular speed (rad/s).
        func speed(at t: Double) -> Double {
            guard duration > 0 else { return 0 }
            let u = min(max(t / duration, 0), 1)
            return total * (exponent + 1) / duration * pow(1 - u, exponent)
        }
    }

    /// The spin that starts at `start` with signed `speed` and stops exactly on `target` (mod 2π).
    /// Picks the number of extra turns k so the duration stays in `durations`, closest to a speed-dependent ideal;
    /// then ω(0) equals `speed` exactly (no jump at release).
    static func plan(from start: Double, speed: Double, target: Double, reduceMotion: Bool = false) -> Plan {
        let s: Double = speed < 0 ? -1 : 1
        let w = max(abs(speed), 0.5)
        var delta = ((target - start) * s).truncatingRemainder(dividingBy: twoPi)
        if delta < 0 { delta += twoPi }
        if reduceMotion {
            return Plan(start: start, total: s * (delta + twoPi), duration: reducedDuration, exponent: reducedExponent)
        }
        let p = exponent
        let ideal = min(max(3.6 + 0.1 * w, 3.8), 6.2)
        var best: (angle: Double, duration: Double, error: Double)?
        var nearest: (angle: Double, duration: Double, error: Double)?
        for k in 0..<64 {
            let angle = delta + twoPi * Double(k)
            let t = angle * (p + 1) / w
            let error = abs(t - ideal)
            if nearest == nil || error < nearest!.error { nearest = (angle, t, error) }
            if durations.contains(t), best == nil || error < best!.error { best = (angle, t, error) }
            if t > durations.upperBound { break }
        }
        // Speeds outside `speeds` may not fit the range: keep the nearest turn count and clamp the duration.
        let pick = best ?? nearest!
        let duration = min(max(pick.duration, durations.lowerBound), durations.upperBound)
        return Plan(start: start, total: s * pick.angle, duration: duration, exponent: p)
    }

    /// Seat i of n sits at π/2 + 2πi/n: seat 0 at the bottom, seat 1 to its screen-left ("pass it to your left").
    static func seatAngle(_ i: Int, of n: Int) -> Double { Double.pi / 2 + twoPi * Double(i) / Double(max(n, 1)) }

    /// Angle in [0, 2π).
    static func normalized(_ a: Double) -> Double {
        let r = a.truncatingRemainder(dividingBy: twoPi)
        return r < 0 ? r + twoPi : r
    }

    /// Seat the bottle points at (nearest seat angle).
    static func seat(at angle: Double, of n: Int) -> Int {
        guard n > 0 else { return 0 }
        let step = twoPi / Double(n)
        let k = Int((normalized(angle - Double.pi / 2) / step).rounded())
        return k % n
    }

    /// Table geometry for `n` players inside `area` (the space between the status band and the hint band).
    struct Layout: Equatable {
        var diameter: CGFloat
        var chip: CGFloat
        var ringRadius: CGFloat
        var tipRadius: CGFloat
        var bottleLength: CGFloat
        var bottleWidth: CGFloat
        var nameFont: CGFloat
        /// Bottle pivot from the base (its centre of mass); the neck side is the rest.
        static let pivot: CGFloat = 0.42
        /// Name label under a chip: gap + height.
        static let nameGap: CGFloat = 2
        static let nameHeight: CGFloat = 15

        /// Widest a name label may be for seat i (stays between its neighbours and inside the table area).
        func nameWidth(n: Int) -> CGFloat {
            let neighbour = n > 1 ? 2 * ringRadius * CGFloat(sin(Double.pi / Double(n))) - 8 : 120
            return max(28, min(84, neighbour))
        }
    }

    static func layout(area: CGSize, players n: Int) -> Layout {
        let d = max(120, min(area.width - 16, area.height, 560))
        let chip: CGFloat = n <= 6 ? 56 : (n <= 9 ? 48 : 42)
        let ring = d / 2 - chip / 2 - 6
        // The tip stops clear of the chip and of the name label under the top chip.
        let tip = ring - chip / 2 - 18
        let length = min(240, tip / (1 - Layout.pivot))
        return Layout(diameter: d, chip: chip, ringRadius: ring, tipRadius: tip, bottleLength: length,
                      bottleWidth: length * 0.27, nameFont: n >= 10 ? 11 : 12)
    }
}

/// Turns touches on the table into a spin: grab-and-turn while dragging, release speed from the last 80 ms
/// (tangential speed around the pivot), taps, and a stroke Messages stole (`cancel`) that still spins.
struct SpinTheBottleSpinTracker {
    enum Release: Equatable {
        /// Signed angular speed (rad/s), positive = clockwise.
        case flick(Double)
        case tap
        /// A slow drag: no spin ("Give it a flick").
        case none
    }

    struct Sample { var p: CGPoint; var t: Double }

    var pivot: CGPoint
    /// Velocity window before release.
    var window = 0.08
    /// Flick thresholds: tangential finger speed (pt/s) and angular speed (rad/s).
    var minTangential = 220.0
    var minAngular = 3.0
    /// Stolen strokes (Messages cancelled the touch): accepted from this length / speed, spun at least this fast.
    var cancelMinLength: CGFloat = 5
    var cancelMinSpeed = 120.0
    var cancelSpeedFloor = 13.0
    /// A tap: moved less than this and lifted within `tapTime`.
    var tapSlop: CGFloat = 10
    var tapTime = 0.35

    private(set) var samples: [Sample] = []
    private(set) var start: Sample?
    private(set) var travel: CGFloat = 0

    init(pivot: CGPoint) { self.pivot = pivot }

    var isTracking: Bool { start != nil }

    mutating func begin(_ p: CGPoint, at t: Double) {
        let s = Sample(p: p, t: t)
        samples = [s]
        start = s
        travel = 0
    }

    /// Adds a sample; returns how far (radians, signed) the finger turned around the pivot since the last one.
    @discardableResult
    mutating func move(_ p: CGPoint, at t: Double) -> Double {
        guard isTracking, let last = samples.last else { return 0 }
        add(Sample(p: p, t: t))
        return Self.turn(from: last.p, to: p, around: pivot)
    }

    mutating func end(_ p: CGPoint, at t: Double) -> Release {
        guard isTracking, let s = start else { return .none }
        add(Sample(p: p, t: t))
        defer { reset() }
        if travel < tapSlop, t - s.t < tapTime { return .tap }
        let v = releaseVelocity()
        guard abs(v.tangential) >= minTangential, abs(v.angular) >= minAngular else { return .none }
        let sign: Double = v.angular < 0 ? -1 : 1
        return .flick(sign * min(max(abs(v.angular), SpinTheBottleSpin.speeds.lowerBound), SpinTheBottleSpin.speeds.upperBound))
    }

    /// The system took the touch. A clear stroke still spins (at least `cancelSpeedFloor`).
    mutating func cancel() -> Double? {
        guard isTracking else { return nil }
        defer { reset() }
        let v = releaseVelocity()
        guard travel >= cancelMinLength, v.speed >= cancelMinSpeed, v.tangential != 0 else { return nil }
        let sign: Double = v.angular < 0 ? -1 : 1
        return sign * min(max(abs(v.angular), cancelSpeedFloor), SpinTheBottleSpin.speeds.upperBound)
    }

    mutating func reset() {
        samples = []
        start = nil
        travel = 0
    }

    /// Release velocity over the last `window`: finger speed, tangential speed around the pivot (pt/s, signed)
    /// and angular speed (rad/s, signed; the radius is floored at 70 pt so flicks near the pivot aren't wild).
    func releaseVelocity() -> (speed: Double, tangential: Double, angular: Double) {
        guard let last = samples.last, samples.count >= 2 else { return (0, 0, 0) }
        let cutoff = last.t - window
        var first = samples.count - 1
        while first > 0 && samples[first - 1].t >= cutoff { first -= 1 }
        if first == samples.count - 1 { first -= 1 }
        let a = samples[first]
        let dt = max(1.0 / 240, last.t - a.t)
        let vx = Double(last.p.x - a.p.x) / dt, vy = Double(last.p.y - a.p.y) / dt
        let rx = Double(last.p.x - pivot.x), ry = Double(last.p.y - pivot.y)
        let r = max(hypot(rx, ry), 1)
        let tangential = (rx * vy - ry * vx) / r
        return (hypot(vx, vy), tangential, tangential / max(r, 70))
    }

    /// Signed angle swept from `a` to `b` around `c` (shortest way).
    static func turn(from a: CGPoint, to b: CGPoint, around c: CGPoint) -> Double {
        let a0 = atan2(Double(a.y - c.y), Double(a.x - c.x)), a1 = atan2(Double(b.y - c.y), Double(b.x - c.x))
        var d = a1 - a0
        if d > Double.pi { d -= SpinTheBottleSpin.twoPi }
        if d < -Double.pi { d += SpinTheBottleSpin.twoPi }
        return d
    }

    private mutating func add(_ s: Sample) {
        if let last = samples.last {
            // A finger that rested restarts the velocity window (drag, pause, then flick).
            if s.t - last.t > 0.15 { samples = [last] }
            travel += hypot(s.p.x - last.p.x, s.p.y - last.p.y)
        }
        samples.append(s)
        if samples.count > 64 { samples.removeFirst(samples.count - 64) }
    }
}
