import Foundation

/// Synthesized instruments for the music engine (offline, deterministic). Drums render at 44.1 kHz, melodic voices at
/// 22.05 kHz (they're soft and filtered; half the memory) — the mixer resamples on playback.
enum GameMusicInstruments {
    static let drumRate = GameSoundMixer.sampleRate
    static let toneRate = GameSoundMixer.sampleRate / 2

    // MARK: Drums

    static func drum(_ hit: DrumHit, kit: DrumKitStyle, barSeconds: Double) -> GameSoundSample {
        let r = drumRate
        var x: [Float]
        var peak: Float
        switch hit {
        case .kick:
            let (f0, f1, pd, ad, click): (Double, Double, Double, Double, Double)
            switch kit {
            case .punchy: (f0, f1, pd, ad, click) = (170, 56, 0.03, 0.19, 0.55)
            case .house: (f0, f1, pd, ad, click) = (150, 52, 0.036, 0.24, 0.4)
            case .chip: (f0, f1, pd, ad, click) = (190, 56, 0.02, 0.14, 0.2)
            case .brush: (f0, f1, pd, ad, click) = (105, 52, 0.03, 0.2, 0)
            case .dusty: (f0, f1, pd, ad, click) = (125, 52, 0.034, 0.22, 0.2)
            }
            var o = Synth.Osc(f0, rate: r), n = Synth.Noise(seed: 101), lp = Synth.OnePole()
            x = Synth.render(ad * 2.2, rate: r) { t in
                o.set(f1 + (f0 - f1) * exp(-t / pd), rate: r)
                let body = o.sine() * Synth.ad(t, attack: 0.001, decay: ad)
                let c = n.next() * exp(-t / 0.0025) * click
                var v = Synth.soft((body + c) * 1.5)
                if kit == .brush || kit == .dusty { v = lp.lowpass(v, cutoff: kit == .brush ? 500 : 1400, rate: r) }
                if kit == .chip { v = (v * 24).rounded() / 24 }
                return v
            }
            peak = kit == .brush ? 0.62 : 0.78
        case .snare:
            var tone = Synth.Osc(kit == .chip ? 230 : 190, rate: r), n = Synth.Noise(seed: 102)
            var hp = Synth.OnePole(), lp = Synth.OnePole(), held = 0.0
            let noiseDecay = kit == .brush ? 0.16 : kit == .dusty ? 0.15 : 0.12
            x = Synth.render(0.32, rate: r) { t in
                var nz = n.next()
                if kit == .chip { if Int(t * r) % 3 == 0 { held = nz }; nz = held }
                nz = hp.highpass(nz, cutoff: kit == .brush ? 2500 : 1300, rate: r)
                if kit == .dusty || kit == .brush { nz = lp.lowpass(nz, cutoff: 4500, rate: r) }
                let attack = kit == .brush ? 0.012 : 0.0008
                let body = (kit == .brush ? 0 : tone.sine() * exp(-t / 0.045) * 0.7)
                return body + nz * Synth.ad(t, attack: attack, decay: noiseDecay)
            }
            peak = kit == .brush ? 0.45 : 0.7
        case .clap:
            var n = Synth.Noise(seed: 103), bp = Synth.SVF()
            x = Synth.render(0.3, rate: r) { t in
                let b = bp.run(n.next(), cutoff: 1250, q: 1.4, rate: r).band
                var env = 0.0
                for k in 0..<3 { let s = Double(k) * 0.011; if t >= s { env = max(env, exp(-(t - s) / 0.005)) } }
                if t >= 0.033 { env = max(env, exp(-(t - 0.033) / 0.1)) }
                return b * env
            }
            peak = 0.62
        case .hat, .openHat:
            let decay = hit == .openHat ? 0.2 : (kit == .brush ? 0.05 : 0.033)
            let ratios: [Double] = [1, 1.483, 1.932, 2.546, 2.63, 3.897]
            var oscs = ratios.map { Synth.Osc(310 * $0, rate: r) }
            var n = Synth.Noise(seed: 104), svf = Synth.SVF(), held = 0.0
            x = Synth.render(decay * 4 + 0.02, rate: r) { t in
                var metal = 0.0
                for i in oscs.indices { metal += oscs[i].square() }
                var nz = n.next()
                if kit == .chip { if Int(t * r) % 2 == 0 { held = nz }; nz = held }
                let src = kit == .chip ? nz : metal * 0.12 + nz * 0.6
                let hpv = svf.run(src, cutoff: kit == .dusty ? 6500 : 7600, q: 0.8, rate: r).high
                return hpv * Synth.ad(t, attack: 0.0006, decay: decay)
            }
            peak = hit == .openHat ? 0.3 : 0.36
        case .shaker:
            var n = Synth.Noise(seed: 105), hp = Synth.OnePole(), hp2 = Synth.OnePole()
            x = Synth.render(0.12, rate: r) { t in
                hp2.highpass(hp.highpass(n.next(), cutoff: 5000, rate: r), cutoff: 5000, rate: r) * Synth.ad(t, attack: 0.012, decay: 0.035)
            }
            peak = 0.28
        case .rim:
            var a = Synth.Osc(1720, rate: r), b = Synth.Osc(830, rate: r), n = Synth.Noise(seed: 106), bp = Synth.SVF()
            x = Synth.render(0.07, rate: r) { t in
                let body = a.sine() * exp(-t / 0.008) + b.sine() * 0.6 * exp(-t / 0.012)
                return body + bp.run(n.next(), cutoff: 3000, q: 2, rate: r).band * exp(-t / 0.004)
            }
            peak = 0.5
        case .tick:
            var a = Synth.Osc(1320, rate: r), b = Synth.Osc(2110, rate: r)
            x = Synth.render(0.06, rate: r) { t in a.sine() * exp(-t / 0.011) + b.sine() * 0.4 * exp(-t / 0.006) }
            peak = 0.34
        case .crash:
            var n = Synth.Noise(seed: 107), svf = Synth.SVF()
            let ratios: [Double] = [1, 1.37, 1.83, 2.41, 3.11]
            var oscs = ratios.map { Synth.Osc(420 * $0, rate: r) }
            x = Synth.render(1.6, rate: r) { t in
                var m = 0.0
                for i in oscs.indices { m += oscs[i].square() }
                let hpv = svf.run(n.next() * 0.8 + m * 0.06, cutoff: 4200, q: 0.7, rate: r).high
                return hpv * Synth.ad(t, attack: 0.002, decay: 0.55)
            }
            peak = 0.26
        case .riser:
            var n = Synth.Noise(seed: 108), svf = Synth.SVF()
            let len = barSeconds
            x = Synth.render(len, rate: r) { t in
                let u = min(1, t / len)
                let b = svf.run(n.next(), cutoff: 400 + 6000 * u * u, q: 2.5, rate: r).band
                return b * pow(u, 2.2)
            }
            peak = 0.24
        case .tom:
            var o = Synth.Osc(160, rate: r), n = Synth.Noise(seed: 109)
            x = Synth.render(0.3, rate: r) { t in
                o.set(108 + 60 * exp(-t / 0.05), rate: r)
                return o.sine() * Synth.ad(t, attack: 0.001, decay: 0.13) + n.next() * exp(-t / 0.006) * 0.25
            }
            peak = 0.6
        case .crackle:
            // A bar of quiet hiss + sparse dust clicks at fixed positions (22 kHz: it's only texture).
            var n = Synth.Noise(seed: 110), lp = Synth.OnePole(), hp = Synth.OnePole()
            let len = barSeconds, r = toneRate
            var clicks = Synth.Noise(seed: 111)
            x = Synth.render(len, rate: r) { t in
                let hiss = lp.lowpass(hp.highpass(n.next(), cutoff: 900, rate: r), cutoff: 5000, rate: r) * 0.09
                let c = clicks.next()
                let pop = abs(c) > 0.9993 ? c * 1.0 : 0
                return hiss + pop
            }
            peak = 0.1
            Synth.finish(&x, rate: r, peak: peak)
            return GameSoundSample(x, rate: r)
        }
        Synth.finish(&x, rate: r, peak: peak)
        return GameSoundSample(x, rate: r)
    }

    // MARK: Bass

    static func bass(_ midi: Int, style: BassStyle) -> GameSoundSample {
        let r = toneRate, f = Synth.hz(midi: Double(midi))
        var a = Synth.Osc(f, rate: r), b = Synth.Osc(f * 1.006, rate: r, phase: 0.25), sub = Synth.Osc(f, rate: r)
        var lp = Synth.OnePole(), lp2 = Synth.OnePole(), n = Synth.Noise(seed: UInt64(midi))
        let x: [Float]
        switch style {
        case .pluck:
            x = Synth.render(0.9, rate: r) { t in
                let cut = 420 + 2600 * exp(-t / 0.09)
                let v = a.saw() * 0.75 + sub.sine() * 0.3
                let s = lp2.lowpass(lp.lowpass(v, cutoff: cut, rate: r), cutoff: cut * 1.4, rate: r)
                return Synth.soft(s * 1.4) * Synth.adsr(t, attack: 0.003, decay: 0.22, sustain: 0.6, releaseAt: 0.75, release: 0.05)
            }
        case .chip:
            x = Synth.render(0.7, rate: r) { t in
                let v = a.square(0.25) * 0.7 + sub.triangle() * 0.3
                return lp.lowpass(v, cutoff: 2200, rate: r) * Synth.adsr(t, attack: 0.002, decay: 0.12, sustain: 0.65, releaseAt: 0.55, release: 0.05)
            }
        case .round:
            var h2 = Synth.Osc(f * 2, rate: r), h3 = Synth.Osc(f * 3, rate: r)
            x = Synth.render(1.1, rate: r) { t in
                let v = sub.sine() + h2.sine() * 0.5 * exp(-t / 0.6) + h3.sine() * 0.22 * exp(-t / 0.2)
                let thump = lp.lowpass(n.next(), cutoff: 320, rate: r) * exp(-t / 0.012) * 1.5
                return Synth.soft((v + thump) * 1.1) * Synth.adsr(t, attack: 0.006, decay: 0.45, sustain: 0.35, releaseAt: 0.95, release: 0.06)
            }
        case .sub:
            x = Synth.render(1.2, rate: r) { t in
                let v = Synth.soft((sub.sine() + a.triangle() * 0.4) * 1.8)        // warm harmonics a phone can play
                return lp.lowpass(v, cutoff: 950, rate: r) * Synth.adsr(t, attack: 0.014, decay: 0.55, sustain: 0.5, releaseAt: 1.05, release: 0.06)
            }
        case .house:
            x = Synth.render(0.5, rate: r) { t in
                let cut = 380 + 2200 * exp(-t / 0.07)
                let v = (a.saw() + b.saw()) * 0.5 + sub.sine() * 0.3
                let s = lp2.lowpass(lp.lowpass(v, cutoff: cut, rate: r), cutoff: cut * 1.3, rate: r)
                return Synth.soft(s * 1.5) * Synth.adsr(t, attack: 0.002, decay: 0.14, sustain: 0.4, releaseAt: 0.38, release: 0.04)
            }
        }
        var out = x
        Synth.finish(&out, rate: r, peak: 0.55)
        return GameSoundSample(out, rate: r)
    }

    // MARK: Chords

    /// One chord (MIDI notes) in `style`. `length` = how long a pad may ring (it's released at the next chord).
    static func chord(_ notes: [Int], style: ChordStyle, length: Double) -> GameSoundSample {
        let r = toneRate
        var out = [Float](repeating: 0, count: Int(length * r))
        for (i, m) in notes.enumerated() {
            let f = Synth.hz(midi: Double(m))
            let one: [Float]
            switch style {
            case .warmPad:
                var a = Synth.Osc(f * 0.9966, rate: r, phase: Double(i) * 0.21), b = Synth.Osc(f * 1.0034, rate: r, phase: 0.5)
                var lp = Synth.OnePole(), lp2 = Synth.OnePole()
                one = Synth.render(length, rate: r) { t in
                    let v = (a.saw() + b.saw()) * 0.5
                    let s = lp2.lowpass(lp.lowpass(v, cutoff: 1500, rate: r), cutoff: 2200, rate: r)
                    return s * Synth.adsr(t, attack: 0.14, decay: 1.6, sustain: 0.7, releaseAt: length - 0.35, release: 0.1)
                }
            case .brightStab:
                var a = Synth.Osc(f, rate: r, phase: Double(i) * 0.13), b = Synth.Osc(f * 1.005, rate: r, phase: 0.4)
                var lp = Synth.OnePole(), lp2 = Synth.OnePole()
                one = Synth.render(length, rate: r) { t in
                    let cut = 700 + 3800 * exp(-t / 0.05)
                    let v = a.saw() * 0.5 + b.square() * 0.35
                    let s = lp2.lowpass(lp.lowpass(v, cutoff: cut, rate: r), cutoff: cut * 1.5, rate: r)
                    return s * Synth.ad(t, attack: 0.002, decay: 0.085)
                }
            case .chipChord:
                var a = Synth.Osc(f, rate: r, phase: Double(i) * 0.17)
                var lp = Synth.OnePole()
                one = Synth.render(length, rate: r) { t in
                    lp.lowpass(a.square(0.5), cutoff: 1700, rate: r)
                        * Synth.adsr(t, attack: 0.006, decay: 0.25, sustain: 0.45, releaseAt: length - 0.08, release: 0.03)
                }
            case .ep, .lofiEP:
                let lofi = style == .lofiEP
                var pc = Double(i) * 0.11, pm = 0.0, tine = Synth.Osc(f * 7, rate: r)
                var lp = Synth.OnePole()
                one = Synth.render(length, rate: r) { t in
                    let wow = lofi ? 1 + 0.0028 * sin(Synth.twoPi * 0.62 * t) : 1
                    let inc = f * wow / r
                    let index = 1.5 * exp(-t / 0.3) + 0.18                 // FM "tine" brightness, fading
                    let carrier = sin(Synth.twoPi * pc + index * sin(Synth.twoPi * pm))
                    pc += inc; pm += inc
                    if pc >= 1 { pc -= 1 }
                    if pm >= 1 { pm -= 1 }
                    let bell = f * 7 < r * 0.45 ? tine.sine() * 0.05 * exp(-t / 0.04) : 0
                    let trem = 1 - 0.12 * (0.5 + 0.5 * sin(Synth.twoPi * 4.4 * t))
                    var v = (carrier + bell) * trem * Synth.adsr(t, attack: lofi ? 0.008 : 0.003, decay: 1.4, sustain: 0.25,
                                                                 releaseAt: length - 0.3, release: 0.09)
                    if lofi { v = lp.lowpass(v, cutoff: 2100, rate: r) }
                    return v
                }
            case .housePiano:
                let partials: [(Double, Double, Double)] = [(1, 1, 0.7), (2, 0.5, 0.3), (3, 0.3, 0.16), (4, 0.18, 0.1), (5, 0.1, 0.06)]
                var oscs = partials.map { Synth.Osc(f * $0.0, rate: r, phase: Double(i) * 0.07) }
                var n = Synth.Noise(seed: UInt64(m)), lp = Synth.OnePole()
                one = Synth.render(length, rate: r) { t in
                    var v = 0.0
                    for k in oscs.indices where f * partials[k].0 < r * 0.45 {
                        v += oscs[k].sine() * partials[k].1 * exp(-t / partials[k].2)
                    }
                    let hammer = lp.lowpass(n.next(), cutoff: 2500, rate: r) * exp(-t / 0.004) * 0.3
                    return (v + hammer) * Synth.ad(t, attack: 0.002, decay: 0.5)
                }
            }
            let g = Float(1 / sqrt(Double(notes.count)))
            for k in 0..<min(one.count, out.count) { out[k] += one[k] * g }
        }
        let peak: Float
        switch style {
        case .warmPad: peak = 0.24
        case .brightStab: peak = 0.32
        case .chipChord: peak = 0.22
        case .ep, .lofiEP: peak = 0.3
        case .housePiano: peak = 0.34
        }
        Synth.finish(&out, rate: r, peak: peak, fadeOut: 0.02)
        return GameSoundSample(out, rate: r)
    }

    // MARK: Leads / arps

    static func lead(_ midi: Int, style: LeadStyle) -> GameSoundSample {
        let r = toneRate, f = Synth.hz(midi: Double(midi))
        var a = Synth.Osc(f, rate: r), b = Synth.Osc(f * 1.0046, rate: r, phase: 0.33)
        var lp = Synth.OnePole(), lp2 = Synth.OnePole(), n = Synth.Noise(seed: UInt64(midi) &+ 500)
        var x: [Float]
        let nyq = r * 0.45
        switch style {
        case .marimba:
            var p4 = Synth.Osc(f * 4, rate: r), p10 = Synth.Osc(f * 9.8, rate: r)
            x = Synth.render(0.5, rate: r) { t in
                var v = a.sine() * Synth.ad(t, attack: 0.0015, decay: 0.2)
                if f * 4 < nyq { v += p4.sine() * 0.3 * exp(-t / 0.028) }
                if f * 9.8 < nyq { v += p10.sine() * 0.07 * exp(-t / 0.009) }
                return v + n.next() * exp(-t / 0.0015) * 0.15
            }
        case .pluck:
            x = Synth.render(0.6, rate: r) { t in
                let cut = 650 + 3600 * exp(-t / 0.07)
                let v = (a.saw() + b.saw()) * 0.5
                let s = lp2.lowpass(lp.lowpass(v, cutoff: cut, rate: r), cutoff: cut * 1.4, rate: r)
                return s * Synth.adsr(t, attack: 0.002, decay: 0.16, sustain: 0.3, releaseAt: 0.45, release: 0.05)
            }
        case .chipArp:
            x = Synth.render(0.2, rate: r) { t in
                lp.lowpass(a.square(0.125), cutoff: 4200, rate: r) * Synth.adsr(t, attack: 0.001, decay: 0.06, sustain: 0.3, releaseAt: 0.14, release: 0.02)
            }
        case .chipLead:
            x = Synth.render(0.7, rate: r) { t in
                let vib = t > 0.12 ? 1 + 0.012 * sin(Synth.twoPi * 5.5 * (t - 0.12)) : 1
                a.set(f * vib, rate: r)
                return lp.lowpass(a.square(0.5), cutoff: 3200, rate: r) * Synth.adsr(t, attack: 0.003, decay: 0.18, sustain: 0.6, releaseAt: 0.58, release: 0.04)
            }
        case .vibes:
            var p4 = Synth.Osc(f * 4, rate: r)
            x = Synth.render(1.0, rate: r) { t in
                var v = a.sine()
                if f * 4 < nyq { v += p4.sine() * 0.16 * exp(-t / 0.15) }
                let trem = 1 - 0.22 * (0.5 + 0.5 * sin(Synth.twoPi * 5.2 * t))
                return v * trem * Synth.ad(t, attack: 0.002, decay: 0.75)
            }
        case .musicBox:
            var p2 = Synth.Osc(f * 2, rate: r), p5 = Synth.Osc(f * 5.4, rate: r)
            x = Synth.render(0.9, rate: r) { t in
                let wow = 1 + 0.002 * sin(Synth.twoPi * 0.6 * t)
                a.set(f * wow, rate: r)
                var v = a.sine() + p2.sine() * 0.22 * exp(-t / 0.3)
                if f * 5.4 < nyq { v += p5.sine() * 0.08 * exp(-t / 0.05) }
                return lp.lowpass(v, cutoff: 3500, rate: r) * Synth.ad(t, attack: 0.002, decay: 0.55)
            }
        }
        let peak: Float = style == .chipArp || style == .chipLead ? 0.24 : 0.32
        Synth.finish(&x, rate: r, peak: peak, fadeOut: 0.01)
        return GameSoundSample(x, rate: r)
    }
}
