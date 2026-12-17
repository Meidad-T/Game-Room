import XCTest
@testable import GameRoomLab

/// Color Mixer science: spectral (Kubelka–Munk) paint mixing, CIEDE2000 scoring and target generation.
/// These tests try to break the model; measured distributions are printed to the test log ("ColorMixer:" lines).
final class ColorMixerScienceTests: XCTestCase {
    typealias Mix = ColorMixerPaint
    typealias Score = ColorMixerScore
    typealias Targets = ColorMixerTargets

    // [red, yellow, blue, white, black]
    private func mix(_ a: [Int]) -> ColorMixerColor {
        guard let c = Mix.mix(a) else { XCTFail("mix(\(a)) returned nil"); return ColorMixerColor(r: 0, g: 0, b: 0) }
        return c
    }

    private func seed(_ i: Int) -> MatchSeed { MatchSeed(UInt64(i) &* 0x9E37_79B9_7F4A_7C15 &+ 1) }

    /// 10,000 matches (60,000 targets), computed once for the whole class.
    private static let matches: [[[ColorMixerTarget]]] = (0..<10_000).map {
        Targets.match(seed: MatchSeed(UInt64($0) &* 0x9E37_79B9_7F4A_7C15 &+ 1))
    }
    private static var allTargets: [ColorMixerTarget] { matches.flatMap { $0.flatMap { $0 } } }

    private func inHue(_ h: Double, _ lo: Double, _ hi: Double) -> Bool {
        lo <= hi ? (h >= lo && h <= hi) : (h >= lo || h <= hi)        // lo > hi wraps through 0°
    }

    private func describe(_ c: ColorMixerColor) -> String {
        String(format: "%@ L%.1f C%.1f h%.0f", c.hex, c.lab.l, c.lab.chroma, c.lab.hue)
    }

    private func distribution(_ v: [Int]) -> String {
        let s = v.sorted(), n = s.count
        let mean = Double(s.reduce(0, +)) / Double(n)
        return "n \(n) min \(s[0]) p0.1 \(s[n / 1000]) p1 \(s[n / 100]) p5 \(s[n / 20]) median \(s[n / 2]) " +
            String(format: "mean %.2f", mean)
    }

    // MARK: (a) classic mixes

    func testPurePaintsLookLikeTheirNames() {
        let red = mix([1, 0, 0, 0, 0]), yellow = mix([0, 1, 0, 0, 0]), blue = mix([0, 0, 1, 0, 0])
        let white = mix([0, 0, 0, 1, 0]), black = mix([0, 0, 0, 0, 1])
        print("ColorMixer: pure red \(describe(red)), yellow \(describe(yellow)), blue \(describe(blue)), " +
              "white \(describe(white)), black \(describe(black))")
        XCTAssertTrue(inHue(red.lab.hue, 15, 40) && red.lab.chroma > 60 && (42...60).contains(red.lab.l), describe(red))
        XCTAssertTrue(red.r > 200 && red.g < 90 && red.b < 110, describe(red))
        XCTAssertTrue(inHue(yellow.lab.hue, 88, 108) && yellow.lab.chroma > 75 && yellow.lab.l > 85, describe(yellow))
        XCTAssertTrue(yellow.r > 220 && yellow.g > 210 && yellow.b < 80, describe(yellow))
        XCTAssertTrue(inHue(blue.lab.hue, 270, 300) && blue.lab.chroma > 50 && (28...48).contains(blue.lab.l), describe(blue))
        XCTAssertTrue(blue.b > 160 && blue.r < 60 && blue.g < 120, describe(blue))
        XCTAssertTrue(white.lab.l > 96 && white.lab.chroma < 4, describe(white))
        XCTAssertTrue(black.lab.l < 8 && black.lab.chroma < 3, describe(black))
        XCTAssertEqual(Mix.pure.map(\.hex), [red, yellow, blue, white, black].map(\.hex))
    }

    func testClassicMixes() {
        struct Case { let name: String; let a: [Int]; let hue: ClosedRange<Double>?; let l: ClosedRange<Double>; let minC: Double }
        let cases: [Case] = [
            Case(name: "red+yellow = orange", a: [1, 1, 0, 0, 0], hue: 42...68, l: 55...75, minC: 55),
            Case(name: "red+2 yellow = orange", a: [1, 2, 0, 0, 0], hue: 50...72, l: 60...80, minC: 55),
            Case(name: "yellow+blue = green", a: [0, 1, 1, 0, 0], hue: 125...170, l: 40...70, minC: 35),
            Case(name: "2 yellow+blue = green", a: [0, 2, 1, 0, 0], hue: 120...160, l: 45...75, minC: 40),
            Case(name: "yellow+2 blue = green", a: [0, 1, 2, 0, 0], hue: 135...185, l: 35...65, minC: 30),
            Case(name: "red+blue = purple", a: [1, 0, 1, 0, 0], hue: 290...335, l: 20...45, minC: 22),
            Case(name: "red+2 blue = violet", a: [1, 0, 2, 0, 0], hue: 280...320, l: 20...45, minC: 25),
            Case(name: "red+blue+white = lavender", a: [1, 0, 1, 2, 0], hue: 285...330, l: 45...70, minC: 18),
            Case(name: "4 red+1 white = pinkish red", a: [4, 0, 0, 1, 0], hue: 5...30, l: 55...70, minC: 50),
            Case(name: "red+white = pink", a: [1, 0, 0, 1, 0], hue: 0...28, l: 60...80, minC: 35),
            Case(name: "red+4 white = light pink", a: [1, 0, 0, 4, 0], hue: 0...28, l: 70...90, minC: 20),
            Case(name: "blue+white = light blue", a: [0, 0, 1, 1, 0], hue: 250...285, l: 55...75, minC: 35),
            Case(name: "blue+4 white = sky blue", a: [0, 0, 1, 4, 0], hue: 245...285, l: 65...85, minC: 25),
            Case(name: "yellow+black = olive", a: [0, 10, 0, 0, 1], hue: 95...120, l: 45...70, minC: 30),
            Case(name: "red+black = maroon", a: [10, 0, 0, 0, 1], hue: 0...35, l: 20...40, minC: 15),
            Case(name: "blue+black = navy", a: [0, 0, 10, 0, 1], hue: 240...285, l: 15...35, minC: 12),
        ]
        for c in cases {
            let m = mix(c.a)
            print("ColorMixer: \(c.name): \(describe(m))")
            if let hue = c.hue { XCTAssertTrue(hue.contains(m.lab.hue), "\(c.name): hue \(describe(m))") }
            XCTAssertTrue(c.l.contains(m.lab.l), "\(c.name): lightness \(describe(m))")
            XCTAssertGreaterThanOrEqual(m.lab.chroma, c.minC, "\(c.name): chroma \(describe(m))")
        }
        // Pink really is "red made lighter": lighter than red, hue swings toward rose, not toward orange.
        let red = mix([1, 0, 0, 0, 0]), pinkish = mix([4, 0, 0, 1, 0])
        XCTAssertGreaterThan(pinkish.lab.l, red.lab.l + 4)
        XCTAssertLessThan(pinkish.lab.hue, red.lab.hue)
        // All three primaries: brown / grey (low chroma, warm or neutral, mid-dark).
        for a in [[1, 1, 1, 0, 0], [2, 1, 1, 0, 0], [1, 1, 2, 0, 0], [1, 2, 1, 0, 0]] {
            let m = mix(a)
            print("ColorMixer: three primaries \(a): \(describe(m))")
            XCTAssertLessThan(m.lab.chroma, 30, "\(a) \(describe(m))")
            XCTAssertTrue(m.lab.chroma < 12 || inHue(m.lab.hue, 30, 175), "\(a) \(describe(m))")
            XCTAssertTrue((25...60).contains(m.lab.l), "\(a) \(describe(m))")
        }
        // White + black: neutral greys.
        for k in [1, 3, 10, 30] {
            let g = mix([0, 0, 0, 100, k])
            XCTAssertLessThan(g.lab.chroma, 4, "grey \(k): \(describe(g))")
        }
    }

    func testAnyPlusBlackIsDarkerAndAnyPlusWhiteIsLighterOrPastel() {
        let bases: [[Int]] = [[10, 0, 0, 0, 0], [0, 10, 0, 0, 0], [0, 0, 10, 0, 0], [10, 10, 0, 0, 0], [0, 10, 10, 0, 0],
                              [10, 0, 10, 0, 0], [10, 10, 10, 0, 0], [5, 0, 0, 10, 0], [0, 0, 5, 10, 0], [0, 0, 0, 10, 0]]
        for b in bases {
            let base = mix(b), total = b.reduce(0, +)
            var dark = b.map { $0 * 10 }; dark[4] += total             // 10% black by volume
            let d = mix(dark)
            XCTAssertLessThan(d.lab.l, base.lab.l * 0.85, "black on \(b): \(describe(base)) -> \(describe(d))")
            if b != [0, 0, 0, 10, 0] {
                var light = b; light[3] += total                          // as much white again
                let l = mix(light)
                XCTAssertGreaterThan(l.lab.l, base.lab.l + 0.2 * (98 - base.lab.l), "white on \(b): \(describe(base)) -> \(describe(l))")
                XCTAssertLessThan(l.lab.chroma, base.lab.chroma + 2, "white on \(b) should not saturate: \(describe(l))")
            }
        }
    }

    // MARK: (b) ratio invariance

    func testOnlyRatiosMatter() {
        var rng = SeededRandom(raw: 11)
        for _ in 0..<2000 {
            var a = (0..<5).map { _ in rng.chance(0.3) ? 0 : rng.int(in: 1...80) }
            if a.allSatisfy({ $0 == 0 }) { a[rng.int(5)] = 1 }
            let base = mix(a)
            for k in [2, 3, 7, 13, 50] {
                let scaled = mix(a.map { $0 * k })
                XCTAssertEqual(scaled, base, "\(a) x\(k)")
                XCTAssertEqual(scaled.lab.l.bitPattern, base.lab.l.bitPattern)
                XCTAssertEqual(scaled.lab.a.bitPattern, base.lab.a.bitPattern)
                XCTAssertEqual(scaled.lab.b.bitPattern, base.lab.b.bitPattern)
            }
        }
        // The owner's example: 6.4 red + 6.5 yellow vs 6.2 + 6.3 is the same orange.
        XCTAssertGreaterThanOrEqual(Score.score(target: mix([64, 65, 0, 0, 0]), mix: mix([62, 63, 0, 0, 0])), 99)
    }

    // MARK: (c) monotonic white / black

    func testWhiteMonotonicallyLightensBlackMonotonicallyDarkens() {
        let bases: [[Int]] = [[10, 0, 0, 0, 0], [0, 10, 0, 0, 0], [0, 0, 10, 0, 0], [10, 10, 0, 0, 0], [0, 10, 10, 0, 0],
                              [10, 0, 10, 0, 0], [10, 10, 10, 0, 0], [3, 7, 0, 2, 0], [0, 0, 0, 10, 0], [6, 0, 4, 0, 1]]
        for b in bases {
            var prev = mix(b).lab.l
            var whiteRun = [prev]
            for step in 1...60 {
                var a = b; a[3] += step
                let l = mix(a).lab.l
                XCTAssertGreaterThanOrEqual(l, prev - 0.35, "white step \(step) on \(b)")   // 8-bit display rounding
                prev = l; whiteRun.append(l)
            }
            if b != [0, 0, 0, 10, 0] { XCTAssertGreaterThan(whiteRun.last!, whiteRun.first! + 10, "\(b) never got lighter") }
            prev = mix(b).lab.l
            let start = prev
            for step in 1...60 {
                var a = b.map { $0 * 10 }; a[4] += step
                let l = mix(a).lab.l
                XCTAssertLessThanOrEqual(l, prev + 0.35, "black step \(step) on \(b)")
                prev = l
            }
            XCTAssertLessThan(prev, start - 10, "\(b) never got darker")
        }
        // Spectral check: adding white raises reflectance in every band; adding black lowers it.
        let r0 = ColorMixerPigments.reflectance(fractions: [0.4, 0.3, 0.3, 0, 0])
        let rw = ColorMixerPigments.reflectance(fractions: [0.4, 0.3, 0.3, 0.2, 0])
        let rk = ColorMixerPigments.reflectance(fractions: [0.4, 0.3, 0.3, 0, 0.02])
        for i in 0..<ColorMixerPigments.bandCount {
            XCTAssertGreaterThan(rw[i], r0[i]); XCTAssertLessThan(rk[i], r0[i])
        }
    }

    // MARK: (d) reachability + target rules

    func testEveryTargetIsReachableAndFollowsTheRules() {
        var fallbacks = 0, templatesWithWK = 0
        for (i, m) in Self.matches.enumerated() {
            let temps = Targets.templates(seed: seed(i))
            XCTAssertEqual(m.count, 3)
            XCTAssertTrue((2...3).contains(temps[0].count) && temps[1].count == 3 && (3...4).contains(temps[2].count))
            XCTAssertTrue(temps.contains { $0.contains(.white) || $0.contains(.black) }, "seed \(i): no white/black")
            if temps[2].contains(.white) || temps[2].contains(.black) { templatesWithWK += 1 }
            for r in 0..<3 {
                XCTAssertEqual(m[r][0].paints, m[r][1].paints, "both seats share the template")
                XCTAssertEqual(m[r][0].paints, temps[r])
                for s in 0..<2 {
                    let t = m[r][s]
                    // Its own recipe scores 100 (the target IS a real mix).
                    guard let c = Mix.mix(t.recipe) else { XCTFail("seed \(i) r\(r) s\(s) recipe invalid"); continue }
                    XCTAssertEqual(c, t.color)
                    XCTAssertEqual(Score.score(target: t.color, mix: c), 100)
                    // Recipe uses exactly the template's paints, in sensible amounts.
                    for p in ColorMixerPigment.allCases {
                        let a = t.recipe[p.rawValue]
                        if t.paints.contains(p) {
                            XCTAssertTrue(p == .black ? (1...41).contains(a) : (2...81).contains(a), "\(p) \(a)")
                        } else {
                            XCTAssertEqual(a, 0)
                        }
                    }
                    var avoid = [ColorMixerColor]()
                    for e in 0..<r { avoid.append(m[e][s].color) }
                    if s == 1 { avoid.append(m[r][0].color) }
                    if Targets.rejection(t.color, recipe: t.recipe, avoid: avoid) > 0 { fallbacks += 1 }
                }
            }
            if i < 20 { XCTAssertEqual(Targets.target(seed: seed(i), round: 2, seat: 1), m[2][1]) }
        }
        print("ColorMixer: 60,000 targets, fallbacks (rule-breaking best effort) \(fallbacks)")
        XCTAssertEqual(fallbacks, 0)
        XCTAssertEqual(templatesWithWK, Self.matches.count)
        // Rules spot-checked directly on all targets.
        for t in Self.allTargets {
            XCTAssertTrue((Targets.minLightness...Targets.maxLightness).contains(t.color.lab.l))
            for p in Mix.pure { XCTAssertGreaterThanOrEqual(Score.deltaE00(p, t.color), Targets.minDistanceFromPure) }
        }
    }

    // MARK: (e) leniency to small amount errors

    func testSmallAmountErrorsStillScoreHigh() {
        var rng = SeededRandom(raw: 2024)
        var s3 = [Int](), s10 = [Int](), worst10 = (101, "")
        for m in Self.matches.prefix(2000) {
            for t in m.flatMap({ $0 }) {
                for (pct, isTen) in [(0.03, false), (0.10, true)] {
                    for _ in 0..<3 {
                        // Scale by 50 (only ratios matter) so a ±3% change of a 0.2 ml dose is representable.
                        let a = t.recipe.map { $0 == 0 ? 0 : Int((Double($0 * 50) * (1 + rng.jitter(pct))).rounded()) }
                        let sc = Score.score(target: t.color, mix: mix(a))
                        if isTen {
                            s10.append(sc)
                            if sc < worst10.0 { worst10 = (sc, "\(t.recipe) \(t.color.hex)") }
                        } else { s3.append(sc) }
                    }
                }
            }
        }
        print("ColorMixer: ±3% jitter scores: \(distribution(s3))")
        print("ColorMixer: ±10% jitter scores: \(distribution(s10)); worst \(worst10)")
        XCTAssertGreaterThanOrEqual(s3.min()!, 97)
        XCTAssertGreaterThanOrEqual(s10.min()!, 88)
        XCTAssertGreaterThanOrEqual(Double(s10.reduce(0, +)) / Double(s10.count), 98)
    }

    // MARK: (f) perceptual consistency of the score

    func testScoreMappingAnchorsAndMonotonicity() {
        let anchors: [(Double, Int)] = [(0, 100), (0.5, 100), (1, 100), (2, 98), (3, 95), (5, 88), (8, 76), (12, 60),
                                        (20, 36), (30, 16), (45, 0), (80, 0)]
        for (e, s) in anchors { XCTAssertEqual(Score.score(deltaE: e), s, "ΔE \(e)") }
        var prev = 100.0
        var e = 0.0
        while e < 60 {
            let v = Score.rawScore(deltaE: e)
            XCTAssertLessThanOrEqual(v, prev + 1e-12, "not monotone at ΔE \(e)")
            XCTAssertTrue((0...100).contains(v))
            prev = v; e += 0.01
        }
        XCTAssertEqual(Score.score(deltaE: .nan), 0)
        XCTAssertEqual(Score.score(deltaE: .infinity), 0)
    }

    func testLookAlikeColorsNeverScoreLow() {
        var rng = SeededRandom(raw: 77)
        var close = 0, far = 0, closeMin = 100, farMax = 0
        func randomAmounts() -> [Int] {
            var a = (0..<5).map { _ in rng.chance(0.4) ? 0 : rng.int(in: 1...80) }
            if a.allSatisfy({ $0 == 0 }) { a[rng.int(5)] = 10 }
            return a
        }
        for _ in 0..<6000 {
            let a = randomAmounts()
            let ca = mix(a)
            // A near neighbour (each paint nudged by up to ±6%, sometimes a stray drop of another paint) and an
            // unrelated mix.
            let near = a.map { $0 == 0 ? (rng.chance(0.05) ? 1 : 0) : Int((Double($0 * 20) * (1 + rng.jitter(0.06))).rounded()) }
            for y in [mix(near), mix(randomAmounts())] {
                let x = ca
                let d = Score.deltaE00(x, y)
                XCTAssertEqual(d, Score.deltaE00(y, x), accuracy: 1e-9, "ΔE00 must be symmetric")
                let s = Score.score(target: x, mix: y)
                XCTAssertEqual(s, Score.score(target: y, mix: x))
                if d < 2 { close += 1; closeMin = min(closeMin, s); XCTAssertGreaterThanOrEqual(s, 97, "\(x.hex) vs \(y.hex) ΔE \(d)") }
                if d > 25 { far += 1; farMax = max(farMax, s); XCTAssertLessThanOrEqual(s, 30, "\(x.hex) vs \(y.hex) ΔE \(d)") }
            }
            XCTAssertEqual(Score.score(target: ca, mix: ca), 100)
        }
        print("ColorMixer: look-alike pairs (ΔE<2) \(close), min score \(closeMin); far pairs (ΔE>25) \(far), max score \(farMax)")
        XCTAssertGreaterThan(close, 500)
        XCTAssertGreaterThan(far, 500)
        // Identical pixels always score 100, whatever the recipes.
        XCTAssertEqual(Score.score(target: ColorMixerColor(hex: "#3F9A56")!, mix: mix([0, 1, 1, 0, 0])), 100)
    }

    // MARK: (g) diversity

    func testTargetsAreDiverse() {
        let targets = Array(Self.allTargets.prefix(10_000))
        var hueBins = [Int](repeating: 0, count: 12), lBins = [Int](repeating: 0, count: 10)
        var hexes = Set<UInt32>(), saturated = 0
        for t in targets {
            hexes.insert(t.color.rgb24)
            lBins[min(9, Int(t.color.lab.l / 10))] += 1
            if t.color.lab.chroma >= 15 { saturated += 1; hueBins[Int(t.color.lab.hue / 30) % 12] += 1 }
        }
        let allHex = Set(Self.allTargets.map(\.color.rgb24)).count
        print("ColorMixer: 10,000 targets: \(hexes.count) distinct hex (\(allHex) in all 60,000); " +
              "hue bins (30°, C>=15, n=\(saturated)) \(hueBins); L* bins (10s) \(lBins)")
        XCTAssertGreaterThanOrEqual(hexes.count, 5000)
        XCTAssertFalse(hueBins.contains(0), "empty hue bin: \(hueBins)")
        for bin in 2...8 { XCTAssertGreaterThan(lBins[bin], 100, "L* \(bin * 10)s under-represented: \(lBins)") }
        XCTAssertGreaterThan(saturated, targets.count / 2)
        // Both seats get different colors in the same round.
        for m in Self.matches.prefix(2000) {
            for r in 0..<3 { XCTAssertGreaterThanOrEqual(Score.deltaE00(m[r][0].color, m[r][1].color), Targets.minDistanceFromOthers) }
        }
    }

    // MARK: (h) numerical robustness

    func testNoNaNOrInfinityAnywhere() {
        func check(_ a: [Int]) {
            guard let c = Mix.mix(a) else { return XCTFail("nil for \(a)") }
            XCTAssertTrue(c.lab.l.isFinite && c.lab.a.isFinite && c.lab.b.isFinite, "\(a)")
            XCTAssertTrue((0...100.0001).contains(c.lab.l), "\(a) \(c.lab)")
            XCTAssertTrue([c.r, c.g, c.b].allSatisfy { (0...255).contains($0) })
            XCTAssertEqual(c.hex.count, 7)
        }
        let levels = [0, 1, 2, 5, 10, 100, 1000, 4999, 5000]
        for i in 0..<5 { for j in 0..<5 { for x in levels { for y in levels {
            var a = [0, 0, 0, 0, 0]; a[i] += x; a[j] = min(Mix.maxAmount, a[j] + y)
            if a.reduce(0, +) > 0, a.allSatisfy({ $0 <= Mix.maxAmount }) { check(a) }
        } } } }
        check([0, 0, 0, 5000, 1])          // one drop of black in half a litre of white
        check([1, 0, 0, 5000, 0]); check([0, 0, 1, 5000, 0]); check([5000, 5000, 5000, 5000, 5000]); check([0, 0, 0, 0, 5000])
        var rng = SeededRandom(raw: 5)
        for _ in 0..<5000 { let a = (0..<5).map { _ in rng.int(in: 0...5000) }; if a.reduce(0, +) > 0 { check(a) } }
        XCTAssertNotEqual(mix([0, 0, 0, 5000, 1]), mix([0, 0, 0, 5000, 0]), "a single drop of black must show")
        // Invalid input.
        XCTAssertNil(Mix.mix([0, 0, 0, 0, 0]))
        XCTAssertNil(Mix.mix([1, 0, 0, 0]))
        XCTAssertNil(Mix.mix([1, 0, 0, 0, 0, 0]))
        XCTAssertNil(Mix.mix([-1, 2, 0, 0, 0]))
        XCTAssertNil(Mix.mix([5001, 0, 0, 0, 0]))
        // ΔE00 on extremes, neutrals and identical colors.
        let labs = [ColorMixerLab(l: 0, a: 0, b: 0), ColorMixerLab(l: 100, a: 0, b: 0), ColorMixerLab(l: 50, a: 0, b: 0),
                    ColorMixerLab(l: 50, a: 127, b: -128), ColorMixerLab(l: 50, a: -128, b: 127), ColorMixerLab(l: 50, a: 0, b: 1e-9),
                    ColorMixerLab(l: 50, a: -1e-9, b: 0), ColorMixerLab(l: 60, a: 30, b: 30)]
        for x in labs {
            XCTAssertEqual(Score.deltaE00(x, x), 0)
            for y in labs { let d = Score.deltaE00(x, y); XCTAssertTrue(d.isFinite && d >= 0, "\(x) \(y)") }
        }
        for v in [0.0, 1e-300, 0.008856, 0.5, 1, 1.0000001, 8, 1e10] {
            let c = ColorMixerMath.cbrt(v)
            XCTAssertEqual(c * c * c, v, accuracy: max(1e-300, v * 1e-14))
        }
        for x in [-745.0, -50, -3.7, -1, -1e-9, 0, 0.3, 1, 10, 300] {
            XCTAssertEqual(ColorMixerMath.exp(x), Foundation.exp(x), accuracy: Foundation.exp(x) * 1e-13 + 1e-300)
        }
    }

    // MARK: (i) determinism

    func testDeterminismAndGoldenValues() {
        // Golden values: these must be bit-identical on every phone. If you change pigments or rules on purpose,
        // update them AND bump the game's rulesVersion (old replays would recolor).
        let golden: [([Int], String)] = [
            ([1, 0, 0, 0, 0], "#E73C4E"), ([0, 1, 0, 0, 0], "#F3EE16"), ([0, 0, 1, 0, 0], "#005BC5"),
            ([0, 0, 0, 1, 0], "#F8F9F6"), ([0, 0, 0, 0, 1], "#0C0C0C"), ([1, 1, 0, 0, 0], "#F6793E"),
            ([0, 1, 1, 0, 0], "#3F9A56"), ([1, 0, 1, 0, 0], "#593E6B"), ([1, 0, 0, 1, 0], "#FC7B91"),
            ([0, 0, 0, 50, 1], "#C8C9C9"), ([1, 1, 1, 0, 0], "#776A51"),
        ]
        for (a, hex) in golden { XCTAssertEqual(mix(a).hex, hex, "\(a)") }
        let m = Targets.match(seed: MatchSeed(1))
        XCTAssertEqual(m.flatMap { $0.map(\.color.hex) }, ["#5F3D67", "#AE3B54", "#418653", "#245E58", "#4B3A36", "#9C6843"])
        XCTAssertEqual(m[0][0].recipe, [74, 0, 58, 0, 0])
        XCTAssertEqual(m[2][1].recipe, [66, 58, 0, 0, 7])
        let m2 = Targets.match(seed: MatchSeed(0xC0FFEE))
        XCTAssertEqual(m2.flatMap { $0.map(\.color.hex) }, ["#F9BB32", "#F88F3B", "#946D79", "#B44554", "#5A506A", "#AE7692"])
        XCTAssertEqual(Score.deltaE00(Mix.pure[0], Mix.pure[2]).bitPattern, 4631385140178646608)
        // Same input, same bits.
        var rng = SeededRandom(raw: 3)
        for _ in 0..<500 {
            let a = (0..<5).map { _ in rng.int(in: 0...300) }
            guard a.reduce(0, +) > 0 else { continue }
            let x = mix(a), y = mix(a)
            XCTAssertEqual(x, y)
            XCTAssertEqual(x.lab.l.bitPattern, y.lab.l.bitPattern)
            XCTAssertEqual(Score.deltaE00(x, Mix.pure[1]).bitPattern, Score.deltaE00(y, Mix.pure[1]).bitPattern)
        }
        XCTAssertEqual(Targets.match(seed: seed(42)), Targets.match(seed: seed(42)))
        // CIEDE2000 reference pairs (Sharma, Wu & Dalal 2005).
        let pairs: [(Double, Double, Double, Double, Double, Double, Double)] = [
            (50, 2.6772, -79.7751, 50, 0, -82.7485, 2.0425), (50, 3.1571, -77.2803, 50, 0, -82.7485, 2.8615),
            (50, 2.8361, -74.0200, 50, 0, -82.7485, 3.4412), (50, -1.3802, -84.2814, 50, 0, -82.7485, 1.0000),
            (50, 0, 0, 50, -1, 2, 2.3669), (50, 2.49, -0.001, 50, -2.49, 0.0009, 7.1792),
            (50, 2.5, 0, 73, 25, -18, 27.1492), (50, 2.5, 0, 61, -5, 29, 22.8977),
            (60.2574, -34.0099, 36.2677, 60.4626, -34.1751, 39.4387, 1.2644),
            (63.0109, -31.0961, -5.8663, 62.8187, -29.7946, -4.0864, 1.2630),
            (22.7233, 20.0904, -46.6940, 23.0331, 14.9730, -42.5619, 2.0373),
            (90.9257, -0.5406, -0.9208, 88.6381, -0.8985, -0.7239, 1.5381),
            (6.7747, -0.2908, -2.4247, 5.8714, -0.0985, -2.2286, 0.6377),
            (2.0776, 0.0795, -1.1350, 0.9033, -0.0636, -0.5514, 0.9082)]
        for p in pairs {
            let d = Score.deltaE00(ColorMixerLab(l: p.0, a: p.1, b: p.2), ColorMixerLab(l: p.3, a: p.4, b: p.5))
            XCTAssertEqual(d, p.6, accuracy: 1e-4)
        }
        // 8-bit sRGB round trip of the deterministic gamma curve.
        for v in 0...255 { XCTAssertEqual(ColorMixerSRGB.encode8(ColorMixerSRGB.decodeTable[v]), v) }
    }

    // MARK: (j) a hand-like brute-force solver can match targets

    /// Coarse grid over the round's paints with hand-like amounts, then a player-like refinement (nudge one paint by
    /// a few percent at a time while it helps).
    private func solve(_ t: ColorMixerTarget) -> (grid: Int, refined: Int) {
        let paints = t.paints.map(\.rawValue)
        let levels = [1, 2, 3, 5, 7, 10, 15, 20, 30, 40, 60, 80]          // tenths of a ml
        var best = [Int](repeating: 0, count: 5), bestD = Double.infinity
        var idx = [Int](repeating: 0, count: paints.count)
        while true {
            var a = [Int](repeating: 0, count: 5)
            for (k, p) in paints.enumerated() { a[p] = levels[idx[k]] }
            let d = Score.deltaE00(t.color, mix(a))
            if d < bestD { bestD = d; best = a }
            var k = 0
            while k < idx.count { idx[k] += 1; if idx[k] < levels.count { break }; idx[k] = 0; k += 1 }
            if k == idx.count { break }
        }
        let gridScore = Score.score(deltaE: bestD)
        var a = best.map { $0 * 10 }                                          // finer steps for nudging
        for step in [0.2, 0.1, 0.05, 0.02] {
            var improved = true, rounds = 0
            while improved && rounds < 40 {
                improved = false; rounds += 1
                for p in paints { for dir in [1.0, -1.0] {
                    var b = a
                    b[p] = max(1, min(Mix.maxAmount, Int((Double(a[p]) * (1 + dir * step)).rounded())))
                    if b[p] == a[p] { continue }
                    let d = Score.deltaE00(t.color, mix(b))
                    if d < bestD { bestD = d; a = b; improved = true }
                } }
            }
        }
        return (gridScore, Score.score(deltaE: bestD))
    }

    func testBruteForceSolverMatchesRandomTargets() {
        var rng = SeededRandom(raw: 31337)
        var grid = [Int](), refined = [Int]()
        for _ in 0..<36 {
            let m = Self.matches[rng.int(Self.matches.count)]
            let t = m[rng.int(3)][rng.int(2)]
            let (g, r) = solve(t)
            grid.append(g); refined.append(r)
            XCTAssertGreaterThanOrEqual(r, 98, "\(t.paints.map(\.name)) \(t.recipe) \(t.color.hex): grid \(g), refined \(r)")
        }
        print("ColorMixer: solver on 36 random targets — coarse grid only: \(distribution(grid)); " +
              "after nudging: \(distribution(refined))")
    }
}
