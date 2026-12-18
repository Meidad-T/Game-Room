import Foundation

/// One rendered sound: mono Float samples at `rate` Hz, immutable once built. Mixer voices keep a reference while
/// they play it, so a sample lives until the last voice using it ends.
final class GameSoundSample {
    let data: UnsafeMutablePointer<Float>
    let count: Int
    let rate: Double

    init(_ samples: [Float], rate: Double) {
        count = max(2, samples.count)
        self.rate = rate
        data = .allocate(capacity: count)
        data.initialize(repeating: 0, count: count)
        samples.withUnsafeBufferPointer { src in
            if let base = src.baseAddress { data.update(from: base, count: samples.count) }
        }
    }

    deinit { data.deallocate() }

    var duration: Double { Double(count) / rate }

    /// Root-mean-square level (tests, balancing).
    var rms: Float {
        var s: Double = 0
        for i in 0..<count { s += Double(data[i] * data[i]) }
        return Float(sqrt(s / Double(count)))
    }

    var peak: Float {
        var m: Float = 0
        for i in 0..<count { m = max(m, abs(data[i])) }
        return m
    }
}

/// Offline synthesis helpers. Used once when a sound bank is built (a background queue or a test) — never on the
/// audio thread. Everything is deterministic: the "noise" is a fixed xorshift sequence, there is no randomness.
enum Synth {
    static let twoPi = 2 * Double.pi

    static func hz(midi n: Double) -> Double { 440 * pow(2, (n - 69) / 12) }

    /// Deterministic white noise in -1...1.
    struct Noise {
        var state: UInt64
        init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
        @inline(__always) mutating func next() -> Double {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return Double(Int64(bitPattern: (state >> 11) << 11)) / Double(Int64.max)
        }
    }

    /// Phase-accumulator oscillator (band-limited saw / square via polyBLEP).
    struct Osc {
        var phase: Double
        var inc: Double
        init(_ freq: Double, rate: Double, phase: Double = 0) { inc = freq / rate; self.phase = phase }
        mutating func set(_ freq: Double, rate: Double) { inc = freq / rate }

        @inline(__always) private mutating func step() { phase += inc; if phase >= 1 { phase -= floor(phase) } }
        @inline(__always) private static func blep(_ t: Double, _ dt: Double) -> Double {
            if t < dt { let x = t / dt; return x + x - x * x - 1 }
            if t > 1 - dt { let x = (t - 1) / dt; return x * x + x + x + 1 }
            return 0
        }
        @inline(__always) mutating func sine() -> Double { let v = sin(twoPi * phase); step(); return v }
        @inline(__always) mutating func saw() -> Double {
            let v = 2 * phase - 1 - Osc.blep(phase, inc); step(); return v
        }
        @inline(__always) mutating func square(_ duty: Double = 0.5) -> Double {
            var v = phase < duty ? 1.0 : -1.0
            v += Osc.blep(phase, inc)
            var t2 = phase + 1 - duty; if t2 >= 1 { t2 -= 1 }
            v -= Osc.blep(t2, inc)
            step(); return v
        }
        @inline(__always) mutating func triangle() -> Double {
            let v = phase < 0.5 ? 4 * phase - 1 : 3 - 4 * phase; step(); return v
        }
    }

    /// One-pole low-pass (cutoff in Hz) — cheap smoothing for tone shaping.
    struct OnePole {
        var z: Double = 0
        @inline(__always) mutating func lowpass(_ x: Double, cutoff: Double, rate: Double) -> Double {
            let a = 1 - exp(-twoPi * min(cutoff, rate * 0.45) / rate)
            z += a * (x - z); return z
        }
        @inline(__always) mutating func highpass(_ x: Double, cutoff: Double, rate: Double) -> Double {
            x - lowpass(x, cutoff: cutoff, rate: rate)
        }
    }

    /// Chamberlin state-variable filter (resonant low / band / high pass).
    struct SVF {
        var low: Double = 0, band: Double = 0
        @inline(__always) mutating func run(_ x: Double, cutoff: Double, q: Double, rate: Double) -> (low: Double, band: Double, high: Double) {
            let f = 2 * sin(Double.pi * min(cutoff, rate * 0.2) / rate)
            let damp = 1 / max(0.5, q)
            low += f * band
            let high = x - low - damp * band
            band += f * high
            return (low, band, high)
        }
    }

    /// Attack ramp, then exponential decay with time constant `decay` (seconds).
    @inline(__always) static func ad(_ t: Double, attack: Double, decay: Double) -> Double {
        if t < attack { return attack > 0 ? t / attack : 1 }
        return exp(-(t - attack) / max(0.0005, decay))
    }

    /// Attack, decay to `sustain`, and a release starting at `releaseAt`.
    @inline(__always) static func adsr(_ t: Double, attack: Double, decay: Double, sustain: Double,
                                       releaseAt: Double, release: Double) -> Double {
        let a = t < attack ? t / max(attack, 1e-4) : sustain + (1 - sustain) * exp(-(t - attack) / max(decay, 1e-4))
        if t < releaseAt { return a }
        return a * exp(-(t - releaseAt) / max(release, 1e-4))
    }

    /// Scale so the peak is `peak`, and fade the last few ms to zero (no clicks at the end of a one-shot).
    static func finish(_ x: inout [Float], rate: Double, peak: Float, fadeIn: Double = 0.0007, fadeOut: Double = 0.006) {
        guard !x.isEmpty else { return }
        // DC blocker (~10 Hz): pulse waves and asymmetric envelopes would otherwise push the mix off center.
        let k = Float(exp(-Synth.twoPi * 10 / rate))
        var px: Float = 0, py: Float = 0
        for i in x.indices { let y = x[i] - px + k * py; px = x[i]; py = y; x[i] = y }
        var m: Float = 0
        for v in x { m = max(m, abs(v)) }
        let g = m > 0 ? peak / m : 0
        let fi = max(1, Int(fadeIn * rate)), fo = max(1, Int(fadeOut * rate))
        for i in x.indices {
            var e: Float = g
            if i < fi { e *= Float(i) / Float(fi) }
            let tail = x.count - 1 - i
            if tail < fo { e *= Float(tail) / Float(fo) }
            x[i] *= e
        }
    }

    /// `seconds` of samples at `rate`, each from `body(t)`.
    static func render(_ seconds: Double, rate: Double, _ body: (Double) -> Double) -> [Float] {
        let n = max(2, Int(seconds * rate))
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n { out[i] = Float(body(Double(i) / rate)) }
        return out
    }

    /// Mixes `b` into `a` starting at `offset` seconds, scaled by `gain` (grows `a` if needed).
    static func mix(_ b: [Float], into a: inout [Float], at offset: Double, rate: Double, gain: Float = 1) {
        let start = max(0, Int(offset * rate))
        if a.count < start + b.count { a += [Float](repeating: 0, count: start + b.count - a.count) }
        for i in b.indices { a[start + i] += b[i] * gain }
    }

    /// Gentle saturation (keeps small signals linear).
    @inline(__always) static func soft(_ x: Double) -> Double {
        let c = max(-3, min(3, x))
        return c * (27 + c * c) / (27 + 9 * c * c)
    }
}
