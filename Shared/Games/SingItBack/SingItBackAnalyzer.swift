import Accelerate
import Foundation

/// Listens to a recording and extracts `SingItBackFeatures`: the sung notes (onset, length, pitch, vowel) and a
/// coarse pitch contour.
///
/// Pipeline (16 kHz mono, 10 ms frames):
/// 1. Pitch: YIN (difference function via `vDSP_conv`, cumulative-mean normalisation, relative threshold that
///    prefers the shortest good period = no sub-octave errors, parabolic refinement), voicing from the YIN
///    aperiodicity + an energy gate; then an octave guard (+-3 frame median), 5-frame median smoothing, 1-frame gap
///    fill and removal of blips < 50 ms. Range 70...1140 Hz.
/// 2. Notes: voiced runs split at energy dips (pre-emphasised energy, >= 4.5 dB below both sides: the l/m/n/r of
///    "la la", "ma ma") and at pitch steps between two stable stretches (slurred notes); onset = where the vowel
///    reaches 6 dB under its peak. Pitch = median over 40...90% of the note (skips scoops, slides and codas).
/// 3. Vowels: per note, the harmonic amplitudes (1024-point FFT at the tracked f0) give a spectral envelope on a
///    log-frequency grid; it is matched against the formant model of each vowel sampled at the SAME harmonics
///    (fair at any pitch), after removing level and a (penalised) spectral tilt. Voice size (formant scale) is
///    estimated once per recording over all notes (0.88...1.41: men, women, kids), each note may deviate one step.
///
/// Runs on the singer's phone only (not part of the deterministic rules), so it may use Accelerate / OS math.
enum SingItBackAnalyzer {
    static let rate = 16000.0
    static let hop = 160
    static let yinWindow = 512
    static let tauMin = 14
    static let tauMax = 229
    static let yinThreshold: Float = 0.15
    static let dipFlat: Float = 6
    /// ms from frame index to frame centre time.
    static func frameMs(_ f: Int) -> Int { f * 10 + 16 }

    struct Frame {
        var db: Float = -120       // RMS level, dBFS (20 ms)
        var edb: Float = -120      // pre-emphasised level (dips at consonants)
        var midi = 0.0             // 0 = unvoiced
        var aperiodicity: Float = 1
    }

    struct Note {
        var a: Int, b: Int         // first / last frame (inclusive)
        var onsetFrame: Int
        var midi = 0.0
        var vowel: SingItBackVowel?
        var confidence = 0
    }

    // MARK: - Entry point

    /// `samples`: mono PCM at `sampleRate` (16...48 kHz). `phraseStartMs`: when the first note was due in the recording.
    static func analyze(samples: [Float], sampleRate: Double, phraseStartMs: Int = 0) -> SingItBackFeatures {
        let x = prepare(samples, sampleRate: sampleRate)
        let frames = track(x)
        var notes = segment(frames)
        classifyVowels(&notes, frames: frames, signal: x)
        return features(notes: notes, frames: frames, phraseStartMs: phraseStartMs)
    }

    /// Detected notes with full detail (tests, debugging).
    static func notes(samples: [Float], sampleRate: Double) -> (frames: [Frame], notes: [Note]) {
        let x = prepare(samples, sampleRate: sampleRate)
        let frames = track(x)
        var notes = segment(frames)
        classifyVowels(&notes, frames: frames, signal: x)
        return (frames, notes)
    }

    /// Live pitch for a "you are here" line while singing: the MIDI pitch (fractional) of the latest ~50 ms of
    /// `samples`, or nil when silent / unvoiced.
    static func livePitch(_ samples: ArraySlice<Float>, sampleRate: Double) -> Double? {
        let need = Int(Double(yinWindow + tauMax + 1 + 4 * hop) * sampleRate / rate) + 64
        let tail = Array(samples.suffix(need))
        let frames = rawFrames(prepare(tail, sampleRate: sampleRate))
        let voiced = frames.suffix(4).filter { $0.aperiodicity <= 0.35 && $0.db > -55 && $0.midi > 0 }.map(\.midi)
        return voiced.count >= 2 ? median(voiced) : nil
    }

    /// RMS level of `samples` in dBFS (for a level meter).
    static func level(_ samples: ArraySlice<Float>) -> Float {
        guard !samples.isEmpty else { return -120 }
        var ms: Float = 0
        Array(samples).withUnsafeBufferPointer { vDSP_measqv($0.baseAddress!, 1, &ms, vDSP_Length($0.count)) }
        return 10 * log10(ms + 1e-12)
    }

    // MARK: - Resampling / conditioning

    static func prepare(_ samples: [Float], sampleRate: Double) -> [Float] {
        var x = resample(samples, from: sampleRate)
        // DC / rumble: one-pole high-pass at ~40 Hz.
        let a: Float = 1 / (1 + Float(2 * Double.pi * 40 / rate))
        var py: Float = 0, px: Float = 0
        for i in 0..<x.count {
            let v = x[i]
            let y = a * (py + v - px)
            px = v; py = y
            x[i] = y.isFinite ? y : 0
        }
        return x
    }

    static func resample(_ x: [Float], from sr: Double) -> [Float] {
        guard sr.isFinite, sr >= 8000, abs(sr - rate) > 0.5, x.count > 1 else { return x }
        let ratio = sr / rate
        var y = x
        if ratio > 1 {
            // Windowed-sinc low-pass at 7.2 kHz.
            let taps = 63
            let fc = 7200 / sr
            var h = [Float](repeating: 0, count: taps)
            for n in 0..<taps {
                let m = Double(n - taps / 2)
                let sinc = m == 0 ? 2 * fc : sin(2 * Double.pi * fc * m) / (Double.pi * m)
                let w = 0.42 - 0.5 * cos(2 * Double.pi * Double(n) / Double(taps - 1)) + 0.08 * cos(4 * Double.pi * Double(n) / Double(taps - 1))
                h[n] = Float(sinc * w)
            }
            var padded = [Float](repeating: 0, count: x.count + taps - 1)
            padded.replaceSubrange(taps / 2..<(taps / 2 + x.count), with: x)
            vDSP_conv(padded, 1, h, 1, &y, 1, vDSP_Length(x.count), vDSP_Length(taps))
        }
        let outCount = Int(Double(x.count - 1) / ratio)
        var out = [Float](repeating: 0, count: max(0, outCount))
        for i in 0..<out.count {
            let pos = Double(i) * ratio
            let j = Int(pos)
            let f = Float(pos - Double(j))
            out[i] = j + 1 < y.count ? y[j] * (1 - f) + y[j + 1] * f : y[j]
        }
        return out
    }

    // MARK: - Pitch + energy

    static func track(_ x: [Float]) -> [Frame] { voice(rawFrames(x)) }

    /// Per-frame level + YIN pitch/aperiodicity, before voicing decisions.
    static func rawFrames(_ x: [Float]) -> [Frame] {
        let n = x.count
        let span = yinWindow + tauMax + 1
        guard n >= span else { return [] }
        let count = (n - span) / hop + 1
        // Prefix sums of x^2 and of the pre-emphasised x^2 (Double: exact enough over minutes).
        var cs = [Double](repeating: 0, count: n + 1)
        var ce = [Double](repeating: 0, count: n + 1)
        var prev: Float = 0
        for i in 0..<n {
            let v = Double(x[i])
            let e = Double(x[i] - 0.95 * prev)
            prev = x[i]
            cs[i + 1] = cs[i] + v * v
            ce[i + 1] = ce[i] + e * e
        }
        var frames = [Frame](repeating: Frame(), count: count)
        var r = [Float](repeating: 0, count: tauMax + 1)
        var d = [Float](repeating: 0, count: tauMax + 1)
        var dp = [Float](repeating: 1, count: tauMax + 1)
        let w = yinWindow
        x.withUnsafeBufferPointer { xp in
            for f in 0..<count {
                let s = f * hop
                let c = s + w / 2
                let ms = (cs[c + 160] - cs[c - 160]) / 320
                let me = (ce[c + 160] - ce[c - 160]) / 320
                frames[f].db = Float(10 * log10(ms + 1e-12))
                frames[f].edb = Float(10 * log10(me + 1e-12))
                guard ms > 1e-9 else { continue }
                vDSP_conv(xp.baseAddress! + s, 1, xp.baseAddress! + s, 1, &r, 1, vDSP_Length(tauMax + 1), vDSP_Length(w))
                let e0 = cs[s + w] - cs[s]
                var run = 0.0
                for tau in 1...tauMax {
                    let et = cs[s + tau + w] - cs[s + tau]
                    let v = max(0, e0 + et - 2 * Double(r[tau]))
                    d[tau] = Float(v)
                    run += v
                    dp[tau] = run > 1e-12 ? Float(v * Double(tau) / run) : 1
                }
                var minD: Float = 10, minT = tauMin
                for tau in tauMin...tauMax where dp[tau] < minD { minD = dp[tau]; minT = tau }
                // Absolute threshold (the first clearly periodic lag = the shortest period), else the global minimum.
                let thr = yinThreshold
                var best = minT
                var tau = tauMin
                while tau < tauMax {
                    if dp[tau] < thr {
                        while tau + 1 <= tauMax && dp[tau + 1] < dp[tau] { tau += 1 }
                        best = tau
                        break
                    }
                    tau += 1
                }
                // Octave-up guard: a strong 2nd harmonic (F1 on it) can dip at half the period; if twice the lag is
                // clearly more periodic, that's the real period.
                if dp[best] > 0.05, best > 1, 2 * best + 3 <= tauMax {
                    var b2 = 2 * best
                    for t in (2 * best - 2)...(2 * best + 2) where d[t] < d[b2] { b2 = t }
                    /// Interpolated minimum of the raw difference, relative to the frame energy (no lag bias, no
                    /// integer-lag error at high pitch).
                    func floorAt(_ t: Int) -> Double {
                        let a = Double(d[t - 1]), b = Double(d[t]), c = Double(d[t + 1])
                        let den = a - 2 * b + c
                        let m = den > 0 ? b - (a - c) * (a - c) / (8 * den) : b
                        return max(0, m) / max(1e-12, e0 + cs[s + t + w] - cs[s + t])
                    }
                    let a1 = floorAt(best), a2 = floorAt(b2)
                    if a1 > 0.03 && a2 < 0.5 * a1 { best = b2 }
                }
                var shift = 0.0
                if best > 1 && best < tauMax {
                    let a = Double(d[best - 1]), b = Double(d[best]), cc = Double(d[best + 1])
                    let den = a - 2 * b + cc
                    if den > 0 { shift = max(-1, min(1, 0.5 * (a - cc) / den)) }
                }
                let hz = rate / (Double(best) + shift)
                frames[f].aperiodicity = dp[best]
                frames[f].midi = 69 + 12 * log2(hz / 440)
            }
        }
        return frames
    }

    /// Voicing + octave guard + smoothing.
    static func voice(_ raw: [Frame]) -> [Frame] {
        var frames = raw
        let count = frames.count
        // Voicing: periodic enough and loud enough (relative to the loudest part, and absolutely).
        let sorted = frames.map(\.db).sorted()
        let peak = sorted.isEmpty ? -120 : sorted[min(sorted.count - 1, sorted.count * 98 / 100)]
        let gate = max(-58, peak - 35)
        var voiced = frames.map { $0.aperiodicity <= 0.35 && $0.db >= gate && $0.midi > 0 }
        var midi = frames.map(\.midi)

        // Octave guard: a frame an octave off from the median of its voiced neighbours (+-3) is folded back.
        for f in 0..<count where voiced[f] {
            var nb: [Double] = []
            for g in max(0, f - 3)...min(count - 1, f + 3) where voiced[g] { nb.append(midi[g]) }
            guard nb.count >= 4 else { continue }
            let med = median(nb)
            var m = midi[f]
            while m - med > 9 { m -= 12 }
            while med - m > 9 { m += 12 }
            midi[f] = m
        }
        // 1-frame gaps inside a note.
        if count > 2 {
            for f in 1..<(count - 1) where !voiced[f] && voiced[f - 1] && voiced[f + 1] && abs(midi[f - 1] - midi[f + 1]) < 2 {
                voiced[f] = true; midi[f] = (midi[f - 1] + midi[f + 1]) / 2
            }
        }
        // 5-frame median inside voiced runs; drop runs shorter than 50 ms.
        var smoothed = midi
        var f = 0
        while f < count {
            guard voiced[f] else { f += 1; continue }
            var g = f
            while g + 1 < count && voiced[g + 1] { g += 1 }
            if g - f + 1 < 5 {
                for k in f...g { voiced[k] = false }
            } else {
                for k in f...g {
                    let lo = max(f, k - 2), hi = min(g, k + 2)
                    smoothed[k] = median(Array(midi[lo...hi]))
                }
            }
            f = g + 1
        }
        for k in 0..<count { frames[k].midi = voiced[k] ? smoothed[k] : 0 }
        return frames
    }

    static func median(_ v: [Double]) -> Double {
        guard !v.isEmpty else { return 0 }
        let s = v.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }

    // MARK: - Notes

    static func segment(_ frames: [Frame]) -> [Note] {
        let count = frames.count
        var notes: [Note] = []
        var f = 0
        // Smoothed pre-emphasised level.
        var es = [Float](repeating: -120, count: count)
        var ds = [Float](repeating: -120, count: count)
        for k in 0..<count {
            let lo = max(0, k - 1), hi = min(count - 1, k + 1)
            var s: Float = 0, t: Float = 0
            for j in lo...hi { s += frames[j].edb; t += frames[j].db }
            es[k] = s / Float(hi - lo + 1)
            ds[k] = t / Float(hi - lo + 1)
        }
        /// Depth of a dip at k in `e` (local minimum vs the highest level within 150 ms on each side of the run).
        func dip(_ e: [Float], _ k: Int, _ f: Int, _ g: Int) -> Float {
            guard e[k] <= e[k - 1], e[k] <= e[k + 1], e[k] <= e[k - 2], e[k] <= e[k + 2] else { return 0 }
            var left: Float = -200, right: Float = -200
            for j in max(f, k - 15)...k { left = max(left, e[j]) }
            for j in k...min(g, k + 15) { right = max(right, e[j]) }
            return min(left, right) - e[k]
        }
        while f < count {
            guard frames[f].midi > 0 else { f += 1; continue }
            var g = f
            while g + 1 < count && frames[g + 1].midi > 0 { g += 1 }
            var cuts: [Int] = []
            // Energy dips (consonants inside legato).
            if g - f >= 12 {
                for k in (f + 5)...(g - 5) {
                    let depth = max(dip(es, k, f, g), dip(ds, k, f, g))
                    guard depth >= 4.5 else { continue }
                    // A shallow dip only counts between two steady, different pitches (a legato note change). Same
                    // pitch on both sides (vibrato / room wobble on a held note, or "la la" on one note) or a pitch
                    // still moving (a slide crossing a formant) needs a deeper dip.
                    if depth < dipFlat {
                        let l = (k - 5...k - 2).map { frames[$0].midi }, r = (k + 2...k + 5).map { frames[$0].midi }
                        let steady = l.max()! - l.min()! < 1.0 && r.max()! - r.min()! < 1.0
                        if !steady || abs(median(r) - median(l)) < 0.5 { continue }
                    }
                    if let last = cuts.last, k - last < 6 {
                        // Two minima of one dip: keep the deeper.
                        if ds[k] + es[k] < ds[last] + es[last] { cuts[cuts.count - 1] = k }
                    } else { cuts.append(k) }
                }
            }
            // Pitch steps between two stable stretches (slurred notes without a consonant).
            if g - f >= 13 {
                var best: (k: Int, jump: Double)? = nil
                var stepCuts: [Int] = []
                for k in (f + 6)...(g - 6) {
                    let left = (k - 6..<k - 1).map { frames[$0].midi }
                    let right = (k + 2...k + 6).map { frames[$0].midi }
                    let lm = median(left), rm = median(right)
                    let jump = abs(rm - lm)
                    // A real step: both sides steady, and the change much bigger than the wobble inside each side
                    // (the end of a slide or a vibrato swing is not a new note).
                    let wobble = max(left.max()! - left.min()!, right.max()! - right.min()!)
                    let middle = abs(frames[k + 1].midi - frames[k - 1].midi)
                    if jump >= 1.0 && wobble < 1.2 && jump >= 2.5 * wobble && middle >= 0.4 * jump {
                        if let b = best, k - b.k <= 4 { if jump > b.jump { best = (k, jump) } } else {
                            if let b = best { stepCuts.append(b.k) }
                            best = (k, jump)
                        }
                    }
                }
                if let b = best { stepCuts.append(b.k) }
                for c in stepCuts where !cuts.contains(where: { abs($0 - c) < 6 }) { cuts.append(c) }
                cuts.sort()
            }
            // Glided steps: two held pitches >= 1.5 st apart joined by a portamento (up to ~220 ms) and no level dip
            // (liquids / nasals, or a clipped or compressed recording that flattens the dips).
            for c in glideCuts(frames, f, g) where !cuts.contains(where: { abs($0 - c) < 6 }) { cuts.append(c) }
            cuts.sort()
            // Pieces between cuts; a piece under 60 ms joins its left neighbour (or the next one at a run start).
            var pieces: [(a: Int, b: Int)] = []
            var a = f
            for c in cuts + [g + 1] {
                let b = c - 1
                if b >= a {
                    if b - a + 1 < 6, let last = pieces.last, last.b + 1 == a { pieces[pieces.count - 1].b = b } else { pieces.append((a, b)) }
                }
                a = c
            }
            if pieces.count > 1, pieces[0].b - pieces[0].a + 1 < 6 { pieces[1].a = pieces[0].a; pieces.removeFirst() }
            for p in pieces { notes.append(Note(a: p.a, b: p.b, onsetFrame: p.a)) }
            f = g + 1
        }
        // Drop blips under 70 ms; onset + pitch per note.
        notes = notes.filter { $0.b - $0.a + 1 >= 7 }
        for i in notes.indices {
            let n = notes[i]
            var peak: Float = -200
            for k in n.a...min(n.b, n.a + 20) { peak = max(peak, es[k]) }
            var on = n.a
            while on < n.b && es[on] < peak - 6 { on += 1 }
            notes[i].onsetFrame = on
            let len = n.b - n.a + 1
            let lo = n.a + len * 4 / 10, hi = max(lo, n.a + len * 9 / 10 - 1)
            let pitches = (lo...hi).map { frames[$0].midi }.filter { $0 > 0 }
            notes[i].midi = median(pitches.isEmpty ? (n.a...n.b).map { frames[$0].midi } : pitches)
        }
        return notes
    }

    /// Cut points between steady stretches of a voiced run [f, g] whose pitches differ by >= 1.5 semitones and that
    /// are joined by a glide of <= 22 frames. Steady = the 5-frame pitch span is under 0.8 st (vibrato and drift stay
    /// one stretch: same-pitch stretches are never cut); a stretch counts from 3 steady frames (a ~70 ms plateau).
    static func glideCuts(_ frames: [Frame], _ f: Int, _ g: Int) -> [Int] {
        guard g - f >= 16 else { return [] }
        var steady = [Bool](repeating: false, count: g - f + 1)
        for k in (f + 2)...(g - 2) {
            var lo = Double.infinity, hi = -Double.infinity
            for j in (k - 2)...(k + 2) { lo = min(lo, frames[j].midi); hi = max(hi, frames[j].midi) }
            steady[k - f] = hi - lo < 0.8
        }
        var stretches: [(a: Int, b: Int, m: Double)] = []
        var k = f
        while k <= g {
            guard steady[k - f] else { k += 1; continue }
            var e = k
            let start = frames[k].midi
            while e + 1 <= g, steady[e + 1 - f], abs(frames[e + 1].midi - start) < 0.8 { e += 1 }
            if e - k + 1 >= 3 { stretches.append((k, e, median((k...e).map { frames[$0].midi }))) }
            k = e + 1
        }
        /// Inside one long glide (the slide that ends each phrase) the pitch keeps moving the same way before, between
        /// and after two short "stretches" (a slow slide looks steady for a few frames): that's not two held notes.
        func insideGlide(_ a: (a: Int, b: Int, m: Double), _ b: (a: Int, b: Int, m: Double)) -> Bool {
            guard a.b - a.a + 1 < 10 || b.b - b.a + 1 < 10 else { return false }
            let up = b.m > a.m
            let before = (max(f, a.a - 12)...max(f, a.a - 3)).map { frames[$0].midi }.filter { $0 > 0 }
            let after = (min(g, b.b + 3)...min(g, b.b + 12)).map { frames[$0].midi }.filter { $0 > 0 }
            guard before.count >= 3, after.count >= 3 else { return false }
            let mb = median(before), ma = median(after)
            return up ? (mb < a.m - 0.5 && ma > b.m + 0.5) : (mb > a.m + 0.5 && ma < b.m - 0.5)
        }
        var out: [Int] = []
        for i in stretches.indices.dropFirst() {
            let a = stretches[i - 1], b = stretches[i]
            guard abs(b.m - a.m) >= 1.5, b.a - a.b <= 22, !insideGlide(a, b) else { continue }
            // Where the glide crosses the midpoint (the new note starts there).
            var c = (a.b + b.a + 1) / 2
            for j in (a.b + 1)...b.a where abs(frames[j].midi - b.m) < abs(frames[j].midi - a.m) { c = j; break }
            out.append(c)
        }
        return out
    }

    // MARK: - Vowels

    static let gridCount = 22
    static let grid: [Double] = (0..<gridCount).map { 200 * pow(4500.0 / 200, Double($0) / Double(gridCount - 1)) }
    static let gridX: [Double] = grid.map { log2($0 / 1000) }
    static let warps: [Double] = (0..<8).map { 0.88 * pow(1.07, Double($0)) }
    static let fftSize = 1024

    /// Envelope (dB on `grid`) from harmonic amplitudes at multiples of f0.
    static func envelope(harmonics amps: [Double], f0: Double) -> [Double] {
        guard !amps.isEmpty else { return [Double](repeating: 0, count: gridCount) }
        var out = [Double](repeating: 0, count: gridCount)
        for (m, g) in grid.enumerated() {
            let pos = g / f0              // harmonic number (1-based) as a real
            if pos <= 1 { out[m] = amps[0]; continue }
            if pos >= Double(amps.count) { out[m] = amps[amps.count - 1]; continue }
            // Interpolate in log frequency between harmonics h and h+1.
            let h = Int(pos)
            let t = (log2(g) - log2(Double(h) * f0)) / (log2(Double(h + 1) * f0) - log2(Double(h) * f0))
            out[m] = amps[h - 1] + (amps[h] - amps[h - 1]) * t
        }
        return out
    }

    static func harmonicCount(_ f0: Double) -> Int { max(1, min(60, Int(4700 / f0))) }

    /// Model envelope of vowel `v` with formant scale `w` at pitch f0.
    static let useVariants = true

    static func prototype(_ v: SingItBackVowel, warp w: Double, f0: Double, variant: Int = 0) -> [Double] {
        var set = SingItBackFormants.vowel(v, scale: w)
        if variant == 1, let men = SingItBackFormants.measured["men"] {
            let m = men[v.rawValue]
            set = (m.f.map { $0 * w }, m.bw.map { $0 * (0.6 + 0.4 * w) })
        }
        let amps = (1...harmonicCount(f0)).map { h -> Double in
            20 * log10(SingItBackFormants.gain(Double(h) * f0, set) / Double(h) + 1e-9)
        }
        return envelope(harmonics: amps, f0: f0)
    }

    /// Distance between envelopes after removing level and a penalised tilt.
    static let floorDB = 40.0
    static let tiltPenalty = 8.0

    /// Envelope with everything more than `floorDB` under its peak raised to that floor (noise, leakage and the
    /// model's deep valleys don't count; only the top of the spectrum shapes the vowel).
    static func floored(_ e: [Double]) -> [Double] {
        let top = e.max() ?? 0
        return e.map { max($0, top - floorDB) }
    }

    static func distance(_ obsRaw: [Double], _ protoRaw: [Double], f0: Double) -> Double {
        let obs = floored(obsRaw), proto = floored(protoRaw)
        var sw = 0.0, sx = 0.0, sr = 0.0
        var wts = [Double](repeating: 1, count: gridCount)
        var r = [Double](repeating: 0, count: gridCount)
        for m in 0..<gridCount {
            wts[m] = grid[m] < 0.85 * f0 ? 0.3 : 1
            r[m] = obs[m] - proto[m]
            sw += wts[m]; sx += wts[m] * gridX[m]; sr += wts[m] * r[m]
        }
        let mx = sx / sw, mr = sr / sw
        var sxx = 0.0, sxr = 0.0
        for m in 0..<gridCount {
            let dx = gridX[m] - mx
            sxx += wts[m] * dx * dx; sxr += wts[m] * dx * (r[m] - mr)
        }
        let b = sxr / (sxx + tiltPenalty)
        var e = 0.0
        for m in 0..<gridCount {
            let res = r[m] - mr - b * (gridX[m] - mx)
            e += wts[m] * res * res
        }
        return e / sw
    }

    /// Average harmonic envelope of a note's steady part, and its purity: dB of all harmonics but the strongest
    /// relative to the strongest one (a voice is rich, >= ~-20 dB even on a high "oo"; a whistle or a pure tone is
    /// far under -30 dB).
    static func observedEnvelope(_ n: Note, frames: [Frame], signal x: [Float], setup: FFTSetup) -> (env: [Double], f0: Double, purity: Double)? {
        let len = n.b - n.a + 1
        let lo = n.a + len * 3 / 10, hi = max(lo, n.a + len * 85 / 100 - 1)
        let step = max(1, (hi - lo + 1) / 10)
        var acc = [Double](repeating: 0, count: gridCount)
        var used = 0
        var f0s: [Double] = []
        var purity = 0.0
        let half = fftSize / 2
        var window = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))
        var buf = [Float](repeating: 0, count: fftSize)
        var re = [Float](repeating: 0, count: half), im = [Float](repeating: 0, count: half)
        var power = [Float](repeating: 0, count: half)
        let binHz = rate / Double(fftSize)
        for f in stride(from: lo, through: hi, by: step) where frames[f].midi > 0 {
            let f0 = 440 * pow(2, (frames[f].midi - 69) / 12)
            let c = f * hop + yinWindow / 2
            for i in 0..<fftSize {
                let j = c - half + i
                buf[i] = j >= 0 && j < x.count ? x[j] * window[i] : 0
            }
            re.withUnsafeMutableBufferPointer { rp in
                im.withUnsafeMutableBufferPointer { ip in
                    var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                    buf.withUnsafeBufferPointer { bp in
                        bp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { cp in
                            vDSP_ctoz(cp, 2, &split, 1, vDSP_Length(half))
                        }
                    }
                    vDSP_fft_zrip(setup, &split, 1, vDSP_Length(10), FFTDirection(FFT_FORWARD))
                    vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(half))
                }
            }
            power[0] = 0
            let hc = harmonicCount(f0)
            var amps: [Double] = []
            amps.reserveCapacity(hc)
            var sum = 0.0, strongest = 1e-12
            for h in 1...hc {
                let center = Double(h) * f0 / binHz
                let a = max(1, Int(center - 0.3 * f0 / binHz)), b = min(half - 1, Int(center + 0.3 * f0 / binHz) + 1)
                var m: Float = 1e-12
                if a <= b { for k in a...b { m = max(m, power[k]) } }
                amps.append(10 * log10(Double(m)))
                sum += Double(m); strongest = max(strongest, Double(m))
            }
            purity += 10 * log10(max(1e-12, sum - strongest) / strongest)
            let env = envelope(harmonics: amps, f0: f0)
            for m in 0..<gridCount { acc[m] += env[m] }
            used += 1
            f0s.append(f0)
        }
        guard used > 0 else { return nil }
        return (acc.map { $0 / Double(used) }, median(f0s), purity / Double(used))
    }

    /// Purity (see `observedEnvelope`) at or under which a note has no vowel.
    static let pureToneDB = -30.0

    static func classifyVowels(_ notes: inout [Note], frames: [Frame], signal x: [Float]) {
        guard !notes.isEmpty, let setup = vDSP_create_fftsetup(10, FFTRadix(kFFTRadix2)) else { return }
        defer { vDSP_destroy_fftsetup(setup) }
        // dist[note][warp][vowel]
        var dist: [[[Double]]?] = []
        var weight: [Double] = []
        for n in notes {
            // No vowel in a (nearly) pure tone: a whistle, a sine, a tuning app. Not a sung word.
            guard let (env, f0, purity) = observedEnvelope(n, frames: frames, signal: x, setup: setup),
                  purity > pureToneDB else { dist.append(nil); weight.append(0); continue }
            dist.append(warps.map { w in SingItBackVowel.allCases.map { v in
                (0..<(useVariants ? 2 : 1)).map { distance(env, prototype(v, warp: w, f0: f0, variant: $0), f0: f0) }.min()!
            } })
            weight.append(Double(n.b - n.a + 1))
        }
        // Voice size for the whole recording.
        var bestW = 2, bestCost = Double.infinity
        for wi in warps.indices {
            var cost = 0.0
            for (k, d) in dist.enumerated() { if let d { cost += weight[k] * d[wi].min()! } }
            if cost < bestCost { bestCost = cost; bestW = wi }
        }
        for (k, d) in dist.enumerated() {
            guard let d else { continue }
            var perVowel = [Double](repeating: .infinity, count: 5)
            for wi in max(0, bestW - 1)...min(warps.count - 1, bestW + 1) {
                for v in 0..<5 { perVowel[v] = min(perVowel[v], d[wi][v]) }
            }
            let order = (0..<5).sorted { perVowel[$0] < perVowel[$1] }
            notes[k].vowel = SingItBackVowel(rawValue: order[0])
            let d1 = perVowel[order[0]], d2 = perVowel[order[1]]
            notes[k].confidence = max(0, min(9, Int(12 * (d2 - d1) / max(d2, 1e-6))))
        }
    }

    // MARK: - Features

    static func features(notes: [Note], frames: [Frame], phraseStartMs: Int) -> SingItBackFeatures {
        func q10(_ v: Int) -> Int { Int((Double(v) / 10).rounded()) * 10 }
        var out: [SingItBackSungNote] = []
        for n in notes.prefix(SingItBackFeatures.maxNotes) {
            let on = q10(frameMs(n.onsetFrame) - phraseStartMs)
            let dur = q10(frameMs(n.b) + 10 - frameMs(n.onsetFrame))
            guard SingItBackFeatures.onRange.contains(on) else { continue }
            let p = Int((n.midi * 10).rounded())
            out.append(SingItBackSungNote(on: on, dur: max(10, min(10000, dur)),
                                          p: SingItBackFeatures.pitchRange.contains(p) ? p : 0,
                                          v: n.vowel?.rawValue ?? -1, c: n.confidence))
        }
        // Contour: 50 ms steps from 250 ms before the first voiced frame.
        let firstVoiced = frames.firstIndex { $0.midi > 0 }
        guard let fv = firstVoiced else {
            return SingItBackFeatures(notes: out, contourStart: 0, contourBase: 600, contour: [])
        }
        let startFrame = max(0, fv - 25)
        let lastVoiced = frames.lastIndex { $0.midi > 0 } ?? fv
        var raw: [Double] = []
        var f = startFrame
        while f <= lastVoiced && raw.count < SingItBackFeatures.maxContour {
            let voiced = (f..<min(frames.count, f + 5)).map { frames[$0].midi }.filter { $0 > 0 }
            raw.append(voiced.count >= 3 ? median(voiced) : 0)
            f += 5
        }
        let pitched = raw.filter { $0 > 0 }.sorted()
        // Base so the middle of the singing sits mid-range; half-semitone steps.
        let mid = pitched.isEmpty ? 60 : pitched[pitched.count / 2]
        let lowest = pitched.first ?? 60
        let baseMidi = max(24, min(lowest, mid - 15))
        let base = Int((baseMidi * 10).rounded())
        let contour = raw.map { m -> Int in
            guard m > 0 else { return 0 }
            let level = Int(((m * 10 - Double(base)) / 5).rounded()) + 1
            return max(1, min(SingItBackFeatures.contourLevels, level))
        }
        let cs = q10(frameMs(startFrame) - phraseStartMs)
        return SingItBackFeatures(notes: out, contourStart: max(-3000, min(15000, cs)), contourBase: base, contour: contour)
    }
}
