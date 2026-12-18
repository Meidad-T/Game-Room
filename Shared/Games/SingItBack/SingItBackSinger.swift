import Accelerate
import Foundation

/// Sing It Back — the demo SINGER: real words, sung in tune, in a silly voice.
///
/// Every syllable ("beep", "la", "boop", ...) is a short SPOKEN sample from Apple's built-in speech voice
/// (`SingItBackSpeech`). `unit(from:)` measures it once: pitch (the engine's own YIN tracker), pitch marks (one per
/// glottal pulse), where the vowel starts, its steadiest stretch (the "nucleus", picked with the vowel classifier so the
/// stretched vowel is the intended one) and the tail (the "p" of "beep", the glide of "hey" / "bo").
/// `render` then SINGS the notes with TD-PSOLA (pitch-synchronous overlap-add): one two-period grain per output pitch
/// period, so the pitch is exactly the note's (flat, the speech intonation removed) while the formants (the vowel, the
/// voice) stay; the consonant onset plays at its own speed (crisp), the nucleus stretches to the note length
/// (ping-pong through the steady stretch), the tail closes the note. On top: vibrato on long notes, portamento on
/// slides, scoops, a formant shift per voice (grains resampled: higher = chipmunk, lower = big bear) that also follows
/// the pitch a little (low notes deeper, high notes squeakier), doubles and a touch of reverb.
///
/// Rendering only (the demo, the friend's hum): never used by the rules, so OS math and Accelerate are fine here.
enum SingItBackSinger {
    /// Working / output sample rate (the speech voices' native rate; other rates are resampled to it).
    static let rate = 22050.0
    /// Seconds of silence before note 1's vowel (the demo playhead uses it). Same as the robot choir's.
    static let leadIn = 0.4
    /// Lead-in of a re-sung take (the friend's hum).
    static let humLeadIn = 0.3

    // MARK: - Voices (presets)

    enum Preset: Int, CaseIterable {
        case chipmunk = 0, opera, bear, robot

        /// Shown on screen while it sings.
        var title: String { ["Chipmunk", "Opera Diva", "Big Bear", "Robot Choir"][rawValue] }
        /// Short id (Lab flag `-singItBackVoice <id>`, file names).
        var id: String { ["chipmunk", "opera", "bear", "robot"][rawValue] }
        var blurb: String { ["tiny, squeaky, very excited", "huge vibrato, dramatic slides", "deep, scoopy, a bit silly",
                             "beep boop harmony"][rawValue] }
        /// The robot is the formant synth (`SingItBackVoice`); the others sing with the speech samples.
        var usesSpeech: Bool { self != .robot }
    }

    struct Style {
        var transpose = 0.0          // semitones (clamped so the phrase stays in `minMidi...maxMidi`)
        var minMidi = 45.0
        var maxMidi = 83.0
        var formant = 1.0            // formant scale (1 = the speech voice's own; > 1 smaller / squeakier)
        var formantPerSemi = 0.1     // the formants follow the pitch by this much (low notes deeper, high squeakier)
        var formantMin = 0.72, formantMax = 1.45
        var vibratoDepth = 0.3       // semitones (peak), on notes >= `vibratoMinNote`
        var vibratoRate = 5.5        // Hz
        var vibratoDelay = 0.16      // s after the vowel starts
        var vibratoMinNote = 0.3     // s
        var scoop = 0.0              // semitones under the note each (non-slide) note starts, rising into it
        var scoopTime = 0.12         // s
        var slideTime = 0.16         // s of portamento into a slide note
        var slideAll = 0.0           // also slide into every jump of at least this many semitones (0 = only slides)
        var fall = 0.0               // semitones the LAST note bends at its end (+ falls, - flips up)
        var reverb = 0.0             // wet level
        var doubles = 0              // extra voices (0...2), slightly detuned and late
        var nucleusSpeed = 0.4       // how fast the stretched vowel moves through its nucleus (1 = real time)
        // The GLIDE (the long slide that ends every phrase): eased legs, the formants following the pitch harder
        // (squeakier at the top, a growl at the bottom), a big comic wobble ("wah-wah-wah") on the held end.
        var glideEase = 0.5          // 0 = linear legs, 1 = smoothstep
        var glideFormant = 1.8       // x formantPerSemi inside a glide
        var glideOvershoot = 0.0     // semitones past the end (then back) as the slide arrives
        var wobbleDepth = 1.0        // semitones (peak) on the glide's held end
        var wobbleRate = 6.5         // Hz
        var wobbleLevel = 0.3        // loudness tremolo with the wobble (0...1)
        var gain = 0.7               // output peak
        var tail = 0.5               // s after the last note
    }

    static func style(_ p: Preset) -> Style {
        var s = Style()
        switch p {
        case .chipmunk:
            s.transpose = 8; s.maxMidi = 79; s.formant = 1.15; s.formantPerSemi = 0.06
            s.vibratoDepth = 0.28; s.vibratoRate = 7.2; s.vibratoDelay = 0.1
            s.scoop = 0; s.slideTime = 0.1; s.fall = -2; s.doubles = 1; s.reverb = 0.05
            s.glideEase = 0.35; s.glideOvershoot = 1.2; s.wobbleDepth = 0.8; s.wobbleRate = 9; s.wobbleLevel = 0.35
        case .opera:
            s.transpose = 0; s.formant = 1.0; s.formantPerSemi = 0.08
            s.vibratoDepth = 0.6; s.vibratoRate = 5.3; s.vibratoDelay = 0.09; s.vibratoMinNote = 0.25
            s.slideTime = 0.24; s.slideAll = 5; s.fall = 0; s.reverb = 0.22
            s.glideEase = 0.7; s.glideOvershoot = 0.6; s.wobbleDepth = 1.5; s.wobbleRate = 5.2; s.wobbleLevel = 0.2
        case .bear:
            s.transpose = -10; s.formant = 0.84; s.formantPerSemi = 0.12
            s.vibratoDepth = 0.35; s.vibratoRate = 4.4; s.vibratoDelay = 0.2
            s.scoop = 3.5; s.scoopTime = 0.14; s.slideTime = 0.2; s.fall = 3; s.reverb = 0.06
            s.glideEase = 0.5; s.glideFormant = 2.4; s.wobbleDepth = 1.2; s.wobbleRate = 4.2; s.wobbleLevel = 0.4
        case .robot:
            break
        }
        return s
    }

    /// The voice of round `round` in match `seed` (both phones hear the same one; three different voices per match,
    /// the robot only now and then, never first).
    static func preset(seed: MatchSeed, round: Int) -> Preset {
        var rng = SeededRandom(seed: seed, stream: 0x51_4900)
        var order: [Preset] = [.chipmunk, .opera, .bear]
        rng.shuffle(&order)
        if rng.chance(0.3) { order[2] = .robot }
        return order[max(0, min(2, round))]
    }

    // MARK: - Notes to sing

    struct Note: Equatable {
        var onset: Double            // s: the vowel starts here (its consonant comes just before)
        var duration: Double         // s
        var midi: Double
        var syllable: Int            // `SingItBackSyllable.all` index
        var slide = false
        /// Optional pitch curve (MIDI every `curveStep` s from the onset): a re-sung take's contour.
        var curve: [Double] = []
        /// A glide's legs (semitones, `SingItBackPhrases.glidePath`): the voice slides them, then wobbles.
        var legs: [Int] = []
    }

    static let curveStep = 0.05

    /// The phrase as the demo sings it (vowel onsets `leadIn` + the phrase's times; key = root + the voice's transpose).
    static func notes(of phrase: SingItBackPhrase, style: Style) -> [Note] {
        let tick = 15.0 / Double(max(1, phrase.bpm))
        let t = transpose(style, low: Double(phrase.lowestTenths) / 10, high: Double(phrase.highestTenths) / 10 + style.glideOvershoot)
        return phrase.notes.map { n in
            Note(onset: leadIn + Double(n.start) * tick, duration: Double(n.length) * tick,
                 midi: Double(phrase.root + n.semi) + t, syllable: n.syllable, slide: n.slide, legs: n.legs)
        }
    }

    /// The voice's transposition for a tune spanning `low...high` (whole semitones, kept inside the voice's range).
    static func transpose(_ style: Style, low: Double, high: Double) -> Double {
        var t = style.transpose
        if high + t > style.maxMidi { t = (style.maxMidi - high).rounded(.down) }
        if low + t < style.minMidi { t = (style.minMidi - low).rounded(.up) }
        if high + t > style.maxMidi + 0.5 { t = 0 }
        return t
    }

    /// A RECORDING re-sung from its features (the friend's take): every sung note follows its 50 ms pitch contour, with
    /// a syllable that has the vowel that was HEARD — the phrase note's own syllable when that vowel was right, else one
    /// with the same consonant if there is one ("beep" sung as "oh" -> "bo"). `score` maps sung notes to phrase notes.
    static func notes(of features: SingItBackFeatures, phrase: SingItBackPhrase, score: SingItBackScore.Result?,
                      style: Style) -> [Note] {
        guard let first = features.notes.first else { return [] }
        var target: [Int: Int] = [:]
        if let score { for (j, r) in score.notes.enumerated() where r.sung >= 0 { target[r.sung] = j } }
        let pitched = features.notes.filter { $0.p > 0 }.map { Double($0.p) / 10 }
        let t = transpose(style, low: pitched.min() ?? 60, high: pitched.max() ?? 60)
        // Their glide, if the analyzer heard it in pieces: one long sung note (no "la" re-sung at every piece).
        var pieces = Set<Int>()
        var glideEnd: [Int: Int] = [:]
        if let score, let g = phrase.glideIndex, g < score.notes.count, score.notes[g].sung >= 0 {
            let j = score.notes[g].sung
            let limit = phrase.onsetMs(g) + phrase.lengthMs(g) + score.offset + 300
            var k = j + 1
            while k < features.notes.count, target[k] == nil, features.notes[k].on <= limit {
                pieces.insert(k)
                glideEnd[j] = features.notes[k].on + features.notes[k].dur
                k += 1
            }
        }
        var out: [Note] = []
        for (i, var n) in features.notes.enumerated() where n.p > 0 && !pieces.contains(i) {
            if let end = glideEnd[i], end > n.on + n.dur { n.dur = end - n.on }
            let base = Double(n.p) / 10
            let phraseSyl = target[i].flatMap { $0 < phrase.notes.count ? phrase.notes[$0].syllable : nil }
            let heard = SingItBackVowel(rawValue: n.v)
            let syl = syllable(vowel: heard ?? phraseSyl.map { SingItBackSyllable.at($0).vowel } ?? .ah, like: phraseSyl)
            var curve: [Double] = []
            var ms = n.on
            var prev: Double?
            while ms < n.on + n.dur {
                let k = (ms + SingItBackFeatures.contourStepMs / 2 - features.contourStart) / SingItBackFeatures.contourStepMs
                let level = k >= 0 && k < features.contour.count ? features.contour[k] : 0
                // Octave slips folded by continuity (a glide sung back comes through whole).
                let m = SingItBackVoice.foldedContour(features.contourPitch(level).map { Double($0) / 10 } ?? prev ?? base,
                                                      prev: prev, base: base)
                prev = m
                curve.append(m + t)
                ms += SingItBackFeatures.contourStepMs
            }
            out.append(Note(onset: humLeadIn + Double(n.on - first.on) / 1000, duration: Double(n.dur) / 1000,
                            midi: base + t, syllable: syl, curve: curve))
        }
        return out
    }

    /// A syllable with `vowel`: `like` itself when it has that vowel, else one with the same consonant, else the first.
    static func syllable(vowel: SingItBackVowel, like: Int?) -> Int {
        let all = SingItBackSyllable.all
        if let like, like >= 0, like < all.count, all[like].vowel == vowel { return like }
        let onset = like.map { SingItBackSyllable.at($0).onset }
        if let onset, let i = all.firstIndex(where: { $0.vowel == vowel && $0.onset == onset }) { return i }
        return all.firstIndex { $0.vowel == vowel } ?? 0
    }

    // MARK: - Analysis of one spoken syllable

    /// A measured syllable sample, ready to sing.
    struct Unit {
        let x: [Float]               // PCM at `rate`
        let marks: [Int]             // pitch marks (sample index), voiced parts only
        let periods: [Double]        // local pitch period (samples) per mark
        let markLevel: [Float]       // RMS over the 3 periods around each mark (the stretched vowel is held level)
        let runs: [(a: Int, b: Int)] // voiced stretches (samples)
        let start: Int               // first sample of the consonant
        let vowelOn: Int             // the vowel reaches peak - 6 dB (aligned to the note onset)
        let nucA: Int, nucB: Int     // the steady stretch of the vowel (stretched to the note length)
        let tailA: Int, end: Int     // tail (offglide / coda) played after the nucleus; tailA == end = none
        let level: Float             // RMS of the nucleus
        let f0: Double               // median pitch of the nucleus (Hz)
    }

    /// Syllables with a glide after the vowel ("hey" eh -> ee, "bo" oh -> oo): a short tail after the nucleus.
    static let diphthongs: Set<String> = ["hey", "bo", "ro", "no"]

    /// Measures a spoken syllable (`samples` mono at `sampleRate`). nil when there is no usable voiced vowel.
    static func unit(from samples: [Float], sampleRate: Double, syllable: SingItBackSyllable, focus: Double = 1.0) -> Unit? {
        guard samples.count > Int(sampleRate * 0.12) else { return nil }
        var x = sampleRate == rate ? samples : resample(samples, from: sampleRate, to: rate)
        var peakAmp: Float = 0
        vDSP_maxmgv(x, 1, &peakAmp, vDSP_Length(x.count))
        guard peakAmp > 1e-3, peakAmp.isFinite else { return nil }
        let p16 = SingItBackAnalyzer.prepare(x, sampleRate: rate)
        let frames = SingItBackAnalyzer.track(p16)
        guard frames.count > 8 else { return nil }
        func center(_ f: Int) -> Int { Int((Double(SingItBackAnalyzer.frameMs(f)) / 1000 * rate).rounded()) }

        // Voiced runs (frames), short gaps bridged; the main run = the longest.
        var fruns: [(a: Int, b: Int)] = []
        var f = 0
        while f < frames.count {
            guard frames[f].midi > 0 else { f += 1; continue }
            var g = f
            while g + 1 < frames.count && frames[g + 1].midi > 0 { g += 1 }
            if let last = fruns.last, f - last.b <= 3 { fruns[fruns.count - 1].b = g } else { fruns.append((f, g)) }
            f = g + 1
        }
        guard let main = fruns.max(by: { ($0.b - $0.a) < ($1.b - $1.a) }), main.b - main.a >= 7 else { return nil }
        var peakDB: Float = -120
        for k in main.a...main.b { peakDB = max(peakDB, frames[k].db) }
        let onF = (main.a...main.b).first { frames[$0].db >= peakDB - 6 } ?? main.a
        let startF = (0...onF).first { frames[$0].db >= peakDB - 35 } ?? main.a
        let start = max(0, startF * 10 * Int(rate) / 1000)

        // Nucleus: the 70 ms window (in the first ~60 % of the vowel) the classifier hears most clearly as the vowel.
        let w = 12
        let lastStart = max(onF, min(main.b - w + 1, onF + max(2, (main.b - onF) * 6 / 10)))
        var bestF = min(onF + 2, max(onF, main.b - w + 1)), bestScore = -Double.infinity
        if let setup = vDSP_create_fftsetup(10, FFTRadix(kFFTRadix2)) {
            defer { vDSP_destroy_fftsetup(setup) }
            let target = syllable.vowel.rawValue
            for s in stride(from: onF + 1, through: lastStart, by: 1) where s + w - 1 <= main.b {
                var lo: Float = 0, mins = 200.0, maxs = 0.0
                lo = (s..<(s + w)).map { frames[$0].db }.min() ?? -120
                for k in s..<(s + w) where frames[k].midi > 0 { mins = min(mins, frames[k].midi); maxs = max(maxs, frames[k].midi) }
                guard lo >= peakDB - 10, maxs - mins < 2 else { continue }
                let note = SingItBackAnalyzer.Note(a: s, b: s + w - 1, onsetFrame: s)
                guard let (env, f0, _) = SingItBackAnalyzer.observedEnvelope(note, frames: frames, signal: p16, setup: setup) else { continue }
                var best = -Double.infinity
                for warp in SingItBackAnalyzer.warps where warp >= 0.98 {
                    let d = SingItBackVowel.allCases.map { v in
                        (0..<2).map { SingItBackAnalyzer.distance(env, SingItBackAnalyzer.prototype(v, warp: warp, f0: f0, variant: $0), f0: f0) }.min()!
                    }
                    let other = d.enumerated().filter { $0.offset != target }.map(\.element).min() ?? 0
                    best = max(best, (other - d[target]) / max(1e-6, other))
                }
                // Prefer loud, steady and early windows a little.
                let score = best - Double(s - onF) * 0.004 - (maxs - mins) * 0.05 - Double(peakDB - lo) * 0.005
                if score > bestScore { bestScore = score; bestF = s }
            }
        }
        let nucA = center(bestF + 3), nucB = max(nucA + Int(rate * 0.03), center(min(main.b, bestF + 10)))
        if focus > 0 { x = vowelFocus(x, frames: frames, p16: p16, window: (bestF, min(main.b, bestF + w - 1)), vowel: syllable.vowel,
                                      from: center(onF), to: nucA, strength: focus) }

        // Pitch marks over every voiced run.
        let hz = frames.map { $0.midi > 0 ? 440 * pow(2, ($0.midi - 69) / 12) : 0 }
        func f0At(_ i: Int) -> Double {
            let fi = max(0, min(frames.count - 1, Int(((Double(i) / rate * 1000) - 16) / 10 + 0.5)))
            if hz[fi] > 0 { return hz[fi] }
            for d in 1..<6 {
                if fi - d >= 0, hz[fi - d] > 0 { return hz[fi - d] }
                if fi + d < hz.count, hz[fi + d] > 0 { return hz[fi + d] }
            }
            return 0
        }
        let y = lowpass(x, cutoff: 900)
        var marks: [Int] = [], periods: [Double] = []
        var runs: [(a: Int, b: Int)] = []
        // Polarity: the stronger peaks.
        var pos: Float = 0, neg: Float = 0
        for r in fruns { for i in max(0, center(r.a))..<min(y.count, center(r.b)) { pos = max(pos, y[i]); neg = max(neg, -y[i]) } }
        let sign: Float = pos >= neg ? 1 : -1
        for r in fruns {
            let a = max(0, center(r.a) - Int(rate * 0.005)), b = min(x.count - 1, center(r.b) + Int(rate * 0.005))
            guard b > a, f0At(a + (b - a) / 2) > 0 else { continue }
            let first = marks.count
            var t0 = Double(rate) / max(60, f0At(a))
            var m = a
            var best: Float = -.infinity
            for i in a..<min(b, a + Int(t0)) where sign * y[i] > best { best = sign * y[i]; m = i }
            while m < b {
                let f0 = f0At(m)
                if f0 > 0 { t0 = rate / f0 }
                marks.append(m); periods.append(t0)
                let lo = m + Int(t0 * 0.8), hi = min(y.count - 1, m + Int(t0 * 1.2))
                guard lo < hi, lo < b else { break }
                var nm = lo
                best = -.infinity
                for i in lo...hi where sign * y[i] > best { best = sign * y[i]; nm = i }
                m = nm
            }
            if marks.count > first { runs.append((marks[first] - Int(periods[first] / 2), marks[marks.count - 1] + Int(periods[marks.count - 1] / 2))) }
        }
        guard marks.count >= 8 else { return nil }

        // Tail: the coda ("beep" -> the p closure + burst), a diphthong's glide, or none.
        let voicedEnd = center(main.b)
        var tailA = nucB, end = nucB
        if syllable.coda != .none {
            tailA = max(nucB, voicedEnd - Int(rate * 0.04))
            var lastLoud = main.b
            for k in main.b..<frames.count where frames[k].db >= peakDB - 40 { lastLoud = k }
            end = min(x.count, max(tailA + Int(rate * 0.06), center(lastLoud) + Int(rate * 0.02)))
        } else if diphthongs.contains(syllable.text) {
            end = min(voicedEnd, nucB + Int(rate * 0.09))
        }

        var level: Float = 0
        vDSP_rmsqv(Array(x[nucA..<max(nucA + 1, nucB)]), 1, &level, vDSP_Length(max(1, nucB - nucA)))
        let nucF0s = (bestF + 3...min(main.b, bestF + 10)).map { hz[$0] }.filter { $0 > 0 }.sorted()
        let f0 = nucF0s.isEmpty ? 200 : nucF0s[nucF0s.count / 2]
        let markLevel: [Float] = marks.indices.map { k in
            let a = max(0, marks[k] - Int(periods[k] * 1.5)), b = min(x.count, marks[k] + Int(periods[k] * 1.5))
            guard b > a else { return level }
            var r: Float = 0
            x.withUnsafeBufferPointer { vDSP_rmsqv($0.baseAddress! + a, 1, &r, vDSP_Length(b - a)) }
            return max(r, 1e-5)
        }
        return Unit(x: x, marks: marks, periods: periods, markLevel: markLevel, runs: runs, start: min(start, center(onF)), vowelOn: center(onF),
                    nucA: nucA, nucB: nucB, tailA: tailA, end: max(tailA, end), level: max(level, 1e-4), f0: f0)
    }

    /// The voice size the vowel focus aims at (the classifier's formant scale for an adult woman, ~1.15) +- one step.
    static let focusWarps = SingItBackAnalyzer.warps.filter { $0 > 1.05 && $0 < 1.26 }

    /// VOWEL FOCUS: an EQ that pulls the vowel's spectrum toward the textbook pattern of `vowel` (the classifier's own
    /// prototype at the voice's size): a speech voice's "ah" in "mah" is often half "eh", its "oo" after a d fronted
    /// toward "ee"; sung long, the clear vowel matters. The correction (+-10 dB, smooth, after removing level and
    /// tilt) is a linear-phase FIR (zero delay), faded in from the vowel onset to the nucleus (the consonant stays as
    /// spoken).
    static func vowelFocus(_ x: [Float], frames: [SingItBackAnalyzer.Frame], p16: [Float], window: (Int, Int),
                           vowel: SingItBackVowel, from: Int, to: Int, strength: Double) -> [Float] {
        guard let setup = vDSP_create_fftsetup(10, FFTRadix(kFFTRadix2)) else { return x }
        defer { vDSP_destroy_fftsetup(setup) }
        let note = SingItBackAnalyzer.Note(a: window.0, b: window.1, onsetFrame: window.0)
        guard let (env, f0, _) = SingItBackAnalyzer.observedEnvelope(note, frames: frames, signal: p16, setup: setup) else { return x }
        var best: [Double] = [], bestD = Double.infinity
        for w in focusWarps {
            for variant in 0..<2 {
                let p = SingItBackAnalyzer.prototype(vowel, warp: w, f0: f0, variant: variant)
                let d = SingItBackAnalyzer.distance(env, p, f0: f0)
                if d < bestD { bestD = d; best = p }
            }
        }
        guard !best.isEmpty else { return x }
        let obs = SingItBackAnalyzer.floored(env), proto = SingItBackAnalyzer.floored(best)
        let gx = SingItBackAnalyzer.gridX, n = gx.count
        var r = (0..<n).map { proto[$0] - obs[$0] }
        // Remove level + tilt (a least-squares line over log frequency), as the classifier does.
        let mx = gx.reduce(0, +) / Double(n), mr = r.reduce(0, +) / Double(n)
        var sxx = 0.0, sxr = 0.0
        for m in 0..<n { sxx += (gx[m] - mx) * (gx[m] - mx); sxr += (gx[m] - mx) * (r[m] - mr) }
        let b = sxr / max(1e-9, sxx)
        r = (0..<n).map { max(-10, min(10, (r[$0] - mr - b * (gx[$0] - mx)) * strength)) }
        // Smooth a little (3-point) so the EQ has no sharp edges.
        r = (0..<n).map { m in (r[max(0, m - 1)] + 2 * r[m] + r[min(n - 1, m + 1)]) / 4 }
        // Linear-phase FIR by frequency sampling (255 taps), gain interpolated over log frequency, 0 dB far outside.
        let taps = 255, half = taps / 2, bins = 256
        var mag = [Double](repeating: 1, count: bins + 1)
        for k in 0...bins {
            let f = Double(k) * rate / Double(2 * bins)
            var db: Double
            if f <= SingItBackAnalyzer.grid[0] {
                db = r[0] * smooth((f - 60) / (SingItBackAnalyzer.grid[0] - 60))
            } else if f >= SingItBackAnalyzer.grid[n - 1] {
                db = r[n - 1] * (1 - smooth((f - SingItBackAnalyzer.grid[n - 1]) / 1500))
            } else {
                let lx = log2(f / 1000)
                var m = 0
                while m + 1 < n - 1 && gx[m + 1] < lx { m += 1 }
                let t = (lx - gx[m]) / (gx[m + 1] - gx[m])
                db = r[m] * (1 - t) + r[m + 1] * t
            }
            mag[k] = pow(10, db / 20)
        }
        var h = [Float](repeating: 0, count: taps)
        for i in 0..<taps {
            let t = Double(i - half)
            var acc = mag[0]
            for k in 1..<bins { acc += 2 * mag[k] * cos(.pi * Double(k) * t / Double(bins)) }
            acc += mag[bins] * cos(.pi * t)
            let win = 0.5 + 0.5 * cos(.pi * t / Double(half + 1))
            h[i] = Float(acc / Double(2 * bins) * win)
        }
        var padded = [Float](repeating: 0, count: x.count + taps - 1)
        for i in 0..<x.count { padded[i + half] = x[i] }
        var y = [Float](repeating: 0, count: x.count)
        vDSP_conv(padded, 1, h, 1, &y, 1, vDSP_Length(x.count), vDSP_Length(taps))
        // Fade the focus in from the vowel onset to the nucleus.
        var out = x
        let span = max(1, to - from)
        for i in 0..<x.count {
            let k = Float(smooth(Double(i - from) / Double(span)))
            out[i] = x[i] * (1 - k) + y[i] * k
        }
        return out
    }

    // MARK: - Singing (TD-PSOLA)

    /// Sings `notes` with the measured syllables. nil when a syllable is missing (the caller falls back to the robot).
    static func render(_ notes: [Note], units: [Int: Unit], style: Style) -> [Float]? {
        guard !notes.isEmpty, notes.allSatisfy({ units[$0.syllable] != nil }) else { return nil }
        let endT = (notes.map { $0.onset + $0.duration }.max() ?? 0) + style.tail
        var out = [Float](repeating: 0, count: Int(endT * rate) + Int(rate * 0.3))
        renderVoice(notes, units: units, style: style, detune: 0, delay: 0, formantScale: 1, level: 1, into: &out)
        for d in 0..<max(0, min(2, style.doubles)) {
            let side = d % 2 == 0 ? 1.0 : -1.0
            renderVoice(notes, units: units, style: style, detune: side * 0.09, delay: 0.014 * Double(d + 1),
                        formantScale: 1 + side * 0.04, level: 0.45, into: &out)
        }
        if style.reverb > 0 { reverb(&out, wet: Float(style.reverb)) }
        var peak: Float = 0
        vDSP_maxmgv(out, 1, &peak, vDSP_Length(out.count))
        guard peak > 1e-6 else { return nil }
        var g = Float(style.gain) / peak
        vDSP_vsmul(out, 1, &g, &out, 1, vDSP_Length(out.count))
        return out
    }

    private static func renderVoice(_ notes: [Note], units: [Int: Unit], style: Style, detune: Double, delay: Double,
                                    formantScale: Double, level: Float, into out: inout [Float]) {
        for (i, n) in notes.enumerated() {
            guard let u = units[n.syllable] else { continue }
            let prev = i > 0 ? notes[i - 1] : nil
            let next = i + 1 < notes.count ? notes[i + 1] : nil
            let nextPre = next.flatMap { nx in units[nx.syllable].map { Double($0.vowelOn - $0.start) / rate } } ?? 0
            var n2 = n
            n2.onset += delay
            n2.midi += detune
            n2.curve = n.curve.map { $0 + detune }
            let slideFrom: Double? = {
                guard let prev, prev.onset + prev.duration >= n.onset - 0.25 else { return nil }
                if n.slide || (style.slideAll > 0 && abs(prev.midi - n.midi) >= style.slideAll) { return (prev.curve.last ?? prev.midi) + detune }
                return nil
            }()
            let limit = next.map { $0.onset + delay - nextPre + 0.012 } ?? .infinity
            sing(n2, unit: u, style: style, slideFrom: slideFrom, last: next == nil, limit: limit,
                 formantScale: formantScale, level: level, into: &out)
        }
    }

    /// One note: consonant onset at its own speed, the nucleus stretched, the tail, at the note's pitch curve.
    private static func sing(_ n: Note, unit u: Unit, style: Style, slideFrom: Double?, last: Bool, limit: Double,
                             formantScale: Double, level: Float, into out: inout [Float]) {
        let pre = u.vowelOn - u.start
        let trans = max(0, u.nucA - u.vowelOn)
        let tailLen = u.end - u.tailA
        // The note may sound until its end (or until the next note's consonant starts).
        let noteEnd = min(n.onset + n.duration, limit)
        let avail = Int((noteEnd - n.onset) * rate)
        let codaOut = u.tailA != u.end && SingItBackSyllable.at(n.syllable).coda != .none
        // A coda may ring a little past the note end when there is room (a rest), never into the next consonant.
        let gap = limit.isFinite ? max(0, (limit - noteEnd) * rate) : Double(tailLen)
        let room = codaOut ? Int(min(Double(tailLen) * 0.6, gap)) : 0
        let stretch = max(Int(rate * 0.025), avail - trans - tailLen + room)
        let total = pre + trans + stretch + tailLen
        let u1 = pre + trans, u2 = u1 + stretch
        let nucLen = Double(max(1, u.nucB - u.nucA))
        // Ping-pong speed through the nucleus, adjusted so it ends exactly at nucB (continuous into the tail).
        var speed = style.nucleusSpeed
        let traveled = speed * Double(stretch)
        let k = max(0, ((traveled - nucLen) / (2 * nucLen)).rounded())
        speed = (nucLen + 2 * nucLen * k) / Double(max(1, stretch))

        func tau(_ q: Int) -> Double {
            if q < u1 { return Double(u.start + q) }
            if q < u2 {
                let z = (Double(q - u1) * speed).truncatingRemainder(dividingBy: 2 * nucLen)
                return Double(u.nucA) + (z < nucLen ? z : 2 * nucLen - z)
            }
            return Double(u.tailA + (q - u2))
        }
        let onsetQ = pre   // output index of the vowel onset
        let dur = n.duration
        let glide = !n.legs.isEmpty
        let wobbleFrom = 0.8 * dur
        /// The glide's wobble at t (s from the vowel onset): 0...1 ramp and the sine.
        func wobble(_ t: Double) -> (ramp: Double, wave: Double) {
            guard glide, t > wobbleFrom else { return (0, 0) }
            return (min(1, (t - wobbleFrom) / (0.1 * dur + 0.05)), sin(2 * .pi * style.wobbleRate * (t - wobbleFrom)))
        }
        func midi(_ q: Int) -> Double {
            let t = Double(q - onsetQ) / rate   // s from the vowel onset
            var m = n.midi
            if glide {
                // Slide the legs (eased), overshoot a little as it arrives, then the big comic wobble.
                let u = max(0, t) / max(0.05, dur)
                m += SingItBackPhrases.glideSemis(n.legs, at: u, ease: style.glideEase)
                let lastLeg = Double(n.legs.last ?? 0)
                if style.glideOvershoot > 0, u > 0.75, u < 0.95, lastLeg != 0 {
                    m += (lastLeg > 0 ? 1 : -1) * style.glideOvershoot * sin(.pi * (u - 0.75) / 0.2)
                }
                let w = wobble(t)
                m += style.wobbleDepth * w.ramp * w.wave
            }
            if !n.curve.isEmpty {
                let pos = max(0, t) / curveStep
                let i = min(n.curve.count - 1, Int(pos))
                let j = min(n.curve.count - 1, i + 1)
                let fr = pos - Double(i)
                m = n.curve[i] * (1 - fr) + n.curve[j] * fr
            }
            let tq = Double(q) / rate           // s from the note's first sample
            if let from = slideFrom {
                let len = min(style.slideTime, Double(pre) / rate + dur * 0.4)
                if tq < len { m = from + (m - from) * smooth(tq / len) }
            } else if style.scoop > 0 {
                let len = min(style.scoopTime, Double(pre) / rate + dur * 0.35)
                if tq < len { m -= style.scoop * (1 - smooth(tq / len)) }
            }
            if last, !glide, style.fall != 0, dur >= 0.4 {
                let fl = 0.11, from = dur - fl
                if t > from { m -= style.fall * smooth(min(1, (t - from) / fl)) }
            }
            if !glide, dur >= style.vibratoMinNote, t > style.vibratoDelay {
                let ramp = min(1, (t - style.vibratoDelay) / 0.22)
                m += style.vibratoDepth * ramp * sin(2 * .pi * style.vibratoRate * (t - style.vibratoDelay))
            }
            return m
        }

        var local = [Float](repeating: 0, count: total + 64)
        // Formants: the voice's scale, following the pitch a little (low = deeper, high = squeakier).
        // In a glide they follow the moving pitch, harder (the squeak / growl).
        let perSemi = style.formantPerSemi * (glide ? style.glideFormant : 1)
        func alphaAt(_ m: Double) -> Double {
            max(style.formantMin, min(style.formantMax, style.formant * formantScale * pow(2, perSemi * (m - 62) / 12)))
        }
        let alpha0 = alphaAt(n.midi)
        // Voiced: one grain per output period.
        var t = 0.0
        while t < Double(total) {
            let q = Int(t)
            let src = tau(q)
            let mq = midi(q)
            let hzOut = 440 * pow(2, (mq - 69) / 12)
            let period = rate / hzOut
            let alpha = glide ? alphaAt(mq) : alpha0
            if let mk = nearestMark(u, src), voiced(u, src) > 0 {
                let T = u.periods[mk]
                let h = T / alpha                       // grain half-length in the output
                var g = Float((alpha * period / T).squareRoot())
                if q >= u1 && q < u2 { g *= max(0.5, min(2, u.level / u.markLevel[mk])) }
                if glide {
                    let w = wobble(Double(q - onsetQ) / rate)
                    g *= Float(1 - style.wobbleLevel * w.ramp * (0.5 - 0.5 * w.wave))
                }
                let c = Double(u.marks[mk])
                let lo = max(0, Int((t - h).rounded(.up))), hi = min(local.count - 1, Int((t + h).rounded(.down)))
                if lo <= hi {
                    for o in lo...hi {
                        let z = (Double(o) - t) / h
                        let wv = Float(0.5 + 0.5 * cos(.pi * z))
                        local[o] += g * wv * cubic(u.x, c + (Double(o) - t) * alpha)
                    }
                }
            }
            t += period
        }
        // Unvoiced parts (bursts, "h", "k", the "p" release) play as recorded where the time runs 1:1.
        for q in 0..<total where q < u1 || q >= u2 {
            let src = tau(q)
            let v = voiced(u, src)
            guard v < 1 else { continue }
            let si = Int(src)
            if si >= 0 && si < u.x.count { local[q] += (1 - Float(v)) * u.x[si] }
        }
        // Envelope: tiny attack, release at the end (a longer one for open vowels), the note's level from the nucleus.
        let att = Int(rate * 0.004)
        for q in 0..<min(att, total) { local[q] *= Float(q) / Float(att) }
        let rel = min(total / 3, Int(rate * (tailLen > 0 ? 0.015 : 0.05)))
        for q in 0..<rel { local[total - 1 - q] *= Float(smooth(Double(q) / Double(max(1, rel)))) }
        for q in total..<local.count { local[q] = 0 }
        var nucRMS: Float = 0
        if u2 > u1 { vDSP_rmsqv(Array(local[u1..<u2]), 1, &nucRMS, vDSP_Length(u2 - u1)) }
        let gain = level * 0.16 / max(1e-4, nucRMS)
        let origin = Int((n.onset * rate).rounded()) - pre
        for q in 0..<total {
            let o = origin + q
            if o >= 0 && o < out.count { out[o] += gain * local[q] }
        }
    }

    // MARK: - DSP helpers

    @inline(__always) static func smooth(_ x: Double) -> Double {
        let c = max(0, min(1, x))
        return c * c * (3 - 2 * c)
    }

    /// 0...1: how voiced the source is at `s` (ramps over 4 ms at the voiced runs' edges).
    @inline(__always) static func voiced(_ u: Unit, _ s: Double) -> Double {
        let ramp = rate * 0.004
        var best = 0.0
        for r in u.runs {
            if s < Double(r.a) - ramp || s > Double(r.b) + ramp { continue }
            let v = min(1, min(s - Double(r.a), Double(r.b) - s) / ramp + 0.5)
            best = max(best, max(0, v))
        }
        return best
    }

    /// Index of the pitch mark nearest to `s`.
    @inline(__always) static func nearestMark(_ u: Unit, _ s: Double) -> Int? {
        guard !u.marks.isEmpty else { return nil }
        var lo = 0, hi = u.marks.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if Double(u.marks[mid]) < s { lo = mid + 1 } else { hi = mid }
        }
        if lo > 0, abs(Double(u.marks[lo - 1]) - s) < abs(Double(u.marks[lo]) - s) { return lo - 1 }
        return lo
    }

    /// Catmull-Rom interpolation of `x` at fractional index `p` (0 outside).
    @inline(__always) static func cubic(_ x: [Float], _ p: Double) -> Float {
        let i = Int(p.rounded(.down))
        let f = Float(p - Double(i))
        @inline(__always) func at(_ k: Int) -> Float { k >= 0 && k < x.count ? x[k] : 0 }
        let a = at(i - 1), b = at(i), c = at(i + 1), d = at(i + 2)
        return b + 0.5 * f * (c - a + f * (2 * a - 5 * b + 4 * c - d + f * (3 * (b - c) + d - a)))
    }

    /// Zero-phase 2-pole low-pass (forward + backward), for the pitch marks.
    static func lowpass(_ x: [Float], cutoff: Double) -> [Float] {
        let w = 2 * Double.pi * cutoff / rate
        let q = 0.707
        let alpha = sin(w) / (2 * q), cw = cos(w)
        let a0 = 1 + alpha
        let b0 = (1 - cw) / 2 / a0, b1 = (1 - cw) / a0, b2 = b0, a1 = -2 * cw / a0, a2 = (1 - alpha) / a0
        func pass(_ v: [Float]) -> [Float] {
            var o = [Float](repeating: 0, count: v.count)
            var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
            for i in 0..<v.count {
                let x0 = Double(v[i])
                let y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
                x2 = x1; x1 = x0; y2 = y1; y1 = y0
                o[i] = Float(y0)
            }
            return o
        }
        return Array(pass(Array(pass(x).reversed())).reversed())
    }

    /// Windowed-sinc resampling (any ratio; low-passed when going down).
    static func resample(_ x: [Float], from a: Double, to b: Double) -> [Float] {
        guard a > 0, b > 0, a != b, !x.isEmpty else { return x }
        let ratio = b / a
        let n = Int(Double(x.count) * ratio)
        let cut = min(1, ratio)          // normalised cutoff
        let taps = 12
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let p = Double(i) / ratio
            let c = Int(p)
            var s = 0.0, ws = 0.0
            for k in (c - taps + 1)...(c + taps) where k >= 0 && k < x.count {
                let d = p - Double(k)
                let arg = Double.pi * d * cut
                let sinc = abs(arg) < 1e-9 ? 1 : sin(arg) / arg
                let win = 0.5 + 0.5 * cos(Double.pi * d / Double(taps))
                let wgt = sinc * win
                s += Double(x[k]) * wgt; ws += wgt
            }
            out[i] = Float(ws > 1e-9 ? s / ws : 0)
        }
        return out
    }

    /// A small Schroeder room (4 combs + 2 all-passes) mixed in at `wet`.
    static func reverb(_ x: inout [Float], wet: Float) {
        let combs = [0.0297, 0.0371, 0.0411, 0.0437].map { Int($0 * rate) }
        let fb: Float = 0.78, damp: Float = 0.3
        var acc = [Float](repeating: 0, count: x.count)
        for d in combs {
            var buf = [Float](repeating: 0, count: d)
            var idx = 0
            var lp: Float = 0
            for i in 0..<x.count {
                let o = buf[idx]
                lp = o * (1 - damp) + lp * damp
                buf[idx] = x[i] + lp * fb
                idx = (idx + 1) % d
                acc[i] += o * 0.25
            }
        }
        for d in [0.005, 0.0017].map({ Int($0 * rate) }) {
            var buf = [Float](repeating: 0, count: d)
            var idx = 0
            let g: Float = 0.5
            for i in 0..<acc.count {
                let b = buf[idx]
                let y = -acc[i] + b
                buf[idx] = acc[i] + b * g
                idx = (idx + 1) % d
                acc[i] = y
            }
        }
        for i in 0..<x.count { x[i] += wet * acc[i] }
    }
}
