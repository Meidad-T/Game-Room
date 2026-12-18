import AVFoundation
import QuartzCore

/// Sing It Back audio (stage only, never used by the rules): the audio session, playback of synthesized PCM (the robot
/// choir, the robot re-singing a take) and of a recording, and the microphone take (`SingItBackRecorder`).
///
/// Session (the shared policy, `GameAudioSession`, so the core sound and this game never fight over it):
/// `.playAndRecord` + `.defaultToSpeaker` for a round (demo + count-in + recording), `.playback` while the player asked
/// to hear something outside a round, `.ambient` otherwise (and for the automatic reveal playback, so the silent switch
/// is respected).
///
/// Sounds switch: playback follows the player's Sound effects setting (tap your avatar) — off = every playback runs
/// silently (same timing, the staff and mouths still move), turned back on mid-playback = heard from there.
final class SingItBackAudio: NSObject, AVAudioPlayerDelegate {
    enum Session { case ambient, playback, round }

    /// Takes the category for `mode` (only when it changes) and ALWAYS (re)activates the session: an interruption (a
    /// call, Siri, another app) or `relax()` leaves it inactive with the same category, and a recorder started on an
    /// inactive session gets no input.
    static func setSession(_ mode: Session) {
        switch mode {
        case .ambient: GameAudioSession.use(.ambient)
        case .playback: GameAudioSession.use(.playback)
        case .round: GameAudioSession.use(.record)
        }
    }

    /// Back to `.ambient` and let other apps' audio resume (call when nothing plays or records).
    static func relax() {
        GameAudioSession.relax()
    }

    /// The player's Sound effects switch.
    static var soundOn: Bool { GameSound.effectsEnabled }

    private var settingsObserver: NSObjectProtocol?

    override init() {
        super.init()
        settingsObserver = NotificationCenter.default.addObserver(forName: GameSound.settingsDidChange, object: nil,
                                                                  queue: .main) { [weak self] _ in
            self?.player?.volume = Self.soundOn ? 1 : 0
        }
    }

    deinit {
        if let o = settingsObserver { NotificationCenter.default.removeObserver(o) }
    }

    // MARK: Microphone permission

    enum Permission { case granted, denied, undetermined }

    static var permission: Permission {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return .granted
        case .denied: return .denied
        default: return .undetermined
        }
    }

    static func requestPermission(_ done: @escaping (Bool) -> Void) {
        AVAudioApplication.requestRecordPermission { ok in DispatchQueue.main.async { done(ok) } }
    }

    // MARK: Playback

    private var player: AVAudioPlayer?
    private var finish: (() -> Void)?
    /// Loudness envelope of the PCM being played (20 ms steps, 0...1), for the robots' LED mouths.
    private(set) var envelope: [Float] = []
    static let envelopeStep = 0.02

    var isPlaying: Bool { player?.isPlaying == true }
    /// Seconds into the current playback (nil when nothing plays).
    var time: TimeInterval? { isPlaying ? player?.currentTime : nil }

    /// Plays mono PCM (-1...1). `done` runs on the main queue when it ends or is stopped.
    @discardableResult
    func play(samples: [Float], sampleRate: Double, done: (() -> Void)? = nil) -> Bool {
        stop()
        envelope = Self.envelope(samples, sampleRate: sampleRate)
        guard let p = try? AVAudioPlayer(data: Self.wav(samples, sampleRate: sampleRate)) else { return false }
        return start(p, done: done)
    }

    /// Plays an audio file (the recording).
    @discardableResult
    func play(file: URL, done: (() -> Void)? = nil) -> Bool {
        stop()
        envelope = []
        guard let p = try? AVAudioPlayer(contentsOf: file) else { return false }
        return start(p, done: done)
    }

    private func start(_ p: AVAudioPlayer, done: (() -> Void)?) -> Bool {
        p.delegate = self
        p.volume = Self.soundOn ? 1 : 0
        p.prepareToPlay()
        guard p.play() else { return false }
        player = p
        finish = done
        return true
    }

    func stop() {
        let f = finish
        finish = nil
        player?.stop()
        player = nil
        f?()
    }

    func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.player === p else { return }
            self.player = nil
            let f = self.finish
            self.finish = nil
            f?()
        }
    }

    /// Envelope value (0...1) at `t` seconds into the playback.
    func level(at t: TimeInterval) -> Float {
        let i = Int(t / Self.envelopeStep)
        return i >= 0 && i < envelope.count ? envelope[i] : 0
    }

    static func envelope(_ x: [Float], sampleRate: Double) -> [Float] {
        let step = max(1, Int(sampleRate * envelopeStep))
        var out: [Float] = []
        out.reserveCapacity(x.count / step + 1)
        var i = 0
        var peak: Float = 1e-6
        while i < x.count {
            let end = min(x.count, i + step)
            var s: Float = 0
            for j in i..<end { s += x[j] * x[j] }
            let rms = (s / Float(end - i)).squareRoot()
            out.append(rms)
            peak = max(peak, rms)
            i = end
        }
        return out.map { min(1, $0 / peak) }
    }

    /// 16-bit PCM WAV in memory.
    static func wav(_ x: [Float], sampleRate: Double) -> Data {
        let sr = UInt32(sampleRate.rounded())
        var d = Data()
        func u32(_ v: UInt32) { var le = v.littleEndian; d.append(Data(bytes: &le, count: 4)) }
        func u16(_ v: UInt16) { var le = v.littleEndian; d.append(Data(bytes: &le, count: 2)) }
        let bytes = UInt32(x.count * 2)
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes)
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(sr); u32(sr * 2); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(bytes)
        var pcm = [Int16](repeating: 0, count: x.count)
        for i in x.indices { pcm[i] = Int16(max(-1, min(1, x[i])) * 32_000) }
        pcm.withUnsafeBufferPointer { d.append(UnsafeBufferPointer(start: UnsafeRawPointer($0.baseAddress!).assumingMemoryBound(to: UInt8.self), count: x.count * 2)) }
        return d
    }

    // MARK: Recording files (tmp, cleaned up)

    static var folder: URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("SingItBack", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    /// Removes recordings older than `age` seconds (they only need to live until their turn is sent).
    static func cleanUp(olderThan age: TimeInterval = 24 * 3600) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let cutoff = Date().addingTimeInterval(-age)
        for u in items {
            let date = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if date < cutoff { try? fm.removeItem(at: u) }
        }
    }

    /// Writes mono PCM as AAC (.m4a), at half the rate when it's >= 32 kHz (a voice needs no more; half the bytes).
    static func writeM4A(_ input: [Float], sampleRate inRate: Double, to url: URL) throws {
        try? FileManager.default.removeItem(at: url)
        var x = input, sampleRate = inRate
        if sampleRate >= 32_000 {
            x = stride(from: 0, to: input.count - 1, by: 2).map { (input[$0] + input[$0 + 1]) / 2 }
            sampleRate /= 2
        }
        // 48 kbps from 16 kHz up; the AAC encoder refuses that under 16 kHz (8 kHz Bluetooth / headset mics): 24 kbps
        // there, and if a rate still refuses a fixed bit rate, the encoder's own choice.
        var settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate,
                                       AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: sampleRate < 16_000 ? 24_000 : 48_000,
                                       AVEncoderBitRateStrategyKey: AVAudioBitRateStrategy_Constant,
                                       AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue]
        do {
            try write(x, settings: settings, to: url)
        } catch {
            try? FileManager.default.removeItem(at: url)
            settings[AVEncoderBitRateKey] = nil
            settings[AVEncoderBitRateStrategyKey] = nil
            try write(x, settings: settings, to: url)
        }
    }

    private static func write(_ x: [Float], settings: [String: Any], to url: URL) throws {
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(max(1, x.count))),
              let ch = buf.floatChannelData else { throw NSError(domain: "SingItBack", code: 1) }
        buf.frameLength = AVAudioFrameCount(x.count)
        x.withUnsafeBufferPointer { src in
            if let b = src.baseAddress { ch[0].update(from: b, count: x.count) }
        }
        try file.write(from: buf)
    }
}

/// The microphone take: an `AVAudioEngine` input tap that keeps every sample (mono, hardware rate), with host-time
/// stamps so the stage can cut exactly the recording window, plus live pitch / level readings computed off the audio
/// thread for the "you are here" line and the meter.
final class SingItBackRecorder {
    struct Reading {
        /// Host time (seconds, `CACurrentMediaTime` clock) of the reading.
        let time: Double
        /// MIDI pitch (fractional), nil when silent / unvoiced.
        let pitch: Double?
        /// dBFS.
        let level: Float
    }

    private let engine = AVAudioEngine()
    /// The recorder's own engine (its configuration-change notes are the ones that matter, not another engine's).
    var audioEngine: AVAudioEngine { engine }
    private let lock = NSLock()
    private var samples: [Float] = []
    private var firstHost: Double?
    private var readings: [Reading] = []
    private var liveBusy = false
    private var lastLive = 0
    private let liveQueue = DispatchQueue(label: "singitback.live", qos: .userInitiated)
    private(set) var sampleRate: Double = 0
    private(set) var isRunning = false

    enum Failure: Error { case noInput }

    func start() throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate >= 8000, format.channelCount > 0 else { throw Failure.noInput }
        sampleRate = format.sampleRate
        samples.reserveCapacity(Int(format.sampleRate * 14))
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, when in
            self?.receive(buffer, when)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        isRunning = true
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    private func receive(_ buffer: AVAudioPCMBuffer, _ when: AVAudioTime) {
        guard let ch = buffer.floatChannelData else { return }
        let n = Int(buffer.frameLength)
        guard n > 0 else { return }
        lock.lock()
        if firstHost == nil {
            firstHost = when.isHostTimeValid ? AVAudioTime.seconds(forHostTime: when.hostTime)
                : CACurrentMediaTime() - Double(n) / sampleRate
        }
        // Keep at most ~14 s (the window is <= ~8 s; never grow without bound).
        if samples.count < Int(sampleRate * 14) { samples.append(contentsOf: UnsafeBufferPointer(start: ch[0], count: n)) }
        let count = samples.count
        let due = !liveBusy && count - lastLive >= Int(sampleRate * 0.035)
        var tail: [Float] = []
        if due {
            liveBusy = true
            lastLive = count
            tail = Array(samples.suffix(Int(sampleRate * 0.1)))
        }
        let t0 = firstHost ?? 0
        lock.unlock()
        guard due else { return }
        let sr = sampleRate
        liveQueue.async { [weak self] in
            let pitch = SingItBackAnalyzer.livePitch(tail[...], sampleRate: sr)
            let level = SingItBackAnalyzer.level(tail.suffix(Int(sr * 0.03)))
            guard let self else { return }
            self.lock.lock()
            self.readings.append(Reading(time: t0 + Double(count) / sr, pitch: pitch, level: level))
            self.liveBusy = false
            self.lock.unlock()
        }
    }

    /// Samples captured so far (0 = the microphone never delivered anything).
    var sampleCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return samples.count
    }

    /// Readings since the last call (main thread).
    func drainReadings() -> [Reading] {
        lock.lock()
        defer { lock.unlock() }
        let r = readings
        readings = []
        return r
    }

    /// Exactly `lengthMs` of audio starting at host time `start` (zeros where nothing was recorded), mono, at a rate
    /// the analyzer takes (16...48 kHz). Returns the samples and their rate.
    func window(start: Double, lengthMs: Int) -> (samples: [Float], rate: Double) {
        lock.lock()
        let x = samples
        let t0 = firstHost ?? start
        lock.unlock()
        let sr = sampleRate
        let offset = Int(((start - t0) * sr).rounded())
        let count = max(0, Int(Double(lengthMs) / 1000 * sr))
        var out = [Float](repeating: 0, count: count)
        for i in 0..<count {
            let j = offset + i
            if j >= 0 && j < x.count { out[i] = x[j].isFinite ? x[j] : 0 }
        }
        // Very high hardware rates: halve until <= 48 kHz (pair averages; the analyzer resamples to 16 kHz anyway).
        var rate = sr
        while rate > 48_000 {
            out = stride(from: 0, to: out.count - 1, by: 2).map { (out[$0] + out[$0 + 1]) / 2 }
            rate /= 2
        }
        return (out, rate)
    }
}
