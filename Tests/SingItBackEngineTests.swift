import Accelerate
import XCTest
@testable import GameRoomLab

/// Sing It Back engine: phrases, the robot-choir synth, the analyzer (pitch, notes, vowels) and the deterministic score,
/// proven with the synthetic singer (other voices, keys, vibrato, sloppy timing, noise, wrong vowels / pitches).
final class SingItBackEngineTests: XCTestCase {
    typealias Voice = SingItBackVoice
    typealias A = SingItBackAnalyzer
    typealias Score = SingItBackScore

    private func phrase(_ seed: UInt64, _ round: Int, _ seat: Int = 0) -> SingItBackPhrase {
        SingItBackPhrases.phrase(seed: MatchSeed(seed), round: round, seat: seat)
    }

    private func midi(_ hz: Double) -> Double { 69 + 12 * log2(hz / 440) }

    /// Sings `p` with `style` (notes changed by `edit` first), analyses the audio and scores it.
    private func sing(_ p: SingItBackPhrase, _ style: Voice.Style, rate: Double = 16000,
                      edit: (inout [Voice.SungNote]) -> Void = { _ in }) -> (score: Score.Result, features: SingItBackFeatures) {
        var notes = Voice.performance(of: p, style: style)
        edit(&notes)
        let x = Voice.render(notes, style: style, sampleRate: rate)
        let f = A.analyze(samples: x, sampleRate: rate, phraseStartMs: Int(style.leadIn * 1000))
        XCTAssertTrue(f.isWellFormed)
        return (Score.score(f, phrase: p), f)
    }

    /// Someone else copying the phrase well: own voice type and key, wide vibrato, +-60 ms timing, mild noise, and
    /// formants that are not exactly the model's.
    private func copier(_ seed: UInt64) -> Voice.Style {
        var st: Voice.Style = [Voice.Style.man, .woman, .child][Int(seed % 3)]
        st.transpose = [5.0, -7, 3, -12, 0][Int(seed % 5)]
        st.vibratoDepth = 0.35
        st.jitterMs = 60
        st.noise = 0.05
        st.formantJitter = 0.06
        st.glideMs = 100
        st.seed = seed
        return st
    }

    // MARK: - Phrases

    func testPhrasesAreOneSyllableWithALongGlide() {
        var differ = 0, bigJumps = 0, checked = 0, ups = 0, downs = 0, longest = 0
        for seed in UInt64(1)...200 {
            // One syllable per round, a different vowel each round; round 1 opens with an easy one.
            let syl = (0..<3).map { phrase(seed, $0).syllable }
            XCTAssertEqual(Set(syl.map(\.vowel)).count, 3, "seed \(seed)")
            XCTAssertTrue([.ah, .ee, .oo].contains(syl[0].vowel))
            for r in 0..<3 {
                let a = phrase(seed, r, 0), b = phrase(seed, r, 1)
                let spec = SingItBackPhrases.specs[r]
                XCTAssertEqual(a, phrase(seed, r, 0))
                // The template (syllable, tempo, rhythm, slides, the glide's shape) is shared; the melody is each seat's own.
                XCTAssertEqual(a.bpm, b.bpm)
                XCTAssertEqual(a.syllable, b.syllable)
                XCTAssertEqual(a.notes.map(\.start), b.notes.map(\.start))
                XCTAssertEqual(a.notes.map(\.length), b.notes.map(\.length))
                XCTAssertEqual(a.notes.map(\.slide), b.notes.map(\.slide))
                XCTAssertEqual(a.notes.map { $0.legs.map { $0 > 0 } }, b.notes.map { $0.legs.map { $0 > 0 } })
                if a.notes != b.notes { differ += 1 }
                for p in [a, b] {
                    let n = p.notes.count
                    XCTAssertEqual(n, spec.count + 1)
                    XCTAssertEqual(Set(p.notes.map(\.syllable)).count, 1, "one sound per round")
                    XCTAssertEqual(p.syllable, syl[r])
                    XCTAssertTrue(spec.bpm.contains(p.bpm))
                    XCTAssertEqual(p.lowestTenths, p.root * 10, "the lowest point is semitone 0")
                    XCTAssertGreaterThanOrEqual(p.notes.map(\.semi).min()!, 0)
                    XCTAssertTrue(p.notes.allSatisfy { $0.length >= 2 })
                    for i in 1..<n { XCTAssertGreaterThanOrEqual(p.notes[i].start, p.notes[i - 1].start + p.notes[i - 1].length) }
                    // Held notes ("laaaa") among the melody.
                    XCTAssertGreaterThanOrEqual(p.notes.dropLast().filter { $0.length >= 6 }.count, spec.longNotes)
                    // The glide: last, long, the round's number of legs, its size, a breath before it.
                    let g = p.notes[n - 1]
                    XCTAssertEqual(p.glideIndex, n - 1)
                    XCTAssertTrue(p.notes.dropLast().allSatisfy { !$0.isGlide })
                    XCTAssertEqual(g.legs.count, spec.legs)
                    XCTAssertTrue((spec.glideMs.lowerBound - 120...spec.glideMs.upperBound + 120).contains(p.lengthMs(n - 1)), "\(p.lengthMs(n - 1))")
                    XCTAssertTrue((spec.legSize.lowerBound - 1...spec.legSize.upperBound + 1).contains(abs(g.legs[0])))
                    if g.legs.count == 2 {
                        XCTAssertNotEqual(g.legs[0] > 0, g.legs[1] > 0, "a double glide turns around")
                        XCTAssertGreaterThan(abs(g.legs[1]), abs(g.legs[0]))
                    }
                    if g.legs[0] > 0 { ups += 1 } else { downs += 1 }
                    XCTAssertGreaterThanOrEqual(g.start, p.notes[n - 2].start + p.notes[n - 2].length + 2)
                    XCTAssertLessThanOrEqual(p.range, 17, "singable")
                    // Fits the recording window, the 10 s contour and the message.
                    XCTAssertLessThanOrEqual(p.durationMs, 7500)
                    XCTAssertLessThanOrEqual((SingItBackRules.leadMs + p.durationMs + SingItBackRules.tailMs) / 50, SingItBackFeatures.maxContour)
                    longest = max(longest, p.durationMs)
                    if r > 0 {
                        checked += 1
                        if (1..<n - 1).contains(where: { abs(p.notes[$0].semi - p.notes[$0 - 1].semi) >= 5 }) { bigJumps += 1 }
                    }
                }
            }
        }
        print("SingItBack phrases: longest \(longest) ms, glides up \(ups) / down \(downs)")
        XCTAssertGreaterThan(differ, 590, "seats get their own notes")
        XCTAssertGreaterThan(bigJumps * 10, checked * 8, "R2/R3 have a big jump: \(bigJumps)/\(checked)")
        XCTAssertGreaterThan(ups, 400); XCTAssertGreaterThan(downs, 400)
        XCTAssertNotEqual(phrase(1, 2), phrase(2, 2))
        // Words on screen stretch on long notes, the glide most.
        let la = SingItBackSyllable.all.first { $0.text == "la" }!, bo = SingItBackSyllable.all.first { $0.text == "bo" }!
        let beep = SingItBackSyllable.all.first { $0.text == "beep" }!, no = SingItBackSyllable.all.first { $0.text == "no" }!
        XCTAssertEqual(la.display(ticks: 2), "la")
        XCTAssertEqual(la.display(ticks: 6), "laaa")
        XCTAssertEqual(la.display(ticks: 12), "laaaaa")
        XCTAssertEqual(la.display(ticks: 12, glide: true), "laaaaa")
        XCTAssertEqual(bo.display(ticks: 8), "bohhhh")
        XCTAssertEqual(no.display(ticks: 6), "nooo")
        XCTAssertEqual(beep.display(ticks: 6), "beeeep")
        // The glide's path: holds, slides, arrives at 85 %, holds.
        XCTAssertEqual(SingItBackPhrases.glidePath([8]).map(\.at), [0, 120, 850, 1000])
        XCTAssertEqual(SingItBackPhrases.glidePath([8]).map(\.tenths), [0, 0, 80, 80])
        XCTAssertEqual(SingItBackPhrases.glidePath([8, -12]).map(\.tenths), [0, 0, 80, 80, -40, -40])
        XCTAssertEqual(SingItBackPhrases.glideOffset([8], permille: 485), 40)
        XCTAssertEqual(SingItBackPhrases.glideSemis([8], at: 0.485), 4, accuracy: 0.01)
    }

    // MARK: - Pitch tracker

    func testPitchTrackerOnPureTones() {
        for hz in [80.0, 100, 150, 220, 330, 440, 660, 880, 1000] {
            for rate in [16000.0, 48000] {
                let x = (0..<Int(0.6 * rate)).map { Float(0.3 * sin(2 * Double.pi * hz * Double($0) / rate)) }
                let frames = A.track(A.prepare(x, sampleRate: rate))
                let voiced = frames.filter { $0.midi > 0 }
                XCTAssertGreaterThan(voiced.count, frames.count * 8 / 10, "\(hz) Hz voiced")
                let worst = voiced.map { abs($0.midi - midi(hz)) }.max() ?? 99
                XCTAssertLessThan(worst, 0.3, "\(hz) Hz @ \(rate)")
            }
        }
    }

    func testPitchTrackerOnSynthVoicesHasNoOctaveErrors() {
        var frames = 0, worst = 0.0
        for (vi, base) in [Voice.Style.man, .woman, .child].enumerated() {
            for (k, m) in stride(from: 40.0, through: 83.0, by: 4).enumerated() {      // 82 Hz ... 990 Hz
                var st = base
                st.vibratoDepth = 0; st.drift = 0; st.seed = UInt64(k + 1)
                let vowel = SingItBackVowel(rawValue: (k + vi) % 5)!
                let x = Voice.render([.init(onset: 0.25, duration: 0.5, midi: m, consonant: .none, vowel: vowel)], style: st, sampleRate: 16000)
                let tracked = A.track(A.prepare(x, sampleRate: 16000)).filter { $0.midi > 0 }
                XCTAssertGreaterThan(tracked.count, 35, "voiced frames at midi \(m)")
                for f in tracked { worst = max(worst, abs(f.midi - m)) }
                frames += tracked.count
            }
        }
        XCTAssertLessThan(worst, 0.3, "worst error over \(frames) frames")
    }

    func testLivePitchAndLevel() {
        let x = (0..<4800).map { Float(0.3 * sin(2 * Double.pi * 220 * Double($0) / 48000)) }
        XCTAssertEqual(A.livePitch(x[...], sampleRate: 48000) ?? 0, 57, accuracy: 0.3)
        XCTAssertNil(A.livePitch([Float](repeating: 0, count: 4800)[...], sampleRate: 48000))
        XCTAssertEqual(A.level(x[...]), Float(20 * log10(0.3 / 2.0.squareRoot())), accuracy: 0.5)
    }

    // MARK: - Vowels

    /// Five notes (one per vowel, varied consonants and pitches) per voice type and key; accuracy over all notes.
    private func vowelAccuracy(deviant: Bool, measured: Bool = false) -> Double {
        var ok = 0, all = 0
        let voices: [(Voice.Style, Double)] = [(.man, 43), (.woman, 53), (.child, 57)]
        for (vi, (base, low)) in voices.enumerated() {
            for (k, m) in stride(from: low, through: low + 16, by: 6).enumerated() {
                let order = (0..<5).map { ($0 + k + vi) % 5 }
                let consonants: [SingItBackConsonant] = [.b, .l, .m, .d, .k]
                let notes = order.enumerated().map { j, v in
                    Voice.SungNote(onset: 0.4 + Double(j) * 0.5, duration: 0.42, midi: m + [0, 3, -2, 5, 1][j],
                                   consonant: consonants[j], vowel: SingItBackVowel(rawValue: v)!)
                }
                var st = base
                st.seed = UInt64(10 * vi + k + 1)
                if measured { st.vowelTable = SingItBackFormants.measured[["men", "women", "children"][vi]] }
                if deviant {
                    st.formantJitter = 0.08; st.tilt += k % 2 == 0 ? 0.4 : -0.4; st.bandwidth = 1.4; st.noise = 0.05
                }
                let found = A.notes(samples: Voice.render(notes, style: st, sampleRate: 16000), sampleRate: 16000).notes
                for (j, v) in order.enumerated() {
                    all += 1
                    let due = Int(notes[j].onset * 1000)
                    let hit = found.min { abs(A.frameMs($0.onsetFrame) - due) < abs(A.frameMs($1.onsetFrame) - due) }
                    if hit?.vowel?.rawValue == v { ok += 1 }
                }
            }
        }
        return Double(ok) / Double(all)
    }

    func testVowelClassifierAcrossVoiceTypes() {
        let plain = vowelAccuracy(deviant: false)
        let deviant = vowelAccuracy(deviant: true)
        // Voices built from MEASURED formants of men, women and children (not the model table).
        let measured = vowelAccuracy(deviant: false, measured: true)
        let measuredDeviant = vowelAccuracy(deviant: true, measured: true)
        print("SingItBack vowel accuracy: model voices \(plain) / deviant \(deviant); measured voices \(measured) / deviant \(measuredDeviant)")
        XCTAssertGreaterThanOrEqual(plain, 0.93)
        XCTAssertGreaterThanOrEqual(deviant, 0.85)
        XCTAssertGreaterThanOrEqual(measured, 0.9)
        XCTAssertGreaterThanOrEqual(measuredDeviant, 0.85)
    }

    // MARK: - Scoring with the synthetic singer

    func testGoodCopiesScoreHigh() {
        var totals: [Int] = []
        for seed in UInt64(1)...6 {
            for r in 0..<3 {
                let p = phrase(seed &* 7919, r, Int(seed % 2))
                let rate = seed % 3 == 0 ? 48000.0 : 16000
                let s = sing(p, copier(seed), rate: rate).score
                XCTAssertGreaterThanOrEqual(s.total, 85, "seed \(seed) round \(r): \(s.pitch)/\(s.rhythm)/\(s.words)")
                totals.append(s.total)
            }
        }
        print("SingItBack good copies: min \(totals.min()!) avg \(totals.reduce(0, +) / totals.count)")
    }

    /// Adds a room: exponentially decaying noise tail (`rt60` s) at `wet` relative energy on top of the direct sound.
    private func room(_ x: [Float], rt60: Double, wet: Float) -> [Float] {
        let n = Int(rt60 * 16000)
        var rng = SeededRandom(raw: 5)
        var ir = (0..<n).map { i in Float(rng.jitter(1) * exp(-6.9 * Double(i) / Double(n))) }
        let e = ir.reduce(0) { $0 + $1 * $1 }.squareRoot()
        for i in ir.indices { ir[i] *= wet / e }
        ir[0] += 1
        var padded = [Float](repeating: 0, count: x.count + n - 1)
        padded.replaceSubrange((n - 1)..<(n - 1 + x.count), with: x)
        var out = [Float](repeating: 0, count: x.count)
        vDSP_conv(padded, 1, Array(ir.reversed()), 1, &out, 1, vDSP_Length(x.count), vDSP_Length(n))
        return out
    }

    func testGoodCopiesInAReverberantRoomStillScoreWell() {
        var totals: [Int] = []
        for seed in UInt64(1)...6 {
            for r in 0..<3 {
                let p = phrase(seed &* 6007, r, Int(seed % 2))
                let st = copier(seed)
                let x = room(Voice.render(Voice.performance(of: p, style: st), style: st, sampleRate: 16000), rt60: 0.4, wet: 0.5)
                totals.append(Score.score(A.analyze(samples: x, sampleRate: 16000, phraseStartMs: 400), phrase: p).total)
            }
        }
        print("SingItBack good copies in a room (RT60 0.4 s): min \(totals.min()!) avg \(totals.reduce(0, +) / totals.count)")
        XCTAssertGreaterThanOrEqual(totals.reduce(0, +) / totals.count, 85)
        XCTAssertGreaterThanOrEqual(totals.min()!, 60)
    }

    func testTranspositionAndLateStartDoNotMatter() {
        let p = phrase(42, 1)
        var base = Voice.Style.woman
        base.seed = 3
        var totals: [Int] = []
        for t in [0.0, 7, -12, -5] {
            var st = base; st.transpose = t
            totals.append(sing(p, st).score.total)
        }
        XCTAssertGreaterThanOrEqual(totals.min()!, 90, "\(totals)")
        XCTAssertLessThanOrEqual(totals.max()! - totals.min()!, 6, "\(totals)")
        // The whole phrase 600 ms late (slow off the count-in): still on rhythm.
        var late = base; late.leadIn = 1.0
        let x = Voice.render(Voice.performance(of: p, style: late), style: late, sampleRate: 16000)
        let lateScore = Score.score(A.analyze(samples: x, sampleRate: 16000, phraseStartMs: 400), phrase: p)
        XCTAssertGreaterThanOrEqual(lateScore.rhythm, 90)
        XCTAssertEqual(Double(lateScore.offset), 600, accuracy: 80)
        // Dragging (15% slower, so the notes come later and later) costs rhythm, not pitch.
        var slow = base; slow.tempo = 0.85
        let sloppy = sing(p, slow).score
        XCTAssertLessThan(sloppy.rhythm, 85)
        XCTAssertGreaterThanOrEqual(sloppy.pitch, 80)
    }

    func testWrongVowelsLoseTheWords() {
        for seed in UInt64(1)...3 {
            for r in 1..<3 {
                let p = phrase(seed &* 104729, r)
                let s = sing(p, copier(seed)) { notes in
                    for i in notes.indices { notes[i].vowel = SingItBackVowel(rawValue: (notes[i].vowel.rawValue + 2 + i % 2) % 5)! }
                }.score
                XCTAssertLessThanOrEqual(s.words, 25, "seed \(seed) round \(r)")
                XCTAssertGreaterThanOrEqual(s.pitch, 85)
                // The sound is 15 % of the total.
                XCTAssertTrue((75...90).contains(s.total), "total \(s.total)")
            }
        }
    }

    func testRandomPitchesLoseThePitch() {
        var pitch: [Int] = [], rhythm: [Int] = []
        for seed in UInt64(1)...6 {
            for r in 1..<3 {
                let p = phrase(seed &* 15485863, r)
                let st = copier(seed)
                var rng = SeededRandom(raw: seed, stream: 9)
                let s = sing(p, st) { notes in
                    for i in notes.indices {
                        notes[i].midi = Double(p.root) + st.transpose + Double(rng.int(in: -12...12))
                        notes[i].legs = notes[i].legs.isEmpty ? [] : [rng.int(in: -12...12)]
                    }
                }.score
                pitch.append(s.pitch); rhythm.append(s.rhythm)
            }
        }
        let avg = pitch.reduce(0, +) / pitch.count
        print("SingItBack random pitches: pitch avg \(avg) max \(pitch.max()!)")
        XCTAssertLessThan(avg, 35)
        XCTAssertLessThan(pitch.max()!, 60)
        XCTAssertGreaterThan(rhythm.reduce(0, +) / rhythm.count, 55)
    }

    func testMonotoneHumScoresLow() {
        for seed in UInt64(1)...4 {
            for r in 0..<3 {
                let p = phrase(seed &* 31, r)
                var st = copier(seed)
                st.jitterMs = 0
                let s = sing(p, st) { notes in
                    let first = notes[0], last = notes[notes.count - 1]
                    notes = [.init(onset: first.onset, duration: last.onset + last.duration - first.onset, midi: first.midi,
                                   consonant: .m, vowel: .oo)]
                }.score
                XCTAssertLessThan(s.total, 40, "seed \(seed) round \(r)")
            }
        }
    }

    func testSilenceAndNoiseScoreNothing() {
        let p = phrase(7, 1)
        let silence = A.analyze(samples: [Float](repeating: 0, count: 64000), sampleRate: 16000)
        XCTAssertTrue(silence.notes.isEmpty)
        XCTAssertEqual(Score.score(silence, phrase: p).total, 0)
        XCTAssertEqual(Score.score(.empty, phrase: p).total, 0)
        for (k, amp) in [0.02, 0.3].enumerated() {
            var rng = SeededRandom(raw: UInt64(k + 1))
            let noise = (0..<80000).map { _ in Float(rng.jitter(amp)) }
            for rate in [16000.0, 48000] {
                let s = Score.score(A.analyze(samples: noise, sampleRate: rate), phrase: p)
                XCTAssertLessThan(s.total, 20, "noise \(amp) @ \(rate)")
            }
        }
    }

    func testHalfTheNotesMissingScoresAboutHalf() {
        for seed in UInt64(1)...4 {
            let r = 1 + Int(seed % 2)
            let p = phrase(seed &* 977, r)
            // Every other melody note left out (the glide is sung).
            let s = sing(p, copier(seed)) { notes in
                notes = notes.enumerated().filter { $0.offset % 2 == 0 || $0.offset == notes.count - 1 }.map(\.element)
            }.score
            let kept = p.notes.indices.filter { $0 % 2 == 0 || $0 == p.notes.count - 1 }
            let share = kept.reduce(0) { $0 + Score.weight(p.notes[$1]) } * 100 / p.notes.reduce(0) { $0 + Score.weight($1) }
            XCTAssertEqual(Double(s.total), Double(share), accuracy: 12, "seed \(seed): \(s.total) vs \(share)")
            XCTAssertEqual(Double(s.notes.filter { $0.sung < 0 }.count), Double(p.notes.count - kept.count), accuracy: 1)
        }
    }

    // MARK: - The glide

    /// The glide is scored from the sung contour: a good copy with it scores high; holding the note straight instead,
    /// leaving it out or droning gets no glide credit; silence is 0.
    func testTheGlideIsScored() {
        var good: [Int] = [], straight: [Int] = [], missing: [Int] = [], glides: [Int] = []
        for seed in UInt64(1)...6 {
            for r in 0..<3 {
                let p = phrase(seed &* 3571, r, Int(seed % 2))
                let st = copier(seed)
                let g = sing(p, st).score
                good.append(g.total); glides.append(g.glide)
                XCTAssertGreaterThanOrEqual(g.total, 85, "seed \(seed) r\(r): \(g.pitch)/\(g.rhythm)/\(g.words) glide \(g.glide)")
                XCTAssertGreaterThanOrEqual(g.glide, 75, "seed \(seed) r\(r)")
                // The glide sung as a straight held note: no glide credit at all.
                let held = sing(p, st) { notes in notes[notes.count - 1].legs = [] }.score
                straight.append(held.total)
                XCTAssertLessThanOrEqual(held.glide, 10, "seed \(seed) r\(r)")
                XCTAssertLessThanOrEqual(held.total, g.total - 18, "seed \(seed) r\(r): held \(held.total) vs \(g.total)")
                // Left out.
                let none = sing(p, st) { notes in notes.removeLast() }.score
                missing.append(none.total)
                XCTAssertEqual(none.glide, 0)
                XCTAssertLessThanOrEqual(none.total, g.total - 25, "seed \(seed) r\(r)")
                // The other way round (down instead of up): no credit either.
                let wrong = sing(p, st) { notes in notes[notes.count - 1].legs = notes[notes.count - 1].legs.map { -$0 } }.score
                XCTAssertLessThanOrEqual(wrong.glide, 20, "seed \(seed) r\(r)")
            }
        }
        func avg(_ v: [Int]) -> Int { v.reduce(0, +) / v.count }
        print("SingItBack glide: good avg \(avg(good)) (glide \(avg(glides))), held straight avg \(avg(straight)), left out avg \(avg(missing))")
        // Half the range: partial credit.
        let p = phrase(77, 1)
        let half = sing(p, copier(2)) { notes in notes[notes.count - 1].legs = notes[notes.count - 1].legs.map { $0 / 2 } }.score
        XCTAssertTrue((5...70).contains(half.glide), "half glide \(half.glide)")
    }

    /// A straight note where the glide should be earns NO glide credit, wherever it is held (the glide's start, its
    /// middle, its end, in another key), with or without vibrato — exactly (the contour math) and with the synthetic
    /// singer (every round, two voice set-ups, held at the start or jumped straight to the end).
    func testAStraightNoteGetsNoGlideCredit() {
        let p = glidePhrase()
        let first = exact(p, shift: 0).contour.indices.first { $0 * 50 + 25 >= 2700 }!
        func level(_ tenths: Int, base: Int) -> Int { (tenths - base + 2) / 5 + 1 }
        for shift in [0, 70, -50] {
            let f0 = exact(p, shift: shift)
            let real = Score.score(f0, phrase: p)
            XCTAssertEqual(real.glide, 100, "shift \(shift): the real glide")
            // Start (620), middle (660), end (700) of the slide up 8 st from semitone 2, + the key shift.
            for held in [620, 660, 700] {
                for vibrato in [0, 5, 10] {      // +-0, 0.5, 1 st wobble at 5 Hz (a 4-step period of 50 ms)
                    var f = f0
                    for k in first..<f.contour.count where f.contour[k] > 0 {
                        f.contour[k] = level(held + shift + [0, vibrato, 0, -vibrato][k % 4], base: f0.contourBase)
                    }
                    f.notes[4].p = held + shift
                    let what = "held \(held) shift \(shift) vibrato \(vibrato)"
                    let s = Score.score(f, phrase: p)
                    XCTAssertEqual(s.glide, 0, what)
                    XCTAssertEqual(s.notes[4].pitch, 0, what)
                    XCTAssertLessThanOrEqual(s.total, real.total - 30, what)
                    let g = Score.glide(Score.Contour(f), phrase: p, note: 4, offset: 0, shift: shift)
                    XCTAssertEqual(g.points, 0, "\(what): \(g)")
                }
            }
        }
        // The synthetic singer: the glide note sung straight (its start pitch, or jumped right to its end pitch).
        var worst = 0
        for seed in UInt64(1)...6 {
            for r in 0..<3 {
                let ph = phrase(seed &* 7919, r, Int(seed % 2))
                var st = copier(seed)
                st.vibratoDepth = [0.0, 0.35][Int(seed % 2)]
                let atStart = sing(ph, st) { notes in notes[notes.count - 1].legs = [] }.score
                let atEnd = sing(ph, st) { notes in
                    let last = notes.count - 1
                    notes[last].midi += Double(notes[last].legs.reduce(0, +))
                    notes[last].legs = []
                }.score
                worst = max(worst, atStart.glide, atEnd.glide)
                XCTAssertLessThanOrEqual(atStart.glide, 5, "seed \(seed) r\(r): held at the start")
                XCTAssertLessThanOrEqual(atEnd.glide, 5, "seed \(seed) r\(r): held at the end")
            }
        }
        print("SingItBack straight note: worst glide credit \(worst)")
    }

    func testRobotReplayOfARecordingSoundsLikeIt() {
        for seed in UInt64(1)...2 {
            let p = phrase(seed &* 61, 2)
            let st = copier(seed + 1)
            let (orig, f) = sing(p, st)
            var robot = Voice.Style.robot
            robot.choir = 1
            let replay = Voice.performance(of: f, leadIn: 0.4)
            XCTAssertFalse(replay.isEmpty)
            let x = Voice.render(replay, style: robot, sampleRate: 16000)
            let again = Score.score(A.analyze(samples: x, sampleRate: 16000, phraseStartMs: 400 - f.notes[0].on), phrase: p)
            XCTAssertGreaterThanOrEqual(again.total, orig.total - 15, "replay \(again.total) vs \(orig.total)")
        }
    }

    // MARK: - Score math (features only)

    /// Features that sing `p` exactly, `shift` tenths higher: its notes and a contour that follows every note (the
    /// glide's path included), silent in the rests.
    private func exact(_ p: SingItBackPhrase, shift: Int) -> SingItBackFeatures {
        let notes = p.notes.indices.map {
            SingItBackSungNote(on: p.onsetMs($0) / 10 * 10, dur: p.lengthMs($0) / 10 * 10, p: p.alignTenths($0) + shift,
                               v: p.notes[$0].vowel.rawValue, c: 9)
        }
        let base = p.lowestTenths + shift - 50
        let contour = stride(from: 0, to: p.durationMs, by: 50).map { t -> Int in
            guard let i = p.notes.indices.first(where: { p.onsetMs($0) <= t + 25 && t + 25 < p.onsetMs($0) + p.lengthMs($0) }) else { return 0 }
            return (p.pitchTenths(i, atMs: t + 25) + shift - base + 2) / 5 + 1
        }
        return SingItBackFeatures(notes: notes, contourStart: 0, contourBase: base, contour: contour)
    }

    /// 100 bpm (a tick is exactly 150 ms): la la la la (0 / 7 / 3 / 5 st, 600 ms each), a breath, then laaaaaa
    /// gliding up 8 st from semitone 2 (1800 ms: holds to 216 ms, slides to 1530 ms, holds).
    private func glidePhrase(legs: [Int] = [8]) -> SingItBackPhrase {
        let la = SingItBackSyllable.index(of: "la")
        return SingItBackPhrase(round: 0, bpm: 100, root: 60, notes: [
            SingItBackNote(syllable: la, semi: 0, start: 0, length: 4, slide: false),
            SingItBackNote(syllable: la, semi: 7, start: 4, length: 4, slide: false),
            SingItBackNote(syllable: la, semi: 3, start: 8, length: 4, slide: false),
            SingItBackNote(syllable: la, semi: 5, start: 12, length: 4, slide: false),
            SingItBackNote(syllable: la, semi: 2, start: 18, length: 12, slide: false, legs: legs),
        ])
    }

    func testScoreMathIsExactAndDeterministic() {
        let p = glidePhrase()
        XCTAssertEqual((0..<5).map { p.onsetMs($0) }, [0, 600, 1200, 1800, 2700])
        XCTAssertEqual(p.lengthMs(4), 1800)
        // Weights: 4 notes x 1 + the glide x 3 = 7.
        XCTAssertEqual(p.notes.map { Score.weight($0) }, [1, 1, 1, 1, 3])
        var f = exact(p, shift: 70)
        var s = Score.score(f, phrase: p)
        XCTAssertEqual([s.total, s.pitch, s.rhythm, s.words, s.glide, s.shift, s.offset, s.extras], [100, 100, 100, 100, 100, 70, 0, 0])
        // One note 1.5 semitones sharp: 600 of 1000 pitch points for it.
        // pitch 6600 of 7000, rhythm = sound = 7000: (55 * 6600 + 30 * 7000 + 15 * 7000) / 100 / 7 = 968 permille.
        f.notes[2].p += 15
        s = Score.score(f, phrase: p)
        XCTAssertEqual(s.shift, 70)
        XCTAssertEqual(s.notes[2].pitchError, 15)
        XCTAssertEqual([s.total, s.pitch, s.rhythm, s.words, s.glide], [97, 94, 100, 100, 100])
        // ...and one 300 ms late: 526 rhythm points for it. (363000 + 30 * 6526 + 105000) / 100 / 7 = 948.
        f.notes[3].on += 300
        s = Score.score(f, phrase: p)
        XCTAssertEqual(s.notes[3].timing, 300)
        XCTAssertEqual([s.total, s.pitch, s.rhythm, s.words], [95, 94, 93, 100])
        // ...and a neighbouring vowel on note 0 (oh for ah: 350), a far one on note 1 (ee for ah: 0).
        // sound 5350: (363000 + 195780 + 15 * 5350) / 100 / 7 = 912.
        f.notes[0].v = SingItBackVowel.oh.rawValue
        f.notes[1].v = SingItBackVowel.ee.rawValue
        s = Score.score(f, phrase: p)
        XCTAssertEqual([s.total, s.pitch, s.rhythm, s.words], [91, 94, 93, 76])
        // Same features -> same result, also after the URL round trip.
        let packed = f.packed()
        XCTAssertEqual(Score.score(SingItBackFeatures(packed: packed)!, phrase: p), s)
        XCTAssertEqual(Score.score(f, phrase: p), s)
        // Spamming extra notes is penalised.
        var spam = exact(p, shift: 0)
        for i in 0..<12 { spam.notes.append(SingItBackSungNote(on: 40 + i * 150, dur: 120, p: 480 + 20 * (i % 3), v: i % 5, c: 9)) }
        spam.notes.sort { $0.on < $1.on }
        let spammed = Score.score(spam, phrase: p)
        XCTAssertEqual(spammed.extras, 12)
        XCTAssertEqual(spammed.total, 50)       // 11 over the allowance: x0.5 (the floor)
        // Pieces of a held note at its own pitch (heard in parts / an echo), or of the glide, are not extra notes.
        var pieces = exact(p, shift: 0)
        for i in 0..<4 { pieces.notes.append(SingItBackSungNote(on: p.onsetMs(i) + 300, dur: 200, p: p.pitchTenths(i) + 4, v: 2, c: 9)) }
        for k in 1...3 { pieces.notes.append(SingItBackSungNote(on: 2700 + 400 * k, dur: 300, p: p.pitchTenths(4, atMs: 2700 + 400 * k), v: 2, c: 9)) }
        pieces.notes.sort { $0.on < $1.on }
        XCTAssertEqual(Score.score(pieces, phrase: p).extras, 0)
        XCTAssertEqual(Score.score(pieces, phrase: p).total, 100)
    }

    /// The glide's points from the contour, exactly: held straight, left out, the wrong way, half of it, late,
    /// choppy, sung legato from the note before.
    func testGlideMath() {
        let p = glidePhrase()
        let good = exact(p, shift: 0)
        let first = good.contour.indices.first { $0 * 50 + 25 >= 2700 }!        // contour step where the glide starts
        func with(_ edit: (inout [Int]) -> Void) -> SingItBackFeatures {
            var f = good
            edit(&f.contour)
            return f
        }
        func level(_ tenths: Int) -> Int { (tenths - good.contourBase + 2) / 5 + 1 }
        // Held straight at its start pitch: 0 points (no range), its rhythm + sound gated to 30 %.
        // (55 * 4000 + 30 * 4900 + 15 * 4900) / 100 / 7 = 629.
        let held = Score.score(with { c in for k in first..<c.count { c[k] = level(620) } }, phrase: p)
        XCTAssertEqual([held.total, held.glide, held.notes[4].pitch], [63, 0, 0])
        // Left out (no note, no contour): 4000 of 7000 everywhere -> 571.
        var none = good
        none.notes.removeLast()
        none.contour.removeLast(none.contour.count - first)
        let left = Score.score(none, phrase: p)
        XCTAssertEqual([left.total, left.glide], [57, 0])
        XCTAssertEqual(left.notes[4].sung, -1)
        // The wrong way (down 8 instead of up).
        let wrong = Score.score(exact(glidePhrase(legs: [-8]), shift: 0), phrase: p)
        XCTAssertEqual(wrong.glide, 0)
        // Half the range: some credit, not much.
        let half = Score.score(exact(glidePhrase(legs: [4]), shift: 0), phrase: p)
        XCTAssertTrue((10...60).contains(half.glide), "half \(half.glide)")
        // Overshooting a bit (up 10 instead of 8) still reads as the glide.
        XCTAssertGreaterThanOrEqual(Score.score(exact(glidePhrase(legs: [10]), shift: 0), phrase: p).glide, 70)
        // Late by 300 ms (the note and its contour): the glide keeps its points, the rhythm pays.
        var late = good
        late.notes[4].on += 300
        late.contour = Array(good.contour[..<first]) + [0, 0, 0, 0, 0, 0] + Array(good.contour[first...])
        let l = Score.score(late, phrase: p)
        XCTAssertEqual(l.glide, 100)
        XCTAssertEqual(l.notes[4].rhythm, 526)
        // Choppy: three 3-semitone jumps (a staircase of held notes) is no glide: 3 breaks, and no gradual movement.
        let c = Score.Contour(with { c in
            for k in first..<c.count where c[k] > 0 {
                let t = k * 50 + 25
                c[k] = level(620 + min(90, max(0, (t - 2900) / 330 * 30)))
            }
        })
        let choppy = Score.glide(c, phrase: p, note: 4, offset: 0, shift: 0)
        XCTAssertEqual(choppy.smooth, 0)
        XCTAssertEqual(choppy.points, 0)
        // A smooth glide with one tracker slip (an octave up for 150 ms) keeps its points; a fifth-and-octave slip
        // (two jumps, one is free) costs 30 %.
        let slip = Score.glide(Score.Contour(with { c in for k in (first + 12)..<(first + 15) { c[k] += 24 } }), phrase: p, note: 4, offset: 0, shift: 0)
        XCTAssertEqual(slip.points, 1000)
        let fifth = Score.glide(Score.Contour(with { c in for k in (first + 12)..<(first + 15) { c[k] += 36 } }), phrase: p, note: 4, offset: 0, shift: 0)
        XCTAssertEqual(fifth.smooth, 700)
        // Sung legato from the note before (no note of its own): the contour still earns the glide's pitch.
        var legato = good
        legato.notes.removeLast()
        legato.notes[3].dur = 4500 - 1800
        let lg = Score.score(legato, phrase: p)
        XCTAssertEqual(lg.glide, 100)
        XCTAssertEqual(lg.notes[4].sung, -1)
        XCTAssertGreaterThan(lg.total, left.total + 20)
    }

    func testBotImitationsAreWellFormedAndFollowSkill() {
        var good: [Int] = [], bad: [Int] = []
        for seed in UInt64(1)...40 {
            let p = phrase(seed, Int(seed % 3))
            var rng = SeededRandom(raw: seed)
            let a = SingItBackFeatures.imitation(of: p, skill: 1, rng: &rng)
            let b = SingItBackFeatures.imitation(of: p, skill: 0.1, rng: &rng)
            for f in [a, b] {
                XCTAssertTrue(f.isWellFormed)
                XCTAssertEqual(SingItBackFeatures(packed: f.packed()), f)
            }
            good.append(Score.score(a, phrase: p).total); bad.append(Score.score(b, phrase: p).total)
        }
        XCTAssertGreaterThanOrEqual(good.min()!, 90)
        XCTAssertLessThan(bad.reduce(0, +) / bad.count, 70)
        var r1 = SeededRandom(raw: 9), r2 = SeededRandom(raw: 9)
        XCTAssertEqual(SingItBackFeatures.imitation(of: phrase(5, 2), skill: 0.6, rng: &r1),
                       SingItBackFeatures.imitation(of: phrase(5, 2), skill: 0.6, rng: &r2))
    }

    func testHostileFeaturesNeverTrap() {
        let p = phrase(3, 2)
        let wild = [Int.max, Int.min, 0, -1, 999_999_999]
        var notes: [SingItBackSungNote] = []
        for i in 0..<30 {
            notes.append(SingItBackSungNote(on: wild[i % 5], dur: wild[(i + 1) % 5], p: wild[(i + 2) % 5], v: wild[(i + 3) % 5], c: wild[(i + 4) % 5]))
        }
        let f = SingItBackFeatures(notes: notes, contourStart: Int.min, contourBase: Int.max, contour: [Int.max, Int.min])
        XCTAssertFalse(f.isWellFormed)
        let s = Score.score(f, phrase: p)
        XCTAssertTrue((0...100).contains(s.total))
        _ = f.packed()
        _ = Voice.performance(of: SingItBackFeatures(notes: [notes[2]], contourStart: 0, contourBase: 0, contour: [63]))
        for text in ["", "A", "B", "AAAAAA", String(repeating: "_", count: 400), "A!!", "AEsAAA" + String(repeating: "/", count: 7), "AEsAAB"] {
            if let g = SingItBackFeatures(packed: text) { XCTAssertTrue(g.isWellFormed, text) }
        }
        XCTAssertNil(SingItBackFeatures(packed: "AEsAAB"))      // says 1 note, has none
        XCTAssertNil(SingItBackFeatures(packed: "BEsAAA"))      // unknown version
    }

    func testFeaturesRoundTripAndFitInTheMessage() {
        // A whole match: R1-R3 for both seats, as the Move would carry them.
        var moves: [[String: Any]] = []
        for r in 0..<3 {
            for seat in 0..<2 {
                let p = phrase(2024, r, seat)
                var st = copier(UInt64(seat + 1))
                st.tail = 1.5
                let f = sing(p, st).features
                let text = f.packed()
                XCTAssertEqual(SingItBackFeatures(packed: text), f)
                XCTAssertLessThanOrEqual(text.count, 1 + 5 + SingItBackFeatures.maxNotes * 7 + SingItBackFeatures.maxContour)
                moves.append(["r": r * 2 + seat, "f": text])
            }
        }
        func urlChars(_ moves: [[String: Any]]) -> Int {
            let json = try! JSONSerialization.data(withJSONObject: ["m": moves])
            return Base64URL.encode(Zlib.compress(json)).count
        }
        let typical = urlChars(moves)
        // Worst case: 6 moves with 24 notes + a full 10 s contour each, random content.
        var rng = SeededRandom(raw: 77)
        var worst: [[String: Any]] = []
        for k in 0..<6 {
            var notes: [SingItBackSungNote] = []
            for i in 0..<SingItBackFeatures.maxNotes {
                notes.append(SingItBackSungNote(on: i * 400 + 10 * rng.int(30), dur: 10 * (1 + rng.int(60)), p: 400 + rng.int(400), v: rng.int(5), c: rng.int(10)))
            }
            let f = SingItBackFeatures(notes: notes, contourStart: -250, contourBase: 480,
                                       contour: (0..<SingItBackFeatures.maxContour).map { _ in rng.int(64) })
            XCTAssertTrue(f.isWellFormed)
            XCTAssertEqual(SingItBackFeatures(packed: f.packed()), f)
            worst.append(["r": k, "f": f.packed()])
        }
        let maximal = urlChars(worst)
        print("SingItBack features in the URL: typical match \(typical) chars, worst case \(maximal) chars")
        XCTAssertLessThan(typical, 1600)
        XCTAssertLessThan(maximal, 2700)
    }
}
