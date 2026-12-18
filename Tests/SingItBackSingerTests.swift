import Accelerate
import AVFoundation
import XCTest
@testable import GameRoomLab

/// Sing It Back's demo SINGER: speech syllables (Apple's built-in voice) sung in tune with TD-PSOLA. Proven with the
/// game's own analyzer: every note's pitch, the vowels, the timing, determinism, the hum of a take, and the robot
/// fallback when there is no speech.
final class SingItBackSingerTests: XCTestCase {
    typealias S = SingItBackSinger
    typealias A = SingItBackAnalyzer

    private static var cache: (voice: String?, units: [Int: S.Unit])?

    /// All 17 syllables spoken + measured once (the speech engine runs on the main thread; waits with an expectation).
    private func units() throws -> [Int: S.Unit] {
        if let c = Self.cache {
            if c.units.isEmpty { throw XCTSkip("No speech voice on this system") }
            return c.units
        }
        let done = expectation(description: "speech")
        var got: (String?, [Int: SingItBackSpeech.Sample]) = (nil, [:])
        SingItBackSpeech.shared.samples(for: Array(0..<SingItBackSyllable.all.count)) { v, s in got = (v, s); done.fulfill() }
        wait(for: [done], timeout: 60)
        let u = SingItBackSpeech.shared.units(for: got.1, voice: got.0 ?? "")
        print("SingItBackSinger voice:", got.0 ?? "none", "samples:", got.1.count, "units:", u.count)
        Self.cache = (got.0, u)
        if u.isEmpty { throw XCTSkip("No speech voice on this system") }
        return u
    }

    private func phrase(_ seed: UInt64, _ round: Int, _ seat: Int = 0) -> SingItBackPhrase {
        SingItBackPhrases.phrase(seed: MatchSeed(seed), round: round, seat: seat)
    }

    /// Median analyzer pitch over 40-90 % of each note (the score's own window) minus the note's MIDI.
    private func pitchErrors(_ x: [Float], _ notes: [S.Note]) -> [Double] {
        let frames = A.track(A.prepare(x, sampleRate: S.rate))
        return notes.map { n in
            let a = (n.onset + 0.4 * n.duration) * 1000, b = (n.onset + 0.9 * n.duration) * 1000
            let v = frames.indices.filter { Double(A.frameMs($0)) >= a && Double(A.frameMs($0)) <= b && frames[$0].midi > 0 }
                .map { frames[$0].midi }.sorted()
            return v.isEmpty ? 99 : v[v.count / 2] - n.midi
        }
    }

    /// The glide's pitch along its slides (20-72 % of the note, before the overshoot / wobble) minus the eased path.
    private func glideErrors(_ x: [Float], _ n: S.Note, style: S.Style) -> [Double] {
        let frames = A.track(A.prepare(x, sampleRate: S.rate))
        return stride(from: 0.2, through: 0.72, by: 0.04).compactMap { u in
            let t = (n.onset + u * n.duration) * 1000
            let v = frames.indices.filter { abs(Double(A.frameMs($0)) - t) <= 15 && frames[$0].midi > 0 }.map { frames[$0].midi }.sorted()
            guard !v.isEmpty else { return 99 }
            return v[v.count / 2] - (n.midi + SingItBackPhrases.glideSemis(n.legs, at: u, ease: style.glideEase))
        }
    }

    /// Vowel the analyzer heard on each note (the detected note overlapping it most).
    private func vowels(_ x: [Float], _ notes: [S.Note]) -> [SingItBackVowel?] {
        let f = A.analyze(samples: x, sampleRate: S.rate, phraseStartMs: 0)
        return notes.map { n in
            let on = n.onset * 1000, off = (n.onset + n.duration) * 1000
            func overlap(_ s: SingItBackSungNote) -> Double { max(0, min(off, Double(s.on + s.dur)) - max(on, Double(s.on))) }
            guard let best = f.notes.max(by: { overlap($0) < overlap($1) }), overlap(best) > 0 else { return nil }
            return SingItBackVowel(rawValue: best.v)
        }
    }

    // MARK: - Speech syllables

    func testEverySyllableIsSpokenAndMeasured() throws {
        let u = try units()
        XCTAssertEqual(u.count, SingItBackSyllable.all.count, "every syllable renders + measures")
        for (i, unit) in u {
            let syl = SingItBackSyllable.at(i)
            XCTAssertGreaterThanOrEqual(unit.marks.count, 8, syl.text)
            XCTAssertTrue(unit.start <= unit.vowelOn && unit.vowelOn <= unit.nucA && unit.nucA < unit.nucB && unit.nucB <= unit.tailA
                          && unit.tailA <= unit.end && unit.end <= unit.x.count, syl.text)
            XCTAssertTrue((80...400).contains(unit.f0), "\(syl.text) f0 \(unit.f0)")
            if syl.coda != .none { XCTAssertGreaterThan(unit.end - unit.tailA, Int(S.rate * 0.05), "\(syl.text) keeps its coda") }
        }
    }

    // MARK: - The demo sings the exact notes, words you can hear

    func testDemoSingsEveryNoteInTuneWithTheRightVowels() throws {
        let u = try units()
        var report: [String] = []
        for preset in [S.Preset.opera, .chipmunk, .bear] {
            let st = S.style(preset)
            var errs: [Double] = [], ok = 0, total = 0, glides: [Int] = [], glideOK = 0, glideTotal = 0
            var bySyllable: [String: [Int]] = [:]
            for seed: UInt64 in [1, 2, 3, 7, 11, 400] {
                for round in 0..<3 {
                    let p = phrase(seed, round)
                    let notes = S.notes(of: p, style: st)
                    guard let x = S.render(notes, units: u, style: st) else { XCTFail("no render"); continue }
                    for (i, e) in pitchErrors(x, notes).enumerated() where notes[i].legs.isEmpty {
                        XCTAssertLessThanOrEqual(abs(e), 0.4, "\(preset.title) seed \(seed) R\(round + 1) note \(i): \(e) st")
                        errs.append(abs(e))
                    }
                    // The glide slides its path (eased), then wobbles: the game's own score of the demo's glide.
                    let g = notes.count - 1
                    for e in glideErrors(x, notes[g], style: st) {
                        XCTAssertLessThanOrEqual(abs(e), 0.6, "\(preset.title) seed \(seed) R\(round + 1) glide: \(e) st")
                    }
                    let f = A.analyze(samples: x, sampleRate: S.rate, phraseStartMs: Int(S.leadIn * 1000))
                    let sc = SingItBackScore.score(f, phrase: p)
                    glides.append(sc.glide)
                    XCTAssertGreaterThanOrEqual(sc.glide, 70, "\(preset.title) seed \(seed) R\(round + 1) demo glide")
                    // Vowels: on a MIXED version of the phrase (every syllable in turn). A phrase is one syllable now, and
                    // the analyzer fits one formant scale per recording: with a single vowel a cartoon voice's scale
                    // (Big Bear x0.84) and the vowel can trade places, which says nothing about the vowel being clear.
                    var mixed = p
                    for i in mixed.notes.indices { mixed.notes[i].syllable = (i * 7 + Int(seed) + round) % SingItBackSyllable.all.count }
                    let mixedNotes = S.notes(of: mixed, style: st)
                    guard let mx = S.render(mixedNotes, units: u, style: st) else { XCTFail("no render"); continue }
                    let heard = vowels(mx, mixedNotes)
                    for (n, v) in zip(mixedNotes, heard) {
                        let right = v == SingItBackSyllable.at(n.syllable).vowel
                        if n.legs.isEmpty { total += 1; if right { ok += 1 } } else { glideTotal += 1; if right { glideOK += 1 } }
                        bySyllable[SingItBackSyllable.at(n.syllable).text, default: [0, 0]][0] += right ? 1 : 0
                        bySyllable[SingItBackSyllable.at(n.syllable).text, default: [0, 0]][1] += 1
                    }
                }
            }
            errs.sort()
            let rate = Double(ok) / Double(max(1, total))
            report.append(String(format: "%@: pitch median %.3f max %.3f st, vowels %d/%d (%.0f%%), on the glides %d/%d, glide score min %d avg %d · %@",
                                 preset.title, errs[errs.count / 2], errs.last ?? 0, ok, total, rate * 100, glideOK, glideTotal,
                                 glides.min() ?? 0, glides.reduce(0, +) / max(1, glides.count),
                                 bySyllable.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value[0])/\($0.value[1])" }.joined(separator: ", ")))
            XCTAssertGreaterThanOrEqual(rate, 0.8, "\(preset.title) vowels \(ok)/\(total)")
        }
        print("SingItBackSinger demo:\n  " + report.joined(separator: "\n  "))
    }

    func testDemoKeepsTheRhythm() throws {
        let u = try units()
        for preset in [S.Preset.opera, .chipmunk, .bear] {
            let st = S.style(preset)
            for seed: UInt64 in [5, 400] {
                for round in 0..<3 {
                    let p = phrase(seed, round)
                    let notes = S.notes(of: p, style: st)
                    guard let x = S.render(notes, units: u, style: st) else { XCTFail("no render"); continue }
                    // Length: lead-in + the phrase + the tail (+ the reverb / last consonant).
                    let len = Double(x.count) / S.rate
                    let want = S.leadIn + Double(p.durationMs) / 1000 + st.tail
                    XCTAssertTrue(len >= want - 0.01 && len <= want + 0.35, "\(preset.title) length \(len) vs \(want)")
                    // Each note sounds through its length (voiced frames from 40 ms in to 50 ms before the end).
                    let frames = A.track(A.prepare(x, sampleRate: S.rate))
                    for (i, n) in notes.enumerated() {
                        let a = (n.onset + 0.04) * 1000, b = (n.onset + n.duration - 0.05) * 1000
                        let span = frames.indices.filter { Double(A.frameMs($0)) >= a && Double(A.frameMs($0)) <= b }
                        guard span.count >= 3 else { continue }
                        let voiced = span.filter { frames[$0].midi > 0 }.count
                        XCTAssertGreaterThanOrEqual(Double(voiced) / Double(span.count), 0.85, "\(preset.title) seed \(seed) R\(round + 1) note \(i) holds")
                    }
                    // Nothing before the first consonant, quiet in a rest (only the room / release).
                    let first = Int((notes[0].onset - 0.2) * S.rate)
                    XCTAssertLessThan(x[0..<max(1, first)].map(abs).max() ?? 0, 1e-4)
                }
            }
        }
    }

    func testRenderIsDeterministic() throws {
        let u = try units()
        for preset in [S.Preset.opera, .chipmunk, .bear] {
            let st = S.style(preset)
            let notes = S.notes(of: phrase(9, 2), style: st)
            let a = S.render(notes, units: u, style: st), b = S.render(notes, units: u, style: st)
            XCTAssertNotNil(a)
            XCTAssertEqual(a, b, preset.title)
        }
    }

    func testPresetsAreSharedPerRoundAndVaried() {
        var seen = Set<S.Preset>()
        for seed: UInt64 in 1...60 {
            let rounds = (0..<3).map { S.preset(seed: MatchSeed(seed), round: $0) }
            XCTAssertEqual(Set(rounds).count, 3, "three different voices per match")
            XCTAssertNotEqual(rounds[0], .robot, "the robot never sings first")
            XCTAssertEqual(rounds, (0..<3).map { S.preset(seed: MatchSeed(seed), round: $0) })
            seen.formUnion(rounds)
        }
        XCTAssertEqual(seen, Set(S.Preset.allCases))
        // The voices really differ: chipmunk higher, bear lower, opera at the demo key.
        let p = phrase(3, 1)
        let key = Double(p.root + p.notes[0].semi)
        XCTAssertGreaterThan(S.notes(of: p, style: S.style(.chipmunk))[0].midi, key + 4)
        XCTAssertLessThan(S.notes(of: p, style: S.style(.bear))[0].midi, key - 6)
        XCTAssertEqual(S.notes(of: p, style: S.style(.opera))[0].midi, key)
    }

    // MARK: - The friend's hum, re-sung with their syllables

    func testHumResingsTheTakesContourWithTheHeardVowels() throws {
        let u = try units()
        let p = phrase(21, 1)
        var st = SingItBackVoice.Style.man
        st.transpose = -5
        let take = SingItBackVoice.render(SingItBackVoice.performance(of: p, style: st), style: st, sampleRate: 16000)
        let f = A.analyze(samples: take, sampleRate: 16000, phraseStartMs: Int(st.leadIn * 1000))
        let score = SingItBackScore.score(f, phrase: p)
        for preset in [S.Preset.opera, .bear] {
            let vs = S.style(preset)
            let notes = S.notes(of: f, phrase: p, score: score, style: vs)
            let pitched = f.notes.filter { $0.p > 0 }
            XCTAssertLessThanOrEqual(notes.count, pitched.count)      // a glide heard in pieces is re-sung as one note
            XCTAssertGreaterThanOrEqual(notes.count, p.notes.count - 1)
            // Their syllables carry the vowel that was heard (the phrase's own syllable when it was right).
            for (n, sung) in zip(notes, pitched) where sung.v >= 0 {
                XCTAssertEqual(SingItBackSyllable.at(n.syllable).vowel.rawValue, sung.v)
            }
            guard let x = S.render(notes, units: u, style: vs) else { XCTFail("no hum"); continue }
            let t = S.transpose(vs, low: Double(pitched.map(\.p).min() ?? 600) / 10, high: Double(pitched.map(\.p).max() ?? 600) / 10)
            for (i, e) in pitchErrors(x, notes).enumerated() where abs(notes[i].duration - Double(pitched[i].dur) / 1000) < 0.001 {
                XCTAssertLessThanOrEqual(abs(e), 0.6, "\(preset.title) hum note \(i) \(e)")
                XCTAssertEqual(notes[i].midi, Double(pitched[i].p) / 10 + t, accuracy: 0.001)
            }
        }
        // A heard vowel picks a syllable with it, keeping the consonant when it can ("beep" sung "oh" -> "bo").
        let beep = SingItBackSyllable.all.firstIndex { $0.text == "beep" }!
        XCTAssertEqual(SingItBackSyllable.at(S.syllable(vowel: .oh, like: beep)).text, "bo")
        XCTAssertEqual(S.syllable(vowel: .ee, like: beep), beep)
        XCTAssertEqual(SingItBackSyllable.at(S.syllable(vowel: .ah, like: nil)).vowel, .ah)
    }

    // MARK: - Fallbacks and hostile input

    func testNoVoiceFallsBackWithoutCrashing() {
        SingItBackSpeech.shared.voiceOverride = { nil }
        defer { SingItBackSpeech.shared.voiceOverride = nil }
        let done = expectation(description: "no voice")
        SingItBackSpeech.shared.samples(for: [0, 5, 13]) { v, s in
            XCTAssertNil(v)
            XCTAssertTrue(s.isEmpty)
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        // No units -> no render (the stage sings with the robot choir instead).
        let p = phrase(1, 0)
        XCTAssertNil(S.render(S.notes(of: p, style: S.style(.opera)), units: [:], style: S.style(.opera)))
        XCTAssertFalse(SingItBackVoice.render(phrase: p, style: .robot, sampleRate: 24000).isEmpty)
        // Missing / silent / noisy / tiny "speech" is refused, never a crash.
        let syl = SingItBackSyllable.at(5)
        XCTAssertNil(S.unit(from: [], sampleRate: 22050, syllable: syl))
        XCTAssertNil(S.unit(from: [Float](repeating: 0, count: 22050), sampleRate: 22050, syllable: syl))
        XCTAssertNil(S.unit(from: [Float](repeating: 0.3, count: 500), sampleRate: 22050, syllable: syl))
        var rng = SeededRandom(raw: 7)
        let noise = (0..<22050).map { _ in Float(rng.unit() * 0.6 - 0.3) }
        XCTAssertNil(S.unit(from: noise, sampleRate: 22050, syllable: syl))
        XCTAssertNil(S.unit(from: [Float](repeating: .nan, count: 22050), sampleRate: 22050, syllable: syl))
        // A voice sample at another rate (48 kHz) is resampled and still sings in tune.
        let tone = SingItBackVoice.render([SingItBackVoice.SungNote(onset: 0.05, duration: 0.5, midi: 57, consonant: .l, vowel: .ah)],
                                          style: .woman, sampleRate: 48000)
        let unit = S.unit(from: tone, sampleRate: 48000, syllable: syl)
        XCTAssertNotNil(unit)
        if let unit {
            let notes = [S.Note(onset: 0.4, duration: 0.6, midi: 64, syllable: 5)]
            let x = S.render(notes, units: [5: unit], style: S.style(.opera))
            XCTAssertNotNil(x)
            if let x { XCTAssertLessThanOrEqual(abs(pitchErrors(x, notes)[0]), 0.4) }
        }
    }

    /// Writes the demo phrases (every voice, every round type) as WAV for listening (only when `SIB_WAV_DIR` is set,
    /// e.g. via `TEST_RUNNER_SIB_WAV_DIR=/some/dir xcodebuild test ...`): sib2_demo_<voice>_r<n>.wav.
    func testWriteDemoWAVsForListening() throws {
        guard let dir = ProcessInfo.processInfo.environment["SIB_WAV_DIR"] else { throw XCTSkip("SIB_WAV_DIR not set") }
        let u = try units()
        for round in 0..<3 {
            let p = phrase(1, round)
            for preset in S.Preset.allCases {
                let st = S.style(preset)
                let x = preset.usesSpeech ? S.render(S.notes(of: p, style: st), units: u, style: st)
                                          : SingItBackVoice.render(phrase: p, style: .robot, sampleRate: S.rate)
                guard let x else { XCTFail(preset.title); continue }
                let url = URL(fileURLWithPath: dir).appendingPathComponent("sib2_demo_\(preset.id)_r\(round + 1).wav")
                try SingItBackAudio.wav(x, sampleRate: S.rate).write(to: url)
                print("SingItBackSinger wav:", url.path, p.words.joined(separator: " "))
            }
        }
    }
}
