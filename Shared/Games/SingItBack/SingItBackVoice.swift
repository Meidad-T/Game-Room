import Foundation

/// Vocal-tract model shared by the synth (`SingItBackVoice`) and the vowel classifier (`SingItBackAnalyzer`):
/// formant frequencies/bandwidths of an adult male voice; other voices scale them (female ~1.17, child ~1.3).
enum SingItBackFormants {
    typealias Set4 = (f: [Double], bw: [Double])

    /// F1-F4 (Hz) and bandwidths for ee, eh, ah, oh, oo (Peterson & Barney / Hillenbrand averages, rounded).
    static let vowels: [Set4] = [
        ([270, 2290, 3010, 3700], [60, 100, 150, 200]),   // ee
        ([530, 1840, 2480, 3500], [70, 100, 150, 200]),   // eh
        ([730, 1090, 2440, 3400], [90, 110, 160, 200]),   // ah
        ([500, 880, 2450, 3300], [70, 90, 150, 200]),     // oh
        ([300, 870, 2240, 3300], [60, 90, 150, 200]),     // oo
    ]
    /// Measured American English averages (Hillenbrand et al. 1995: men, women, children; F4 estimated) — a
    /// different "population" from the model table, used to check the classifier on voices it wasn't built from.
    static let measured: [String: [Set4]] = [
        "men": [([342, 2322, 3000, 3600], [60, 100, 150, 200]), ([580, 1799, 2605, 3500], [70, 100, 150, 200]),
                ([768, 1333, 2522, 3400], [90, 110, 160, 200]), ([497, 910, 2459, 3300], [70, 90, 150, 200]),
                ([378, 997, 2343, 3300], [60, 90, 150, 200])],
        "women": [([437, 2761, 3372, 4100], [70, 110, 170, 230]), ([731, 2058, 2979, 4000], [80, 110, 170, 230]),
                  ([936, 1551, 2815, 3900], [100, 120, 180, 230]), ([555, 1035, 2828, 3800], [80, 100, 170, 230]),
                  ([459, 1105, 2735, 3800], [70, 100, 170, 230])],
        "children": [([452, 3081, 3702, 4400], [80, 120, 180, 250]), ([749, 2267, 3310, 4300], [90, 120, 180, 250]),
                     ([1002, 1688, 2950, 4200], [110, 130, 190, 250]), ([597, 1137, 2987, 4100], [90, 110, 180, 250]),
                     ([494, 1345, 2988, 4100], [80, 110, 180, 250])],
    ]
    static let nasalM: Set4 = ([250, 1100, 2300, 3300], [60, 200, 250, 300])
    static let nasalN: Set4 = ([250, 1600, 2500, 3300], [60, 200, 250, 300])
    static let liquidL: Set4 = ([360, 1000, 2700, 3400], [70, 120, 200, 250])
    static let liquidR: Set4 = ([380, 1150, 1600, 3200], [70, 120, 150, 250])

    static func vowel(_ v: SingItBackVowel, scale: Double) -> Set4 {
        let s = vowels[v.rawValue]
        return (s.f.map { $0 * scale }, s.bw.map { $0 * (0.6 + 0.4 * scale) })
    }

    /// Cascade resonator magnitude at `freq` (1 at DC).
    @inline(__always) static func gain(_ freq: Double, _ set: Set4) -> Double {
        var g = 1.0
        for i in 0..<set.f.count {
            let f = set.f[i], b = set.bw[i]
            let f2 = f * f
            let d = f2 - freq * freq
            g *= f2 / (d * d + b * b * freq * freq).squareRoot()
        }
        return g
    }
}

/// A cute "robot choir" singing voice: a harmonic glottal source (band-limited, -6 dB/oct) at the note pitch, with
/// vibrato, drift and glides, shaped by formant resonances per vowel, plus consonant onsets (b/d/g/k bursts after a
/// closure, m/n nasal hums, l/r liquids, h breath). Used for the in-game demo and, with `Style` options, as the
/// synthetic singer in the tests (transpose, vibrato, timing jitter, timbre, noise, wrong vowels / pitches).
///
/// Rendering only — not used by any rules, so OS math (`sin`, `pow`) is fine here.
enum SingItBackVoice {
    struct Style {
        var transpose = 0.0          // semitones
        var formantScale = 1.1       // 1.0 man, 1.17 woman, 1.3 child
        var tilt = 1.0               // source roll-off exponent (harmonic k gets 1/k^tilt)
        var vibratoDepth = 0.22      // semitones (peak)
        var vibratoRate = 5.6        // Hz
        var drift = 0.06             // slow random pitch wander, semitones
        var glideMs = 70.0           // portamento into each note
        var jitterMs = 0.0           // random onset shift per note (+/-)
        var tempo = 1.0              // > 1 = faster
        var leadIn = 0.4             // seconds of silence before the first note
        var tail = 0.4               // seconds after the last note
        var breath = 0.015           // aspiration noise inside the voice
        var noise = 0.0              // background white noise, relative to the voice RMS
        var choir = 1                // number of voices (3 = the demo "robot choir")
        var formantJitter = 0.0      // per-vowel random formant detuning (fraction, e.g. 0.08): a "different person"
        var bandwidth = 1.0          // formant bandwidth multiplier (breathier / duller voices > 1)
        var vowelTable: [SingItBackFormants.Set4]? = nil   // own formant table (ee, eh, ah, oh, oo), e.g. measured data
        var gain = 0.5               // output peak
        var seed: UInt64 = 1
        var wobbleDepth = 0.0        // semitones (peak) of a comic wobble on a glide's held end (the Robot Choir demo)
        var wobbleRate = 7.0         // Hz

        static let robot = Style(formantScale: 1.1, vibratoDepth: 0.18, choir: 3, wobbleDepth: 0.9)
        static let man = Style(formantScale: 1.0, tilt: 1.1)
        static let woman = Style(formantScale: 1.17, tilt: 1.0)
        static let child = Style(formantScale: 1.3, tilt: 0.9)
    }

    struct SungNote: Equatable {
        var onset: Double            // seconds: the vowel starts here (the consonant comes just before)
        var duration: Double         // seconds
        var midi: Double
        var consonant: SingItBackConsonant
        var vowel: SingItBackVowel
        var coda: SingItBackConsonant = .none
        var slide = false
        /// A glide's legs (semitones, `SingItBackPhrases.glidePath`): the pitch travels them over the note. Empty = held.
        var legs: [Int] = []
    }

    /// The notes of `phrase` as sung with `style` (key = phrase root + transpose; jitter from `style.seed`).
    static func performance(of phrase: SingItBackPhrase, style: Style = Style()) -> [SungNote] {
        var rng = SeededRandom(raw: style.seed, stream: 0x5150)
        let tick = 15.0 / Double(max(1, phrase.bpm)) / max(0.2, style.tempo)
        var out: [SungNote] = []
        for n in phrase.notes {
            let syl = n.syl
            var on = style.leadIn + Double(n.start) * tick + rng.jitter(style.jitterMs / 1000)
            if let p = out.last { on = max(on, p.onset + 0.12) }
            out.append(SungNote(onset: on, duration: Double(n.length) * tick, midi: Double(phrase.root + n.semi) + style.transpose,
                                consonant: syl.onset, vowel: syl.vowel, coda: syl.coda, slide: n.slide, legs: n.legs))
        }
        return out
    }

    /// The robot choir re-singing a RECORDING from its features (the friend's take, as data that fits in the
    /// message): every sung note follows the 50 ms pitch contour (legato steps, so scoops, wobbles and cracks come
    /// through), with the vowel that was heard and a soft "l" at each note start.
    static func performance(of features: SingItBackFeatures, leadIn: Double = 0.3) -> [SungNote] {
        guard let first = features.notes.first else { return [] }
        let step = SingItBackFeatures.contourStepMs
        var out: [SungNote] = []
        for n in features.notes {
            let vowel = SingItBackVowel(rawValue: n.v) ?? .ah
            let base = Double(n.p > 0 ? n.p : (features.contourBase + 150)) / 10
            var t = n.on
            var prev: Double?
            while t < n.on + n.dur {
                let len = min(step, n.on + n.dur - t)
                let k = (t + len / 2 - features.contourStart) / step
                let level = k >= 0 && k < features.contour.count ? features.contour[k] : 0
                let midi = foldedContour(features.contourPitch(level).map { Double($0) / 10 } ?? prev ?? base, prev: prev, base: base)
                out.append(SungNote(onset: leadIn + Double(t - first.on) / 1000, duration: Double(len) / 1000, midi: midi,
                                    consonant: prev == nil ? .l : .none, vowel: vowel))
                prev = midi
                t += len
            }
        }
        return out
    }

    /// A contour pitch inside a sung note, octave slips folded: against the step before (a jump of > 9 st in 50 ms
    /// is a slip, a glide moves less), or for the first step against the note's own pitch (> 14 st away). Glides
    /// (up to ~12 st away from the note's median pitch) come through.
    static func foldedContour(_ m: Double, prev: Double?, base: Double) -> Double {
        var m = m
        if let prev {
            while m - prev > 9 { m -= 12 }
            while prev - m > 9 { m += 12 }
        } else {
            while m - base > 14 { m -= 12 }
            while base - m > 14 { m += 12 }
        }
        return m
    }

    static func render(phrase: SingItBackPhrase, style: Style = .robot, sampleRate: Double = 24000) -> [Float] {
        render(performance(of: phrase, style: style), style: style, sampleRate: sampleRate)
    }

    /// Renders sung notes to mono PCM in -1...1 (peak = `style.gain`).
    static func render(_ notes: [SungNote], style: Style, sampleRate sr: Double) -> [Float] {
        let end = (notes.map { $0.onset + $0.duration }.max() ?? style.leadIn) + style.tail
        let count = max(1, Int(end * sr))
        var out = [Float](repeating: 0, count: count)
        let voices = max(1, min(5, style.choir))
        var rng = SeededRandom(raw: style.seed, stream: 0x5151)
        for v in 0..<voices {
            var vs = style
            var vn = notes
            if v > 0 {
                let side = v % 2 == 1 ? 1.0 : -1.0
                vs.transpose = 0
                vs.formantScale *= 1 + side * 0.035 * Double((v + 1) / 2)
                vs.seed = style.seed &+ UInt64(v) &* 7919
                let shift = rng.jitter(0.012)
                let detune = side * (0.07 + rng.unit() * 0.05)
                vn = notes.map { var n = $0; n.onset += shift; n.midi += detune; return n }
            }
            renderVoice(vn, style: vs, sampleRate: sr, into: &out, level: v == 0 ? 1 : 0.7)
        }
        // Background noise relative to the voice RMS (over the voiced part).
        if style.noise > 0 {
            var sum = 0.0, n = 0
            for x in out where abs(x) > 1e-4 { sum += Double(x * x); n += 1 }
            let rms = n > 0 ? (sum / Double(n)).squareRoot() : 0.1
            let a = Float(style.noise * rms * 3.0.squareRoot())
            var r = SeededRandom(raw: style.seed, stream: 0x5152)
            for i in 0..<out.count { out[i] += a * Float(r.unit() * 2 - 1) }
        }
        var peak: Float = 1e-9
        for x in out { peak = max(peak, abs(x)) }
        let g = Float(style.gain) / peak
        for i in 0..<out.count { out[i] *= g }
        return out
    }

    // MARK: - One voice

    private struct Control {
        var midi = 60.0
        var amp = 0.0                 // voiced amplitude
        var set: SingItBackFormants.Set4 = SingItBackFormants.vowels[2]
        var noiseAmp = 0.0            // consonant noise
        var noiseFreq = 1000.0
        var noiseQ = 1.0
    }

    /// The voice's own version of a vowel: formants detuned per vowel by up to `formantJitter`, bandwidths scaled.
    private static func personal(_ set: SingItBackFormants.Set4, style: Style, key: Int) -> SingItBackFormants.Set4 {
        guard style.formantJitter != 0 || style.bandwidth != 1 else { return set }
        var rng = SeededRandom(raw: style.seed, stream: 0x5160 + UInt64(key))
        return (set.f.map { $0 * (1 + rng.jitter(style.formantJitter)) }, set.bw.map { $0 * style.bandwidth })
    }

    private static func consonantLength(_ c: SingItBackConsonant) -> Double {
        switch c {
        case .none: return 0
        case .b, .d, .g, .p: return 0.065
        case .k: return 0.085
        case .m, .n: return 0.075
        case .l: return 0.06
        case .r: return 0.065
        case .h: return 0.075
        }
    }

    @inline(__always) private static func smooth(_ x: Double) -> Double {
        let t = x < 0 ? 0 : (x > 1 ? 1 : x)
        return t * t * (3 - 2 * t)
    }

    private static func mix(_ a: SingItBackFormants.Set4, _ b: SingItBackFormants.Set4, _ t: Double) -> SingItBackFormants.Set4 {
        (zip(a.f, b.f).map { $0 + ($1 - $0) * t }, zip(a.bw, b.bw).map { $0 + ($1 - $0) * t })
    }

    /// Control values (pitch, loudness, formants, consonant noise) at time t.
    private static func control(_ notes: [SungNote], _ i: Int, _ t: Double, style: Style, starts: [Double]) -> Control {
        var c = Control()
        let n = notes[i]
        let scale = style.formantScale
        let vowelSet = personal(style.vowelTable.map { $0[n.vowel.rawValue] } ?? SingItBackFormants.vowel(n.vowel, scale: scale),
                                style: style, key: n.vowel.rawValue)
        let prevMidi = i > 0 ? notes[i - 1].midi : n.midi - (n.slide ? 5 : 0)
        let cStart = starts[i]
        let nextStart = i + 1 < notes.count ? starts[i + 1] : Double.infinity
        let end = n.onset + n.duration
        let legato = nextStart <= end + 0.03
        var voiceEnd = legato ? nextStart : end
        if n.coda == .p { voiceEnd = min(voiceEnd, end) - 0.04 }

        // Pitch.
        var midi: Double
        if n.slide {
            midi = t < n.onset ? prevMidi : prevMidi + (n.midi - prevMidi) * smooth((t - n.onset) / max(0.05, 0.4 * n.duration))
        } else {
            let g = style.glideMs / 1000
            midi = prevMidi + (n.midi - prevMidi) * smooth((t - (n.onset - 0.6 * g)) / g)
        }
        if !n.legs.isEmpty {
            let u = (t - n.onset) / max(0.05, n.duration)
            midi += SingItBackPhrases.glideSemis(n.legs, at: u, ease: 0.3)
            if style.wobbleDepth > 0, u > 0.8 {
                midi += style.wobbleDepth * min(1, (u - 0.8) / 0.12) * sin(2 * .pi * style.wobbleRate * (t - n.onset - 0.8 * n.duration))
            }
        }
        let vib = style.vibratoDepth * smooth((t - n.onset - 0.15) / 0.3) * sin(2 * .pi * style.vibratoRate * t + Double(style.seed % 7))
        let wander = style.drift * (0.6 * sin(2 * .pi * 0.7 * t + Double(style.seed % 5)) + 0.4 * sin(2 * .pi * 1.9 * t + 1.3))
        c.midi = midi + vib + wander

        let consonantSet: SingItBackFormants.Set4? = {
            let s: SingItBackFormants.Set4
            switch n.consonant {
            case .m: s = SingItBackFormants.nasalM
            case .n: s = SingItBackFormants.nasalN
            case .l: s = SingItBackFormants.liquidL
            case .r: s = SingItBackFormants.liquidR
            default: return nil
            }
            return (s.f.map { $0 * scale }, s.bw)
        }()
        let locusF2: Double? = {
            switch n.consonant {
            case .b, .p: return 800
            case .d: return 1800
            case .g, .k: return 2100
            default: return nil
            }
        }()

        if t < n.onset {
            // Consonant phase.
            let u = (t - cStart) / max(1e-3, n.onset - cStart)
            switch n.consonant {
            case .b, .d, .g, .p, .k:
                c.amp = n.consonant == .b || n.consonant == .d || n.consonant == .g ? 0.03 : 0
                let burst = n.consonant == .k ? 0.045 : 0.014
                if t > n.onset - burst {
                    c.noiseAmp = n.consonant == .k ? 0.16 : 0.3
                    c.noiseFreq = n.consonant == .b || n.consonant == .p ? 900 : (n.consonant == .d ? 3800 : 2000)
                    c.noiseQ = n.consonant == .b || n.consonant == .p ? 0.7 : 1.5
                }
                c.set = vowelSet
            case .m, .n, .l, .r:
                c.amp = (n.consonant == .m || n.consonant == .n ? 0.3 : 0.45) * (i > 0 && cStart <= notes[i - 1].onset + notes[i - 1].duration + 0.03 ? 1 : smooth(u * 3))
                c.set = consonantSet ?? vowelSet
            case .h:
                c.amp = 0
                c.noiseAmp = 0.12 * smooth(u * 3)
                c.noiseFreq = vowelSet.f[1]
                c.noiseQ = 1.2
                c.set = vowelSet
            case .none:
                c.set = vowelSet
            }
            return c
        }
        // Vowel phase.
        if t >= voiceEnd { c.amp = 0; c.set = vowelSet; return c }
        let since = t - n.onset
        let startAmp: Double
        switch n.consonant {
        case .m, .n: startAmp = 0.3
        case .l, .r: startAmp = 0.45
        case .none where i > 0 && notes[i - 1].onset + notes[i - 1].duration >= n.onset - 0.03: startAmp = 1   // legato step
        default: startAmp = 0.15
        }
        c.amp = startAmp + (1 - startAmp) * smooth(since / 0.03)
        if !legato { c.amp *= smooth((voiceEnd - t) / 0.06) }
        if n.coda == .p { c.amp *= smooth((voiceEnd - t) / 0.02) }
        // Formant transition from the consonant into the vowel.
        let tr = smooth(since / 0.045)
        if let cs = consonantSet {
            c.set = mix(cs, vowelSet, 0.3 + 0.7 * tr)
        } else if let l2 = locusF2 {
            var start = vowelSet
            start.f[0] = 250 * scale
            start.f[1] = vowelSet.f[1] + (l2 * scale - vowelSet.f[1]) * 0.6
            c.set = mix(start, vowelSet, tr)
        } else {
            c.set = vowelSet
        }
        return c
    }

    private struct Biquad {
        var b0 = 0.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
        var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
        mutating func setBandPass(_ f: Double, q: Double, sr: Double) {
            let w = 2 * Double.pi * min(f, 0.45 * sr) / sr
            let alpha = sin(w) / (2 * q)
            let a0 = 1 + alpha
            b0 = alpha / a0; b1 = 0; b2 = -alpha / a0
            a1 = -2 * cos(w) / a0; a2 = (1 - alpha) / a0
        }
        @inline(__always) mutating func run(_ x: Double) -> Double {
            let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
            x2 = x1; x1 = x; y2 = y1; y1 = y
            return y
        }
    }

    private static func renderVoice(_ notes: [SungNote], style: Style, sampleRate sr: Double, into out: inout [Float], level: Double) {
        guard !notes.isEmpty else { return }
        // Consonant start of each note (never before the previous vowel has had 80 ms).
        var starts: [Double] = []
        for (i, n) in notes.enumerated() {
            var s = n.onset - consonantLength(n.consonant)
            if i > 0 { s = max(s, min(n.onset, notes[i - 1].onset + 0.08)) }
            starts.append(s)
        }
        let block = 32
        let maxH = 64
        var gains = [Double](repeating: 0, count: maxH)
        var prevGains = [Double](repeating: 0, count: maxH)
        var phase = 0.0
        var noiseState: UInt64 = style.seed &* 0x9E37_79B9_7F4A_7C15 | 1
        var burst = Biquad(), breath = Biquad()
        breath.setBandPass(2600, q: 0.6, sr: sr)
        var lastNoiseFreq = -1.0
        var ni = 0
        var prevAmp = 0.0
        var prevHz = 440 * pow(2, (notes[0].midi - 69) / 12)
        let total = out.count
        var s0 = 0
        out.withUnsafeMutableBufferPointer { outp in
            while s0 < total {
                let t = Double(s0 + block / 2) / sr
                while ni + 1 < notes.count && t >= starts[ni + 1] { ni += 1 }
                let c: Control
                if t < starts[0] {
                    var z = Control(); z.midi = notes[0].midi; z.amp = 0; c = z
                } else {
                    c = control(notes, ni, t, style: style, starts: starts)
                }
                let hz = 440 * pow(2, (c.midi - 69) / 12)
                let nh = max(1, min(maxH, Int(min(5200, 0.45 * sr) / hz)))
                var norm = 0.0
                for k in 0..<maxH {
                    if k < nh {
                        let f = Double(k + 1) * hz
                        let g = SingItBackFormants.gain(f, c.set) / pow(Double(k + 1), style.tilt)
                        gains[k] = g; norm += g * g
                    } else { gains[k] = 0 }
                }
                let inv = norm > 0 ? 1 / norm.squareRoot() : 0
                for k in 0..<nh { gains[k] *= inv }
                if c.noiseAmp > 0, c.noiseFreq != lastNoiseFreq {
                    burst.setBandPass(c.noiseFreq, q: c.noiseQ, sr: sr); lastNoiseFreq = c.noiseFreq
                }
                let end = min(total, s0 + block)
                let len = Double(end - s0)
                gains.withUnsafeBufferPointer { g in
                    prevGains.withUnsafeBufferPointer { pg in
                        for s in s0..<end {
                            let u = Double(s - s0) / len
                            let f0 = prevHz + (hz - prevHz) * u
                            phase += 2 * Double.pi * f0 / sr
                            if phase > 2 * Double.pi { phase -= 2 * Double.pi }
                            let amp = prevAmp + (c.amp - prevAmp) * u
                            var v = 0.0
                            if amp > 1e-5 || prevAmp > 1e-5 {
                                let s1 = sin(phase), c2 = 2 * cos(phase)
                                var sp = 0.0, sc = s1
                                var acc = 0.0
                                for k in 0..<nh {
                                    acc += (pg[k] + (g[k] - pg[k]) * u) * sc
                                    let sn = c2 * sc - sp
                                    sp = sc; sc = sn
                                }
                                v = amp * acc
                            }
                            // White noise (xorshift) for bursts and breath.
                            noiseState ^= noiseState << 13; noiseState ^= noiseState >> 7; noiseState ^= noiseState << 17
                            let wn = Double(Int64(bitPattern: noiseState) >> 11) / Double(1 << 52)
                            let bn = burst.run(wn)
                            let br = breath.run(wn)
                            v += c.noiseAmp * bn * 2.5 + style.breath * amp * br * 3
                            outp[s] += Float(v * level)
                        }
                    }
                }
                prevAmp = c.amp
                prevHz = hz
                swap(&gains, &prevGains)
                s0 = end
            }
        }
    }
}
