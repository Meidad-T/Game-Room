import Foundation

/// Game Room's sound effects. All synthesized in code (no audio files, all original), rendered once per process
/// into short buffers the first time they're needed (`GameSound.prepare()` renders them all off the main thread).
/// Play with `GameSound.play(_:volume:pitch:)` or, in a stage, `playSound(_:)`.
public enum GameSoundEffect: String, CaseIterable {
    /// A soft click — any small tap / button.
    case tap
    /// A bright blip — picking an option, a cell, a color.
    case select
    /// A round bubble pop — placing, spawning, a mole popping up.
    case pop
    /// Air rushing past — a throw, a swipe, a card flying.
    case whoosh
    /// Bright two notes going up — right answer, made shot.
    case correct
    /// A soft low "buh-buh" — wrong answer, miss (gentle, never harsh).
    case wrong
    /// A wood-block tick — a countdown second.
    case tick
    /// A rising chime — "Go!", round start.
    case go
    /// A short fanfare — you won.
    case win
    /// Gentle falling notes — you lost (kind, not mocking).
    case lose
    /// A crisp card snap.
    case cardFlip
    /// A card swishing across felt.
    case cardSlide
    /// Chips clinking together.
    case chipClink
    /// A splash / pour of liquid (paint, water).
    case splash
    /// A swirling stir.
    case stir
    /// A hollow wooden bonk (bopping a mole, a ball off a rim).
    case bonk
    /// A little glitter of high bells — a perfect moment, a bonus.
    case sparkle

    /// Mixer gain (balances the library: every effect at volume 1 sits at a comfortable, similar loudness).
    var gain: Float {
        switch self {
        case .tap, .tick: return 0.55
        case .select: return 0.5
        case .pop: return 0.6
        case .whoosh, .cardSlide, .stir: return 0.55
        case .correct, .go: return 0.62
        case .wrong: return 0.55
        case .win: return 0.7
        case .lose: return 0.55
        case .cardFlip, .chipClink: return 0.6
        case .splash: return 0.55
        case .bonk: return 0.7
        case .sparkle: return 0.5
        }
    }

    /// Big moments push the music down while they play.
    var ducksMusic: Float {
        switch self {
        case .win, .lose: return 0.3
        case .correct, .wrong, .go: return 0.6
        default: return 1
        }
    }

    /// Repeated plays cycle through these pitch variants (deterministic, no randomness) so a run of taps or pops
    /// doesn't sound like a machine gun. Musical cues (ticks, correct, win...) always sound the same.
    var variants: [Float] {
        switch self {
        case .tap, .pop, .bonk, .chipClink, .cardFlip: return [1, 1.059, 0.955, 1.12, 0.99]
        case .whoosh, .cardSlide, .splash, .stir: return [1, 0.94, 1.06]
        default: return [1]
        }
    }
}

/// Renders the effects (44.1 kHz mono). Pure functions of the effect: the same samples every time.
enum GameSoundEffectsRenderer {
    static let rate = GameSoundMixer.sampleRate

    static func render(_ e: GameSoundEffect) -> GameSoundSample {
        var x: [Float]
        switch e {
        case .tap: x = tap()
        case .select: x = select()
        case .pop: x = pop()
        case .whoosh: x = whoosh(0.34, from: 500, peakAt: 0.45, to: 2600)
        case .correct: x = correct()
        case .wrong: x = wrong()
        case .tick: x = tick()
        case .go: x = go()
        case .win: x = win()
        case .lose: x = lose()
        case .cardFlip: x = cardFlip()
        case .cardSlide: x = whoosh(0.24, from: 1800, peakAt: 0.3, to: 4200, q: 0.8, grit: 0.35)
        case .chipClink: x = chipClink()
        case .splash: x = splash()
        case .stir: x = stir()
        case .bonk: x = bonk()
        case .sparkle: x = sparkle()
        }
        Synth.finish(&x, rate: rate, peak: 0.9)
        return GameSoundSample(x, rate: rate)
    }

    // MARK: Building blocks

    /// A mallet / bell note: sine + a few decaying partials (ratios), soft attack click.
    static func bell(_ freq: Double, length: Double, decay: Double, partials: [(Double, Double, Double)] = [(4, 0.25, 0.05)],
                     attack: Double = 0.002) -> [Float] {
        var osc = Synth.Osc(freq, rate: rate)
        var ps = partials.map { Synth.Osc(freq * $0.0, rate: rate) }
        return Synth.render(length, rate: rate) { t in
            var v = osc.sine() * Synth.ad(t, attack: attack, decay: decay)
            for i in ps.indices { v += ps[i].sine() * partials[i].1 * Synth.ad(t, attack: attack, decay: partials[i].2) }
            return v
        }
    }

    /// A soft brassy pluck (saw through a closing low-pass) — fanfares.
    static func brass(_ freq: Double, length: Double, decay: Double, bright: Double = 3200) -> [Float] {
        var a = Synth.Osc(freq, rate: rate), b = Synth.Osc(freq * 1.004, rate: rate, phase: 0.3)
        var lp = Synth.OnePole(), lp2 = Synth.OnePole()
        return Synth.render(length, rate: rate) { t in
            let cut = 500 + bright * exp(-t / 0.18)
            let v = (a.saw() + b.saw()) * 0.5
            let f = lp2.lowpass(lp.lowpass(v, cutoff: cut, rate: rate), cutoff: cut * 1.5, rate: rate)
            return f * Synth.ad(t, attack: 0.012, decay: decay)
        }
    }

    static func whoosh(_ length: Double, from: Double, peakAt: Double, to: Double, q: Double = 1.2, grit: Double = 0) -> [Float] {
        var n = Synth.Noise(seed: 7), svf = Synth.SVF()
        return Synth.render(length, rate: rate) { t in
            let u = t / length
            let f = u < peakAt ? from + (to - from) * (u / peakAt) : to - (to - from) * 0.6 * ((u - peakAt) / (1 - peakAt))
            let env = u < peakAt ? pow(u / peakAt, 1.6) : pow(1 - (u - peakAt) / (1 - peakAt), 2)
            let r = svf.run(n.next(), cutoff: f, q: q, rate: rate)
            return (r.band + grit * r.high * 0.4) * env
        }
    }

    // MARK: Effects

    static func tap() -> [Float] {
        var osc = Synth.Osc(1500, rate: rate), n = Synth.Noise(seed: 3), hp = Synth.OnePole()
        return Synth.render(0.06, rate: rate) { t in
            osc.set(950 + 650 * exp(-t / 0.006), rate: rate)
            let click = hp.highpass(n.next(), cutoff: 3000, rate: rate) * exp(-t / 0.002) * 0.35
            return osc.sine() * Synth.ad(t, attack: 0.0008, decay: 0.014) + click
        }
    }

    static func select() -> [Float] {
        var x = bell(1318.5, length: 0.07, decay: 0.03, partials: [(2, 0.2, 0.015)])
        Synth.mix(bell(1975.5, length: 0.12, decay: 0.05, partials: [(2, 0.15, 0.02)]), into: &x, at: 0.035, rate: rate, gain: 0.9)
        return x
    }

    static func pop() -> [Float] {
        var osc = Synth.Osc(380, rate: rate)
        return Synth.render(0.12, rate: rate) { t in
            osc.set(380 + 900 * (1 - exp(-t / 0.018)), rate: rate)
            return osc.sine() * Synth.ad(t, attack: 0.001, decay: 0.032)
        }
    }

    static func correct() -> [Float] {
        let p: [(Double, Double, Double)] = [(3, 0.18, 0.08), (6.2, 0.06, 0.03)]
        var x = bell(1046.5, length: 0.2, decay: 0.09, partials: p)               // C6
        Synth.mix(bell(1568, length: 0.5, decay: 0.22, partials: p), into: &x, at: 0.085, rate: rate)   // G6
        Synth.mix(bell(2093, length: 0.4, decay: 0.12, partials: [(2, 0.1, 0.04)]), into: &x, at: 0.085, rate: rate, gain: 0.25)
        return x
    }

    static func wrong() -> [Float] {
        var out = [Float]()
        for (i, f) in [164.8, 146.8].enumerated() {
            var a = Synth.Osc(f, rate: rate), b = Synth.Osc(f * 1.012, rate: rate, phase: 0.4)
            var lp = Synth.OnePole(), lp2 = Synth.OnePole()
            let note = Synth.render(0.2, rate: rate) { t in
                let v = a.square(0.5) * 0.5 + b.square(0.5) * 0.5
                let s = lp2.lowpass(lp.lowpass(v, cutoff: 900, rate: rate), cutoff: 1100, rate: rate)
                return s * Synth.adsr(t, attack: 0.008, decay: 0.06, sustain: 0.55, releaseAt: 0.1, release: 0.03)
            }
            Synth.mix(note, into: &out, at: Double(i) * 0.15, rate: rate)
        }
        return out
    }

    static func tick() -> [Float] {
        var a = Synth.Osc(1850, rate: rate), b = Synth.Osc(2730, rate: rate), n = Synth.Noise(seed: 11)
        var bp = Synth.SVF()
        return Synth.render(0.05, rate: rate) { t in
            let body = a.sine() * exp(-t / 0.009) + b.sine() * 0.5 * exp(-t / 0.005)
            let knock = bp.run(n.next(), cutoff: 2200, q: 3, rate: rate).band * exp(-t / 0.003) * 0.6
            return body + knock
        }
    }

    static func go() -> [Float] {
        var osc = Synth.Osc(520, rate: rate)
        var x = Synth.render(0.22, rate: rate) { t in
            osc.set(520 + 1100 * pow(min(1, t / 0.18), 1.4), rate: rate)
            return osc.triangle() * Synth.ad(t, attack: 0.02, decay: 0.09) * 0.55
        }
        let p: [(Double, Double, Double)] = [(2, 0.2, 0.1), (3, 0.12, 0.05)]
        Synth.mix(bell(1568, length: 0.55, decay: 0.24, partials: p), into: &x, at: 0.15, rate: rate)
        Synth.mix(bell(2093, length: 0.5, decay: 0.2, partials: p), into: &x, at: 0.15, rate: rate, gain: 0.55)
        return x
    }

    static func win() -> [Float] {
        var x = [Float]()
        let notes: [Double] = [523.25, 659.25, 783.99]                                   // C5 E5 G5, then the chord
        for (i, f) in notes.enumerated() {
            Synth.mix(brass(f, length: 0.24, decay: 0.12), into: &x, at: Double(i) * 0.085, rate: rate, gain: 0.8)
        }
        let chordAt = 0.27
        for f in [523.25, 659.25, 783.99, 1046.5] {
            Synth.mix(brass(f, length: 1.15, decay: 0.42, bright: 2600), into: &x, at: chordAt, rate: rate, gain: 0.5)
        }
        Synth.mix(bell(2093, length: 0.9, decay: 0.3, partials: [(2.0, 0.2, 0.1)]), into: &x, at: chordAt, rate: rate, gain: 0.35)
        Synth.mix(sparkle(), into: &x, at: chordAt + 0.08, rate: rate, gain: 0.35)
        return x
    }

    static func lose() -> [Float] {
        var x = [Float]()
        for (i, f) in [392.0, 329.63, 261.63].enumerated() {                             // G4 E4 C4, softly falling
            var osc = Synth.Osc(f, rate: rate), sub = Synth.Osc(f / 2, rate: rate)
            let len = i == 2 ? 0.75 : 0.3
            let note = Synth.render(len, rate: rate) { t in
                let droop = i == 2 ? pow(2, -0.6 * min(1, t / 0.6) / 12) : 1
                osc.set(f * droop, rate: rate); sub.set(f / 2 * droop, rate: rate)
                return (osc.triangle() * 0.8 + sub.sine() * 0.3) * Synth.ad(t, attack: 0.02, decay: i == 2 ? 0.32 : 0.13)
            }
            Synth.mix(note, into: &x, at: Double(i) * 0.2, rate: rate)
        }
        return x
    }

    static func cardFlip() -> [Float] {
        var n = Synth.Noise(seed: 21), bp = Synth.SVF(), thump = Synth.Osc(210, rate: rate)
        return Synth.render(0.09, rate: rate) { t in
            let snap = bp.run(n.next(), cutoff: 3400, q: 1.5, rate: rate).band * exp(-t / 0.012)
            return snap * 1.2 + thump.sine() * exp(-t / 0.015) * 0.35
        }
    }

    static func chipClink() -> [Float] {
        func clink(_ base: Double) -> [Float] {
            bell(base, length: 0.18, decay: 0.05, partials: [(1.47, 0.6, 0.04), (2.09, 0.35, 0.03), (2.76, 0.2, 0.02)], attack: 0.0005)
        }
        var x = clink(3150)
        Synth.mix(clink(2870), into: &x, at: 0.045, rate: rate, gain: 0.55)
        return x
    }

    static func splash() -> [Float] {
        var n = Synth.Noise(seed: 33), lp = Synth.OnePole(), svf = Synth.SVF()
        var x = Synth.render(0.6, rate: rate) { t in
            let env = Synth.ad(t, attack: 0.03, decay: 0.16)
            let wash = svf.run(n.next(), cutoff: 900 + 2200 * exp(-t / 0.12), q: 0.9, rate: rate).band
            return lp.lowpass(wash, cutoff: 5000, rate: rate) * env
        }
        // Bubbles: little upward sine chirps at fixed (not random) times.
        for (i, at) in [0.05, 0.11, 0.16, 0.24, 0.31, 0.4].enumerated() {
            let f0 = 420 + Double(i % 3) * 160
            var o = Synth.Osc(f0, rate: rate)
            let b = Synth.render(0.05, rate: rate) { t in
                o.set(f0 * (1 + 1.4 * t / 0.05), rate: rate)
                return o.sine() * Synth.ad(t, attack: 0.002, decay: 0.014)
            }
            Synth.mix(b, into: &x, at: at, rate: rate, gain: 0.35 * Float(1 - Double(i) * 0.1))
        }
        return x
    }

    static func stir() -> [Float] {
        var n = Synth.Noise(seed: 41), svf = Synth.SVF()
        return Synth.render(0.6, rate: rate) { t in
            let swirl = 0.5 - 0.5 * cos(Synth.twoPi * t * 3.2)
            let f = 700 + 900 * swirl
            return svf.run(n.next(), cutoff: f, q: 2.2, rate: rate).band * (0.25 + 0.75 * swirl) * Synth.ad(t, attack: 0.05, decay: 0.3)
        }
    }

    static func bonk() -> [Float] {
        var a = Synth.Osc(240, rate: rate), b = Synth.Osc(610, rate: rate), n = Synth.Noise(seed: 51), bp = Synth.SVF()
        return Synth.render(0.22, rate: rate) { t in
            let drop = 1 - 0.28 * min(1, t / 0.05)
            a.set(240 * drop, rate: rate); b.set(610 * drop, rate: rate)
            let body = a.sine() * exp(-t / 0.06) + b.sine() * 0.35 * exp(-t / 0.025)
            let knock = bp.run(n.next(), cutoff: 1500, q: 2, rate: rate).band * exp(-t / 0.004) * 0.8
            return Synth.soft((body + knock) * 1.3)
        }
    }

    static func sparkle() -> [Float] {
        var x = [Float]()
        let pings: [(Double, Double)] = [(0, 3520), (0.06, 2637), (0.11, 4186), (0.17, 3136), (0.24, 5274),
                                         (0.3, 3951), (0.38, 4699), (0.46, 3520)]
        for (i, (at, f)) in pings.enumerated() {
            let g = Float(1 - Double(i) * 0.08)
            Synth.mix(bell(f, length: 0.3, decay: 0.09, partials: [(2.01, 0.15, 0.03)], attack: 0.0008), into: &x, at: at, rate: rate, gain: g)
        }
        return x
    }
}
