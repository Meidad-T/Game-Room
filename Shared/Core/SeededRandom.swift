import Foundation

/// A match seed. Encoded as a hex string so it survives JSON on every OS version exactly.
public struct MatchSeed: Codable, Hashable, CustomStringConvertible {
    public let value: UInt64
    public init(_ value: UInt64) { self.value = value }

    /// A fresh unpredictable seed (only ever used when CREATING a match — never inside rules).
    public static func random() -> MatchSeed {
        var g = SystemRandomNumberGenerator()
        return MatchSeed(g.next())
    }

    public var description: String { String(value, radix: 16) }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        let s = try c.decode(String.self)
        guard let v = UInt64(s, radix: 16) else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "bad seed")
        }
        value = v
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(String(value, radix: 16))
    }
}

/// Deterministic PRNG (xoshiro256**, seeded with SplitMix64).
///
/// The same seed + stream produce the same numbers on every device, OS and app build, which is what
/// lets the receiving phone re-run a turn and get exactly the sender's result.
///
/// RULE FOR GAME CODE: inside `GameRules` never use `Int.random`, `Double.random`, `shuffled()`,
/// `randomElement()` or `SystemRandomNumberGenerator`. Use this type's own methods
/// (`int(_:)`, `unit()`, `shuffle(_:)`, ...) — stdlib algorithms may change between OS versions.
public struct SeededRandom {
    private var s0: UInt64, s1: UInt64, s2: UInt64, s3: UInt64

    /// `stream` lets you derive independent sequences from one seed, e.g. one per turn:
    /// `SeededRandom(seed: state.seed, stream: UInt64(state.turnIndex))`.
    public init(seed: MatchSeed, stream: UInt64 = 0) { self.init(raw: seed.value, stream: stream) }

    public init(raw seed: UInt64, stream: UInt64 = 0) {
        var sm = seed ^ (stream &* 0xD1B5_4A32_D192_ED03) ^ 0x6A09_E667_F3BC_C909
        func splitmix(_ x: inout UInt64) -> UInt64 {
            x &+= 0x9E37_79B9_7F4A_7C15
            var z = x
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        s0 = splitmix(&sm); s1 = splitmix(&sm); s2 = splitmix(&sm); s3 = splitmix(&sm)
        if s0 | s1 | s2 | s3 == 0 { s0 = 1 }
    }

    @inline(__always) private static func rotl(_ x: UInt64, _ k: UInt64) -> UInt64 { (x << k) | (x >> (64 - k)) }

    public mutating func next() -> UInt64 {
        let result = SeededRandom.rotl(s1 &* 5, 7) &* 9
        let t = s1 << 17
        s2 ^= s0; s3 ^= s1; s1 ^= s2; s0 ^= s3
        s2 ^= t
        s3 = SeededRandom.rotl(s3, 45)
        return result
    }

    /// Uniform double in [0, 1).
    public mutating func unit() -> Double { Double(next() >> 11) * 0x1.0p-53 }

    /// Uniform double in [lo, hi).
    public mutating func double(_ lo: Double, _ hi: Double) -> Double { lo + (hi - lo) * unit() }

    /// Symmetric noise in [-amplitude, amplitude).
    public mutating func jitter(_ amplitude: Double) -> Double { (unit() * 2 - 1) * amplitude }

    /// Uniform integer in [0, upperBound). Uses rejection sampling, so it is unbiased and stable.
    public mutating func int(_ upperBound: Int) -> Int {
        precondition(upperBound > 0)
        let bound = UInt64(upperBound)
        let limit = UInt64.max - (UInt64.max % bound)
        while true {
            let r = next()
            if r < limit { return Int(r % bound) }
        }
    }

    /// Uniform integer in the closed range.
    public mutating func int(in range: ClosedRange<Int>) -> Int { range.lowerBound + int(range.count) }

    public mutating func chance(_ probability: Double) -> Bool { unit() < probability }

    public mutating func pick<T>(_ items: [T]) -> T { items[int(items.count)] }

    /// Fisher–Yates with our own RNG (never `shuffle(using:)`).
    public mutating func shuffle<T>(_ items: inout [T]) {
        guard items.count > 1 else { return }
        for i in stride(from: items.count - 1, to: 0, by: -1) {
            let j = int(i + 1)
            if i != j { items.swapAt(i, j) }
        }
    }
}
