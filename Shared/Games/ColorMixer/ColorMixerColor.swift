import Foundation

/// CIELAB (D65 white) coordinates.
struct ColorMixerLab: Equatable, Hashable, Codable {
    var l: Double
    var a: Double
    var b: Double

    var chroma: Double { (a * a + b * b).squareRoot() }
    /// Hue angle in degrees 0..<360 (0 for neutral greys). Deterministic (DetMath.atan2).
    var hue: Double {
        if a == 0 && b == 0 { return 0 }
        let h = DetMath.atan2(b, a) * 180 / DetMath.pi
        return h < 0 ? h + 360 : h
    }
}

/// A displayable color: what the phone shows (8-bit sRGB) plus its CIELAB value for scoring.
///
/// The Lab value is computed FROM the 8-bit sRGB triple, not from the raw spectrum, so two paints that render to the
/// same pixels always score identically ("if it looks the same, it scores the same").
struct ColorMixerColor: Equatable, Hashable {
    let r: Int
    let g: Int
    let b: Int
    let lab: ColorMixerLab

    init(r: Int, g: Int, b: Int) {
        self.r = max(0, min(255, r))
        self.g = max(0, min(255, g))
        self.b = max(0, min(255, b))
        lab = ColorMixerSRGB.lab(r: self.r, g: self.g, b: self.b)
    }

    /// "#RRGGBB"
    init?(hex: String) {
        var s = Substring(hex)
        if s.hasPrefix("#") { s = s.dropFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(r: Int(v >> 16 & 0xFF), g: Int(v >> 8 & 0xFF), b: Int(v & 0xFF))
    }

    var rgb24: UInt32 { UInt32(r) << 16 | UInt32(g) << 8 | UInt32(b) }

    /// "#RRGGBB" (uppercase).
    var hex: String {
        let digits = Array("0123456789ABCDEF")
        var out = "#"
        for v in [r, g, b] { out.append(digits[v >> 4]); out.append(digits[v & 15]) }
        return out
    }
}

/// Deterministic sRGB / CIELAB conversions: only + - * / and squareRoot(), fixed iteration counts, lookup tables built
/// the same way on every device. Everything that feeds a score goes through here.
enum ColorMixerSRGB {
    /// D65 reference white (CIE 1931 2°), Y normalised to 1.
    static let whiteX = 0.95047, whiteY = 1.0, whiteZ = 1.08883

    /// Linear-light value of each 8-bit sRGB code.
    static let decodeTable: [Double] = (0..<256).map { decode(Double($0) / 255) }
    /// `encodeThresholds[v]` = linear value where the correctly rounded 8-bit code switches from v to v+1.
    static let encodeThresholds: [Double] = (0..<255).map { decode((Double($0) + 0.5) / 255) }

    /// sRGB-encoded 0...1 -> linear light (exact IEC 61966-2-1 curve, u^2.4 = (u^(1/5))^12).
    static func decode(_ c: Double) -> Double {
        if c <= 0.04045 { return c / 12.92 }
        return DetMath.powi(ColorMixerMath.root((c + 0.055) / 1.055, 5), 12)
    }

    /// Linear light -> correctly rounded 8-bit sRGB code (binary search in the threshold table, no pow).
    static func encode8(_ linear: Double) -> Int {
        if !(linear >= encodeThresholds[0]) { return 0 }       // also catches NaN
        var lo = 0, hi = encodeThresholds.count                  // answer in 1...255
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if linear >= encodeThresholds[mid] { lo = mid } else { hi = mid }
        }
        return linear >= encodeThresholds[lo] ? lo + 1 : lo
    }

    /// XYZ (Y = 1 for the white point) -> displayable 8-bit sRGB. Out-of-gamut colors are first desaturated toward the
    /// grey of the same luminance (keeps hue and lightness), then clipped at 1.
    static func rgb8(x: Double, y: Double, z: Double) -> (Int, Int, Int) {
        var r = 3.2404542 * x - 1.5371385 * y - 0.4985314 * z
        var g = -0.9692660 * x + 1.8760108 * y + 0.0415560 * z
        var b = 0.0556434 * x - 0.2040259 * y + 1.0572252 * z
        let lum = max(0, y)
        let lowest = min(r, min(g, b))
        if lowest < 0 {
            let t = lum / (lum - lowest)
            r = lum + t * (r - lum); g = lum + t * (g - lum); b = lum + t * (b - lum)
        }
        return (encode8(min(r, 1)), encode8(min(g, 1)), encode8(min(b, 1)))
    }

    static func lab(r: Int, g: Int, b: Int) -> ColorMixerLab {
        let rl = decodeTable[r], gl = decodeTable[g], bl = decodeTable[b]
        let x = 0.4124564 * rl + 0.3575761 * gl + 0.1804375 * bl
        let y = 0.2126729 * rl + 0.7151522 * gl + 0.0721750 * bl
        let z = 0.0193339 * rl + 0.1191920 * gl + 0.9503041 * bl
        return lab(x: x, y: y, z: z)
    }

    static func lab(x: Double, y: Double, z: Double) -> ColorMixerLab {
        let fx = f(x / whiteX), fy = f(y / whiteY), fz = f(z / whiteZ)
        return ColorMixerLab(l: 116 * fy - 16, a: 500 * (fx - fy), b: 200 * (fy - fz))
    }

    @inline(__always) private static func f(_ t: Double) -> Double {
        let e = 216.0 / 24389.0                                  // (6/29)^3
        return t > e ? ColorMixerMath.cbrt(t) : t * (841.0 / 108.0) + 4.0 / 29.0
    }
}

/// Deterministic helpers missing from DetMath (fixed iteration counts, + - * / only).
enum ColorMixerMath {
    /// Positive n-th root by Newton's method from above (monotone), fixed 90 steps. For table building only.
    static func root(_ x: Double, _ n: Int) -> Double {
        guard x > 0, n >= 1 else { return 0 }
        if n == 1 { return x }
        var y = max(1, x)
        for _ in 0..<90 {
            let p = DetMath.powi(y, n - 1)
            y = (Double(n - 1) * y + x / p) / Double(n)
        }
        return y
    }

    /// Cube root for x >= 0 (Lab's f(t)): range-reduced to [1/8, 1) by powers of 8, then 8 Newton steps.
    static func cbrt(_ x: Double) -> Double {
        guard x > 0, x.isFinite else { return x.isFinite ? 0 : x }
        var m = x, scale = 1.0
        while m >= 1 { m *= 0.125; scale *= 2 }
        while m < 0.125 { m *= 8; scale *= 0.5 }
        // Linear start on [1/8, 1) (max rel. error ~10%), Newton doubles the digits each step.
        var y = 0.4 + 0.6 * m
        for _ in 0..<8 { y = (2 * y + m / (y * y)) / 3 }
        return y * scale
    }

    /// e^x via ln2 range reduction + Taylor series (|r| <= 0.35, 18 terms), exact power-of-two scaling.
    static func exp(_ x: Double) -> Double {
        if x.isNaN { return x }
        if x < -700 { return 0 }
        if x > 700 { return .infinity }
        let ln2 = 0.6931471805599453
        let k = (x / ln2).rounded()
        let r = x - k * ln2
        var term = 1.0, sum = 1.0
        for i in 1...18 { term = term * r / Double(i); sum += term }
        return sum * Double(sign: .plus, exponent: Int(k), significand: 1.0)
    }
}
