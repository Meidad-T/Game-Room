import Foundation

/// Deterministic math for game simulations.
///
/// `+ - * /` and `squareRoot()` are exact IEEE-754 operations and give bit-identical results on every
/// iPhone/iPad/Mac. Library functions like `sin`, `cos`, `atan2`, `exp`, `pow` come from the OS math
/// library and CAN differ in the last bit between OS versions — enough to make a pool break diverge
/// between the sender's and the receiver's phone. Simulation code that decides outcomes must use
/// these instead. (Rendering code may use anything.)
public enum DetMath {
    public static let pi = 3.141592653589793
    public static let twoPi = 6.283185307179586
    public static let halfPi = 1.5707963267948966

    /// Wraps an angle into [-pi, pi].
    @inline(__always) public static func wrap(_ a: Double) -> Double {
        a - (a / twoPi).rounded() * twoPi
    }

    /// sin(x), |error| < 1e-15 on the reduced range. Pure polynomial (Horner).
    public static func sin(_ x: Double) -> Double {
        var a = wrap(x)
        // Fold into [-pi/2, pi/2] using sin(pi - a) = sin(a).
        if a > halfPi { a = pi - a } else if a < -halfPi { a = -pi - a }
        let a2 = a * a
        // Taylor series to a^17 — plenty on [-pi/2, pi/2].
        var p = 1.0 / 355687428096000.0          // 1/17!
        p = p * a2 - 1.0 / 1307674368000.0       // 1/15!
        p = p * a2 + 1.0 / 6227020800.0          // 1/13!
        p = p * a2 - 1.0 / 39916800.0            // 1/11!
        p = p * a2 + 1.0 / 362880.0              // 1/9!
        p = p * a2 - 1.0 / 5040.0                // 1/7!
        p = p * a2 + 1.0 / 120.0                 // 1/5!
        p = p * a2 - 1.0 / 6.0                   // 1/3!
        p = p * a2 + 1.0
        return a * p
    }

    public static func cos(_ x: Double) -> Double { sin(x + halfPi) }

    /// atan(z) for any z.
    public static func atan(_ z: Double) -> Double {
        if z.isNaN { return z }
        if z < 0 { return -atan(-z) }
        if z > 1 { return halfPi - atan(1 / z) }
        // Two half-angle reductions: atan(z) = 2 atan(z / (1 + sqrt(1 + z^2))). |z| <= 0.199 after.
        var t = z
        t = t / (1 + (1 + t * t).squareRoot())
        t = t / (1 + (1 + t * t).squareRoot())
        let t2 = t * t
        var p = 1.0 / 19.0
        p = -p * t2 + 1.0 / 17.0
        p = -p * t2 + 1.0 / 15.0
        p = -p * t2 + 1.0 / 13.0
        p = -p * t2 + 1.0 / 11.0
        p = -p * t2 + 1.0 / 9.0
        p = -p * t2 + 1.0 / 7.0
        p = -p * t2 + 1.0 / 5.0
        p = -p * t2 + 1.0 / 3.0
        p = -p * t2 + 1.0
        return 4 * t * p
    }

    public static func atan2(_ y: Double, _ x: Double) -> Double {
        if x > 0 { return atan(y / x) }
        if x < 0 { return y >= 0 ? atan(y / x) + pi : atan(y / x) - pi }
        if y > 0 { return halfPi }
        if y < 0 { return -halfPi }
        return 0
    }

    /// x^n for small integer n (exact repeated multiplication).
    public static func powi(_ x: Double, _ n: Int) -> Double {
        var r = 1.0
        for _ in 0..<max(0, n) { r *= x }
        return r
    }

    @inline(__always) public static func clamp(_ x: Double, _ lo: Double, _ hi: Double) -> Double {
        x < lo ? lo : (x > hi ? hi : x)
    }

    @inline(__always) public static func hypot(_ x: Double, _ y: Double) -> Double { (x * x + y * y).squareRoot() }
}

/// Fixed-point helpers for MOVES. Store inputs (angles, powers, positions) as integers in moves so they
/// survive JSON exactly and stay compact in the message URL.
public enum Fixed {
    /// Quantizes `value` to an integer number of `1/scale` steps.
    @inline(__always) public static func q(_ value: Double, _ scale: Double) -> Int { Int((value * scale).rounded()) }
    /// Back to a double.
    @inline(__always) public static func dq(_ value: Int, _ scale: Double) -> Double { Double(value) / scale }
}

/// Tiny deterministic 2D vector for simulations (Double, no SIMD — SIMD may fuse multiply-adds).
public struct Vec2: Codable, Equatable, Hashable {
    public var x: Double
    public var y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    public static let zero = Vec2(0, 0)
    public static func + (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x + b.x, a.y + b.y) }
    public static func - (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x - b.x, a.y - b.y) }
    public static func * (a: Vec2, s: Double) -> Vec2 { Vec2(a.x * s, a.y * s) }
    public static func * (s: Double, a: Vec2) -> Vec2 { Vec2(a.x * s, a.y * s) }
    public static func / (a: Vec2, s: Double) -> Vec2 { Vec2(a.x / s, a.y / s) }
    public static prefix func - (a: Vec2) -> Vec2 { Vec2(-a.x, -a.y) }
    public static func += (a: inout Vec2, b: Vec2) { a = a + b }
    public static func -= (a: inout Vec2, b: Vec2) { a = a - b }
    public static func *= (a: inout Vec2, s: Double) { a = a * s }
    public func dot(_ b: Vec2) -> Double { x * b.x + y * b.y }
    public func cross(_ b: Vec2) -> Double { x * b.y - y * b.x }
    public var lengthSquared: Double { x * x + y * y }
    public var length: Double { lengthSquared.squareRoot() }
    public var normalized: Vec2 { let l = length; return l > 0 ? self / l : .zero }
    public var perp: Vec2 { Vec2(-y, x) }
    public var cg: CGPoint { CGPoint(x: x, y: y) }
}

/// Deterministic 3D vector for simulations.
public struct Vec3: Codable, Equatable, Hashable {
    public var x: Double
    public var y: Double
    public var z: Double
    public init(_ x: Double, _ y: Double, _ z: Double) { self.x = x; self.y = y; self.z = z }
    public static let zero = Vec3(0, 0, 0)
    public static func + (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x + b.x, a.y + b.y, a.z + b.z) }
    public static func - (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x - b.x, a.y - b.y, a.z - b.z) }
    public static func * (a: Vec3, s: Double) -> Vec3 { Vec3(a.x * s, a.y * s, a.z * s) }
    public static func * (s: Double, a: Vec3) -> Vec3 { Vec3(a.x * s, a.y * s, a.z * s) }
    public static func / (a: Vec3, s: Double) -> Vec3 { Vec3(a.x / s, a.y / s, a.z / s) }
    public static prefix func - (a: Vec3) -> Vec3 { Vec3(-a.x, -a.y, -a.z) }
    public static func += (a: inout Vec3, b: Vec3) { a = a + b }
    public static func -= (a: inout Vec3, b: Vec3) { a = a - b }
    public static func *= (a: inout Vec3, s: Double) { a = a * s }
    public func dot(_ b: Vec3) -> Double { x * b.x + y * b.y + z * b.z }
    public func cross(_ b: Vec3) -> Vec3 { Vec3(y * b.z - z * b.y, z * b.x - x * b.z, x * b.y - y * b.x) }
    public var lengthSquared: Double { x * x + y * y + z * z }
    public var length: Double { lengthSquared.squareRoot() }
    public var normalized: Vec3 { let l = length; return l > 0 ? self / l : .zero }
}
