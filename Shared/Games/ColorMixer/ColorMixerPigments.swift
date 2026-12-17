import Foundation

/// The five paints on the palette, in the order used by every amounts array.
enum ColorMixerPigment: Int, CaseIterable, Codable {
    case red, yellow, blue, white, black

    var name: String {
        switch self {
        case .red: return "Red"
        case .yellow: return "Yellow"
        case .blue: return "Blue"
        case .white: return "White"
        case .black: return "Black"
        }
    }
}

/// Spectral paint model: two-constant Kubelka–Munk.
///
/// Every paint has an absorption K(λ) and a scattering S(λ) at 31 bands (400...700 nm, 10 nm). A mix by volume
/// fractions c_i has K = Σ c_i K_i and S = Σ c_i S_i; an opaque layer reflects R∞ = 1 + K/S − √((K/S)² + 2K/S)
/// (computed in the cancellation-free form 1 / (1 + K/S + √(...))). The reflectance spectrum is integrated against the
/// CIE 1931 2° observer under D65 -> XYZ -> sRGB / CIELAB. Because light really is absorbed band by band, the classic
/// painter's results fall out of the physics instead of being hard-coded: yellow + blue = green (both reflect only the
/// green band), red + white = pink (white scatters, diluting red's absorption), black darkens with tiny doses, etc.
///
/// The spectra are inspired by real pigments and were tuned once (offline) so the pure paints and classic mixes read
/// right on screen:
/// - red: warm pyrrole/naphthol-like red — absorbs < 580 nm, sharp edge at ~590 nm, a faint violet return (helps purples);
/// - yellow: hansa/cadmium-lemon — absorbs < 480 nm, edge ~496 nm, reflects everything above; fairly opaque (high S);
/// - blue: ultramarine-like — reflects 420–500 nm with a green tail (makes greens with yellow) and the characteristic
///   red-end rise above 650 nm (makes purples with red); transparent (low S), so it tints strongly;
/// - white: titanium white — scatters strongly (more at short λ), tiny absorption, UV edge near 400 nm;
/// - black: carbon black — flat strong absorption, little scattering (2% black in white is already a mid-light grey).
///
/// Pure Foundation, + - * / and squareRoot() only: bit-identical on every phone.
enum ColorMixerPigments {
    static let bandCount = 31
    /// Band centres, nm.
    static let wavelengths: [Int] = (0..<31).map { 400 + 10 * $0 }

    /// K(λ) per paint (ColorMixerPigment order).
    static let k: [[Double]] = [
        // red
        [0.7793, 0.786, 0.8011, 0.8349, 0.9077, 1.053, 1.303, 1.64, 1.971, 2.209, 2.344, 2.411, 2.441, 2.449, 2.43, 2.334,
         1.996, 1.231, 0.4489, 0.1073, 0.02604, 0.0113, 0.008403, 0.007755, 0.007603, 0.007566, 0.007557, 0.007555,
         0.007555, 0.007555, 0.007555],
        // yellow
        [6.423, 6.423, 6.421, 6.415, 6.389, 6.283, 5.876, 4.611, 2.359, 0.6806, 0.1317, 0.03025, 0.01401, 0.01086,
         0.01016, 0.009992, 0.009953, 0.009943, 0.009941, 0.00994, 0.00994, 0.00994, 0.00994, 0.00994, 0.00994, 0.00994,
         0.00994, 0.00994, 0.00994, 0.00994, 0.00994],
        // blue
        [0.07673, 0.05665, 0.04332, 0.03498, 0.03043, 0.029, 0.03169, 0.04047, 0.05768, 0.08753, 0.1367, 0.2157, 0.3404,
         0.5358, 0.8379, 1.294, 1.947, 2.795, 3.719, 4.451, 4.652, 4.111, 2.989, 1.803, 0.9533, 0.48, 0.2527, 0.1524,
         0.1097, 0.09166, 0.08393],
        // white
        [0.02801, 0.02154, 0.01246, 0.005989, 0.003263, 0.002373, 0.002108, 0.002031, 0.002009, 0.002003, 0.002001,
         0.002, 0.002, 0.002, 0.002, 0.002, 0.002, 0.002, 0.002, 0.002, 0.002, 0.002, 0.002, 0.002, 0.002, 0.002, 0.002,
         0.002, 0.002, 0.002, 0.002],
        // black
        [Double](repeating: 8.0, count: 31),
    ]

    /// S(λ) per paint.
    static let s: [[Double]] = [
        [Double](repeating: 0.2435, count: 31),                       // red
        [Double](repeating: 0.8723, count: 31),                       // yellow
        [Double](repeating: 0.2021, count: 31),                       // blue
        (0..<31).map { 1.15 - 0.005 * Double($0) },                   // white: 1.15 at 400 nm -> 1.00 at 700 nm
        [Double](repeating: 0.06, count: 31),                         // black
    ]

    // MARK: Colorimetry tables (400...700 nm, 10 nm)

    /// CIE 1931 2° colour matching functions.
    static let xBar: [Double] = [
        0.014310, 0.043510, 0.134380, 0.283900, 0.348280, 0.336200, 0.290800, 0.195360, 0.095640, 0.032010, 0.004900,
        0.009300, 0.063270, 0.165500, 0.290400, 0.433450, 0.594500, 0.762100, 0.916300, 1.026300, 1.062200, 1.002600,
        0.854450, 0.642400, 0.447900, 0.283500, 0.164900, 0.087400, 0.046770, 0.022700, 0.011359]
    static let yBar: [Double] = [
        0.000396, 0.001210, 0.004000, 0.011600, 0.023000, 0.038000, 0.060000, 0.090980, 0.139020, 0.208020, 0.323000,
        0.503000, 0.710000, 0.862000, 0.954000, 0.994950, 0.995000, 0.952000, 0.870000, 0.757000, 0.631000, 0.503000,
        0.381000, 0.265000, 0.175000, 0.107000, 0.061000, 0.032000, 0.017000, 0.008210, 0.004102]
    static let zBar: [Double] = [
        0.067850, 0.207400, 0.645600, 1.385600, 1.747060, 1.772110, 1.669200, 1.287640, 0.812950, 0.465180, 0.272000,
        0.158200, 0.078250, 0.042160, 0.020300, 0.008750, 0.003900, 0.002100, 0.001650, 0.001100, 0.000800, 0.000340,
        0.000190, 0.000050, 0.000020, 0, 0, 0, 0, 0, 0]
    /// CIE standard illuminant D65 relative spectral power.
    static let d65: [Double] = [
        82.7549, 91.486, 93.4318, 86.6823, 104.865, 117.008, 117.812, 114.861, 115.923, 108.811, 109.354, 107.802, 104.790,
        107.689, 104.405, 104.046, 100.000, 96.3342, 95.788, 88.6856, 90.0062, 89.5991, 87.6987, 83.2886, 83.6992,
        80.0268, 80.2146, 82.2778, 78.2842, 69.7213, 71.6091]

    /// Integration weights CMF × D65, normalised so a perfect reflector (R = 1) lands exactly on the D65 white point
    /// (X 0.95047, Y 1, Z 1.08883) despite the truncated 400–700 nm range.
    static let weights: (x: [Double], y: [Double], z: [Double]) = {
        var wx = [Double](), wy = [Double](), wz = [Double]()
        var sx = 0.0, sy = 0.0, sz = 0.0
        for i in 0..<31 {
            wx.append(xBar[i] * d65[i]); wy.append(yBar[i] * d65[i]); wz.append(zBar[i] * d65[i])
            sx += wx[i]; sy += wy[i]; sz += wz[i]
        }
        for i in 0..<31 {
            wx[i] = wx[i] / sx * ColorMixerSRGB.whiteX
            wy[i] = wy[i] / sy * ColorMixerSRGB.whiteY
            wz[i] = wz[i] / sz * ColorMixerSRGB.whiteZ
        }
        return (wx, wy, wz)
    }()

    // MARK: Kubelka–Munk

    /// Per band: K of the 5 paints, S of the 5 paints, then the x/y/z weights (13 values). One flat buffer keeps the hot
    /// loop fast even in unoptimised (test) builds.
    static let packed: [Double] = {
        let w = weights
        var out = [Double]()
        for band in 0..<bandCount {
            for p in 0..<5 { out.append(k[p][band]) }
            for p in 0..<5 { out.append(s[p][band]) }
            out.append(w.x[band]); out.append(w.y[band]); out.append(w.z[band])
        }
        return out
    }()

    /// R∞ for a given K/S (stable form of 1 + q − √(q² + 2q)).
    @inline(__always) static func reflectance(ks q: Double) -> Double {
        1 / (1 + q + (q * q + 2 * q).squareRoot())
    }

    /// Reflectance spectrum of an opaque layer of the mix (5 volume fractions, any positive scale).
    static func reflectance(fractions c: [Double]) -> [Double] {
        precondition(c.count == 5)
        return packed.withUnsafeBufferPointer { t in
            (0..<bandCount).map { band in
                let i = band * 13
                let kk = c[0] * t[i] + c[1] * t[i + 1] + c[2] * t[i + 2] + c[3] * t[i + 3] + c[4] * t[i + 4]
                let ss = c[0] * t[i + 5] + c[1] * t[i + 6] + c[2] * t[i + 7] + c[3] * t[i + 8] + c[4] * t[i + 9]
                return reflectance(ks: ss > 0 ? kk / ss : 0)
            }
        }
    }

    /// Tristimulus XYZ (Y = 1 for a perfect white) under D65 of an opaque layer of the mix — same arithmetic as
    /// `reflectance(fractions:)` followed by the weighted sums, without building the spectrum.
    static func xyz(fractions c: [Double]) -> (x: Double, y: Double, z: Double) {
        precondition(c.count == 5)
        let c0 = c[0], c1 = c[1], c2 = c[2], c3 = c[3], c4 = c[4]
        return packed.withUnsafeBufferPointer { t in
            var x = 0.0, y = 0.0, z = 0.0
            var i = 0
            while i < bandCount * 13 {
                let kk = c0 * t[i] + c1 * t[i + 1] + c2 * t[i + 2] + c3 * t[i + 3] + c4 * t[i + 4]
                let ss = c0 * t[i + 5] + c1 * t[i + 6] + c2 * t[i + 7] + c3 * t[i + 8] + c4 * t[i + 9]
                let r = reflectance(ks: ss > 0 ? kk / ss : 0)
                x += t[i + 10] * r; y += t[i + 11] * r; z += t[i + 12] * r
                i += 13
            }
            return (x, y, z)
        }
    }

    /// Tristimulus XYZ (Y = 1 for a perfect white) of a reflectance spectrum under D65.
    static func xyz(reflectance r: [Double]) -> (x: Double, y: Double, z: Double) {
        let w = weights
        var x = 0.0, y = 0.0, z = 0.0
        for i in 0..<bandCount {
            x += w.x[i] * r[i]; y += w.y[i] * r[i]; z += w.z[i] * r[i]
        }
        return (x, y, z)
    }
}

/// Mixing paints by volume.
enum ColorMixerPaint {
    /// Number of paints (length of every amounts array).
    static let count = ColorMixerPigment.allCases.count
    /// Largest amount per paint accepted by `mix` (tenths of a millilitre: 500 ml).
    static let maxAmount = 5000

    /// Color of a mix. `amounts` are tenths of a millilitre for [red, yellow, blue, white, black]; only ratios matter
    /// (doubling everything gives bit-identical output). Returns nil for an empty pot, a wrong-length array, or any
    /// amount outside 0...maxAmount.
    static func mix(_ amounts: [Int]) -> ColorMixerColor? {
        guard amounts.count == count else { return nil }
        var total = 0
        for a in amounts {
            guard a >= 0, a <= maxAmount else { return nil }
            total += a
        }
        guard total > 0 else { return nil }
        // Exact integer ratios -> correctly rounded fractions, identical for any common scale factor.
        let t = Double(total)
        let fractions = amounts.map { Double($0) / t }
        let xyz = ColorMixerPigments.xyz(fractions: fractions)
        let (r8, g8, b8) = ColorMixerSRGB.rgb8(x: xyz.x, y: xyz.y, z: xyz.z)
        return ColorMixerColor(r: r8, g: g8, b: b8)
    }

    /// The pure paints as they look on screen (swatches), ColorMixerPigment order.
    static let pure: [ColorMixerColor] = ColorMixerPigment.allCases.map { p in
        var a = [Int](repeating: 0, count: count)
        a[p.rawValue] = 1
        return mix(a)!
    }
}
