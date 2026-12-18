import AVFoundation
import UIKit

/// The one audio engine of the app / extension for Game Room's music + effects (games with their own audio, like Beat
/// Pads and Sing It Back, keep theirs). One `AVAudioEngine` with one `AVAudioSourceNode` rendering `GameSoundMixer`.
///
/// - Session: `.ambient` (mixes with other audio, the silent switch mutes it). Only set when the session is still in
///   its default category — a game that chose another one (Sing It Back records with `.playAndRecord`) keeps it.
/// - Started lazily by the first effect / track, paused after a few silent seconds, paused + music faded when the app
///   or Messages goes to the background, restarted after interruptions / route or configuration changes / a
///   media-services reset. Every failure is swallowed: no audio = a silent game, never a crash or a wait.
/// - Under XCTest (`isOffline`) it never touches audio hardware: the mixer is rendered by the test.
final class GameSoundEngine {
    static let shared = GameSoundEngine()

    /// Tests and offline export: no AVAudioEngine; banks build synchronously; whoever needs audio calls `mixer.render`.
    static var isOffline = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    let mixer = GameSoundMixer()

    struct MusicRequest {
        var track: GameMusicTrack
        var tempo: Double
        var intensity: Double
        var owner: ObjectIdentifier?
    }

    /// The music asked for (kept while music is off / the app is in the background, so it comes back).
    private(set) var request: MusicRequest?
    /// The track the mixer is playing now (nil = none / fading out).
    private(set) var playingTrack: GameMusicTrack?
    private(set) var suspended = false

    private var engine: AVAudioEngine?
    private var source: AVAudioSourceNode?
    private var observers: [NSObjectProtocol] = []
    private var idleTimer: Timer?
    private var startFailures = 0
    private var banks: [GameMusicTrack: GameMusicBank] = [:]
    private var building: Set<GameMusicTrack> = []
    private let cacheLock = NSLock()
    private var effects: [GameSoundEffect: GameSoundSample] = [:]
    private var variantIndex: [GameSoundEffect: Int] = [:]

    private init() {
        guard !Self.isOffline else { return }
        let nc = NotificationCenter.default
        func on(_ name: Notification.Name, _ object: Any? = nil, _ body: @escaping (Notification) -> Void) {
            observers.append(nc.addObserver(forName: name, object: object, queue: .main, using: body))
        }
        on(AVAudioSession.interruptionNotification) { [weak self] n in
            guard let self, let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            if type == .ended { self.recover() }
        }
        on(AVAudioSession.routeChangeNotification) { [weak self] _ in self?.recover() }
        on(AVAudioSession.mediaServicesWereResetNotification) { [weak self] _ in
            guard let self else { return }
            self.engine = nil; self.source = nil
            self.recover()
        }
        on(.AVAudioEngineConfigurationChange) { [weak self] n in
            guard let self, (n.object as AnyObject?) === self.engine else { return }
            self.recover()
        }
        for name in [UIApplication.willResignActiveNotification, UIApplication.didEnterBackgroundNotification,
                     Notification.Name.NSExtensionHostWillResignActive, Notification.Name.NSExtensionHostDidEnterBackground] {
            on(name) { [weak self] _ in self?.suspend() }
        }
        for name in [UIApplication.didBecomeActiveNotification, Notification.Name.NSExtensionHostDidBecomeActive] {
            on(name) { [weak self] _ in self?.resume() }
        }
        on(UIApplication.didReceiveMemoryWarningNotification) { [weak self] _ in self?.purge() }
    }

    // MARK: Effects

    /// The rendered effect (renders it now if `prepare` hasn't yet — each one is tiny).
    func sample(_ e: GameSoundEffect) -> GameSoundSample {
        cacheLock.lock()
        if let s = effects[e] { cacheLock.unlock(); return s }
        cacheLock.unlock()
        let s = GameSoundEffectsRenderer.render(e)
        cacheLock.lock()
        if let existing = effects[e] { cacheLock.unlock(); return existing }
        effects[e] = s
        cacheLock.unlock()
        return s
    }

    /// Renders every effect off the main thread (call when a game screen appears).
    func prepareEffects() {
        DispatchQueue.global(qos: .utility).async { [self] in
            for e in GameSoundEffect.allCases { _ = sample(e) }
        }
    }

    func play(_ e: GameSoundEffect, volume: Float, pitch: Float, pan: Float) {
        guard GameSound.effectsEnabled, !suspended, volume > 0 else { return }
        let s = sample(e)
        guard ensureRunning() else { return }
        let vs = e.variants
        let i = variantIndex[e, default: 0]
        variantIndex[e] = (i + 1) % max(1, vs.count)
        let p = Double(max(0.25, min(4, pitch * vs[i % vs.count])))
        mixer.send(.play(s, gain: e.gain * min(2, volume), step: s.rate / GameSoundMixer.sampleRate * p, pan: pan, duck: e.ducksMusic))
    }

    func effectsEnabledChanged(_ on: Bool) {
        mixer.send(.effectsVolume(on ? 1 : 0, fade: on ? 0.01 : 0.03))
    }

    // MARK: Music

    func startMusic(_ track: GameMusicTrack, tempo: Double?, intensity: Double, owner: AnyObject?) {
        request = MusicRequest(track: track, tempo: clampTempo(tempo ?? track.baseTempo), intensity: clamp01(intensity),
                               owner: owner.map(ObjectIdentifier.init))
        startRequested(fade: playingTrack == nil ? 0.6 : 1.2)
    }

    func setIntensity(_ v: Double, owner: AnyObject?) {
        guard var r = request, owns(r, owner) else { return }
        r.intensity = clamp01(v)
        request = r
        if playingTrack != nil { mixer.send(.intensity(Float(r.intensity))) }
    }

    func setTempo(_ bpm: Double, owner: AnyObject?) {
        guard var r = request, owns(r, owner) else { return }
        r.tempo = clampTempo(bpm)
        request = r
        if playingTrack != nil { mixer.send(.tempo(r.tempo)) }
    }

    func stopMusic(fade: Double, owner: AnyObject?) {
        guard let r = request, owns(r, owner) else { return }
        request = nil
        if playingTrack != nil {
            mixer.send(.stopMusic(fade: fade.isFinite ? max(0.02, min(10, fade)) : 0.5))
            playingTrack = nil
        }
    }

    func musicEnabledChanged(_ on: Bool) {
        if on {
            mixer.send(.musicVolume(1, fade: 0.01))
            startRequested(fade: 0.6)
        } else if playingTrack != nil {
            mixer.send(.musicVolume(0, fade: 0.25))
            mixer.send(.stopMusic(fade: 0.3))
            playingTrack = nil
        }
    }

    /// Owner check: a call without an owner always applies; a stage only steers the music it started.
    private func owns(_ r: MusicRequest, _ owner: AnyObject?) -> Bool {
        guard let owner else { return true }
        return r.owner == nil || r.owner == ObjectIdentifier(owner)
    }

    private func startRequested(fade: Double) {
        guard let r = request, GameSound.musicEnabled, !suspended else { return }
        guard let bank = bank(r.track) else { return }     // building: comes back here when ready
        guard ensureRunning() else { return }
        if playingTrack == r.track {
            mixer.send(.tempo(r.tempo))
            mixer.send(.intensity(Float(r.intensity)))
            return
        }
        mixer.send(.musicVolume(1, fade: 0.01))
        mixer.send(.start(GameMusicSequencer(bank: bank, tempo: r.tempo, intensity: Float(r.intensity)), fade: fade))
        playingTrack = r.track
    }

    /// The compiled track, or nil while it builds in the background (offline: built right away).
    func bank(_ track: GameMusicTrack) -> GameMusicBank? {
        if let b = banks[track] { remember(track, b); return b }
        if Self.isOffline {
            let b = GameMusicBank(track)
            remember(track, b)
            return b
        }
        guard !building.contains(track) else { return nil }
        building.insert(track)
        DispatchQueue.global(qos: .userInitiated).async {
            let b = GameMusicBank(track)
            DispatchQueue.main.async { [self] in
                building.remove(track)
                remember(track, b)
                if request?.track == track { startRequested(fade: 0.8) }
            }
        }
        return nil
    }

    /// Compiled tracks kept in memory: the latest two (the one playing + the one before, still fading out after a
    /// switch) — and always the one playing / asked for. Each is a few MB and the Messages extension's memory is tight;
    /// a dropped one is rebuilt (off the main thread) the next time it's wanted.
    static let keptBanks = 2
    private var bankOrder: [GameMusicTrack] = []     // least recently used first
    var cachedTracks: Set<GameMusicTrack> { Set(banks.keys) }

    private func remember(_ track: GameMusicTrack, _ b: GameMusicBank) {
        banks[track] = b
        bankOrder.removeAll { $0 == track }
        bankOrder.append(track)
        while bankOrder.count > Self.keptBanks,
              let old = bankOrder.first(where: { $0 != track && $0 != playingTrack && $0 != request?.track }) {
            bankOrder.removeAll { $0 == old }
            banks[old] = nil
        }
    }

    private func clamp01(_ v: Double) -> Double { v.isFinite ? max(0, min(1, v)) : 0.5 }
    private func clampTempo(_ v: Double) -> Double { v.isFinite ? max(50, min(200, v)) : 120 }

    // MARK: Lifecycle

    /// Starts the engine if needed. False = no audio right now (the caller just stays silent).
    @discardableResult
    func ensureRunning() -> Bool {
        if Self.isOffline { return true }
        if suspended { return false }
        if let e = engine, e.isRunning { return true }
        if engine == nil { build() }
        guard let e = engine else { return false }
        activateSession()
        do {
            e.prepare()
            try e.start()
            startFailures = 0
            startIdleTimer()
            return true
        } catch {
            startFailures += 1
            mixer.dropQueuedEffects()
            if startFailures >= 3 { engine = nil; source = nil; startFailures = 0 }   // rebuild next time
            return false
        }
    }

    private func build() {
        let e = AVAudioEngine()
        guard let format = AVAudioFormat(standardFormatWithSampleRate: GameSoundMixer.sampleRate, channels: 2) else { return }
        let src = AVAudioSourceNode(format: format, renderBlock: Self.renderBlock(mixer))
        e.attach(src)
        e.connect(src, to: e.mainMixerNode, format: format)
        engine = e
        source = src
    }

    /// The source node's render block: the mixer writes straight into the engine's buffers.
    static func renderBlock(_ mixer: GameSoundMixer) -> AVAudioSourceNodeRenderBlock {
        { _, _, frameCount, abl -> OSStatus in
            let list = UnsafeMutableAudioBufferListPointer(abl)
            guard list.count > 0, let l = list[0].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            let r = list.count > 1 ? (list[1].mData?.assumingMemoryBound(to: Float.self) ?? l) : l
            mixer.render(frames: Int(frameCount), left: l, right: r)
            return noErr
        }
    }

    /// `.ambient` unless a game already picked a category (Sing It Back's `.playAndRecord` / `.playback` stay) —
    /// the shared policy, `GameAudioSession`.
    private func activateSession() {
        GameAudioSession.activateForCoreSound()
    }

    /// After an interruption / route or configuration change / media reset: running again if music is wanted.
    private func recover() {
        guard !suspended, musicWanted || playingTrack != nil else { return }
        guard ensureRunning() else { return }
        if playingTrack == nil { startRequested(fade: 0.8) }
    }

    /// Background / Messages resigning: fade the music, then pause the engine.
    func suspend() {
        guard !suspended else { return }
        suspended = true
        if playingTrack != nil {
            mixer.send(.stopMusic(fade: 0.25))
            playingTrack = nil
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, self.suspended else { return }
            self.engine?.pause()
            self.idleTimer?.invalidate(); self.idleTimer = nil
        }
    }

    func resume() {
        guard suspended else { return }
        suspended = false
        startRequested(fade: 0.8)
    }

    private func startIdleTimer() {
        guard idleTimer == nil else { return }
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.pauseIfIdle() }
        RunLoop.main.add(t, forMode: .common)
        idleTimer = t
    }

    /// Nothing audible for 4 s and no music wanted: pause (saves battery; the next sound restarts it). A track asked
    /// for while Music is off doesn't count (it is kept so it comes back, `musicEnabledChanged` restarts the engine).
    private func pauseIfIdle() {
        guard let e = engine, e.isRunning else { idleTimer?.invalidate(); idleTimer = nil; return }
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "uiSoundProbe") {   // Lab: `-uiSoundProbe YES` logs the live output level
            NSLog("GAMEROOM-SOUND: peak %.3f voices %d music %@ track %@", mixer.lastPeak, mixer.activeVoices,
                  mixer.musicAlive ? "on" : "off", playingTrack?.rawValue ?? "-")
        }
        #endif
        let silentFrames = mixer.framesRendered - mixer.lastAudibleFrame
        guard !musicWanted, playingTrack == nil, !mixer.musicAlive, mixer.activeVoices == 0,
              Double(silentFrames) > 4 * GameSoundMixer.sampleRate else { return }
        e.pause()
        idleTimer?.invalidate(); idleTimer = nil
    }

    /// A track is asked for AND Music is on (a request kept while Music is off doesn't keep the engine running).
    var musicWanted: Bool { request != nil && GameSound.musicEnabled }

    /// Memory warning: drop the compiled tracks that aren't playing.
    private func purge() {
        banks = banks.filter { $0.key == playingTrack || $0.key == request?.track }
        bankOrder.removeAll { banks[$0] == nil }
    }

    // MARK: Tests

    /// Forget all state (tests): no music, no queued commands, fresh variant cycles.
    func resetForTesting() {
        request = nil
        playingTrack = nil
        suspended = false
        variantIndex = [:]
        mixer.send(.silence)
        mixer.send(.musicVolume(1, fade: 0.001))
        mixer.send(.effectsVolume(1, fade: 0.001))
    }

    var isEngineRunning: Bool { engine?.isRunning ?? false }
}
