import UIKit
import SpriteKit

/// Robust "flick to throw" input for games running inside iMessage (shots, throws, tosses).
///
/// Why games shouldn't roll their own:
///  - **Release speed, not average speed.** Real flicks start slow and accelerate; the speed is measured over the
///    last ~80 ms before release (using coalesced touches, so 120–240 Hz samples on modern phones).
///  - **Direction of the whole flick.** Thumbs curve at the end of a flick; the aim uses the overall stroke.
///  - **Fires early.** Once the finger has clearly flicked (`autoReleaseDistance`), the throw happens without
///    waiting for lift-off — it feels instant, and it beats Messages' own swipe gesture.
///  - **Survives stolen touches.** In expanded mode Messages may cancel our touches to run its own sheet gesture
///    (much rarer since `GameSKView` refuses Messages' resize pan while the stage owns the touch, but keep the fallback).
///    `cancel` still returns the flick if the finger was clearly flicking at that moment.
///
/// Usage in a stage (scene coordinates, y up):
///
///     let flicks = FlickTracker()
///     override func touchesBegan(...)  { if canThrow { flicks.begin(t, event, in: self) } }
///     override func touchesMoved(...)  { if let f = flicks.move(t, event, in: self) { throwIt(f) } }
///     override func touchesEnded(...)  { if let f = flicks.end(t, event, in: self) { throwIt(f) } else { snapBack() } }
///     override func touchesCancelled(...) { if let f = flicks.cancel() { throwIt(f) } else { snapBack() } }
public final class FlickTracker {
    public struct Flick {
        /// Unit direction of the whole stroke (y up).
        public let direction: CGVector
        /// Finger speed at release, points per second.
        public let speed: CGFloat
        /// Where the stroke started / ended (scene coordinates).
        public let start: CGPoint
        public let end: CGPoint
        /// Total stroke length (points) and duration (seconds).
        public let length: CGFloat
        public let duration: TimeInterval
        /// How the flick was completed (useful for tuning logs).
        public let trigger: Trigger
        public enum Trigger { case lift, autoRelease, cancelled }

        /// A swipe vector of `speed * window` along `direction` — handy for moves stored as (dx, dy, ms).
        public func vector(over window: TimeInterval) -> CGVector {
            CGVector(dx: direction.dx * speed * CGFloat(window), dy: direction.dy * speed * CGFloat(window))
        }
    }

    /// Upward travel (points) after which the throw fires before lift-off. nil = only on lift.
    public var autoReleaseDistance: CGFloat? = 150
    /// Minimum release speed (pt/s) for a flick; slower = the player just dragged and let go.
    public var minSpeed: CGFloat = 220
    /// Minimum stroke length (points).
    public var minLength: CGFloat = 24
    /// Flick must point upward: dy / length >= this (0.25 ≈ within ±75° of straight up).
    public var minUpwardness: CGFloat = 0.25
    /// When Messages steals the touch (`cancel()`), it often does so within the first few points of movement —
    /// e.g. a player who held the ball to time a moving target, then flicked. Such strokes are accepted with
    /// these much lower thresholds, and their speed is raised to at least `cancelledSpeedFloor` (pt/s) if set
    /// (games set it to their "normal flick" speed), because only the first instant of the flick was measured.
    public var cancelMinLength: CGFloat = 5
    public var cancelMinSpeed: CGFloat = 40
    public var cancelledSpeedFloor: CGFloat?
    /// Velocity window before release.
    public var window: TimeInterval = 0.08
    /// If the finger rested this long, the flick starts again from there.
    public var restReset: TimeInterval = 0.15

    private struct Sample { let p: CGPoint; let t: TimeInterval }
    private var samples: [Sample] = []
    private var strokeStart: Sample?
    public private(set) var isTracking = false

    public init() {}

    /// Current finger position (scene coordinates) while tracking.
    public var current: CGPoint? { samples.last?.p }
    /// Where the stroke started.
    public var origin: CGPoint? { strokeStart?.p }

    public func begin(_ touch: UITouch, _ event: UIEvent?, in node: SKNode) {
        begin(at: touch.location(in: node), time: touch.timestamp)
    }

    /// Point-based entry points (scene coordinates) for scripted demos and unit tests.
    public func begin(at p: CGPoint, time: TimeInterval) {
        let s = Sample(p: p, t: time)
        samples = [s]
        strokeStart = s
        isTracking = true
    }

    public func move(to p: CGPoint, time: TimeInterval) -> Flick? {
        guard isTracking else { return nil }
        addSample(Sample(p: p, t: time))
        return autoReleaseIfNeeded()
    }

    public func end(at p: CGPoint, time: TimeInterval) -> Flick? {
        guard isTracking else { return nil }
        addSample(Sample(p: p, t: time))
        let f = makeFlick(.lift)
        reset()
        return f
    }

    /// Returns a flick if the auto-release distance was reached.
    public func move(_ touch: UITouch, _ event: UIEvent?, in node: SKNode) -> Flick? {
        guard isTracking else { return nil }
        add(touch, event, in: node)
        return autoReleaseIfNeeded()
    }

    private func autoReleaseIfNeeded() -> Flick? {
        if let d = autoReleaseDistance, let s = strokeStart, let last = samples.last, last.p.y - s.p.y >= d,
           let f = makeFlick(.autoRelease) {
            reset()
            return f
        }
        return nil
    }

    public func end(_ touch: UITouch, _ event: UIEvent?, in node: SKNode) -> Flick? {
        guard isTracking else { return nil }
        add(touch, event, in: node)
        let f = makeFlick(.lift)
        reset()
        return f
    }

    /// The system took the touch (e.g. Messages' sheet gesture). Returns the flick if one was underway.
    public func cancel() -> Flick? {
        guard isTracking else { return nil }
        let f = makeFlick(.cancelled)
        reset()
        return f
    }

    public func reset() {
        samples = []
        strokeStart = nil
        isTracking = false
    }

    private func add(_ touch: UITouch, _ event: UIEvent?, in node: SKNode) {
        let all = event?.coalescedTouches(for: touch) ?? [touch]
        for t in all { addSample(Sample(p: t.location(in: node), t: t.timestamp)) }
    }

    private func addSample(_ s: Sample) {
        if let last = samples.last, s.t - last.t > restReset {
            // A resting finger restarts the stroke (drag, pause, then flick): moves only arrive while it moves.
            strokeStart = last
        }
        // The stroke starts at its lowest point (pulling down first, then flicking up, is fine).
        if let st = strokeStart, s.p.y < st.p.y { strokeStart = s }
        samples.append(s)
        if samples.count > 64 { samples.removeFirst(samples.count - 64) }
    }

    private func makeFlick(_ trigger: Flick.Trigger) -> Flick? {
        guard let start = strokeStart, let last = samples.last else { return nil }
        // Release velocity over the last `window` (at least two samples).
        let cutoff = last.t - window
        var first = samples.count - 1
        while first > 0 && samples[first - 1].t >= cutoff && samples[first - 1].t >= start.t { first -= 1 }
        if first == samples.count - 1 && first > 0 { first -= 1 }
        let a = samples[first]
        let dt = max(1.0 / 240, last.t - a.t)
        let vx = (last.p.x - a.p.x) / CGFloat(dt), vy = (last.p.y - a.p.y) / CGFloat(dt)
        let speed = hypot(vx, vy)
        // Overall stroke direction.
        let dx = last.p.x - start.p.x, dy = last.p.y - start.p.y
        let length = hypot(dx, dy)
        let cancelled = trigger == .cancelled
        guard length >= (cancelled ? cancelMinLength : minLength), speed >= (cancelled ? cancelMinSpeed : minSpeed),
              dy / max(length, 1) >= minUpwardness, vy > 0 || cancelled else { return nil }
        let finalSpeed = cancelled ? max(speed, cancelledSpeedFloor ?? 0) : speed
        // Too old (finger stopped before lifting) — not a flick.
        if trigger == .lift, last.t - a.t > window * 2.5 { return nil }
        return Flick(direction: CGVector(dx: dx / length, dy: dy / length), speed: finalSpeed, start: start.p, end: last.p,
                     length: length, duration: last.t - start.t, trigger: trigger)
    }
}
