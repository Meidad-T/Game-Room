import Foundation

/// One target color of the contest (friendly name + sRGB hex + its CIELAB coordinates).
struct ColorContestSwatch: Equatable {
    let name: String
    let hex: UInt32
    /// CIELAB (D65), computed with deterministic math — the rules use it to space a match's colors apart.
    let l: Double, a: Double, b: Double
    var hexString: String { "#" + String(format: "%06X", hex) }

    /// Squared CIE76 distance (no square root needed for threshold checks).
    func distance2(_ o: ColorContestSwatch) -> Double {
        let dl = l - o.l, da = a - o.a, db = b - o.b
        return dl * dl + da * da + db * db
    }
}

/// The color bank: ~500 named colors across the whole spectrum, GENERATED in code (OKLCH hue families x tone
/// modifiers + earthy specials + neutrals + the 24 classics of rulesVersion 2).
///
/// Everything here is deterministic: OKLCH -> sRGB uses `DetMath` trig and Newton roots with a fixed iteration count
/// (only + - * /), so every phone builds the exact same hex codes and Lab values — the colors a match uses are part of
/// the rules (`newMatch`). Changing ANY entry or the order changes old matches: bump `rulesVersion`.
enum ColorContestPalette {
    static let all: [ColorContestSwatch] = build()

    // MARK: Definition

    /// Hue families: (name, OKLCH hue in degrees, lightness where the name fits best, darkest sensible lightness).
    private static let families: [(String, Double, Double, Double)] = [
        ("Rose", 2, 0.64, 0.30), ("Raspberry", 12, 0.56, 0.28), ("Cherry", 22, 0.54, 0.28), ("Scarlet", 30, 0.60, 0.30),
        ("Coral", 40, 0.71, 0.34), ("Persimmon", 48, 0.66, 0.32), ("Tangerine", 56, 0.73, 0.36), ("Apricot", 64, 0.81, 0.42),
        ("Amber", 74, 0.79, 0.42), ("Marigold", 82, 0.81, 0.46), ("Saffron", 90, 0.84, 0.50), ("Sunflower", 98, 0.87, 0.52),
        ("Lemon", 106, 0.93, 0.56), ("Citron", 114, 0.89, 0.52), ("Chartreuse", 122, 0.86, 0.48), ("Lime", 130, 0.81, 0.42),
        ("Meadow", 137, 0.72, 0.36), ("Clover", 144, 0.63, 0.30), ("Emerald", 152, 0.60, 0.30), ("Jade", 162, 0.64, 0.30),
        ("Seafoam", 172, 0.81, 0.40), ("Teal", 188, 0.56, 0.28), ("Turquoise", 196, 0.75, 0.36), ("Aqua", 205, 0.81, 0.40),
        ("Lagoon", 214, 0.63, 0.30), ("Sky", 226, 0.79, 0.38), ("Azure", 238, 0.66, 0.30), ("Cornflower", 250, 0.68, 0.32),
        ("Cobalt", 258, 0.49, 0.26), ("Sapphire", 265, 0.43, 0.24), ("Periwinkle", 275, 0.73, 0.34), ("Iris", 285, 0.58, 0.28),
        ("Violet", 296, 0.52, 0.26), ("Amethyst", 308, 0.58, 0.28), ("Orchid", 320, 0.67, 0.30), ("Magenta", 332, 0.58, 0.28),
        ("Fuchsia", 342, 0.62, 0.28), ("Flamingo", 352, 0.75, 0.34),
    ]

    /// Tone modifiers: (prefix, lightness offset from the family's base, fraction of the max in-gamut chroma).
    /// "Pale" uses an absolute near-white lightness; "Deep"/"Dark" never go below the family's darkest lightness.
    private static let modifiers: [(String, Double, Double)] = [
        ("Pale", 0, 0.42), ("Light", 0.10, 0.72), ("Soft", 0.05, 0.50), ("", 0, 0.88), ("Vivid", -0.02, 1.0),
        ("Deep", -0.14, 0.92), ("Dark", -0.26, 0.72), ("Dusty", 0.02, 0.30), ("Muted", -0.06, 0.42), ("Smoky", -0.16, 0.28),
    ]

    /// Hand-placed earthy / everyday colors: (name, OKLCH L, C, h).
    private static let specials: [(String, Double, Double, Double)] = [
        ("Chocolate", 0.36, 0.06, 45), ("Cocoa", 0.42, 0.05, 50), ("Espresso", 0.28, 0.035, 50), ("Mocha", 0.50, 0.045, 55),
        ("Chestnut", 0.45, 0.09, 40), ("Mahogany", 0.40, 0.10, 30), ("Rust", 0.52, 0.13, 45), ("Copper", 0.60, 0.12, 55),
        ("Caramel", 0.66, 0.11, 65), ("Toffee", 0.58, 0.08, 62), ("Cinnamon", 0.55, 0.10, 52), ("Walnut", 0.42, 0.06, 65),
        ("Umber", 0.38, 0.05, 75), ("Sienna", 0.55, 0.12, 48), ("Tan", 0.74, 0.06, 70), ("Camel", 0.68, 0.08, 72),
        ("Khaki", 0.75, 0.06, 95), ("Ochre", 0.66, 0.12, 80), ("Mustard", 0.72, 0.13, 95), ("Bronze", 0.58, 0.09, 75),
        ("Moss", 0.55, 0.08, 125), ("Sage", 0.72, 0.05, 140), ("Pine", 0.38, 0.06, 165), ("Spruce", 0.42, 0.05, 190),
        ("Petrol", 0.42, 0.07, 215), ("Navy", 0.30, 0.09, 262), ("Midnight Blue", 0.24, 0.06, 268), ("Steel Blue", 0.58, 0.06, 240),
        ("Powder Blue", 0.86, 0.04, 230), ("Ice Blue", 0.93, 0.03, 220), ("Burgundy", 0.36, 0.11, 15), ("Maroon", 0.32, 0.09, 25),
        ("Wine", 0.38, 0.10, 0), ("Merlot", 0.34, 0.08, 355), ("Eggplant", 0.30, 0.07, 320), ("Mauve", 0.65, 0.06, 340),
        ("Lilac", 0.78, 0.07, 310), ("Heather", 0.66, 0.05, 300), ("Thistle", 0.82, 0.05, 320), ("Blush", 0.86, 0.05, 10),
        ("Salmon", 0.74, 0.11, 35), ("Melon", 0.80, 0.09, 50), ("Butter", 0.94, 0.08, 100), ("Banana", 0.90, 0.13, 102),
        ("Pistachio", 0.84, 0.09, 130), ("Avocado", 0.50, 0.10, 125), ("Eucalyptus", 0.68, 0.05, 165), ("Matcha", 0.76, 0.10, 125),
        ("Basil", 0.48, 0.09, 145), ("Fern", 0.62, 0.11, 140), ("Ivy", 0.42, 0.08, 150), ("Juniper", 0.48, 0.05, 175),
        ("Peacock", 0.50, 0.09, 205), ("Kingfisher", 0.58, 0.11, 225), ("Ink Blue", 0.32, 0.08, 245), ("Grape", 0.42, 0.13, 305),
        ("Berry", 0.48, 0.15, 350), ("Ruby", 0.50, 0.18, 15), ("Garnet", 0.42, 0.14, 22), ("Cranberry", 0.48, 0.16, 8),
        ("Watermelon", 0.66, 0.18, 18), ("Bubblegum", 0.78, 0.13, 350), ("Lipstick", 0.55, 0.20, 10), ("Chili", 0.52, 0.18, 32),
        ("Paprika", 0.56, 0.16, 38), ("Carrot", 0.68, 0.17, 50), ("Mango", 0.78, 0.15, 72), ("Papaya", 0.82, 0.10, 68),
        ("Cantaloupe", 0.82, 0.09, 60), ("Honey", 0.76, 0.13, 82), ("Honeydew", 0.92, 0.06, 130), ("Kiwi", 0.72, 0.15, 125),
        // Neutrals.
        ("Snow", 0.985, 0.004, 250), ("Ivory", 0.97, 0.02, 95), ("Cream", 0.94, 0.04, 90), ("Linen", 0.93, 0.02, 75),
        ("Bone", 0.90, 0.025, 85), ("Pearl", 0.92, 0.01, 280), ("Oatmeal", 0.85, 0.03, 80), ("Stone", 0.70, 0.02, 80),
        ("Taupe", 0.58, 0.025, 60), ("Mushroom", 0.66, 0.02, 50), ("Greige", 0.76, 0.015, 85), ("Silver", 0.82, 0.005, 250),
        ("Fog", 0.88, 0.01, 230), ("Ash", 0.70, 0.008, 250), ("Smoke", 0.62, 0.01, 260), ("Pewter", 0.56, 0.015, 230),
        ("Steel", 0.50, 0.02, 240), ("Graphite", 0.40, 0.01, 260), ("Charcoal", 0.32, 0.01, 260), ("Iron", 0.45, 0.005, 60),
        ("Onyx", 0.22, 0.005, 260), ("Jet Black", 0.16, 0, 0), ("Warm Gray", 0.65, 0.015, 70), ("Cool Gray", 0.65, 0.015, 250),
        ("Concrete", 0.74, 0.008, 100), ("Dove Gray", 0.78, 0.008, 300), ("Gunmetal", 0.38, 0.02, 240),
    ]

    /// The 24 everyday colors of rulesVersion 2, exact hex.
    private static let classics: [(String, UInt32)] = [
        ("Sky Blue", 0x7DB9E8), ("Ocean Blue", 0x1F6FA8), ("Denim Blue", 0x3E5F8A), ("Lagoon Teal", 0x2A9D8F),
        ("Leaf Green", 0x4E9A3A), ("Grass Green", 0x7BAE4A), ("Forest Green", 0x2F5D3A), ("Olive Green", 0x7A7A3A),
        ("Mint", 0x9ED9B5), ("Sunset Orange", 0xF28C28), ("Peach", 0xF6B48F), ("Terracotta", 0xC8643B),
        ("Warm Yellow", 0xF2C641), ("Golden Wheat", 0xD9B26A), ("Brick Red", 0xA8432F), ("Tomato Red", 0xD9412B),
        ("Pink Blossom", 0xF2A7C1), ("Lavender", 0xA99AD6), ("Plum", 0x6A3F73), ("Sand Beige", 0xD8C3A0),
        ("Coffee Brown", 0x6B4A33), ("Oak Brown", 0x9A6A42), ("Slate Gray", 0x6E7B87), ("Cloud White", 0xE9ECEF),
    ]

    private static func build() -> [ColorContestSwatch] {
        var out: [ColorContestSwatch] = []
        out.reserveCapacity(520)
        func add(_ name: String, _ hex: UInt32) {
            let lab = Self.lab(hex)
            out.append(ColorContestSwatch(name: name, hex: hex, l: lab.l, a: lab.a, b: lab.b))
        }
        for (name, hex) in classics { add(name, hex) }
        for (family, hue, base, low) in families {
            for (prefix, dl, frac) in modifiers {
                var l: Double
                if prefix == "Pale" { l = min(0.965, max(base + 0.16, 0.925)) } else { l = min(0.93, base + dl) }
                if prefix == "Deep" { l = max(l, low + 0.08) }
                if prefix == "Dark" || prefix == "Smoky" { l = max(l, low) }
                let c = maxChroma(l: l, hue: hue) * frac
                add(prefix.isEmpty ? family : prefix + " " + family, hex(l: l, c: c, hue: hue))
            }
        }
        for (name, l, c, h) in specials { add(name, hex(l: l, c: min(c, maxChroma(l: l, hue: h)), hue: h)) }
        return out
    }

    // MARK: Picking a match's colors

    /// `count` clearly different colors for a match: seeded draws, each at least `minDeltaE` (CIE76) from all
    /// earlier picks. Deterministic (SeededRandom + plain arithmetic).
    static func pick(_ count: Int, seed: MatchSeed, minDeltaE: Double = 25) -> [Int] {
        var rng = SeededRandom(seed: seed, stream: 0xC010)
        let bank = all
        var chosen: [Int] = []
        let limit = minDeltaE * minDeltaE
        var tries = 0
        while chosen.count < count, tries < 5000 {
            tries += 1
            let i = rng.int(bank.count)
            if chosen.allSatisfy({ bank[$0].distance2(bank[i]) >= limit }) { chosen.append(i) }
        }
        var k = 0
        while chosen.count < count, k < bank.count { if !chosen.contains(k) { chosen.append(k) }; k += 1 }
        return chosen
    }

    // MARK: Deterministic color math (+ - * / only, fixed iteration counts)

    /// Positive n-th root by Newton's method from above (monotone, never divides by zero), fixed 90 steps.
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

    /// Linear light -> sRGB-encoded 0...1.
    static func encode(_ c: Double) -> Double {
        if c <= 0.0031308 { return 12.92 * max(0, c) }
        return 1.055 * DetMath.powi(root(min(c, 1), 12), 5) - 0.055          // c^(5/12) = c^(1/2.4)
    }

    /// sRGB-encoded 0...1 -> linear light.
    static func decode(_ c: Double) -> Double {
        if c <= 0.04045 { return c / 12.92 }
        return DetMath.powi(root((c + 0.055) / 1.055, 5), 12)                 // u^(12/5) = u^2.4
    }

    /// OKLCH -> linear sRGB (may be out of 0...1).
    static func linear(l: Double, c: Double, hue: Double) -> (Double, Double, Double) {
        let h = hue * DetMath.pi / 180
        let a = c * DetMath.cos(h), b = c * DetMath.sin(h)
        let l_ = l + 0.3963377774 * a + 0.2158037573 * b
        let m_ = l - 0.1055613458 * a - 0.0638541728 * b
        let s_ = l - 0.0894841775 * a - 1.2914855480 * b
        let ll = l_ * l_ * l_, mm = m_ * m_ * m_, ss = s_ * s_ * s_
        return (4.0767416621 * ll - 3.3077115913 * mm + 0.2309699292 * ss,
                -1.2684380046 * ll + 2.6097574011 * mm - 0.3413193965 * ss,
                -0.0041960863 * ll - 0.7034186147 * mm + 1.7076147010 * ss)
    }

    /// Largest OKLCH chroma at (l, hue) that stays inside sRGB (bisection).
    static func maxChroma(l: Double, hue: Double) -> Double {
        var lo = 0.0, hi = 0.37
        for _ in 0..<32 {
            let mid = (lo + hi) / 2
            let (r, g, b) = linear(l: l, c: mid, hue: hue)
            let e = 1e-9
            if r >= -e, g >= -e, b >= -e, r <= 1 + e, g <= 1 + e, b <= 1 + e { lo = mid } else { hi = mid }
        }
        return lo
    }

    static func hex(l: Double, c: Double, hue: Double) -> UInt32 {
        let (r, g, b) = linear(l: l, c: c, hue: hue)
        func q(_ v: Double) -> UInt32 { UInt32(DetMath.clamp((encode(DetMath.clamp(v, 0, 1)) * 255).rounded(), 0, 255)) }
        return q(r) << 16 | q(g) << 8 | q(b)
    }

    /// CIELAB (D65) of an sRGB hex, same formulas as the analyzer but deterministic.
    static func lab(_ hex: UInt32) -> (l: Double, a: Double, b: Double) {
        let r = decode(Double((hex >> 16) & 0xFF) / 255), g = decode(Double((hex >> 8) & 0xFF) / 255), b = decode(Double(hex & 0xFF) / 255)
        let x = (0.4124564 * r + 0.3575761 * g + 0.1804375 * b) / 0.95047
        let y = 0.2126729 * r + 0.7151522 * g + 0.0721750 * b
        let z = (0.0193339 * r + 0.1191920 * g + 0.9503041 * b) / 1.08883
        func f(_ t: Double) -> Double { t > 0.008856 ? root(t, 3) : 7.787 * t + 16.0 / 116.0 }
        let fx = f(x), fy = f(y), fz = f(z)
        return (116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz))
    }
}
