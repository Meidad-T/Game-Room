import XCTest
@testable import GameRoomLab

/// Color Mixer, adversarial pass: tries to break the science (look-alike pairs scoring low, different colors scoring
/// high, degenerate recipes, a "universal" recipe, absurd precision, gamut clipping, hue sanity) and the rules (hostile
/// moves, interrupted / replayed rounds, the bot). Measured numbers are printed as "ColorMixer break:" lines.
final class ColorMixerBreakTests: XCTestCase {
    typealias Mix = ColorMixerPaint
    typealias Score = ColorMixerScore
    typealias R = ColorMixerRules

    /// 400 matches (2,400 targets), computed once.
    private static let targets: [ColorMixerTarget] = (0..<400).flatMap {
        ColorMixerTargets.match(seed: MatchSeed(UInt64($0) &* 0xD1B5_4A32_D192_ED03 &+ 7)).flatMap { $0 }
    }

    private func mix(_ a: [Int]) -> ColorMixerColor {
        guard let c = Mix.mix(a) else { XCTFail("mix(\(a)) returned nil"); return ColorMixerColor(r: 0, g: 0, b: 0) }
        return c
    }

    /// OKLab (Ottosson 2020) — an independent perceptual space used as a second opinion on "looks the same".
    private func oklab(_ c: ColorMixerColor) -> (Double, Double, Double) {
        let r = ColorMixerSRGB.decodeTable[c.r], g = ColorMixerSRGB.decodeTable[c.g], b = ColorMixerSRGB.decodeTable[c.b]
        let l = Foundation.cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = Foundation.cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = Foundation.cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }

    private func okDistance(_ x: ColorMixerColor, _ y: ColorMixerColor) -> Double {
        let p = oklab(x), q = oklab(y)
        return ((p.0 - q.0) * (p.0 - q.0) + (p.1 - q.1) * (p.1 - q.1) + (p.2 - q.2) * (p.2 - q.2)).squareRoot()
    }

    private func hueGap(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b).truncatingRemainder(dividingBy: 360)
        return min(d, 360 - d)
    }

    // MARK: 1. Score vs what the eye sees

    /// Search for pairs that look identical (ΔE00 < 2.5) but score < 95: random pixel neighbours across the whole
    /// sRGB cube, and near-recipes around real targets.
    func testVisuallyIdenticalPairsNeverScoreLow() {
        var rng = SeededRandom(raw: 0xB4EA)
        var pairs = 0, lowest = (101, "")
        func check(_ x: ColorMixerColor, _ y: ColorMixerColor) {
            let d = Score.deltaE00(x, y)
            guard d < 2.5 else { return }
            pairs += 1
            let s = Score.score(target: x, mix: y)
            if s < lowest.0 { lowest = (s, "\(x.hex) vs \(y.hex) ΔE \(d)") }
            XCTAssertGreaterThanOrEqual(s, 95, "\(x.hex) vs \(y.hex) ΔE00 \(d)")
            if d < 1 { XCTAssertEqual(s, 100, "\(x.hex) vs \(y.hex) ΔE00 \(d)") }
        }
        for _ in 0..<40_000 {
            let x = ColorMixerColor(r: rng.int(256), g: rng.int(256), b: rng.int(256))
            let k = rng.int(in: 1...6)
            check(x, ColorMixerColor(r: x.r + rng.int(in: -k...k), g: x.g + rng.int(in: -k...k), b: x.b + rng.int(in: -k...k)))
        }
        for t in Self.targets.prefix(1200) {
            for _ in 0..<6 {
                let a = t.recipe.map { $0 == 0 ? (rng.chance(0.04) ? 1 : 0) : Int((Double($0 * 40) * (1 + rng.jitter(0.05))).rounded()) }
                check(t.color, mix(a))
            }
        }
        print("ColorMixer break: \(pairs) look-alike pairs (ΔE00 < 2.5), lowest score \(lowest)")
        XCTAssertGreaterThan(pairs, 20_000)
    }

    /// Search for pairs that look clearly different but score > 90: around every target, mixes that score > 90 must
    /// also be close by an independent metric (OKLab), in lightness and in hue.
    func testClearlyDifferentPairsNeverScoreHigh() {
        var rng = SeededRandom(raw: 0xD1FF)
        var high = 0, maxOK = 0.0, maxDL = 0.0, maxHue = 0.0, worst = ""
        var farPairs = 0
        for t in Self.targets.prefix(1500) {
            for _ in 0..<30 {
                let a = t.recipe.map { $0 == 0 ? (rng.chance(0.15) ? rng.int(in: 0...4) : 0)
                                               : max(0, Int(Double($0 * 20) * (1 + rng.jitter(0.6)))) }
                guard let m = Mix.mix(a) else { continue }
                let s = Score.score(target: t.color, mix: m)
                let ok = okDistance(t.color, m)
                if ok > 0.09 { farPairs += 1; XCTAssertLessThanOrEqual(s, 90, "\(t.color.hex) vs \(m.hex): OKLab \(ok)") }
                guard s > 90 else { continue }
                high += 1
                if ok > maxOK { maxOK = ok; worst = "\(t.color.hex) vs \(m.hex) score \(s)" }
                maxDL = max(maxDL, abs(t.color.lab.l - m.lab.l))
                if t.color.lab.chroma > 20, m.lab.chroma > 20 { maxHue = max(maxHue, hueGap(t.color.lab.hue, m.lab.hue)) }
            }
        }
        print("ColorMixer break: \(high) pairs scoring > 90: max OKLab \(String(format: "%.3f", maxOK)) (\(worst)), " +
              "max ΔL* \(String(format: "%.1f", maxDL)), max hue gap (C > 20) \(String(format: "%.1f", maxHue))°; " +
              "\(farPairs) clearly different pairs (OKLab > 0.09) all <= 90")
        XCTAssertGreaterThan(high, 5000)
        XCTAssertGreaterThan(farPairs, 1000)
        XCTAssertLessThan(maxOK, 0.07, "a 90+ mix must be within ~3 OKLab JNDs")
        XCTAssertLessThan(maxDL, 8)
        XCTAssertLessThan(maxHue, 20)
    }

    // MARK: 2. Degenerate recipes

    func testDegenerateRecipes() {
        // Empty / malformed -> nil, never a crash.
        XCTAssertNil(Mix.mix([0, 0, 0, 0, 0]))
        XCTAssertNil(Mix.mix([1, 0, 0, 0]))
        XCTAssertNil(Mix.mix([1, 0, 0, 0, 0, 0]))
        XCTAssertNil(Mix.mix([-1, 2, 0, 0, 0]))
        XCTAssertNil(Mix.mix([Int.max, 0, 0, 0, 0]))
        // One drop == a huge pour of the same paint; tiny and huge totals of the same ratio are pixel-identical.
        for p in 0..<5 {
            var drop = [0, 0, 0, 0, 0], huge = drop
            drop[p] = 1; huge[p] = R.maxPerPaint
            XCTAssertEqual(mix(drop), mix(huge))
            XCTAssertEqual(mix(drop), Mix.pure[p])
        }
        XCTAssertEqual(mix([1, 1, 0, 0, 0]), mix([3000, 3000, 0, 0, 0]))
        XCTAssertEqual(mix([1, 1, 1, 1, 1]), mix([1000, 1000, 1000, 1000, 1000]))
        // Only white / only black / any single paint never scores well on a real target (targets keep ΔE00 >= 8
        // from every pure paint -> <= 76), and a lone drop of black in a full bucket of white is a near-white.
        var best = [Int](repeating: 0, count: 5)
        for t in Self.targets {
            for p in 0..<5 { best[p] = max(best[p], Score.score(target: t.color, mix: Mix.pure[p])) }
        }
        print("ColorMixer break: best score of a single pure paint on 2,400 targets (R Y B W K): \(best)")
        XCTAssertTrue(best.allSatisfy { $0 <= 76 }, "\(best)")
        let speck = mix([0, 0, 0, 3000, 1])
        XCTAssertGreaterThan(speck.lab.l, 95)
        XCTAssertLessThan(Score.deltaE00(speck, Mix.pure[3]), 3)
        // Largest legal bucket of everything: valid, finite, a dark mud.
        let s = R.newMatch(MatchSetup(seed: MatchSeed(9), seats: 2))
        let full = R.Move(s: 0, amounts: [1000, 1000, 1000, 1000, 1000])
        XCTAssertEqual(R.validate(full, by: 0, in: s), .ok)
        let after = R.apply(full, by: 0, to: s)
        XCTAssertTrue((0...100).contains(after.scores[0][0]))
    }

    // MARK: 3. Exploits

    /// No single color is a safe bet: the best possible "universal" answer (searched over the whole sRGB cube, an upper
    /// bound for any recipe) averages far below a real attempt.
    func testNoUniversalRecipe() {
        let sample = Array(Self.targets.prefix(2000))
        func average(_ c: ColorMixerColor) -> Double {
            var sum = 0
            for t in sample { sum += Score.score(target: t.color, mix: c) }
            return Double(sum) / Double(sample.count)
        }
        // Coarse grid, then a local search from the best cell.
        var best = (0.0, ColorMixerColor(r: 0, g: 0, b: 0))
        for r in stride(from: 16, through: 240, by: 32) { for g in stride(from: 16, through: 240, by: 32) {
            for b in stride(from: 16, through: 240, by: 32) {
                let c = ColorMixerColor(r: r, g: g, b: b)
                let v = average(c)
                if v > best.0 { best = (v, c) }
            }
        } }
        var step = 16
        while step >= 1 {
            var improved = false
            for dr in [-step, 0, step] { for dg in [-step, 0, step] { for db in [-step, 0, step] {
                let c = ColorMixerColor(r: best.1.r + dr, g: best.1.g + dg, b: best.1.b + db)
                let v = average(c)
                if v > best.0 { best = (v, c); improved = true }
            } } }
            if !improved { step /= 2 }
        }
        // Named "safe" recipes a cheater would try.
        let named: [(String, [Int])] = [("mid grey", [0, 0, 0, 40, 2]), ("light grey", [0, 0, 0, 80, 1]),
                                        ("brown", [3, 3, 1, 0, 0]), ("mud", [1, 1, 1, 0, 0]), ("everything", [1, 1, 1, 1, 1]),
                                        ("tan", [2, 3, 1, 6, 0]), ("olive", [1, 4, 1, 2, 1])]
        var namedAverages = [String]()
        for (name, a) in named {
            let v = average(mix(a))
            namedAverages.append("\(name) \(String(format: "%.1f", v))")
            XCTAssertLessThan(v, 45, name)
        }
        print("ColorMixer break: best universal color \(best.1.hex) averages \(String(format: "%.1f", best.0)) on 2,000 " +
              "targets; named recipes: \(namedAverages.joined(separator: ", "))")
        XCTAssertLessThan(best.0, 45)
    }

    // MARK: 4. Precision

    /// No target needs absurd precision: per paint, the largest relative change that still scores 90+ (single paint,
    /// both directions); then the bucket volume at which every paint tolerates a 0.3 ml slip. Also the pour UI's
    /// smallest dose (a tap = 0.1 ml) is enough: at a modest volume every paint tolerates a one-drop slip.
    func testNoTargetNeedsAbsurdPrecision() {
        var volumes = [Double](), worst = (0.0, "")
        var minTolerance = (1.0, "")
        for t in Self.targets.prefix(600) {
            let base = t.recipe.map { $0 * 30 }                 // x30: room for +100% under Mix.maxAmount
            let total = Double(base.reduce(0, +))
            var need = 0.0
            for i in 0..<5 where base[i] > 0 {
                var eps = 1.0
                for dir in [-1.0, 1.0] {
                    var lo = 0.0, hi = 1.0
                    for _ in 0..<16 {
                        let mid = (lo + hi) / 2
                        var a = base
                        a[i] = Int(Double(base[i]) * (1 + dir * mid))
                        if let m = Mix.mix(a), Score.score(target: t.color, mix: m) >= 90 {
                            lo = mid
                        } else { hi = mid }
                    }
                    eps = min(eps, lo)
                }
                if eps < minTolerance.0 { minTolerance = (eps, "\(ColorMixerPigment(rawValue: i)!.name) in \(t.recipe) \(t.color.hex)") }
                need = max(need, 0.3 / (eps * Double(base[i]) / total))
            }
            volumes.append(need)
            if need > worst.0 { worst = (need, "\(t.recipe) \(t.color.hex)") }
            // Scaled so the smallest used paint is 1 ml, a tap (0.1 ml) more or less of any paint still scores 90+.
            let smallest = t.recipe.filter { $0 > 0 }.min()!
            let k = max(1, (10 + smallest - 1) / smallest)
            let scaled = t.recipe.map { $0 * k }
            if scaled.reduce(0, +) <= R.maxTotal {
                for i in 0..<5 where scaled[i] > 0 {
                    for d in [-1, 1] {
                        var a = scaled
                        a[i] += d
                        XCTAssertGreaterThanOrEqual(Score.score(target: t.color, mix: mix(a)), 90,
                                                    "one tap of \(i) on \(t.recipe) x\(k) \(t.color.hex)")
                    }
                }
            }
        }
        let s = volumes.sorted()
        print("ColorMixer break: bucket volume for a 0.3 ml tolerance on every paint: median " +
              String(format: "%.1f ml, p90 %.1f, p99 %.1f, max %.1f ml", s[s.count / 2], s[s.count * 9 / 10], s[s.count * 99 / 100], s.last!) +
              " (\(worst.1)); tightest single-paint tolerance for 90+: ±\(String(format: "%.0f", minTolerance.0 * 100))% (\(minTolerance.1))")
        XCTAssertLessThanOrEqual(s.last!, 100, "a target needs more than 100 ml for a 0.3 ml tolerance: \(worst.1)")
        XCTAssertGreaterThanOrEqual(minTolerance.0, 0.15, "a paint needs better than ±15%: \(minTolerance.1)")
    }

    /// The owner's example: target 6.4 + 6.5 ml, mix 6.2 + 6.3 ml (or crossed 6.3 + 6.2) -> >= 97, for every pair of
    /// paints, and the same ratio slip on top of any real target recipe.
    func testLeniencyExample() {
        for i in 0..<5 { for j in 0..<5 where i != j {
            var target = [0, 0, 0, 0, 0], close = target, crossed = target
            target[i] = 64; target[j] = 65
            close[i] = 62; close[j] = 63
            crossed[i] = 63; crossed[j] = 62
            XCTAssertGreaterThanOrEqual(Score.score(target: mix(target), mix: mix(close)), 97, "\(i)/\(j)")
            XCTAssertGreaterThanOrEqual(Score.score(target: mix(target), mix: mix(crossed)), 97, "\(i)/\(j) crossed")
        } }
        // Every real target: each paint 3% short or over (the example's slip), in every sign pattern -> >= 97.
        var lowest = 101
        for t in Self.targets.prefix(1200) {
            let used = t.recipe.indices.filter { t.recipe[$0] > 0 }
            for pattern in 0..<(1 << used.count) {
                var a = t.recipe.map { $0 * 50 }
                for (bit, i) in used.enumerated() { a[i] = (pattern >> bit) & 1 == 1 ? a[i] * 103 / 100 : a[i] * 97 / 100 }
                let s = Score.score(target: t.color, mix: mix(a))
                lowest = min(lowest, s)
                XCTAssertGreaterThanOrEqual(s, 97, "\(t.recipe) \(t.color.hex) pattern \(pattern)")
            }
        }
        print("ColorMixer break: every paint ±3% (all sign patterns), lowest score \(lowest)")
    }

    // MARK: 5. Reachability + gamut

    func testTargetsAreReachableAndGamutEdgesBehave() {
        var clipped = 0, clippedLowest = 101
        var rng = SeededRandom(raw: 0x6A)
        for t in Self.targets {
            // The recipe is pourable (tenths of a ml), legal at 1x and 10x, and reproduces the pixels exactly.
            XCTAssertEqual(mix(t.recipe), t.color)
            for k in [1, 10] {
                let move = R.Move(s: 0, amounts: t.recipe.map { $0 * k })
                XCTAssertTrue(move.amounts.allSatisfy { (0...R.maxPerPaint).contains($0) } && (1...R.maxTotal).contains(move.amounts.reduce(0, +)),
                              "\(t.recipe) x\(k)")
            }
            guard [t.color.r, t.color.g, t.color.b].contains(where: { $0 == 0 || $0 == 255 }) else { continue }
            // Near the gamut edge (a channel clipped): small slips still score like anywhere else.
            clipped += 1
            for _ in 0..<4 {
                let a = t.recipe.map { $0 == 0 ? 0 : Int((Double($0 * 50) * (1 + rng.jitter(0.03))).rounded()) }
                let s = Score.score(target: t.color, mix: mix(a))
                clippedLowest = min(clippedLowest, s)
                XCTAssertGreaterThanOrEqual(s, 95, "\(t.recipe) \(t.color.hex)")
            }
        }
        // Clipping never creates jumps: along every two-paint line (0.5% steps, ends excluded) neighbours stay close.
        var maxStep = 0.0
        for i in 0..<5 { for j in (i + 1)..<5 {
            var prev: ColorMixerColor?
            for s in 4...196 {
                var a = [0, 0, 0, 0, 0]
                a[i] = 200 - s; a[j] = s
                let c = mix(a)
                if let p = prev { maxStep = max(maxStep, Score.deltaE00(p, c)) }
                prev = c
            }
        } }
        print("ColorMixer break: \(clipped)/\(Self.targets.count) targets touch the gamut edge, lowest ±3% score there " +
              "\(clippedLowest); largest ΔE00 between 0.5% steps of any two-paint line \(String(format: "%.2f", maxStep))")
        XCTAssertLessThan(Double(clipped) / Double(Self.targets.count), 0.1)
        XCTAssertLessThan(maxStep, 2.5)
    }

    // MARK: 6. Hue sanity

    func testHueSanityForPairsAndTriples() {
        func hues(_ idx: [Int], levels: [Int] = [1, 2, 3, 5, 8, 13]) -> [ColorMixerColor] {
            var out = [ColorMixerColor]()
            func rec(_ k: Int, _ a: [Int]) {
                if k == idx.count { out.append(mix(a)); return }
                for v in levels { var b = a; b[idx[k]] = v; rec(k + 1, b) }
            }
            rec(0, [0, 0, 0, 0, 0])
            return out
        }
        func inArc(_ h: Double, _ lo: Double, _ hi: Double) -> Bool { lo <= hi ? (h >= lo && h <= hi) : (h >= lo || h <= hi) }
        // Hue arcs (CIELAB degrees) every chromatic (C > 8) mix of these paints must stay in.
        let arcs: [(String, [Int], Double, Double)] = [
            ("red+yellow", [0, 1], 15, 105), ("yellow+blue", [1, 2], 95, 290), ("red+blue", [0, 2], 265, 30),
            ("red+yellow+white", [0, 1, 3], 0, 110), ("red+blue+white", [0, 2, 3], 260, 30),
            ("yellow+blue+white", [1, 2, 3], 95, 290), ("red+white", [0, 3], 340, 30), ("blue+white", [2, 3], 235, 295),
            ("yellow+white", [1, 3], 90, 120), ("red+black", [0, 4], 335, 30), ("yellow+black", [1, 4], 90, 125),
            ("blue+black", [2, 4], 225, 295), ("red+white+black", [0, 3, 4], 330, 30), ("blue+white+black", [2, 3, 4], 225, 295),
            ("yellow+white+black", [1, 3, 4], 90, 125),
        ]
        for (name, idx, lo, hi) in arcs {
            for c in hues(idx) where c.lab.chroma > 8 {
                XCTAssertTrue(inArc(c.lab.hue, lo, hi), "\(name): \(c.hex) h \(c.lab.hue)")
            }
        }
        // Red + blue makes purples, never greens; yellow + blue makes greens, never reds.
        for c in hues([0, 2], levels: Array(1...30)) where c.lab.chroma > 8 { XCTAssertFalse(inArc(c.lab.hue, 90, 220), c.hex) }
        for c in hues([1, 2], levels: Array(1...30)) where c.lab.chroma > 8 { XCTAssertFalse(inArc(c.lab.hue, 330, 60), c.hex) }
        // A third primary only dulls: red+yellow+blue is never more vivid than the best two of the same amounts.
        let lv = [1, 2, 3, 5, 8, 13]
        for x in lv { for y in lv { for z in lv {
            let three = mix([x, y, z, 0, 0]).lab.chroma
            let pairs = [mix([x, y, 0, 0, 0]), mix([0, y, z, 0, 0]), mix([x, 0, z, 0, 0])].map(\.lab.chroma).max()!
            XCTAssertLessThanOrEqual(three, pairs + 0.5, "\([x, y, z])")
        } } }
        // White + black greys are neutral (no colour cast a player could chase).
        for k in [1, 2, 5, 10, 20, 50] { XCTAssertLessThan(mix([0, 0, 0, 100, k]).lab.chroma, 2.5, "grey 100:\(k)") }
    }

    // MARK: 7. Rules attacks

    func testHostileMovesInterruptedAndReplayedRounds() throws {
        var s = R.newMatch(MatchSetup(seed: MatchSeed(0xBAD), seats: 2))
        let m0 = R.Move(s: 0, amounts: [120, 40, 0, 0, 0])
        let s1 = R.apply(m0, by: 0, to: s)
        // Replaying the same move (a duplicated message) is refused and changes nothing.
        XCTAssertNotEqual(R.validate(m0, by: 0, in: s1), .ok)
        XCTAssertEqual(R.apply(m0, by: 0, to: s1), s1)
        // Seat 1 replaying seat 0's move for its own step (copying the friend's recipe from the replay) is legal but
        // scores against seat 1's OWN target.
        let copied = R.Move(s: 1, amounts: m0.amounts)
        XCTAssertEqual(R.validate(copied, by: 1, in: s1), .ok)
        let s2 = R.apply(copied, by: 1, to: s1)
        XCTAssertEqual(s2.mixes[0][0], s2.mixes[1][0], "same recipe, same mix")
        XCTAssertNotEqual(s2.targets[0][0], s2.targets[0][1], "but different targets")
        // An interrupted round leaves the state untouched until a move is applied (nothing is committed before MIX).
        XCTAssertEqual(s1.step, 1)
        XCTAssertEqual(s1.scores[1], [-1, -1, -1])
        // A stale move from an earlier round can't land later; a move for a future step neither.
        XCTAssertNotEqual(R.validate(R.Move(s: 0, amounts: [10, 0, 0, 0, 0]), by: 0, in: s2), .ok)
        XCTAssertNotEqual(R.validate(R.Move(s: 3, amounts: [10, 0, 0, 0, 0]), by: 1, in: s2), .ok)
        // A tampered / malformed state is refused, not crashed on.
        var bad = s2
        bad.targets = [[1]]
        XCTAssertNotEqual(R.validate(R.Move(s: 2, amounts: [10, 0, 0, 0, 0]), by: 0, in: bad), .ok)
        bad = s2
        bad.scores = []
        XCTAssertNotEqual(R.validate(R.Move(s: 2, amounts: [10, 0, 0, 0, 0]), by: 0, in: bad), .ok)
        bad = s2
        bad.step = 99
        XCTAssertNotEqual(R.validate(R.Move(s: 99, amounts: [10, 0, 0, 0, 0]), by: 0, in: bad), .ok)
        bad.step = -3
        XCTAssertNotEqual(R.validate(R.Move(s: -3, amounts: [10, 0, 0, 0, 0]), by: 0, in: bad), .ok)
        // Hostile wire payloads fail to decode (no partial moves).
        for json in ["{\"s\":0,\"r\":1}", "{\"s\":0,\"r\":1.5,\"y\":0,\"b\":0,\"w\":0,\"k\":0}",
                     "{\"s\":0,\"r\":\"1\",\"y\":0,\"b\":0,\"w\":0,\"k\":0}",
                     "{\"s\":0,\"r\":99999999999999999999999,\"y\":0,\"b\":0,\"w\":0,\"k\":0}"] {
            XCTAssertThrowsError(try JSONDecoder().decode(R.Move.self, from: Data(json.utf8)), json)
        }
        // Every overflow-ish total is refused before any arithmetic can trap.
        for a in [[3000, 3000, 0, 0, 0], [2999, 2001, 1, 0, 0], [Int.max, Int.max, Int.max, Int.max, Int.max],
                  [Int.min, Int.min, 0, 0, 0], [3000, 3000, 3000, 3000, 3000]] {
            XCTAssertNotEqual(R.validate(R.Move(s: 2, amounts: a), by: 0, in: s2), .ok, "\(a)")
        }
        // A whole match of extreme-but-legal moves (single drops, full buckets) finishes cleanly.
        s = R.newMatch(MatchSetup(seed: MatchSeed(0xF00D), seats: 2))
        let extremes = [[0, 0, 0, 0, 1], [3000, 2000, 0, 0, 0], [1, 0, 0, 0, 0], [0, 0, 0, 3000, 1], [1, 1, 1, 1, 1],
                        [1000, 1000, 1000, 1000, 1000]]
        for a in extremes {
            let seat = R.seatFor(step: s.step)
            let m = R.Move(s: s.step, amounts: a)
            XCTAssertEqual(R.validate(m, by: seat, in: s), .ok, "\(a)")
            s = R.apply(m, by: seat, to: s)
        }
        XCTAssertNotNil(s.result)
        XCTAssertEqual(R.scoreboard(of: s).status, "Game over")
        XCTAssertNotEqual(R.validate(R.Move(s: 6, amounts: [10, 0, 0, 0, 0]), by: 0, in: s), .ok, "game over")
    }

    /// The bot over many matches: always legal, never perfect-by-accident too often, never a disaster, deterministic.
    func testBotAcrossManyMatches() {
        var scores = [Int]()
        for seed in UInt64(1)...40 {
            var s = R.newMatch(MatchSetup(seed: MatchSeed(seed &* 0x9E37_79B9 &+ 11), seats: 2))
            var rng = SeededRandom(seed: s.seed, stream: 0xB0B)
            var rng2 = rng
            while s.result == nil {
                let seat = R.seatFor(step: s.step)
                let m = R.botMove(for: seat, in: s, rng: &rng)
                XCTAssertEqual(m, R.botMove(for: seat, in: s, rng: &rng2), "deterministic")
                XCTAssertEqual(R.validate(m, by: seat, in: s), .ok)
                s = R.apply(m, by: seat, to: s)
                scores.append(s.scores[seat][R.roundFor(step: s.step - 1)])
            }
        }
        let hundred = scores.filter { $0 == 100 }.count
        print("ColorMixer break: bot over 240 rounds: min \(scores.min()!) max \(scores.max()!), 100s: \(hundred)")
        XCTAssertGreaterThanOrEqual(scores.min()!, 50)
        XCTAssertLessThanOrEqual(hundred, 6)
    }
}
