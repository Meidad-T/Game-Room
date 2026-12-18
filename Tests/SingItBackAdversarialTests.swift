import XCTest
@testable import GameRoomLab

/// Sing It Back scoring against adversarial / awkward inputs (synthetic): a talker reading the words on one pitch, a
/// whistle, singing an octave off, clipped (too loud) and very quiet input, background music, a closed-mouth hum.
final class SingItBackAdversarialTests: XCTestCase {
    typealias Voice = SingItBackVoice
    typealias A = SingItBackAnalyzer
    typealias Score = SingItBackScore

    private func phrase(_ seed: UInt64, _ round: Int, _ seat: Int = 0) -> SingItBackPhrase {
        SingItBackPhrases.phrase(seed: MatchSeed(seed), round: round, seat: seat)
    }

    private func copier(_ seed: UInt64) -> Voice.Style {
        var st: Voice.Style = [Voice.Style.man, .woman, .child][Int(seed % 3)]
        st.transpose = [5.0, -7, 3, -12, 0][Int(seed % 5)]
        st.vibratoDepth = 0.35
        st.jitterMs = 50
        st.noise = 0.05
        st.formantJitter = 0.06
        st.glideMs = 100
        st.seed = seed
        return st
    }

    private func score(_ x: [Float], _ p: SingItBackPhrase, lead: Double = 0.4, rate: Double = 16000) -> Score.Result {
        let f = A.analyze(samples: x, sampleRate: rate, phraseStartMs: Int(lead * 1000))
        XCTAssertTrue(f.isWellFormed)
        return Score.score(f, phrase: p)
    }

    /// Additive tone with `harmonics` (1/k), following (onset s, duration s, midi) notes with 15 ms fades.
    private func tones(_ notes: [(Double, Double, Double)], harmonics: Int, amp: Float, rate: Double = 16000,
                       length: Double? = nil) -> [Float] {
        let end = length ?? ((notes.map { $0.0 + $0.1 }.max() ?? 0) + 0.4)
        var x = [Float](repeating: 0, count: Int(end * rate))
        for (on, dur, midi) in notes {
            let hz = 440 * pow(2, (midi - 69) / 12)
            let a = Int(on * rate), b = min(x.count, Int((on + dur) * rate))
            guard b > a else { continue }
            let fade = Int(0.015 * rate)
            var phase = 0.0
            for i in a..<b {
                let k = i - a, left = b - i
                let env = Float(min(1, Double(min(k, left)) / Double(fade)))
                phase += 2 * Double.pi * hz / rate
                var v = 0.0
                for h in 1...harmonics where Double(h) * hz < rate / 2 { v += sin(phase * Double(h)) / Double(h) }
                x[i] += amp * env * Float(v)
            }
        }
        return x
    }

    // MARK: - Score math of the guards (features only, exact)

    func testPitchGateAndMelodyFactorMath() {
        func syl(_ t: String) -> Int { SingItBackSyllable.all.firstIndex { $0.text == t }! }
        // 100 bpm (a tick = 150 ms): 600 / 670 / 630 / 650 tenths.
        let p = SingItBackPhrase(round: 0, bpm: 100, root: 60, notes: [
            SingItBackNote(syllable: syl("la"), semi: 0, start: 0, length: 4, slide: false),
            SingItBackNote(syllable: syl("beep"), semi: 7, start: 4, length: 4, slide: false),
            SingItBackNote(syllable: syl("boo"), semi: 3, start: 8, length: 4, slide: false),
            SingItBackNote(syllable: syl("bo"), semi: 5, start: 12, length: 4, slide: false),
        ])
        func take(_ pitches: [Int]) -> SingItBackFeatures {
            SingItBackFeatures(notes: p.notes.indices.map {
                SingItBackSungNote(on: p.onsetMs($0), dur: 500, p: pitches[$0], v: p.notes[$0].vowel.rawValue, c: 9)
            }, contourStart: 0, contourBase: 500, contour: [])
        }
        XCTAssertEqual(Score.pitchGate(1000), 1000)
        XCTAssertEqual(Score.pitchGate(500), 1000)
        XCTAssertEqual(Score.pitchGate(200), 580)
        XCTAssertEqual(Score.pitchGate(0), 300)
        // One note 2.5 st off (200 pitch points): its rhythm + sound count 58 % in the total.
        // pitch 3200, gated rhythm = gated sound = 3580: (55 * 3200 + 30 * 3580 + 15 * 3580) / 100 / 4 = 842 permille.
        let off = Score.score(take([670, 765, 700, 720]), phrase: p)
        XCTAssertEqual([off.total, off.pitch, off.rhythm, off.words, off.shift, off.glide], [84, 80, 100, 100, 70, -1])
        // A drone on one pitch, right sound, right rhythm. Shift -20 (lower median); errors 5 / -2 / 2 / 0 st ->
        // 0 / 400 / 400 / 1000 points, x0.4 (flat line) = 0 / 160 / 160 / 400 -> pitch 18; gates 300 / 524 / 524 / 860
        // -> gated rhythm = gated sound = 2208: (55 * 720 + 45 * 2208) / 100 / 4 = 347 permille.
        let drone = Score.score(take([630, 630, 630, 630]), phrase: p)
        XCTAssertEqual([drone.total, drone.pitch, drone.rhythm, drone.words, drone.shift], [35, 18, 100, 100, -20])
        // The same tune sung right scores 100 (no guard kicks in).
        XCTAssertEqual(Score.score(take([600, 670, 630, 650]), phrase: p).total, 100)
    }

    // MARK: - Synthetic singers

    /// Reading the words out loud in rhythm, on one speaking pitch (no melody): the words and rhythm are right, the
    /// tune isn't. That's not singing it back: well under a real copy, and far from the top verdicts.
    func testMonotoneTalkerReadingTheWordsScoresLow() {
        var totals: [Int] = []
        for seed in UInt64(1)...6 {
            for r in 0..<3 {
                let p = phrase(seed &* 7717, r, Int(seed % 2))
                var st = copier(seed)
                st.vibratoDepth = 0.05
                st.glideMs = 30
                st.jitterMs = 30
                let speak = Double([50, 57, 62][Int(seed % 3)])   // man / woman / child speaking pitch
                let s = score(Voice.render({
                    var notes = Voice.performance(of: p, style: st)
                    for i in notes.indices {
                        notes[i].midi = speak - 0.25 * Double(i % 4)       // a little declination, no tune
                        notes[i].duration = min(notes[i].duration, 0.22)   // spoken syllables are short
                        notes[i].slide = false
                        notes[i].legs = []                                 // ...and no glide
                    }
                    return notes
                }(), style: st, sampleRate: 16000), p)
                totals.append(s.total)
                print("SingItBack talker seed \(seed) r\(r): \(s.total) (\(s.pitch)/\(s.rhythm)/\(s.words))")
            }
        }
        print("SingItBack monotone talker: max \(totals.max()!) avg \(totals.reduce(0, +) / totals.count)")
        XCTAssertLessThan(totals.max()!, 60)
        XCTAssertLessThan(totals.reduce(0, +) / totals.count, 50)
    }

    /// Whistling the tune (a nearly pure tone, 2 octaves up): pitch + rhythm can be right, but there are no words.
    func testWhistleGetsNoWords() {
        for seed in UInt64(1)...4 {
            for r in 0..<3 {
                let p = phrase(seed &* 3301, r)
                let up = Double([24, 19, 26, 21][Int(seed % 4)])
                let notes = p.notes.indices.map { i in
                    (0.4 + Double(p.onsetMs(i)) / 1000, Double(p.lengthMs(i)) / 1000 * 0.9, Double(p.alignTenths(i)) / 10 + up)
                }
                let s = score(tones(notes, harmonics: 1, amp: 0.3), p)
                print("SingItBack whistle seed \(seed) r\(r): \(s.total) (\(s.pitch)/\(s.rhythm)/\(s.words))")
                XCTAssertLessThanOrEqual(s.words, 10, "seed \(seed) r\(r)")
                XCTAssertLessThanOrEqual(s.total, 78)
            }
        }
    }

    /// A closed-mouth hum of the right tune ("mmm"): the tune is right, the words aren't sung.
    func testHummingTheTuneGetsFewWords() {
        var words: [Int] = []
        for seed in UInt64(1)...12 where words.count < 8 {
            for r in 0..<3 where words.count < 8 {
                let p = phrase(seed &* 2203, r)
                // "mmm" sounds like oo (and its neighbour oh): a hum on a "boo" round IS the sound.
                guard p.syllable.vowel.rawValue <= SingItBackVowel.ah.rawValue else { continue }
                let st = copier(seed)
                var notes = Voice.performance(of: p, style: st)
                for i in notes.indices { notes[i].consonant = .m; notes[i].coda = .none }
                // The nasal murmur all the way through: a "vowel" with the m formants.
                var hum = st
                hum.vowelTable = Array(repeating: SingItBackFormants.nasalM, count: 5)
                let s = score(Voice.render(notes, style: hum, sampleRate: 16000), p)
                print("SingItBack hum seed \(seed) r\(r): \(s.total) (\(s.pitch)/\(s.rhythm)/\(s.words))")
                words.append(s.words)
                XCTAssertGreaterThanOrEqual(s.pitch, 70, "the tune is right")
            }
        }
        XCTAssertLessThanOrEqual(words.reduce(0, +) / words.count, 40)
    }

    /// The whole phrase an octave up or down is the same tune: the score doesn't care.
    func testOctaveOffScoresLikeInKey() {
        for seed in UInt64(1)...3 {
            let p = phrase(seed &* 811, 1 + Int(seed % 2))
            var st = Voice.Style.woman
            st.seed = seed
            let inKey = score(Voice.render(Voice.performance(of: p, style: st), style: st, sampleRate: 16000), p).total
            for t in [12.0, -12] {
                var o = st; o.transpose = t
                if t < 0 { o.formantScale = 1.0 }   // a man an octave under
                let s = score(Voice.render(Voice.performance(of: p, style: o), style: o, sampleRate: 16000), p)
                print("SingItBack octave \(t) seed \(seed): \(s.total) vs \(inKey)")
                XCTAssertGreaterThanOrEqual(s.total, 85)
                XCTAssertLessThanOrEqual(abs(s.total - inKey), 8)
            }
        }
    }

    /// Too loud: hard-clipped at full scale (x3 = a loud singer close to the phone; x6 = badly overdriven). The tune
    /// and rhythm survive; distortion costs some vowels when it's heavy.
    func testClippedInputStillScoresWell() {
        for gain: Float in [3, 6] {
            var totals: [Int] = []
            for seed in UInt64(1)...6 {
                let p = phrase(seed &* 4051, Int(seed % 3))
                let st = copier(seed)
                let x = Voice.render(Voice.performance(of: p, style: st), style: st, sampleRate: 48000).map { max(-1, min(1, $0 * gain)) }
                let s = score(x, p, rate: 48000)
                print("SingItBack clipped x\(gain) seed \(seed): \(s.total) (\(s.pitch)/\(s.rhythm)/\(s.words))")
                totals.append(s.total)
                XCTAssertGreaterThanOrEqual(s.pitch, gain < 4 ? 80 : 75, "x\(gain) seed \(seed)")
            }
            XCTAssertGreaterThanOrEqual(totals.min()!, gain < 4 ? 80 : 65, "x\(gain): \(totals)")
            XCTAssertGreaterThanOrEqual(totals.reduce(0, +) / totals.count, gain < 4 ? 88 : 78, "x\(gain): \(totals)")
        }
    }

    /// Very quiet input (far from the phone / a soft voice) over the mic's own noise floor (~-66 dBFS).
    func testQuietInputStillScores() {
        for (k, peak) in [Float(0.02), 0.006].enumerated() {
            var totals: [Int] = []
            for seed in UInt64(1)...4 {
                let p = phrase(seed &* 6151, 1 + Int(seed % 2))
                var st = copier(seed)
                st.noise = 0
                var x = Voice.render(Voice.performance(of: p, style: st), style: st, sampleRate: 16000)
                var rng = SeededRandom(raw: seed, stream: 31)
                for i in x.indices { x[i] = x[i] * peak / 0.5 + Float(rng.jitter(0.0008)) }
                totals.append(score(x, p).total)
            }
            print("SingItBack quiet peak \(peak): \(totals)")
            XCTAssertGreaterThanOrEqual(totals.min()!, k == 0 ? 80 : 60, "peak \(peak): \(totals)")
        }
    }

    /// Music in the room: a soft chord pad + bass under a good take still scores well; the music alone (another tune,
    /// on the beat) scores low.
    func testBackgroundMusic() {
        var withVoice: [Int] = [], alone: [Int] = []
        for seed in UInt64(1)...4 {
            let p = phrase(seed &* 9173, 1 + Int(seed % 2))
            let st = copier(seed)
            let voice = Voice.render(Voice.performance(of: p, style: st), style: st, sampleRate: 16000)
            // A different tune: chords every beat (3 tones, 6 harmonics) + a bass line.
            var rng = SeededRandom(raw: seed, stream: 77)
            let beat = 60.0 / Double(p.bpm)
            var notes: [(Double, Double, Double)] = []
            var t = 0.0
            while t < Double(voice.count) / 16000 {
                let root = Double(48 + rng.int(12))
                for iv in [0.0, 4, 7] { notes.append((t, beat * 0.95, root + 12 + iv)) }
                notes.append((t, beat * 0.95, root - 12))
                t += beat
            }
            let music = tones(notes, harmonics: 6, amp: 1, length: Double(voice.count) / 16000)
            func rms(_ v: [Float]) -> Float { (v.reduce(0) { $0 + $1 * $1 } / Float(max(1, v.count))).squareRoot() }
            let g = rms(voice) / max(1e-6, rms(music))
            let under = zip(voice, music).map { $0 + $1 * g * 0.3 }            // -10 dB under the voice
            withVoice.append(score(under, p).total)
            let m = score(music.map { $0 * g }, p)
            print("SingItBack music alone seed \(seed): \(m.total) (\(m.pitch)/\(m.rhythm)/\(m.words) glide \(m.glide)) notes \(m.notes.map { "\($0.pitch)/\($0.rhythm)/\($0.words)" })")
            alone.append(m.total)
        }
        print("SingItBack music: with a voice \(withVoice), music alone \(alone)")
        XCTAssertGreaterThanOrEqual(withVoice.min()!, 70)
        XCTAssertLessThan(alone.max()!, 45)   // never above "Interpretive dance": no voice, not this tune
    }
}
