import Foundation

/// A track compiled for playback: every sample it needs, rendered once, and its patterns turned into plain arrays so the
/// audio thread only does lookups. Built off the main thread (`GameSound` caches one per track).
final class GameMusicBank {
    struct Drum { var sample: GameSoundSample; var layer: Int; var gain: Float; var pan: Float; var vel: [Float] }
    struct Chord {
        var pad: GameSoundSample?
        var stab: GameSoundSample?
        /// Indexed by `bassRoles`: root, octave, fifth, third, seventh, approach (half step under the next root).
        var bass: [GameSoundSample]
        /// The chord's tones climbing over two octaves.
        var arp: [GameSoundSample]
    }
    struct LeadStep { var op: UInt8; var sample: GameSoundSample? }   // op: 0 hold, 1 note, 2 release
    struct Section {
        var bars: Int
        var chords: [Chord]                   // one per bar
        var drums: [Drum]
        var fill: [Drum]?
        var bass: [[Int8]]                    // per bar-of-pattern, 16 steps: -2 nothing, -1 release, 0...5 role
        var bassVel: [[Float]]
        var pad: [Bool], stab: [Bool]         // 16 steps (or more, cycled)
        var arp: [Int]                        // -1 rest, else ladder index
        var lead: [[LeadStep]]?               // per bar, 16 steps
    }

    static let bassRoles: [Character] = ["R", "O", "5", "3", "7", "n"]

    let track: GameMusicTrack
    let spec: MusicSpec
    let sections: [Section]
    let kit: [DrumHit: GameSoundSample]
    let crash: GameSoundSample?, riser: GameSoundSample?, crackle: GameSoundSample?
    /// Bytes of sample memory (memory budget checks).
    let bytes: Int

    var barSeconds: Double { 240 / spec.tempo }

    init(_ track: GameMusicTrack) {
        self.track = track
        let spec = track.spec
        self.spec = spec
        let bar = 240 / spec.tempo
        var bytes = 0
        func keep(_ s: GameSoundSample) -> GameSoundSample { bytes += s.count * 4; return s }

        var kit: [DrumHit: GameSoundSample] = [:]
        func drum(_ hit: DrumHit) -> GameSoundSample {
            if let s = kit[hit] { return s }
            let s = keep(GameMusicInstruments.drum(hit, kit: spec.kit, barSeconds: bar))
            kit[hit] = s
            return s
        }
        var basses: [Int: GameSoundSample] = [:], leads: [Int: GameSoundSample] = [:], arps: [Int: GameSoundSample] = [:]
        var pads: [String: GameSoundSample] = [:], stabs: [String: GameSoundSample] = [:]
        func bassNote(_ m: Int) -> GameSoundSample {
            if let s = basses[m] { return s }
            let s = keep(GameMusicInstruments.bass(m, style: spec.bassStyle)); basses[m] = s; return s
        }
        func arpNote(_ m: Int, _ style: LeadStyle) -> GameSoundSample {
            if let s = arps[m] { return s }
            let s = keep(GameMusicInstruments.lead(m, style: style)); arps[m] = s; return s
        }
        func leadNote(_ m: Int, _ style: LeadStyle) -> GameSoundSample {
            if let s = leads[m] { return s }
            let s = keep(GameMusicInstruments.lead(m, style: style)); leads[m] = s; return s
        }
        let padLength = min(3, bar * 1.35 + 0.3)
        func chord(_ name: String, next: String, usesPad: Bool, usesStab: Bool, roles: Set<Int>, arpSteps: Set<Int>) -> Chord {
            let c = MusicTheory.chord(name), n = MusicTheory.chord(next)
            var pad: GameSoundSample?, stab: GameSoundSample?
            let voicing = MusicTheory.voicing(c, low: spec.chordLow)
            if usesPad, let style = spec.padStyle {
                pad = pads[name] ?? keep(GameMusicInstruments.chord(voicing, style: style, length: style == .chipChord ? bar * 0.6 : padLength))
                pads[name] = pad
            }
            if usesStab, let style = spec.stabStyle {
                stab = stabs[name] ?? keep(GameMusicInstruments.chord(voicing, style: style, length: style == .housePiano ? 0.65 : 0.32))
                stabs[name] = stab
            }
            let root = MusicTheory.fold(c.bass, low: spec.bassLow)
            let third = c.intervals.first { $0 == 3 || $0 == 4 } ?? (c.intervals.contains(5) ? 5 : 2)
            let seventh = c.intervals.first { $0 == 10 || $0 == 11 } ?? 10
            var approach = MusicTheory.fold(n.bass, low: spec.bassLow) - 1
            if approach < spec.bassLow { approach += 12 }
            // Only the notes the patterns can reach are rendered (unused slots reuse the root / first note).
            let notes = [root, root + 12, root + 7, root + third, root + seventh, approach]
            let rootSample = bassNote(root)
            let bass = notes.enumerated().map { i, m in roles.contains(i) ? bassNote(m) : rootSample }
            var arp: [GameSoundSample] = []
            if !arpSteps.isEmpty, let style = spec.arpStyle {
                let ladder = MusicTheory.ladder(c, low: spec.arpLow)
                let used = Set(arpSteps.map { $0 % ladder.count })
                let first = arpNote(ladder[used.min() ?? 0], style)
                arp = ladder.enumerated().map { i, m in used.contains(i) ? arpNote(m, style) : first }
            }
            return Chord(pad: pad, stab: stab, bass: bass, arp: arp)
        }
        func drums(_ lines: [DrumLine]) -> [Drum] {
            lines.map { Drum(sample: drum($0.hit), layer: $0.layer, gain: $0.gain, pan: $0.pan, vel: $0.pattern.map(MusicTheory.velocity)) }
        }

        var compiled: [Section] = []
        for (si, sec) in spec.sections.enumerated() {
            let nextSection = spec.sections[(si + 1) % spec.sections.count]
            var chords: [Chord] = []
            let roles = Set(sec.bass.compactMap { ch -> Int? in
                ch == "n" ? 5 : Self.bassRoles.firstIndex(of: Character(ch.uppercased()))
            })
            let arpSteps = Set((sec.arp ?? "").compactMap(\.wholeNumberValue))
            for b in 0..<sec.bars {
                let name = sec.chords[b % sec.chords.count]
                let next = b + 1 < sec.bars ? sec.chords[(b + 1) % sec.chords.count] : nextSection.chords[0]
                chords.append(chord(name, next: next, usesPad: sec.pad != nil, usesStab: sec.stab != nil, roles: roles, arpSteps: arpSteps))
            }
            let bassChars = Array(sec.bass)
            var bass: [[Int8]] = [], bassVel: [[Float]] = []
            for barStart in stride(from: 0, to: max(16, bassChars.count), by: 16) {
                var steps = [Int8](repeating: -2, count: 16), vel = [Float](repeating: 1, count: 16)
                for i in 0..<16 where barStart + i < bassChars.count {
                    let ch = bassChars[barStart + i]
                    if ch == "_" { steps[i] = -1; continue }
                    let upper = Character(ch.uppercased())
                    let key: Character = ch == "n" ? "n" : upper
                    if let role = Self.bassRoles.firstIndex(of: key) {
                        steps[i] = Int8(role)
                        vel[i] = ch.isLowercase && ch != "n" ? 0.62 : 1
                    }
                }
                bass.append(steps); bassVel.append(vel)
            }
            let flags = { (p: String?) -> [Bool] in (p ?? "").isEmpty ? [Bool](repeating: false, count: 16) : p!.map { $0 == "x" } }
            let arp = (sec.arp ?? "").map { ch -> Int in ch.wholeNumberValue ?? -1 }
            var lead: [[LeadStep]]?
            if let lines = sec.lead, let style = spec.leadStyle {
                lead = lines.map { line in
                    let tokens = line.split(separator: " ").map(String.init)
                    return (0..<16).map { i -> LeadStep in
                        guard i < tokens.count else { return LeadStep(op: 0, sample: nil) }
                        switch tokens[i] {
                        case ".": return LeadStep(op: 0, sample: nil)
                        case "_": return LeadStep(op: 2, sample: nil)
                        default:
                            guard let m = MusicTheory.midi(tokens[i]) else { return LeadStep(op: 0, sample: nil) }
                            return LeadStep(op: 1, sample: leadNote(m, style))
                        }
                    }
                }
            }
            compiled.append(Section(bars: sec.bars, chords: chords, drums: drums(sec.drums), fill: sec.fill.map(drums),
                                    bass: bass, bassVel: bassVel, pad: flags(sec.pad), stab: flags(sec.stab),
                                    arp: arp.isEmpty ? [-1] : arp, lead: lead))
        }
        sections = compiled
        crash = spec.crash ? drum(.crash) : nil
        riser = spec.riser ? drum(.riser) : nil
        crackle = spec.crackle ? drum(.crackle) : nil
        self.kit = kit
        self.bytes = bytes
    }
}

/// Note names, chord symbols and voicings.
enum MusicTheory {
    struct ChordShape { var root: Int; var intervals: [Int]; var bass: Int }

    static func velocity(_ c: Character) -> Float {
        switch c { case "X": return 1.2; case "x": return 1; case "o": return 0.6; case "g": return 0.35; default: return 0 }
    }

    private static let letters: [Character: Int] = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11]

    /// "C#5" / "Bb4" / "E6" -> MIDI (C4 = 60).
    static func midi(_ name: String) -> Int? {
        var chars = Array(name)
        guard let first = chars.first, let base = letters[first] else { return nil }
        chars.removeFirst()
        var pc = base
        if chars.first == "#" { pc += 1; chars.removeFirst() } else if chars.first == "b" { pc -= 1; chars.removeFirst() }
        guard let octave = Int(String(chars)) else { return nil }
        return (octave + 1) * 12 + pc
    }

    /// "Am7", "Fmaj7", "C", "Esus4", "G/B" -> root pitch class, intervals, bass pitch class.
    static func chord(_ name: String) -> ChordShape {
        var parts = name.split(separator: "/").map(String.init)
        var s = Array(parts.removeFirst())
        let root0 = letters[s.first ?? "C"] ?? 0
        s.removeFirst()
        var root = root0
        if s.first == "#" { root += 1; s.removeFirst() } else if s.first == "b" { root -= 1; s.removeFirst() }
        root = (root + 12) % 12
        let quality = String(s)
        let table: [String: [Int]] = [
            "": [0, 4, 7], "m": [0, 3, 7], "7": [0, 4, 7, 10], "maj7": [0, 4, 7, 11], "m7": [0, 3, 7, 10],
            "sus4": [0, 5, 7], "sus2": [0, 2, 7], "add9": [0, 4, 7, 14], "6": [0, 4, 7, 9], "m6": [0, 3, 7, 9],
            "m9": [0, 3, 7, 10, 14], "maj9": [0, 4, 7, 11, 14], "9": [0, 4, 7, 10, 14], "dim": [0, 3, 6],
        ]
        var bass = root
        if let slash = parts.first, let pc = letters[slash.first ?? "C"] {
            bass = (pc + (slash.contains("#") ? 1 : slash.contains("b") ? -1 : 0) + 12) % 12
        }
        return ChordShape(root: root, intervals: table[quality] ?? [0, 4, 7], bass: bass)
    }

    /// Pitch class `pc` in the octave starting at `low`.
    static func fold(_ pc: Int, low: Int) -> Int { low + ((pc - low) % 12 + 12) % 12 }

    /// Close voicing inside [low, low + 12).
    static func voicing(_ c: ChordShape, low: Int) -> [Int] {
        Array(Set(c.intervals.map { fold((c.root + $0) % 12, low: low) })).sorted()
    }

    /// Chord tones (no 9ths) folded above `low`, then the same an octave up.
    static func ladder(_ c: ChordShape, low: Int) -> [Int] {
        let tones = Array(Set(c.intervals.filter { $0 < 12 }.map { fold((c.root + $0) % 12, low: low) })).sorted()
        return tones + tones.map { $0 + 12 }
    }
}

/// One note the sequencer wants played (audio thread -> mixer).
struct MusicEvent {
    var sample: GameSoundSample?     // nil = only release `group`
    var offset: Int                  // frame within the block
    var gain: Float
    var pan: Float
    var layer: Int
    var group: Int                   // -1 none, else a mono group (the previous note in it is released)
    var release: Double              // seconds of that release
}

/// Plays a `GameMusicBank`: a 16th-note step clock driven by the render callback (sample-accurate, tempo + intensity
/// smoothed at runtime). Owned by the audio thread once handed to the mixer — never touched by the main thread again.
final class GameMusicSequencer {
    static let groupBass = 0, groupLead = 1, groupPad = 2, groupBed = 3
    // Constant tables (no array literals on the audio thread — they'd allocate).
    static let humanize: [Float] = [1, 0.9, 0.96, 0.86]
    static let stabPans: [Float] = [-0.25, 0.25]
    static let arpPans: [Float] = [-0.3, 0.3, -0.15, 0.15]

    let bank: GameMusicBank
    private(set) var tempo: Double
    var targetTempo: Double
    private(set) var intensity: Float
    var targetIntensity: Float
    /// Per-layer gains at the end of the last block (and the start of it), from the smoothed intensity.
    private(set) var layerGain = [Float](repeating: 0, count: MusicLayer.count)
    private(set) var previousLayerGain = [Float](repeating: 0, count: MusicLayer.count)
    private var stepPos: Double = 0
    private var nextStep = 0
    private var orderPos = 0
    private var barInSection = -1
    private(set) var barsPlayed = 0
    /// Steps triggered so far (tests).
    private(set) var stepsTriggered = 0

    /// The track's trim (`MusicSpec.level`).
    private let level: Float

    init(bank: GameMusicBank, tempo: Double, intensity: Float) {
        self.bank = bank
        level = bank.spec.level
        self.tempo = tempo
        targetTempo = tempo
        self.intensity = intensity
        targetIntensity = intensity
        computeLayers()
        previousLayerGain = layerGain
        _ = (Self.humanize.count, Self.stabPans.count, Self.arpPans.count)   // initialize the tables off the audio thread
    }

    private var spec: MusicSpec { bank.spec }
    private var section: GameMusicBank.Section { bank.sections[bank.spec.order[orderPos] % bank.sections.count] }

    private func computeLayers() {
        for l in 0..<MusicLayer.count {
            let th = l < spec.thresholds.count ? spec.thresholds[l] : 0
            let u = max(0, min(1, (intensity - th + 0.1) / 0.1))
            layerGain[l] = u * u * (3 - 2 * u)
        }
    }

    private func layerOn(_ l: Int) -> Bool { layerGain[l] > 0.02 || targetGain(l) > 0.02 }

    private func targetGain(_ l: Int) -> Float {
        let th = l < spec.thresholds.count ? spec.thresholds[l] : 0
        return max(0, min(1, (targetIntensity - th + 0.1) / 0.1))
    }

    /// Frames per 16th step at the current tempo.
    func framesPerStep(rate: Double) -> Double { rate * 15 / tempo }

    /// Advances `frames` frames, calling `emit` for every note that starts inside them.
    func advance(frames: Int, rate: Double, emit: (MusicEvent) -> Void) {
        let dt = Double(frames) / rate
        previousLayerGain = layerGain
        tempo += (targetTempo - tempo) * (1 - exp(-dt / 0.45))
        let tc: Double = targetIntensity < intensity ? 0.18 : 0.5      // drops are quick, builds are smooth
        intensity += (targetIntensity - intensity) * Float(1 - exp(-dt / tc))
        computeLayers()

        let fps = framesPerStep(rate: rate)
        let end = stepPos + Double(frames) / fps
        while true {
            let at = Double(nextStep) + (nextStep % 2 == 1 ? spec.swing : 0)
            if at >= end { break }
            let offset = max(0, min(frames - 1, Int((at - stepPos) * fps)))
            trigger(step: nextStep, offset: offset, emit: emit)
            nextStep += 1
        }
        stepPos = end
    }

    private func trigger(step s: Int, offset: Int, emit: (MusicEvent) -> Void) {
        stepsTriggered += 1
        let i = s % 16
        var sectionChanged = false
        if i == 0 {
            barInSection += 1
            if barInSection >= section.bars {
                barInSection = 0
                orderPos = (orderPos + 1) % spec.order.count
                sectionChanged = true
            }
            if s > 0 { barsPlayed += 1 }
        }
        let sec = section
        let bar = barInSection
        let chord = sec.chords[bar % sec.chords.count]
        func note(_ sample: GameSoundSample?, _ gain: Float, _ layer: Int, pan: Float = 0, group: Int = -1, release: Double = 0.03) {
            guard layerOn(layer) else { return }
            emit(MusicEvent(sample: sample, offset: offset, gain: gain * level, pan: pan, layer: layer, group: group, release: release))
        }

        // Drums (the fill takes over the second half of the section's last bar).
        let inFill = bar == sec.bars - 1 && i >= 8 && sec.fill != nil && layerGain[MusicLayer.extra] > 0.5
        for d in (inFill ? sec.fill! : sec.drums) {
            let idx = ((bar * 16) + i) % d.vel.count
            let v = d.vel[idx]
            guard v > 0 else { continue }
            let human: Float = d.layer == MusicLayer.perc || d.layer == MusicLayer.extra ? Self.humanize[(s / 2) % 4] : 1
            note(d.sample, d.gain * v * human, d.layer, pan: d.pan)
        }
        if i == 0, sectionChanged, let crash = bank.crash { note(crash, 0.8, MusicLayer.extra, pan: 0.15) }
        if i == 0, bar == sec.bars - 1, let riser = bank.riser {
            let next = spec.order[(orderPos + 1) % spec.order.count]
            if next != spec.order[orderPos] { note(riser, 0.7, MusicLayer.extra) }
        }
        if i == 0, let crackle = bank.crackle { note(crackle, 1, MusicLayer.chords, group: Self.groupBed, release: 0.05) }

        // Chords.
        if sec.pad[i % sec.pad.count], let pad = chord.pad {
            note(pad, spec.padGain, MusicLayer.chords, group: Self.groupPad, release: 0.22)
        }
        if sec.stab[i % sec.stab.count], let stab = chord.stab {
            note(stab, spec.stabGain, spec.stabLayer, pan: Self.stabPans[(s / 2) % 2])
        }

        // Bass.
        let bassBar = sec.bass[bar % sec.bass.count]
        let role = bassBar[i]
        if role == -1 {
            note(nil, 0, MusicLayer.bass, group: Self.groupBass, release: 0.04)
        } else if role >= 0, Int(role) < chord.bass.count {
            note(chord.bass[Int(role)], spec.bassGain * sec.bassVel[bar % sec.bassVel.count][i], MusicLayer.bass,
                 group: Self.groupBass, release: 0.03)
        }

        // Arp.
        if !chord.arp.isEmpty {
            let a = sec.arp[((bar * 16) + i) % sec.arp.count]
            if a >= 0 {
                let pan = Self.arpPans[a % 4]
                note(chord.arp[a % chord.arp.count], spec.arpGain * (i % 4 == 0 ? 1 : 0.82), MusicLayer.arp, pan: pan)
            }
        }

        // Lead.
        if let lead = sec.lead {
            let st = lead[bar % lead.count][i]
            if st.op == 1 { note(st.sample, spec.leadGain, MusicLayer.lead, pan: 0.05, group: Self.groupLead, release: 0.05) }
            else if st.op == 2 { note(nil, 0, MusicLayer.lead, group: Self.groupLead, release: 0.08) }
        }
    }
}
