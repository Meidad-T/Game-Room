import AVFoundation
import Foundation
import UIKit

/// Beat Pads' tiny synth (no audio files, no core changes). Everything is pre-rendered once into short PCM buffers:
/// six mellow mallet tones (sine + a soft triangle body + quickly fading upper partials, fast attack, smooth decay) in
/// a C major pentatonic, a count-in click (accented on the first beat), a soft metronome tick, a success chime and a
/// muted "miss" thud.
///
/// Timing: every scheduled sound is given as an UPTIME in seconds (the clock of `UITouch.timestamp` and
/// `ProcessInfo.systemUptime`) and converted to the audio host clock (`AVAudioTime.hostTime(forSeconds:)`), minus the
/// output latency, so it is HEARD at that moment; tap times are measured against the same uptimes. Pattern notes and
/// clicks go to small pools of `AVAudioPlayerNode`s (round-robin, scheduled sample-accurately with `AVAudioTime`);
/// tap feedback uses its own pool and plays at once.
///
/// Session: `.ambient` (respects the silent switch, mixes with other audio). The engine runs while the stage is on
/// screen (`start` / `stop`), restarts after interruptions / route or configuration changes (`onRestart` lets the stage
/// re-schedule what's still ahead) and never throws or traps: if audio fails, the game simply runs silently.
final class BeatPadsAudio {
    /// C4 D4 E4 G4 A4 C5.
    static let padHz: [Double] = [261.63, 293.66, 329.63, 392.00, 440.00, 523.25]

    enum Sound: Equatable {
        case pad(Int), click(accent: Bool), tick, chime, miss
    }

    /// Called (on the main queue) after the engine had to restart: scheduled sounds were lost.
    var onRestart: (() -> Void)?

    private var engine = AVAudioEngine()
    private var notePool: [AVAudioPlayerNode] = []
    private var clickPool: [AVAudioPlayerNode] = []
    private var instantPool: [AVAudioPlayerNode] = []
    private var nextNote = 0, nextClick = 0, nextInstant = 0
    private var buffers: [String: AVAudioPCMBuffer] = [:]
    private var format: AVAudioFormat?
    private var wantsRunning = false
    private var observers: [NSObjectProtocol] = []
    private var built = false

    init() {
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
            self?.restart()
        })
        observers.append(nc.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.teardown()
            self.restart()
        })
        observers.append(nc.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] n in
            // Sample rate / output changed: the engine stopped itself (and every player node with it).
            guard let self, (n.object as AnyObject?) === self.engine else { return }
            self.restart()
        })
        observers.append(nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] _ in
            // Headphones in / out: the engine usually reconfigures (handled below); make sure it's running again.
            guard let self, self.wantsRunning, !self.engine.isRunning else { return }
            self.restart()
        })
        // Back from the background / another conversation (Messages extension: host active; Lab: app active). iOS may
        // have stopped the engine without an interruption-ended note: start it again if it isn't running.
        for name in [Notification.Name.NSExtensionHostDidBecomeActive, UIApplication.didBecomeActiveNotification] {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self, self.wantsRunning, !self.engine.isRunning else { return }
                self.restart()
            })
        }
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        engine.stop()
    }

    var isRunning: Bool { built && engine.isRunning }

    /// Seconds between handing a sample to the engine and hearing it.
    var outputLatency: TimeInterval {
        let l = AVAudioSession.sharedInstance().outputLatency
        return l.isFinite && l >= 0 && l < 0.5 ? l : 0
    }

    // MARK: Lifecycle

    func start() {
        wantsRunning = true
        activateSession()
        if !built { build() }
        startEngine()
    }

    /// `.ambient` (the silent switch mutes it, other audio keeps playing) through the shared policy
    /// (`GameAudioSession`, the same one the core sound uses). Taken again on every (re)start: after an interruption
    /// the session must be re-activated, after a media-services reset the category is gone too.
    private func activateSession() {
        GameAudioSession.use(.ambient)
    }

    /// The player's Sound effects switch is off (tap your avatar): everything still runs and is scheduled on time
    /// (the game stays playable, visually), only the output is silent.
    var muted = false {
        didSet { if built { engine.mainMixerNode.outputVolume = muted ? 0 : Self.volume } }
    }
    private static let volume: Float = 0.9

    func stop() {
        wantsRunning = false
        cancelScheduled()
        if built { engine.stop() }
    }

    private func restart() {
        guard wantsRunning else { return }
        if built, engine.isRunning {
            startEngine()                                   // running: only make sure every voice plays
            return
        }
        activateSession()
        if !built { build() }
        // Whatever the stopped engine still held is stale (its times are gone): drop it, the stage re-schedules.
        for p in notePool + clickPool + instantPool { p.stop() }
        startEngine()
        guard engine.isRunning else { return }
        // Let the fresh voices render once before host-time scheduling resumes (their timeline starts at play()).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self, self.isRunning else { return }
            self.onRestart?()
        }
    }

    private func startEngine() {
        guard built else { return }
        if !engine.isRunning {
            engine.prepare()
            do { try engine.start() } catch { return }
        }
        for p in notePool + clickPool + instantPool where !p.isPlaying { p.play() }
    }

    /// Engine graph: 3 pools of player nodes -> main mixer. Built once (and again after a media-services reset).
    private func build() {
        let out = engine.outputNode.outputFormat(forBus: 0)
        let rate = out.sampleRate > 8000 ? out.sampleRate : 44_100
        guard let f = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1) else { return }
        format = f
        func pool(_ n: Int) -> [AVAudioPlayerNode] {
            (0..<n).map { _ in
                let p = AVAudioPlayerNode()
                engine.attach(p)
                engine.connect(p, to: engine.mainMixerNode, format: f)
                return p
            }
        }
        notePool = pool(7)
        clickPool = pool(3)
        instantPool = pool(6)
        engine.mainMixerNode.outputVolume = muted ? 0 : Self.volume
        renderBuffers(rate: rate, format: f)
        built = true
    }

    private func teardown() {
        engine.stop()
        engine = AVAudioEngine()
        notePool = []; clickPool = []; instantPool = []
        buffers = [:]
        built = false
    }

    // MARK: Playing

    /// Schedules `sound` to be heard at `uptime` (seconds, `ProcessInfo.systemUptime` clock). Call in time order.
    func schedule(_ sound: Sound, at uptime: TimeInterval) {
        guard isRunning, let buf = buffer(sound) else { return }
        let isClick: Bool
        switch sound { case .click, .tick: isClick = true; default: isClick = false }
        let node: AVAudioPlayerNode
        if isClick {
            node = clickPool[nextClick % clickPool.count]; nextClick += 1
        } else {
            node = notePool[nextNote % notePool.count]; nextNote += 1
        }
        let when = uptime - outputLatency
        guard when > 0 else { return }
        if !node.isPlaying { node.play() }
        node.scheduleBuffer(buf, at: AVAudioTime(hostTime: AVAudioTime.hostTime(forSeconds: when)), options: [], completionHandler: nil)
    }

    /// Plays `sound` right now (tap feedback).
    func play(_ sound: Sound) {
        guard isRunning, let buf = buffer(sound), !instantPool.isEmpty else { return }
        let node = instantPool[nextInstant % instantPool.count]
        nextInstant += 1
        if !node.isPlaying { node.play() }
        node.scheduleBuffer(buf, at: nil, options: .interrupts, completionHandler: nil)
    }

    /// Drops everything scheduled (pattern notes, clicks) — e.g. when a round is cancelled or the stage leaves.
    func cancelScheduled() {
        guard built else { return }
        for p in notePool + clickPool {
            p.stop()
            if engine.isRunning { p.play() }
        }
    }

    private func buffer(_ s: Sound) -> AVAudioPCMBuffer? {
        switch s {
        case .pad(let i): return buffers["pad\(min(max(i, 0), 5))"]
        case .click(let accent): return buffers[accent ? "accent" : "click"]
        case .tick: return buffers["tick"]
        case .chime: return buffers["chime"]
        case .miss: return buffers["miss"]
        }
    }

    // MARK: Synthesis (pre-rendered once)

    private func renderBuffers(rate: Double, format f: AVAudioFormat) {
        func make(_ seconds: Double, _ sample: (Double) -> Double) -> AVAudioPCMBuffer? {
            let frames = AVAudioFrameCount(seconds * rate)
            guard let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: frames), let ch = b.floatChannelData?[0] else { return nil }
            b.frameLength = frames
            let fadeFrames = Int(0.02 * rate)
            for n in 0..<Int(frames) {
                var v = sample(Double(n) / rate)
                let left = Int(frames) - n
                if left < fadeFrames { v *= Double(left) / Double(fadeFrames) }
                ch[n] = Float(v)
            }
            return b
        }
        func tri(_ x: Double) -> Double {       // triangle wave, period 1
            let p = x - x.rounded(.down)
            return p < 0.5 ? 4 * p - 1 : 3 - 4 * p
        }
        let tau = 2 * Double.pi
        for (i, hz) in Self.padHz.enumerated() {
            let decay = 0.42 * pow(261.63 / hz, 0.35)
            buffers["pad\(i)"] = make(1.15) { t in
                let attack = min(1, t / 0.004)
                let body = 0.62 * sin(tau * hz * t) + 0.14 * tri(hz * t)
                let bright = 0.2 * sin(tau * hz * 4 * t) * exp(-t / 0.07) + 0.06 * sin(tau * hz * 10 * t) * exp(-t / 0.018)
                return 0.46 * attack * (body * exp(-t / decay) + bright)
            }
        }
        func blip(_ hz: Double, _ amp: Double, _ dec: Double) -> AVAudioPCMBuffer? {
            make(0.09) { t in
                let attack = min(1, t / 0.0015)
                return amp * attack * exp(-t / dec) * (0.75 * sin(tau * hz * t) + 0.25 * sin(tau * hz * 1.5 * t))
            }
        }
        buffers["click"] = blip(1568, 0.34, 0.016)
        buffers["accent"] = blip(2093, 0.44, 0.02)
        buffers["tick"] = blip(1318, 0.15, 0.011)
        let chimeNotes: [(Double, Double)] = [(659.25, 0), (783.99, 0.075), (1046.5, 0.15)]
        buffers["chime"] = make(1.3) { t in
            var v = 0.0
            for (hz, at) in chimeNotes where t >= at {
                let u = t - at
                let env = min(1, u / 0.003) * exp(-u / 0.38)
                v += env * (0.7 * sin(tau * hz * u) + 0.18 * sin(tau * hz * 2.76 * u) * exp(-u / 0.12))
            }
            return 0.22 * v
        }
        buffers["miss"] = make(0.16) { t in
            let hz = 150 - 260 * t
            return 0.26 * min(1, t / 0.003) * exp(-t / 0.04) * sin(tau * hz * t)
        }
    }
}
