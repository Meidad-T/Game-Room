import AVFoundation

/// Sing It Back — spoken syllables from Apple's built-in speech voice, the raw material of the demo singer
/// (`SingItBackSinger`).
///
/// Each syllable the phrase needs is spoken ONCE per voice with `AVSpeechSynthesizer.write(_:toBufferCallback:)` into
/// PCM (offline: no audio plays, nothing leaves the phone), then kept in memory and as a small tmp file (the stage's
/// 24 h tmp clean-up removes it), so later rounds and matches start instantly. Only the phrase's syllables are rendered
/// (<= ~60 KB each). Missing voices, a synthesizer that never answers (3 s timeout) or silent output -> no sample, and
/// the caller sings with the robot choir instead.
final class SingItBackSpeech: NSObject, AVSpeechSynthesizerDelegate {
    static let shared = SingItBackSpeech()

    struct Sample {
        let x: [Float]
        let rate: Double
    }

    /// What the voice is asked to say per syllable (`SingItBackSyllable.all` order), spelled so it is said right
    /// (a bare "la" is read "L.A.", "bo" as letters).
    static let spellings = ["beeep", "dee", "mee", "hey", "meh", "lah", "kah", "rah", "mah", "nah",
                            "bow", "row", "no", "boop", "doo", "boo", "goo"]
    /// Bump when the spellings or the utterance settings change (new cache files).
    static let version = 1

    /// The voices we try, best first: Samantha (clear en-US, built in on iOS 17+), then the system's en-US voice.
    static let preferred = ["com.apple.voice.compact.en-US.Samantha", "com.apple.voice.super-compact.en-US.Samantha",
                            "com.apple.voice.enhanced.en-US.Samantha"]

    static func pickVoice() -> AVSpeechSynthesisVoice? {
        for id in preferred { if let v = AVSpeechSynthesisVoice(identifier: id) { return v } }
        if let v = AVSpeechSynthesisVoice(language: "en-US") { return v }
        return AVSpeechSynthesisVoice.speechVoices().first { $0.language.hasPrefix("en") }
    }

    /// Test hook: pretend no voice exists (the robot fallback path).
    var voiceOverride: (() -> AVSpeechSynthesisVoice?)?
    /// Seconds a syllable may take before it counts as missing.
    var timeout: TimeInterval = 3

    private let synth = AVSpeechSynthesizer()
    private var memory: [String: Sample] = [:]
    private struct Job {
        let key: String
        let text: String
        let voice: AVSpeechSynthesisVoice
        let token: Int
    }
    private var queue: [Job] = []
    private var current: Job?
    private var waiting: [String: [(Sample?) -> Void]] = [:]
    private var tokens = 0
    private final class Acc {
        let lock = NSLock()
        var x: [Float] = []
        var rate = 0.0
    }
    private var acc = Acc()

    private let unitLock = NSLock()
    private var units: [String: SingItBackSinger.Unit] = [:]

    override init() {
        super.init()
        synth.delegate = self
    }

    private static func key(_ voice: AVSpeechSynthesisVoice, _ syllable: Int) -> String {
        "\(voice.identifier)|\(syllable)|\(version)"
    }

    private static func file(_ key: String) -> URL {
        let safe = key.map { $0.isLetter || $0.isNumber ? String($0) : "_" }.joined()
        return SingItBackAudio.folder.appendingPathComponent("syl-\(safe).f32")
    }

    /// The samples for `syllables` (main thread; `done` on the main thread): the voice used (nil = none) and the
    /// syllables that rendered.
    func samples(for syllables: [Int], done: @escaping (_ voice: String?, _ samples: [Int: Sample]) -> Void) {
        guard let voice = voiceOverride.map({ $0() }) ?? Self.pickVoice() else { done(nil, [:]); return }
        let wanted = Array(Set(syllables.filter { $0 >= 0 && $0 < Self.spellings.count })).sorted()
        var got: [Int: Sample] = [:]
        var left = wanted.count
        guard left > 0 else { done(voice.identifier, [:]); return }
        for s in wanted {
            sample(s, voice: voice) { x in
                if let x { got[s] = x }
                left -= 1
                if left == 0 { done(voice.identifier, got) }
            }
        }
    }

    private func sample(_ syllable: Int, voice: AVSpeechSynthesisVoice, done: @escaping (Sample?) -> Void) {
        let key = Self.key(voice, syllable)
        if let s = memory[key] { done(s); return }
        if waiting[key] != nil { waiting[key]!.append(done); return }
        waiting[key] = [done]
        let url = Self.file(key)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let cached = Self.read(url)
            DispatchQueue.main.async {
                guard let self else { return }
                if let cached { self.deliver(key, cached); return }
                self.tokens += 1
                self.queue.append(Job(key: key, text: Self.spellings[syllable], voice: voice, token: self.tokens))
                self.runNext()
            }
        }
    }

    private func deliver(_ key: String, _ s: Sample?) {
        if let s { memory[key] = s }
        let list = waiting.removeValue(forKey: key) ?? []
        for f in list { f(s) }
    }

    private func runNext() {
        guard current == nil, !queue.isEmpty else { return }
        let job = queue.removeFirst()
        current = job
        let box = Acc()
        acc = box
        let u = AVSpeechUtterance(string: job.text)
        u.voice = job.voice
        u.rate = AVSpeechUtteranceDefaultSpeechRate * 0.85
        u.pitchMultiplier = 1
        u.volume = 1
        let token = job.token
        synth.write(u) { [weak self] buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer else { return }
            if pcm.frameLength == 0 {
                DispatchQueue.main.async { self?.finish(token) }
                return
            }
            let n = Int(pcm.frameLength)
            box.lock.lock()
            box.rate = pcm.format.sampleRate
            if let f = pcm.floatChannelData {
                box.x.append(contentsOf: UnsafeBufferPointer(start: f[0], count: n))
            } else if let i = pcm.int16ChannelData {
                box.x.append(contentsOf: UnsafeBufferPointer(start: i[0], count: n).map { Float($0) / 32768 })
            } else if let i = pcm.int32ChannelData {
                box.x.append(contentsOf: UnsafeBufferPointer(start: i[0], count: n).map { Float($0) / 2_147_483_648 })
            }
            box.lock.unlock()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
            guard let self, self.current?.token == token else { return }
            self.synth.stopSpeaking(at: .immediate)
            self.finish(token, timedOut: true)
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        // Some systems never send the empty "end" buffer: finish shortly after the utterance ends.
        DispatchQueue.main.async { [weak self] in
            guard let token = self?.current?.token else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self?.finish(token) }
        }
    }

    private func finish(_ token: Int, timedOut: Bool = false) {
        guard let job = current, job.token == token else { return }
        current = nil
        acc.lock.lock()
        let x = acc.x, rate = acc.rate
        acc.lock.unlock()
        var sample: Sample?
        if !timedOut, rate >= 8000, x.count > Int(rate * 0.1) {
            var peak: Float = 0
            for v in x { peak = max(peak, abs(v)) }
            if peak > 1e-3, peak.isFinite {
                let s = Sample(x: x, rate: rate)
                sample = s
                let url = Self.file(job.key)
                DispatchQueue.global(qos: .utility).async { Self.write(s, to: url) }
            }
        }
        deliver(job.key, sample)
        runNext()
    }

    // MARK: Units (measured samples), cached per voice / syllable; any thread

    func units(for samples: [Int: Sample], voice: String) -> [Int: SingItBackSinger.Unit] {
        var out: [Int: SingItBackSinger.Unit] = [:]
        for (s, sample) in samples {
            let key = "\(voice)|\(s)|\(Self.version)"
            unitLock.lock()
            let cached = units[key]
            unitLock.unlock()
            if let cached { out[s] = cached; continue }
            guard let u = SingItBackSinger.unit(from: sample.x, sampleRate: sample.rate, syllable: SingItBackSyllable.at(s)) else { continue }
            unitLock.lock()
            units[key] = u
            unitLock.unlock()
            out[s] = u
        }
        return out
    }

    /// Forgets everything in memory (tests; memory warnings).
    func purge() {
        memory = [:]
        unitLock.lock()
        units = [:]
        unitLock.unlock()
    }

    // MARK: Cache files: Float64 rate + Float32 samples

    private static func write(_ s: Sample, to url: URL) {
        var d = Data()
        var r = s.rate
        d.append(Data(bytes: &r, count: 8))
        s.x.withUnsafeBufferPointer { d.append(Data(buffer: $0)) }
        try? d.write(to: url, options: .atomic)
    }

    private static func read(_ url: URL) -> Sample? {
        guard let d = try? Data(contentsOf: url), d.count > 8 + 4 * 1000 else { return nil }
        let rate = d.prefix(8).withUnsafeBytes { $0.loadUnaligned(as: Double.self) }
        guard rate >= 8000, rate <= 96000 else { return nil }
        let x: [Float] = d.dropFirst(8).withUnsafeBytes { raw in
            (0..<(raw.count / 4)).map { raw.loadUnaligned(fromByteOffset: $0 * 4, as: Float.self) }
        }
        return Sample(x: x, rate: rate)
    }
}
