import XCTest
import AVFoundation
@testable import GameRoomLab

/// The core sound system (Shared/UI/GameSound*.swift, GameMusic*.swift, QuickSettingsView.swift): settings, the effect
/// library, the music engine rendered offline, live toggles, robustness and the quick settings row.
/// Under XCTest `GameSoundEngine.isOffline` is true: nothing touches audio hardware, tests render the mixer themselves.
/// When the directory /tmp/gr-sound-export exists, `testExportListeningSamples` writes WAVs there for a human to hear.
final class GameSoundTests: XCTestCase {
    private let rate = GameSoundMixer.sampleRate
    private var savedMusic = true, savedEffects = true, savedHaptics = true

    override func setUp() {
        super.setUp()
        savedMusic = GameSound.musicEnabled
        savedEffects = GameSound.effectsEnabled
        savedHaptics = Haptics.isEnabled
        GameSound.musicEnabled = true
        GameSound.effectsEnabled = true
        GameSoundEngine.shared.resetForTesting()
        _ = render(GameSoundEngine.shared.mixer, seconds: 0.02)
    }

    override func tearDown() {
        GameSoundEngine.shared.resetForTesting()
        GameSound.musicEnabled = savedMusic
        GameSound.effectsEnabled = savedEffects
        Haptics.isEnabled = savedHaptics
        super.tearDown()
    }

    // MARK: Helpers

    /// Renders `seconds` of `mixer` in 512-frame blocks (like the audio thread), returns (left, right).
    private func render(_ mixer: GameSoundMixer, seconds: Double, block: Int = 512,
                        each: ((Int) -> Void)? = nil) -> ([Float], [Float]) {
        let total = Int(seconds * rate)
        var l = [Float](repeating: 0, count: total), r = l
        var done = 0, blockIndex = 0
        let bl = UnsafeMutablePointer<Float>.allocate(capacity: block), br = UnsafeMutablePointer<Float>.allocate(capacity: block)
        defer { bl.deallocate(); br.deallocate() }
        while done < total {
            each?(blockIndex)
            let n = min(block, total - done)
            mixer.render(frames: n, left: bl, right: br)
            for i in 0..<n { l[done + i] = bl[i]; r[done + i] = br[i] }
            done += n
            blockIndex += 1
        }
        return (l, r)
    }

    private func rms(_ x: ArraySlice<Float>) -> Float {
        guard !x.isEmpty else { return 0 }
        var s: Double = 0
        for v in x { s += Double(v * v) }
        return Float(sqrt(s / Double(x.count)))
    }
    private func rms(_ x: [Float]) -> Float { rms(x[...]) }
    private func db(_ v: Float) -> Float { 20 * log10(max(v, 1e-9)) }

    private func musicMixer(_ track: GameMusicTrack, tempo: Double? = nil, intensity: Float) -> (GameSoundMixer, GameMusicSequencer) {
        let m = GameSoundMixer()
        let seq = GameMusicSequencer(bank: GameSoundEngine.shared.bank(track)!, tempo: tempo ?? track.baseTempo, intensity: intensity)
        m.send(.start(seq, fade: 0.01))
        return (m, seq)
    }

    /// Beat period (seconds) from the low band's onset autocorrelation, searched around `expected`.
    private func beatPeriod(_ x: [Float], expected: Double) -> Double {
        var lp: Float = 0, lp2: Float = 0
        let a = Float(1 - exp(-2 * Double.pi * 150 / rate))
        let hop = 256
        var env: [Float] = []
        var acc: Float = 0, n = 0
        for v in x {
            lp += a * (v - lp); lp2 += a * (lp - lp2)
            acc += lp2 * lp2; n += 1
            if n == hop { env.append(sqrt(acc / Float(hop))); acc = 0; n = 0 }
        }
        var onset = [Float](repeating: 0, count: env.count)
        for i in 1..<env.count { onset[i] = max(0, env[i] - env[i - 1]) }
        let exp = expected * rate / Double(hop)
        var best = 0, bestScore: Float = -1
        for lag in Int(exp * 0.7)...Int(exp * 1.4) {
            var s: Float = 0
            for i in 0..<(onset.count - lag) { s += onset[i] * onset[i + lag] }
            if s > bestScore { bestScore = s; best = lag }
        }
        return Double(best) * Double(hop) / rate
    }

    // MARK: Settings

    func testSettingsPersistAndNotify() {
        var posts = 0
        let token = NotificationCenter.default.addObserver(forName: GameSound.settingsDidChange, object: nil, queue: nil) { _ in posts += 1 }
        defer { NotificationCenter.default.removeObserver(token) }

        XCTAssertTrue(GameSound.musicEnabled)
        GameSound.musicEnabled = false
        XCTAssertFalse(GameSound.musicEnabled)
        XCTAssertEqual(SharedDefaults.store.object(forKey: "gr.music") as? Bool, false)
        GameSound.effectsEnabled = false
        XCTAssertEqual(SharedDefaults.store.object(forKey: "gr.soundEffects") as? Bool, false)
        Haptics.isEnabled = !savedHaptics
        XCTAssertEqual(SharedDefaults.store.object(forKey: "gr.haptics") as? Bool, !savedHaptics)
        XCTAssertEqual(posts, 3)
        GameSound.effectsEnabled = false            // no change: no post
        XCTAssertEqual(posts, 3)
        GameSound.musicEnabled = true
        GameSound.effectsEnabled = true
        Haptics.isEnabled = savedHaptics
        XCTAssertEqual(posts, 6)
    }

    // MARK: Effects

    func testEveryEffectRendersAudibleDeterministicBuffers() {
        for e in GameSoundEffect.allCases {
            let s = GameSoundEffectsRenderer.render(e)
            XCTAssertGreaterThan(s.rms, 0.02, "\(e) is (nearly) silent")
            XCTAssertLessThanOrEqual(s.peak, 0.91, "\(e) clips")
            XCTAssertGreaterThan(s.duration, 0.03, "\(e)")
            XCTAssertLessThan(s.duration, 2.0, "\(e) too long for an effect")
            XCTAssertEqual(abs(s.data[s.count - 1]), 0, accuracy: 0.001, "\(e) ends with a click")
            let again = GameSoundEffectsRenderer.render(e)
            XCTAssertEqual(again.count, s.count)
            XCTAssertTrue((0..<s.count).allSatisfy { s.data[$0] == again.data[$0] }, "\(e) not deterministic")
        }
    }

    func testPlayedEffectReachesTheMixerWithVariants() {
        let eng = GameSoundEngine.shared
        GameSound.play(.pop)
        GameSound.play(.pop)
        GameSound.play(.pop, volume: 0.5, pitch: 2, pan: -1)
        let (l, r) = render(eng.mixer, seconds: 0.3)
        XCTAssertGreaterThan(rms(l), 0.01)
        XCTAssertGreaterThan(rms(l), rms(r), "pan -1 leans left")
        XCTAssertEqual(GameSoundEffect.pop.variants.count, 5)
        XCTAssertEqual(GameSoundEffect.tick.variants, [1], "countdown ticks always sound the same")
    }

    func testVoicePoolCapsPolyphony() {
        let m = GameSoundMixer()
        let s = GameSoundEffectsRenderer.render(.win)
        for _ in 0..<80 { m.send(.play(s, gain: 0.2, step: 1, pan: 0, duck: 1)) }
        let (l, _) = render(m, seconds: 0.1)
        XCTAssertLessThanOrEqual(m.activeVoices, GameSoundMixer.voiceCount)
        XCTAssertGreaterThan(m.activeVoices, 40)
        XCTAssertLessThanOrEqual(l.map(abs).max() ?? 0, GameSoundMixer.ceiling, "the limiter keeps a pile-up below -1 dBFS")
    }

    /// Whatever piles up (every layer of the loudest track + big effects at double volume on top), no output sample
    /// reaches -1 dBFS; and the limiter is transparent below its knee.
    func testOutputNeverPassesMinusOneDBFS() {
        XCTAssertEqual(GameSoundMixer.limit(0.5), 0.5)
        XCTAssertEqual(GameSoundMixer.limit(-0.69), -0.69)
        XCTAssertLessThan(GameSoundMixer.limit(1000), 0.8913)
        XCTAssertLessThan(GameSoundMixer.limit(0.8), 0.8)
        var big: Float = 0
        for track in GameMusicTrack.allCases {
            let (m, _) = musicMixer(track, intensity: 1)
            let (l, r) = render(m, seconds: 4) { b in
                guard b % 15 == 0 else { return }
                for e in [GameSoundEffect.win, .bonk, .correct, .splash] {
                    m.send(.play(GameSoundEffectsRenderer.render(e), gain: e.gain * 2, step: 1, pan: 0, duck: 1))
                }
            }
            let peak = max(l.map(abs).max() ?? 0, r.map(abs).max() ?? 0)
            big = max(big, peak)
            XCTAssertLessThan(peak, 0.8913, "\(track): peak \(db(peak)) dBFS")
        }
        print("GameSound stress peak \(db(big)) dBFS")
    }

    // MARK: Music

    func testEveryTrackRendersMusicOffline() {
        for track in GameMusicTrack.allCases {
            let bank = GameSoundEngine.shared.bank(track)!
            XCTAssertLessThan(bank.bytes, 6_000_000, "\(track) bank too big for the Messages extension")
            let (m, seq) = musicMixer(track, intensity: 0.85)
            let (l, r) = render(m, seconds: 6)
            let level = db(rms(l[Int(rate)...]))
            XCTAssertGreaterThan(level, -32, "\(track) too quiet (\(level) dB)")
            XCTAssertLessThan(level, -9, "\(track) too loud (\(level) dB)")
            XCTAssertFalse(l.contains { !$0.isFinite } || r.contains { !$0.isFinite }, "\(track) NaN")
            XCTAssertLessThanOrEqual(l.map(abs).max() ?? 0, 1)
            // Stereo (panned hats / arps), and the step clock matches the tempo: 6 s at T BPM = 6 * T / 15 steps.
            XCTAssertNotEqual(rms(l), rms(r))
            XCTAssertEqual(Double(seq.stepsTriggered), 6 * track.baseTempo / 15, accuracy: 2, "\(track) step clock")
        }
    }

    func testQuizTempoIsAudibleAndControllable() {
        for bpm in [132.0, 150.0] {
            let (m, _) = musicMixer(.quiz, tempo: bpm, intensity: 0.8)
            let (l, _) = render(m, seconds: 8)
            let period = beatPeriod(Array(l[Int(rate)...]), expected: 60 / bpm)
            XCTAssertEqual(period, 60 / bpm, accuracy: 60 / bpm * 0.04, "beat at \(bpm) BPM")
        }
        // Live tempo change: steps speed up after setTempo.
        let (m, seq) = musicMixer(.quiz, tempo: 120, intensity: 0.5)
        _ = render(m, seconds: 2)
        let before = seq.stepsTriggered
        m.send(.tempo(160))
        _ = render(m, seconds: 4)
        let stepsPerSecond = Double(seq.stepsTriggered - before) / 4
        XCTAssertGreaterThan(stepsPerSecond, 120.0 / 15 * 1.2)
        XCTAssertEqual(seq.tempo, 160, accuracy: 1)
    }

    func testIntensityAddsLayersAndDropsQuickly() {
        let (lo, _) = render(musicMixer(.quiz, intensity: 0.1).0, seconds: 5)
        let (hi, _) = render(musicMixer(.quiz, intensity: 1).0, seconds: 5)
        XCTAssertGreaterThan(db(rms(hi)) - db(rms(lo)), 4, "full intensity is clearly bigger")
        // A drop (correct answer): layers leave within ~0.5 s.
        let (m, seq) = musicMixer(.quiz, intensity: 1)
        _ = render(m, seconds: 2)
        XCTAssertGreaterThan(seq.layerGain[MusicLayer.lead], 0.9)
        m.send(.intensity(0.2))
        _ = render(m, seconds: 0.6)
        XCTAssertLessThan(seq.layerGain[MusicLayer.lead], 0.05)
        XCTAssertGreaterThan(seq.layerGain[MusicLayer.chords], 0.9, "the bed stays")
    }

    func testCrossfadeBetweenTracksHasNoGap() {
        let m = GameSoundMixer()
        let quiz = GameMusicSequencer(bank: GameSoundEngine.shared.bank(.quiz)!, tempo: 132, intensity: 0.7)
        m.send(.start(quiz, fade: 0.05))
        _ = render(m, seconds: 1.5)
        m.send(.start(GameMusicSequencer(bank: GameSoundEngine.shared.bank(.lounge)!, tempo: 96, intensity: 0.7), fade: 1))
        let (l, _) = render(m, seconds: 2.5)
        for w in stride(from: 0, to: l.count - 4410, by: 4410) {
            XCTAssertGreaterThan(rms(l[w..<(w + 4410)]), 0.003, "silent gap at \(Double(w) / rate) s")
        }
        XCTAssertTrue(m.musicAlive)
    }

    func testManualRenderingModeEngineProducesAudio() throws {
        let engine = AVAudioEngine()
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2))
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 1024)
        let m = GameSoundMixer()
        let src = AVAudioSourceNode(format: format, renderBlock: GameSoundEngine.renderBlock(m))
        engine.attach(src)
        engine.connect(src, to: engine.mainMixerNode, format: format)
        try engine.start()
        m.send(.start(GameMusicSequencer(bank: GameSoundEngine.shared.bank(.party)!, tempo: 124, intensity: 0.8), fade: 0.01))
        m.send(.play(GameSoundEffectsRenderer.render(.go), gain: 0.6, step: 1, pan: 0, duck: 0.6))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 1024))
        var energy: Double = 0, frames = 0
        while frames < Int(rate * 2) {
            let status = try engine.renderOffline(1024, to: buffer)
            XCTAssertEqual(status, .success)
            let ch = try XCTUnwrap(buffer.floatChannelData)
            for i in 0..<Int(buffer.frameLength) { energy += Double(ch[0][i] * ch[0][i]) }
            frames += Int(buffer.frameLength)
        }
        engine.stop()
        XCTAssertGreaterThan(sqrt(energy / Double(frames)), 0.01, "the real graph (source node -> main mixer) renders the mixer")
    }

    // MARK: Live toggles

    func testTogglesMuteInstantlyAndMusicComesBack() {
        let eng = GameSoundEngine.shared
        GameSound.startMusic(.party, intensity: 0.8, owner: self)
        XCTAssertEqual(eng.playingTrack, .party)
        let (on, _) = render(eng.mixer, seconds: 1.5)
        XCTAssertGreaterThan(rms(on[Int(rate * 0.8)...]), 0.01)

        GameSound.musicEnabled = false
        XCTAssertNil(eng.playingTrack)
        XCTAssertEqual(GameSound.requestedTrack, .party, "the request is kept for when music comes back")
        let (fading, _) = render(eng.mixer, seconds: 0.5)
        XCTAssertLessThan(rms(fading[Int(rate * 0.4)...]), 0.0005, "music silent within 0.4 s")

        GameSound.play(.win)                                    // effects still play with music off
        let (fx, _) = render(eng.mixer, seconds: 0.2)
        XCTAssertGreaterThan(rms(fx), 0.01)
        GameSound.effectsEnabled = false                        // ...and stop at once when effects go off
        let (cut, _) = render(eng.mixer, seconds: 0.2)
        XCTAssertLessThan(rms(cut[Int(rate * 0.05)...]), 0.0005, "ringing effects silenced within 50 ms")
        GameSound.play(.pop)
        XCTAssertEqual(eng.mixer.pendingCommands, 0, "disabled effects are not even queued")

        GameSound.effectsEnabled = true
        GameSound.musicEnabled = true
        XCTAssertEqual(eng.playingTrack, .party)
        let (back, _) = render(eng.mixer, seconds: 1.5)
        XCTAssertGreaterThan(rms(back[Int(rate * 0.8)...]), 0.01, "music fades back in")
    }

    func testMusicOwnership() {
        let eng = GameSoundEngine.shared
        let a = NSObject(), b = NSObject()
        GameSound.startMusic(.quiz, owner: a)
        GameSound.stopMusic(owner: b)
        GameSound.setMusicIntensity(0.9, owner: b)
        XCTAssertEqual(GameSound.requestedTrack, .quiz, "someone else can't stop my music")
        XCTAssertEqual(eng.request?.intensity ?? 0, 0.5, accuracy: 0.001)
        GameSound.setMusicIntensity(0.9, owner: a)
        XCTAssertEqual(eng.request?.intensity ?? 0, 0.9, accuracy: 0.001)
        GameSound.stopMusic(owner: a)
        XCTAssertNil(GameSound.requestedTrack)
        XCTAssertNil(eng.playingTrack)
    }

    /// The music tracks at the same intensity sit at a similar loudness (no track jumps out when the next game starts),
    /// and their peaks stay below -1 dBFS.
    func testTracksSitAtAConsistentLoudness() {
        for intensity: Float in [0.5, 0.9] {
            var levels: [GameMusicTrack: Float] = [:]
            for track in GameMusicTrack.allCases {
                let (m, _) = musicMixer(track, intensity: intensity)
                let (l, r) = render(m, seconds: 8)
                let body = Int(rate)...
                levels[track] = db(sqrt((pow(rms(l[body]), 2) + pow(rms(r[body]), 2)) / 2))
                let peak = max(l.map(abs).max() ?? 0, r.map(abs).max() ?? 0)
                XCTAssertLessThan(peak, 0.8913, "\(track) at \(intensity): peak \(db(peak)) dBFS")
            }
            let v = levels.values
            let spread = (v.max() ?? 0) - (v.min() ?? 0)
            print("GameSound loudness at \(intensity): " + GameMusicTrack.allCases.map { "\($0.rawValue) \(String(format: "%.1f", levels[$0]!))" }.joined(separator: ", ") + " dB (spread \(String(format: "%.1f", spread)))")
            XCTAssertLessThanOrEqual(spread, 2.5, "tracks at \(intensity): \(levels)")
        }
    }

    /// At most two compiled tracks stay in memory (a few MB each), never dropping the one playing.
    func testCompiledTracksAreBounded() {
        let eng = GameSoundEngine.shared
        GameSound.startMusic(.party, owner: self)
        for track in [GameMusicTrack.quiz, .arcade, .lounge, .studio] { _ = eng.bank(track) }
        XCTAssertLessThanOrEqual(eng.cachedTracks.count, GameSoundEngine.keptBanks + 1)
        XCTAssertTrue(eng.cachedTracks.contains(.party), "the playing track is kept")
        XCTAssertTrue(eng.cachedTracks.contains(.studio), "the latest one is kept")
        XCTAssertFalse(eng.cachedTracks.contains(.quiz))
        GameSound.stopMusic(owner: self)
    }

    /// Music switched off keeps the request (it comes back) but no longer counts as music wanted, so the idle engine
    /// pauses; a recording session stops any music first.
    func testMusicOffLetsTheEngineIdleAndRecordingStopsTheMusic() {
        let eng = GameSoundEngine.shared
        GameSound.startMusic(.lounge, owner: self)
        XCTAssertTrue(eng.musicWanted)
        GameSound.musicEnabled = false
        XCTAssertEqual(GameSound.requestedTrack, .lounge)
        XCTAssertFalse(eng.musicWanted, "a kept request while Music is off doesn't keep the engine awake")
        GameSound.musicEnabled = true
        XCTAssertTrue(eng.musicWanted)
        GameAudioSession.use(.record)
        XCTAssertNil(GameSound.requestedTrack, "the microphone never records the music")
        XCTAssertNil(eng.playingTrack)
        GameAudioSession.relax()
    }

    func testSuspendFadesMusicAndResumeBringsItBack() {
        let eng = GameSoundEngine.shared
        GameSound.startMusic(.studio, owner: self)
        _ = render(eng.mixer, seconds: 0.5)
        eng.suspend()
        XCTAssertNil(eng.playingTrack)
        _ = render(eng.mixer, seconds: 0.05)
        GameSound.play(.tap)
        XCTAssertEqual(eng.mixer.pendingCommands, 0, "no effects in the background")
        eng.resume()
        XCTAssertEqual(eng.playingTrack, .studio)
    }

    func testNothingCrashesOnOddInput() {
        let m = GameSoundMixer()
        let (silent, _) = render(m, seconds: 0.1)
        XCTAssertEqual(rms(silent), 0)
        for e in GameSoundEffect.allCases {
            GameSound.play(e, volume: 0)
            GameSound.play(e, volume: 99, pitch: 0, pan: 7)
            GameSound.play(e, volume: .nan, pitch: .infinity, pan: -.infinity)
        }
        GameSound.startMusic(.arcade, tempo: .nan, intensity: .infinity)
        GameSound.setMusicTempo(-5)
        GameSound.setMusicTempo(10_000)
        GameSound.setMusicIntensity(.nan)
        GameSound.startMusic(.lounge, tempo: 0, intensity: -3)
        GameSound.stopMusic(fade: -1)
        GameSound.stopMusic(fade: .nan)
        let (l, r) = render(GameSoundEngine.shared.mixer, seconds: 1, block: 1)
        XCTAssertFalse(l.contains { !$0.isFinite } || r.contains { !$0.isFinite })
        let (l2, _) = render(GameSoundEngine.shared.mixer, seconds: 1, block: 4096)
        XCTAssertFalse(l2.contains { !$0.isFinite })
    }

    // MARK: Quick settings

    func testQuickSettingsRowTogglesEverySetting() {
        let row = QuickSettingsView()
        XCTAssertEqual(row.toggles.map(\.item), [.music, .effects, .haptics])
        XCTAssertTrue(row.toggles.allSatisfy(\.isOnState), "all start on")
        XCTAssertFalse(row.toggles[0].showsStrike)

        row.toggle(.music)
        XCTAssertFalse(GameSound.musicEnabled)
        XCTAssertFalse(row.toggles[0].isOnState)
        XCTAssertTrue(row.toggles[0].showsStrike, "off = grey + strike-through")
        XCTAssertEqual(row.toggles[0].accessibilityValue, "Off")
        row.toggle(.effects)
        XCTAssertFalse(GameSound.effectsEnabled)
        XCTAssertEqual(row.toggles[1].symbol(on: false), "speaker.slash.fill")
        row.toggle(.haptics)
        XCTAssertFalse(Haptics.isEnabled)
        XCTAssertEqual(row.toggles[2].symbol(on: false), "iphone.slash")

        // Another screen (e.g. the app's Settings) changing a value: the row follows.
        GameSound.musicEnabled = true
        XCTAssertTrue(row.toggles[0].isOnState)
        row.toggle(.effects); row.toggle(.haptics)
        XCTAssertTrue(GameSound.effectsEnabled && Haptics.isEnabled)
        XCTAssertTrue(row.toggles.allSatisfy(\.isOnState))
        for b in row.toggles { XCTAssertNotNil(UIImage(systemName: b.symbol(on: true))); XCTAssertNotNil(UIImage(systemName: b.symbol(on: false))) }
    }

    func testQuickSettingsOpensUnderTheAnchorAndClosesOnSecondTap() {
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
        let left = QuickSettings.toggle(in: container, below: CGRect(x: 8, y: 60, width: 76, height: 80))
        XCTAssertNotNil(left)
        XCTAssertEqual(left?.row.frame.minY ?? 0, 146, accuracy: 0.5)
        XCTAssertLessThan(left?.row.frame.minX ?? 999, 20, "left avatar: row starts at its left edge")
        XCTAssertNil(QuickSettings.toggle(in: container, below: .zero), "second tap closes")
        let right = QuickSettings.toggle(in: container, below: CGRect(x: 306, y: 60, width: 76, height: 80))
        XCTAssertGreaterThan(right?.row.frame.maxX ?? 0, 370, "right avatar: row ends at its right edge")
    }

    // MARK: Listening samples (only when /tmp/gr-sound-export exists)

    func testExportListeningSamples() throws {
        let dir = URL(fileURLWithPath: "/tmp/gr-sound-export")
        guard FileManager.default.fileExists(atPath: dir.path) else { throw XCTSkip("export dir missing") }
        for track in GameMusicTrack.allCases {
            let m = GameSoundMixer()
            let seq = GameMusicSequencer(bank: GameSoundEngine.shared.bank(track)!, tempo: track.baseTempo,
                                         intensity: track == .quiz ? 0.3 : 0.5)
            m.send(.start(seq, fade: 0.3))
            let blocksPerSecond = rate / 512
            let (l, r) = render(m, seconds: 10) { b in
                let t = Double(b) / blocksPerSecond
                if track == .quiz {
                    // A question: the clock runs (builds to full), a correct answer drops it, then it builds again.
                    if b % 20 == 0, t < 7 { m.send(.intensity(Float(0.3 + 0.7 * min(1, t / 6)))) }
                    if abs(t - 7.2) < 0.5 / blocksPerSecond {
                        m.send(.play(GameSoundEffectsRenderer.render(.correct), gain: 0.62, step: 1, pan: 0, duck: 0.6))
                        m.send(.intensity(0.3))
                    }
                } else if b % 20 == 0 {
                    m.send(.intensity(Float(0.5 + 0.45 * min(1, t / 6))))
                }
            }
            try writeWAV(dir.appendingPathComponent("sound_\(track.rawValue).wav"), l, r)
        }
        var l: [Float] = [], r: [Float] = []
        for e in GameSoundEffect.allCases {
            let s = GameSoundEffectsRenderer.render(e)
            for i in 0..<s.count { l.append(s.data[i] * e.gain); r.append(s.data[i] * e.gain) }
            l += [Float](repeating: 0, count: Int(rate * 0.45)); r += [Float](repeating: 0, count: Int(rate * 0.45))
        }
        try writeWAV(dir.appendingPathComponent("sound_sfx.wav"), l, r)
    }

    private func writeWAV(_ url: URL, _ l: [Float], _ r: [Float]) throws {
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let n = UInt32(l.count), sr = UInt32(rate)
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + n * 4); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(2); u32(sr); u32(sr * 4); u16(4); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(n * 4)
        for i in 0..<l.count {
            u16(UInt16(bitPattern: Int16(max(-1, min(1, l[i])) * 32767)))
            u16(UInt16(bitPattern: Int16(max(-1, min(1, r[i])) * 32767)))
        }
        try d.write(to: url)
    }
}
