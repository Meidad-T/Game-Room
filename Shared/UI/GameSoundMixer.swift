import Foundation
import os

/// The realtime core of `GameSound`: a fixed pool of sample voices summed into stereo, two music decks (so tracks
/// crossfade) driven by `GameMusicSequencer`, an effects bus, music ducking under big effects and a soft limiter.
///
/// `render` runs on the audio thread (or in a test / offline export). Everything else is called from other threads and
/// reaches the audio thread through a tiny locked inbox that the render only ever TRIES to take, so the audio thread
/// never waits; no allocation happens in `render` (arrays are preallocated, commands are swapped, not copied).
final class GameSoundMixer {
    static let sampleRate: Double = 44_100
    static let voiceCount = 48

    enum Command {
        case play(GameSoundSample, gain: Float, step: Double, pan: Float, duck: Float)
        case start(GameMusicSequencer, fade: Double)
        case tempo(Double)
        case intensity(Float)
        case stopMusic(fade: Double)
        case musicVolume(Float, fade: Double)
        case effectsVolume(Float, fade: Double)
        case silence
    }

    struct Voice {
        var sample: GameSoundSample?
        var pos: Double = 0
        var step: Double = 1
        var gain: Float = 1
        var panL: Float = 0.7071, panR: Float = 0.7071
        var bus = 0                 // 0 effects, 1 / 2 music decks
        var layer = 0
        var group = -1
        var delay = 0               // frames (from the block start) before it starts
        var releaseIn = -1          // frames (from the block start) until its release begins, -1 = none
        var level: Float = 1
        var releaseMul: Float = 1
        var releasing = false
        var order = 0
    }

    /// Overall music level under the effects (the music is a bed, the effects are the feedback).
    var musicMaster: Float = 0.55

    private let lock: os_unfair_lock_t
    private var inbox: [Command] = []
    private var work: [Command] = []

    private var voices: [Voice]
    private var decks: [GameMusicSequencer?] = [nil, nil]
    private var deckGain: [Float] = [0, 0], deckTarget: [Float] = [0, 0], deckStep: [Float] = [0, 0]
    private var current = -1
    private var musicVol: Float = 1, musicVolTarget: Float = 1, musicVolStep: Float = 1
    private var sfxVol: Float = 1, sfxVolTarget: Float = 1, sfxVolStep: Float = 1
    private var duck: Float = 1, duckTarget: Float = 1, duckHold = 0
    private var order = 0
    /// Gain per (bus, layer) at the start / end of the block being rendered.
    private var g0 = [Float](repeating: 0, count: 3 * MusicLayer.count)
    private var g1 = [Float](repeating: 0, count: 3 * MusicLayer.count)

    // Metering (written by the render, read anywhere — plain values, approximate on purpose).
    private(set) var activeVoices = 0
    private(set) var framesRendered = 0
    /// `framesRendered` when the output was last non-silent.
    private(set) var lastAudibleFrame = 0
    private(set) var lastPeak: Float = 0
    /// True while a music deck is alive (playing or fading).
    private(set) var musicAlive = false

    init() {
        lock = .allocate(capacity: 1)
        lock.initialize(to: os_unfair_lock())
        voices = [Voice](repeating: Voice(), count: Self.voiceCount)
        inbox.reserveCapacity(128)
        work.reserveCapacity(128)
    }

    deinit {
        lock.deinitialize(count: 1)
        lock.deallocate()
    }

    /// Queue a command for the next render (any thread).
    func send(_ c: Command) {
        os_unfair_lock_lock(lock)
        // Nobody rendering (engine stopped / a test): don't pile up effects that would all fire later, nor anything else.
        let isPlay: Bool
        if case .play = c { isPlay = true } else { isPlay = false }
        if inbox.count < (isPlay ? 256 : 1024) { inbox.append(c) }
        os_unfair_lock_unlock(lock)
    }

    /// Commands waiting for the audio thread (tests).
    var pendingCommands: Int {
        os_unfair_lock_lock(lock); defer { os_unfair_lock_unlock(lock) }
        return inbox.count
    }

    /// Drops queued effects (e.g. the engine couldn't start), keeps music commands.
    func dropQueuedEffects() {
        os_unfair_lock_lock(lock)
        inbox.removeAll { if case .play = $0 { return true }; return false }
        os_unfair_lock_unlock(lock)
    }

    // MARK: Render (audio thread)

    /// Renders `n` frames into `left` / `right` (overwrites them). `right` may equal `left` for mono output.
    @_optimize(speed)
    func render(frames n: Int, left L: UnsafeMutablePointer<Float>, right R: UnsafeMutablePointer<Float>) {
        guard n > 0 else { return }
        L.update(repeating: 0, count: n)
        if R != L { R.update(repeating: 0, count: n) }
        if os_unfair_lock_trylock(lock) {
            swap(&inbox, &work)
            os_unfair_lock_unlock(lock)
            for c in work { apply(c) }
            work.removeAll(keepingCapacity: true)
        }
        let rate = Self.sampleRate
        let fn = Float(n)

        // Music decks: step clocks -> new voices; deck fades.
        var anyDeck = false
        for d in 0..<2 {
            guard let seq = decks[d] else { continue }
            anyDeck = true
            seq.advance(frames: n, rate: rate) { e in self.startMusicVoice(e, bus: d + 1) }
        }

        // Effects volume / music volume / duck envelope (block start -> block end).
        let sfx0 = sfxVol
        sfxVol = approach(sfxVol, sfxVolTarget, sfxVolStep * fn)
        let mv0 = musicVol
        musicVol = approach(musicVol, musicVolTarget, musicVolStep * fn)
        let duck0 = duck
        if duckHold > 0 { duckHold -= n } else { duckTarget = 1 }
        let tc: Double = duckTarget < duck ? 0.03 : 0.4
        duck += (duckTarget - duck) * Float(1 - exp(-Double(n) / (tc * rate)))
        for l in 0..<MusicLayer.count { g0[l] = l == 0 ? sfx0 : 0; g1[l] = l == 0 ? sfxVol : 0 }
        for d in 0..<2 {
            let dg0 = deckGain[d]
            deckGain[d] = approach(deckGain[d], deckTarget[d], deckStep[d] * fn)
            let dg1 = deckGain[d]
            let base = (d + 1) * MusicLayer.count
            if let seq = decks[d] {
                for l in 0..<MusicLayer.count {
                    g0[base + l] = dg0 * seq.previousLayerGain[l] * mv0 * duck0 * musicMaster
                    g1[base + l] = dg1 * seq.layerGain[l] * musicVol * duck * musicMaster
                }
                if deckTarget[d] == 0, deckGain[d] == 0, dg0 == 0 {
                    retireDeck(d)
                }
            } else {
                for l in 0..<MusicLayer.count { g0[base + l] = 0; g1[base + l] = 0 }
            }
        }
        musicAlive = anyDeck && (decks[0] != nil || decks[1] != nil)

        // Voices.
        var alive = 0
        for k in 0..<voices.count {
            guard let smp = voices[k].sample else { continue }
            let v = voices[k]
            if v.delay >= n {
                voices[k].delay -= n
                if v.releaseIn >= 0 { voices[k].releaseIn = max(0, v.releaseIn - n) }
                alive += 1
                continue
            }
            let gi = v.bus * MusicLayer.count + (v.bus == 0 ? 0 : v.layer)
            let a0 = g0[gi] * v.gain, a1 = g1[gi] * v.gain
            let da = (a1 - a0) / fn
            let data = smp.data, last = smp.count - 1
            var pos = v.pos, level = v.level, releasing = v.releasing
            let relAt = v.releaseIn, step = v.step, pl = v.panL, pr = v.panR, relMul = v.releaseMul
            var done = false
            var i = max(0, v.delay)
            while i < n {
                if i == relAt { releasing = true }
                let ip = Int(pos)
                if ip >= last { done = true; break }
                let fr = Float(pos - Double(ip))
                let s0 = data[ip]
                let s = s0 + (data[ip + 1] - s0) * fr
                let g = (a0 + da * Float(i)) * level
                L[i] += s * g * pl
                R[i] += s * g * pr
                pos += step
                if releasing {
                    level *= relMul
                    if level < 0.0003 { done = true; break }
                }
                i += 1
            }
            if done {
                voices[k].sample = nil
                continue
            }
            voices[k].pos = pos
            voices[k].level = level
            voices[k].releasing = releasing
            voices[k].delay = 0
            voices[k].releaseIn = relAt >= n ? relAt - n : -1
            alive += 1
        }
        activeVoices = alive

        // Soft limiter + metering.
        var peak: Float = 0
        for i in 0..<n {
            let l = Self.limit(L[i])
            L[i] = l
            peak = max(peak, abs(l))
            if R != L {
                let r = Self.limit(R[i])
                R[i] = r
                peak = max(peak, abs(r))
            }
        }
        framesRendered += n
        lastPeak = peak
        if peak > 0.0005 { lastAudibleFrame = framesRendered }
    }

    /// Output ceiling: -1 dBFS (0.891) is the most any sample can reach, whatever piles up (no clipping, and headroom
    /// for the phone's own output stage).
    static let ceiling: Float = 0.89

    @inline(__always) static func limit(_ x: Float) -> Float {
        let a = abs(x)
        if a < 0.7 { return x }
        // Smooth knee above 0.7 (slope 1 there), approaching the ceiling and never past it.
        let k = ceiling - 0.7
        let over = (a - 0.7) / k
        let y = min(ceiling, 0.7 + k * over / (1 + over))
        return x < 0 ? -y : y
    }

    @inline(__always) private func approach(_ v: Float, _ target: Float, _ step: Float) -> Float {
        if v < target { return min(target, v + step) }
        if v > target { return max(target, v - step) }
        return v
    }

    private static func pan(_ p: Float) -> (Float, Float) {
        let a = (max(-1, min(1, p)) + 1) * Float.pi / 4
        return (cos(a), sin(a))
    }

    private static func releaseMul(_ seconds: Double) -> Float {
        Float(exp(-8 / (max(0.004, seconds) * sampleRate)))
    }

    private func allocate() -> Int {
        var best = -1, bestOrder = Int.max, bestReleasing = false
        for k in 0..<voices.count {
            if voices[k].sample == nil { return k }
            let r = voices[k].releasing
            // Steal a releasing voice first, then the oldest.
            if (r && !bestReleasing) || (r == bestReleasing && voices[k].order < bestOrder) {
                best = k; bestOrder = voices[k].order; bestReleasing = r
            }
        }
        return max(0, best)
    }

    private func startMusicVoice(_ e: MusicEvent, bus: Int) {
        if e.group >= 0 {
            let mul = Self.releaseMul(e.release)
            for k in 0..<voices.count where voices[k].sample != nil && voices[k].bus == bus && voices[k].group == e.group
                && !voices[k].releasing && voices[k].releaseIn < 0 {
                if e.offset <= voices[k].delay { voices[k].sample = nil; continue }   // never started: drop it
                voices[k].releaseIn = e.offset
                voices[k].releaseMul = mul
            }
        }
        guard let s = e.sample else { return }
        let k = allocate()
        let (pl, pr) = Self.pan(e.pan)
        order += 1
        voices[k] = Voice(sample: s, pos: 0, step: s.rate / Self.sampleRate, gain: e.gain, panL: pl, panR: pr, bus: bus,
                          layer: e.layer, group: e.group, delay: e.offset, releaseIn: -1, level: 1, releaseMul: 1,
                          releasing: false, order: order)
    }

    private func apply(_ c: Command) {
        let rate = Self.sampleRate
        switch c {
        case let .play(s, gain, step, pan, duckTo):
            let k = allocate()
            let (pl, pr) = Self.pan(pan)
            order += 1
            voices[k] = Voice(sample: s, pos: 0, step: step, gain: gain, panL: pl, panR: pr, bus: 0, layer: 0, group: -1,
                              delay: 0, releaseIn: -1, level: 1, releaseMul: 1, releasing: false, order: order)
            if duckTo < 1 {
                duckTarget = min(duckTarget, duckTo)
                duckHold = max(duckHold, Int(Double(s.count) / max(0.1, step) * 0.75))
            }
        case let .start(seq, fade):
            var d = current == 0 ? 1 : 0
            if current < 0, decks[d] != nil, decks[1 - d] == nil { d = 1 - d }
            if decks[d] != nil { retireDeck(d) }
            if current >= 0 {
                deckTarget[current] = 0
                deckStep[current] = deckGain[current] / Float(max(1, fade * rate))
            }
            decks[d] = seq
            deckGain[d] = 0
            deckTarget[d] = 1
            deckStep[d] = 1 / Float(max(1, fade * rate))
            current = d
        case let .tempo(t):
            if current >= 0 { decks[current]?.targetTempo = t }
        case let .intensity(v):
            if current >= 0 { decks[current]?.targetIntensity = v }
        case let .stopMusic(fade):
            if current >= 0 {
                deckTarget[current] = 0
                deckStep[current] = max(deckGain[current], 0.001) / Float(max(1, fade * rate))
                current = -1
            }
        case let .musicVolume(v, fade):
            musicVolTarget = v
            musicVolStep = max(abs(v - musicVol), 0.001) / Float(max(1, fade * rate))
        case let .effectsVolume(v, fade):
            sfxVolTarget = v
            sfxVolStep = max(abs(v - sfxVol), 0.001) / Float(max(1, fade * rate))
        case .silence:
            for k in 0..<voices.count { voices[k].sample = nil }
            for d in 0..<2 { decks[d] = nil; deckGain[d] = 0; deckTarget[d] = 0 }   // (no array literals here)
            current = -1
            duck = 1; duckTarget = 1; duckHold = 0
        }
    }

    private func retireDeck(_ d: Int) {
        for k in 0..<voices.count where voices[k].bus == d + 1 { voices[k].sample = nil }
        decks[d] = nil
        deckGain[d] = 0
        deckTarget[d] = 0
        if current == d { current = -1 }
    }
}
