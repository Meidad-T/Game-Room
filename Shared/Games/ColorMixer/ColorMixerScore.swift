import Foundation

/// Scoring: CIEDE2000 color difference -> a lenient 0...100 score.
///
/// The score depends ONLY on the perceptual distance between the target and the mix as displayed (both are 8-bit
/// sRGB colors with Lab computed from those pixels), so "looks the same" always means "scores the same", and a mix
/// that is barely distinguishable from the target is never punished.
///
/// Mapping (monotone cubic / PCHIP through these anchors, rounded to an Int):
///
///     ΔE00   0–1   2    3    5    8    12   20   30   ≥45
///     score  100   98   95   88   76   60   36   16   0
///
/// Rationale: ΔE00 ≈ 1 is the just-noticeable difference side by side, so <= 1 is perfect; 2–3 is "same color unless
/// you stare" (95–98); 5 is a close but visible match (high 80s); ~10 is clearly a different shade (~68); 20+ is a
/// different color family (<= 36). The curve is smooth (no cliffs) and strictly decreasing between 1 and 45.
enum ColorMixerScore {
    // MARK: CIEDE2000

    /// CIEDE2000 ΔE between two Lab colors (Sharma et al. 2005 formulation), deterministic (DetMath trig, own exp).
    static func deltaE00(_ c1: ColorMixerLab, _ c2: ColorMixerLab) -> Double {
        let pi = DetMath.pi, twoPi = DetMath.twoPi
        let deg = pi / 180
        let p25 = 6103515625.0                                    // 25^7
        let cab1 = (c1.a * c1.a + c1.b * c1.b).squareRoot()
        let cab2 = (c2.a * c2.a + c2.b * c2.b).squareRoot()
        let cMean7 = DetMath.powi((cab1 + cab2) / 2, 7)
        let g = 0.5 * (1 - (cMean7 / (cMean7 + p25)).squareRoot())
        let a1 = (1 + g) * c1.a, a2 = (1 + g) * c2.a
        let cp1 = (a1 * a1 + c1.b * c1.b).squareRoot()
        let cp2 = (a2 * a2 + c2.b * c2.b).squareRoot()
        func hueAngle(_ b: Double, _ a: Double) -> Double {
            if a == 0 && b == 0 { return 0 }
            let h = DetMath.atan2(b, a)
            return h < 0 ? h + twoPi : h
        }
        let h1 = hueAngle(c1.b, a1), h2 = hueAngle(c2.b, a2)

        let dL = c2.l - c1.l
        let dC = cp2 - cp1
        let cProd = cp1 * cp2
        var dh = 0.0
        if cProd != 0 {
            dh = h2 - h1
            if dh > pi { dh -= twoPi } else if dh < -pi { dh += twoPi }
        }
        let dH = 2 * cProd.squareRoot() * DetMath.sin(dh / 2)

        let lMean = (c1.l + c2.l) / 2
        let cMean = (cp1 + cp2) / 2
        var hMean = h1 + h2
        if cProd != 0 {
            if abs(h1 - h2) <= pi { hMean = (h1 + h2) / 2 }
            else if h1 + h2 < twoPi { hMean = (h1 + h2 + twoPi) / 2 }
            else { hMean = (h1 + h2 - twoPi) / 2 }
        }
        let t = 1 - 0.17 * DetMath.cos(hMean - 30 * deg) + 0.24 * DetMath.cos(2 * hMean)
            + 0.32 * DetMath.cos(3 * hMean + 6 * deg) - 0.20 * DetMath.cos(4 * hMean - 63 * deg)
        let hz = (hMean / deg - 275) / 25
        let dTheta = 30 * deg * ColorMixerMath.exp(-hz * hz)
        let cMeanP7 = DetMath.powi(cMean, 7)
        let rc = 2 * (cMeanP7 / (cMeanP7 + p25)).squareRoot()
        let l50 = (lMean - 50) * (lMean - 50)
        let sl = 1 + 0.015 * l50 / (20 + l50).squareRoot()
        let sc = 1 + 0.045 * cMean
        let sh = 1 + 0.015 * cMean * t
        let rt = -DetMath.sin(2 * dTheta) * rc
        let tl = dL / sl, tc = dC / sc, th = dH / sh
        return max(0, tl * tl + tc * tc + th * th + rt * tc * th).squareRoot()
    }

    static func deltaE00(_ a: ColorMixerColor, _ b: ColorMixerColor) -> Double { deltaE00(a.lab, b.lab) }

    // MARK: ΔE -> score

    static let anchorDeltaE: [Double] = [0, 1, 2, 3, 5, 8, 12, 20, 30, 45]
    static let anchorScore: [Double] = [100, 100, 98, 95, 88, 76, 60, 36, 16, 0]

    /// PCHIP (Fritsch–Butland) tangents: monotone, no overshoot; flat at both ends.
    static let anchorSlopes: [Double] = {
        let x = anchorDeltaE, y = anchorScore, n = x.count
        var d = [Double](), h = [Double]()
        for i in 0..<(n - 1) { h.append(x[i + 1] - x[i]); d.append((y[i + 1] - y[i]) / h[i]) }
        var m = [Double](repeating: 0, count: n)
        for i in 1..<(n - 1) where d[i - 1] * d[i] > 0 {
            let w1 = 2 * h[i] + h[i - 1], w2 = h[i] + 2 * h[i - 1]
            m[i] = (w1 + w2) / (w1 / d[i - 1] + w2 / d[i])
        }
        return m
    }()

    /// Continuous score 0...100 for a ΔE00 (for progress bars); `score(deltaE:)` is this rounded.
    static func rawScore(deltaE e: Double) -> Double {
        let x = anchorDeltaE, y = anchorScore, m = anchorSlopes
        guard e.isFinite else { return 0 }
        if e <= x[1] { return 100 }
        if e >= x[x.count - 1] { return 0 }
        var i = 1
        while e > x[i + 1] { i += 1 }
        let h = x[i + 1] - x[i]
        let t = (e - x[i]) / h
        let t2 = t * t, t3 = t2 * t
        let v = (2 * t3 - 3 * t2 + 1) * y[i] + (t3 - 2 * t2 + t) * h * m[i]
            + (-2 * t3 + 3 * t2) * y[i + 1] + (t3 - t2) * h * m[i + 1]
        return DetMath.clamp(v, 0, 100)
    }

    static func score(deltaE: Double) -> Int { Int(rawScore(deltaE: deltaE).rounded()) }

    /// Score 0...100 for how well `mix` matches `target`.
    static func score(target: ColorMixerColor, mix: ColorMixerColor) -> Int {
        score(deltaE: deltaE00(target.lab, mix.lab))
    }
}
