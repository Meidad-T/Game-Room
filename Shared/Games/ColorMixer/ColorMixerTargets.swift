import Foundation

/// A color to match, produced by a REAL mix (so it is always reachable) plus the recipe that made it.
struct ColorMixerTarget: Equatable {
    let color: ColorMixerColor
    /// Tenths of a millilitre per paint, ColorMixerPigment order.
    let recipe: [Int]
    /// The round's paints (shared by both seats).
    let paints: [ColorMixerPigment]
}

/// Deterministic target colors for a match.
///
/// Per round, a TEMPLATE (which paints are used) is drawn once from the seed and shared by both seats, so both players
/// face a similar kind of color; each seat then draws its own amounts from its own SeededRandom stream (round, seat),
/// so the colors differ (the second player can't copy the first player's recipe from the replay).
/// - Round 1: 2–3 paints, Round 2: 3 paints, Round 3: 3–4 paints and always white or black.
/// - A drawn mix is rejected (and re-drawn from the same stream) when it is near-black (L* < 18), too pale (L* > 92),
///   within ΔE00 8 of a single pure paint, or within ΔE00 10 of this seat's earlier targets or a lower seat's target in
///   the same round, or (for mixes of all three primaries) a grey mud with chroma < 12 or a knife-edge mix that a ±10%
///   slip of the paints moves by more than ΔE00 4.4.
enum ColorMixerTargets {
    static let rounds = 3
    static let seats = 2

    static let minLightness = 18.0
    static let maxLightness = 92.0
    static let minDistanceFromPure = 8.0
    static let minDistanceFromOthers = 10.0
    /// Mixes of all three primaries must keep at least this chroma: grey "mud" is dull to chase and knife-edge (a tiny
    /// change of any of the three paints swings its hue), browns and olives are fine.
    static let minMudChroma = 12.0
    /// Mixes of all three primaries must not be knife-edge: nudging every paint by ±10% (all sign combinations) may
    /// move the color by at most this ΔE00 (score >= ~89), so a careful player is never punished for "almost".
    static let maxKnifeEdge = 4.4
    static let maxAttempts = 120

    private typealias P = ColorMixerPigment

    /// Candidate templates per round (paint sets).
    static let templatePools: [[[ColorMixerPigment]]] = [
        // Round 1: 2–3 paints
        [[.red, .yellow], [.yellow, .blue], [.red, .blue], [.red, .white], [.blue, .white], [.yellow, .black],
         [.red, .yellow, .white], [.red, .blue, .white], [.yellow, .blue, .white]],
        // Round 2: 3 paints
        [[.red, .yellow, .blue], [.red, .yellow, .white], [.red, .blue, .white], [.yellow, .blue, .white],
         [.red, .yellow, .black], [.yellow, .blue, .black], [.red, .blue, .black], [.red, .white, .black],
         [.blue, .white, .black], [.yellow, .white, .black]],
        // Round 3: 3–4 paints, always white or black
        [[.red, .yellow, .blue, .white], [.red, .yellow, .blue, .black], [.red, .yellow, .white, .black],
         [.red, .blue, .white, .black], [.yellow, .blue, .white, .black], [.red, .yellow, .black],
         [.yellow, .blue, .black], [.red, .blue, .white], [.yellow, .blue, .white]],
    ]

    /// Amount range per paint, tenths of a millilitre. Black (and to a lesser degree white) is strong, so it is drawn
    /// skewed toward small doses.
    static func drawAmount(_ p: ColorMixerPigment, _ rng: inout SeededRandom) -> Int {
        let u = rng.unit()
        switch p {
        case .red, .yellow, .blue: return 2 + Int(u * 79)                     // 0.2 ... 8.0 ml
        case .white: return 2 + Int(u * 79)                                   // 0.2 ... 8.0 ml
        case .black: return 1 + Int(u * u * u * 40)                           // 0.1 ... 4.0 ml, mostly tiny doses
        }
    }

    // MARK: API

    /// The three round templates of a match (paint sets, sorted in palette order).
    static func templates(seed: MatchSeed) -> [[ColorMixerPigment]] {
        var rng = SeededRandom(seed: seed, stream: 0xC0_10_7E)
        var out = [[ColorMixerPigment]]()
        for round in 0..<rounds {
            let pool = templatePools[round]
            var pick = rng.pick(pool)
            var guardCount = 0
            while out.contains(pick), guardCount < 16 { pick = rng.pick(pool); guardCount += 1 }
            out.append(pick)
        }
        return out
    }

    /// Target for one seat in one round (round 0...2, seat 0...1).
    static func target(seed: MatchSeed, round: Int, seat: Int) -> ColorMixerTarget {
        let r = max(0, min(rounds - 1, round)), s = max(0, min(seats - 1, seat))
        return match(seed: seed)[r][s]
    }

    /// All targets of a match, `[round][seat]`.
    static func match(seed: MatchSeed) -> [[ColorMixerTarget]] {
        let temps = templates(seed: seed)
        var out = [[ColorMixerTarget]]()
        for round in 0..<rounds {
            var row = [ColorMixerTarget]()
            for seat in 0..<seats {
                var avoid = [ColorMixerColor]()
                for earlier in 0..<round { avoid.append(out[earlier][seat].color) }
                for lower in row { avoid.append(lower.color) }
                var rng = SeededRandom(seed: seed, stream: 0xC0_1A_00 + UInt64(round * 16 + seat))
                row.append(draw(template: temps[round], avoid: avoid, rng: &rng))
            }
            out.append(row)
        }
        return out
    }

    // MARK: Drawing

    /// How far a candidate is from being acceptable (0 = acceptable).
    static func rejection(_ c: ColorMixerColor, recipe: [Int], avoid: [ColorMixerColor]) -> Double {
        var bad = 0.0
        let r = ColorMixerPigment.red.rawValue, y = ColorMixerPigment.yellow.rawValue, b = ColorMixerPigment.blue.rawValue
        if recipe[r] > 0, recipe[y] > 0, recipe[b] > 0, c.lab.chroma < minMudChroma { bad += minMudChroma - c.lab.chroma }
        if c.lab.l < minLightness { bad += minLightness - c.lab.l }
        if c.lab.l > maxLightness { bad += c.lab.l - maxLightness }
        for p in ColorMixerPaint.pure {
            let d = ColorMixerScore.deltaE00(p.lab, c.lab)
            if d < minDistanceFromPure { bad += minDistanceFromPure - d }
        }
        for o in avoid {
            let d = ColorMixerScore.deltaE00(o.lab, c.lab)
            if d < minDistanceFromOthers { bad += minDistanceFromOthers - d }
        }
        if bad == 0, recipe[r] > 0, recipe[y] > 0, recipe[b] > 0 {
            let e = knifeEdge(c, recipe: recipe)
            if e > maxKnifeEdge { bad += e - maxKnifeEdge }
        }
        return bad
    }

    /// Largest ΔE00 from `c` when every used paint is changed by ±10% (all 2^n sign patterns; amounts scaled by 50
    /// first so tiny doses can move by 10%).
    static func knifeEdge(_ c: ColorMixerColor, recipe: [Int]) -> Double {
        let used = recipe.indices.filter { recipe[$0] > 0 }
        var worst = 0.0
        for pattern in 1..<((1 << used.count) - 1) {                 // all-up / all-down = same ratios, skipped
            var a = recipe.map { $0 * 50 }
            for (bit, i) in used.enumerated() { a[i] = (pattern >> bit) & 1 == 1 ? a[i] * 11 / 10 : a[i] * 9 / 10 }
            if let m = ColorMixerPaint.mix(a) { worst = max(worst, ColorMixerScore.deltaE00(c.lab, m.lab)) }
        }
        return worst
    }

    static func draw(template: [ColorMixerPigment], avoid: [ColorMixerColor],
                     rng: inout SeededRandom) -> ColorMixerTarget {
        var best: ColorMixerTarget?
        var bestBad = Double.infinity
        for _ in 0..<maxAttempts {
            var amounts = [Int](repeating: 0, count: ColorMixerPaint.count)
            for p in template { amounts[p.rawValue] = drawAmount(p, &rng) }
            guard let c = ColorMixerPaint.mix(amounts) else { continue }
            let bad = rejection(c, recipe: amounts, avoid: avoid)
            let t = ColorMixerTarget(color: c, recipe: amounts, paints: template)
            if bad == 0 { return t }
            if bad < bestBad { bestBad = bad; best = t }
        }
        return best!                                  // practically unreachable (see tests: fallback count)
    }
}
