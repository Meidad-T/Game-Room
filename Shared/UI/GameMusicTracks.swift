import Foundation

/// Game Room's background music: original procedural loops sequenced in code (`GameMusicSequencer`) from
/// synthesized instruments (`GameMusicInstruments`). No audio files. Start one from a stage with
/// `startMusic(.quiz, tempo: 136, intensity: 0.4)`; raise `setMusicIntensity` as the pressure builds.
public enum GameMusicTrack: String, CaseIterable {
    /// Energetic game-show loop (A minor, ~132 BPM): ticking pulse, driving bass, bouncy mallets; builds into claps,
    /// chord stabs, a hook and snare fills as the intensity rises. Quizzes, timed rounds.
    case quiz
    /// Bouncy chip-flavored loop in the house style (C major, ~140 BPM): square bass, fast arpeggios. Arcade games.
    case arcade
    /// Smooth swung lounge (D major jazz chords, ~96 BPM): electric piano, round bass, brushes, vibes. Card games.
    case lounge
    /// Lo-fi chill (F major 7ths, ~84 BPM): dusty drums, warm keys, vinyl crackle, music box. Calm creative games.
    case studio
    /// Upbeat house (G major, ~124 BPM): four-on-the-floor, offbeat bass, piano stabs, a pluck hook. Party games.
    case party

    /// The track's natural tempo (BPM) — `startMusic(_:tempo:)` uses it when no tempo is given.
    public var baseTempo: Double { spec.tempo }

    var spec: MusicSpec {
        switch self {
        case .quiz: return MusicSpecs.quiz
        case .arcade: return MusicSpecs.arcade
        case .lounge: return MusicSpecs.lounge
        case .studio: return MusicSpecs.studio
        case .party: return MusicSpecs.party
        }
    }
}

// MARK: - Spec model

/// The 8 intensity layers every track uses. A layer is fully on once the intensity reaches its threshold
/// (`MusicSpec.thresholds`) and fades in over the 0.1 below it.
enum MusicLayer {
    static let chords = 0, bass = 1, kick = 2, perc = 3, backbeat = 4, arp = 5, lead = 6, extra = 7
    static let count = 8
}

enum DrumHit: Int, CaseIterable {
    case kick, snare, clap, hat, openHat, shaker, rim, tick, crash, riser, tom, crackle
}

enum DrumKitStyle { case punchy, chip, brush, dusty, house }
enum BassStyle { case pluck, chip, round, sub, house }
enum ChordStyle { case warmPad, brightStab, chipChord, ep, lofiEP, housePiano }
enum LeadStyle { case marimba, pluck, chipArp, chipLead, vibes, musicBox }

/// One drum part: `pattern` is 16 steps per bar (16th notes), optionally several bars long (cycled):
/// `X` accent, `x` hit, `o` soft, `g` ghost, `.` rest.
struct DrumLine {
    var hit: DrumHit
    var layer: Int
    var gain: Float
    var pan: Float = 0
    var pattern: String
}

/// A few bars with one chord per bar (cycled). Parts:
/// - `bass` (16 steps per bar, cycled per bar): `R` root, `O` root an octave up, `5` fifth, `3` third, `7` seventh,
///   `n` a half step under the next bar's root; lower case = soft; `_` = release; `.` = keep ringing.
/// - `pad` / `stab`: `x` = play the bar's chord (the pad rings until the next pad hit).
/// - `arp`: digits index the chord's tones climbing over two octaves (0 = root); `.` rest. 16 or 32 steps.
/// - `lead`: per bar, 16 space-separated tokens: a note ("E5", "F#5", "Bb4"), `.` = hold, `_` = release.
/// - `fill`: replaces `drums` in the second half of the section's last bar (layer `extra` decides if it plays).
struct MusicSection {
    var bars: Int
    var chords: [String]
    var drums: [DrumLine]
    var fill: [DrumLine]? = nil
    var bass: String
    var pad: String? = nil
    var stab: String? = nil
    var arp: String? = nil
    var lead: [String]? = nil
}

struct MusicSpec {
    var tempo: Double
    /// Delay of odd 16th steps, in steps (0 = straight, 0.2 = lazy swing).
    var swing: Double = 0
    /// Intensity at which each `MusicLayer` is fully on.
    var thresholds: [Float]
    var sections: [MusicSection]
    /// Section order, looped.
    var order: [Int]
    var kit: DrumKitStyle
    var bassStyle: BassStyle
    var padStyle: ChordStyle?
    var stabStyle: ChordStyle?
    var arpStyle: LeadStyle?
    var leadStyle: LeadStyle?
    /// Lowest MIDI note of the bass / chord / arp windows (notes are folded into the octave above).
    var bassLow = 33, chordLow = 55, arpLow = 67
    /// Mix gains per part.
    var bassGain: Float = 0.9, padGain: Float = 0.8, stabGain: Float = 0.7, arpGain: Float = 0.6, leadGain: Float = 0.7
    /// Crash on each new section + a noise riser into it (on the `extra` layer).
    var crash = true, riser = true
    /// A vinyl crackle bed on the `chords` layer (lo-fi).
    var crackle = false
    /// Layer of the chord stabs (the game-show pulse comes in with the claps; house piano with the arps).
    var stabLayer = MusicLayer.backbeat
    /// Track trim (every note's gain): evens out the tracks' loudness, measured (`testTracksSitAtAConsistentLoudness`).
    var level: Float = 1
}

// MARK: - The tracks (all original)

enum MusicSpecs {
    private static func d(_ hit: DrumHit, _ layer: Int, _ gain: Float, _ pattern: String, pan: Float = 0) -> DrumLine {
        DrumLine(hit: hit, layer: layer, gain: gain, pan: pan, pattern: pattern)
    }
    private typealias L = MusicLayer

    // QUIZ — game-show energy. Calm "thinking" pulse at low intensity, full band with stabs + hook + fills at high.
    static let quiz: MusicSpec = {
        let groove: [DrumLine] = [
            d(.kick, L.kick, 1, "x...x...x...x..."),
            d(.clap, L.backbeat, 0.8, "....x.......x..."),
            d(.hat, L.perc, 0.55, "..x...x...x...x.", pan: 0.25),
            d(.tick, L.perc, 0.3, "x...x...x...x...", pan: -0.3),
            d(.shaker, L.extra, 0.5, "gggogggogggogggo", pan: -0.2),
            d(.openHat, L.extra, 0.4, "..x...x...x...x.", pan: 0.3),
        ]
        let fill: [DrumLine] = [
            d(.kick, L.kick, 1, "x...x...x...x..."),
            d(.snare, L.extra, 0.75, "........x.xoxoXX"),
            d(.tom, L.extra, 0.6, "............x.x.", pan: -0.2),
            d(.hat, L.perc, 0.55, "..x...x...x.....", pan: 0.25),
            d(.tick, L.perc, 0.3, "x...x...x...x...", pan: -0.3),
        ]
        let a = MusicSection(
            bars: 4, chords: ["Am", "F", "C", "G"], drums: groove, fill: fill,
            bass: "R.R.R.R.R.R.R.O.", pad: "x...............", stab: "..x...x...x..x..",
            arp: "0.2.3.4.3.2.4.3.",
            lead: ["E5 . A5 . B5 . C6 . . . B5 . A5 . . .",
                   "A5 . . . G5 . F5 . . . E5 . F5 . . .",
                   "G5 . . . E5 . C5 . . . D5 . E5 . . .",
                   "D5 . . . B4 . D5 . G5 . . . . . _ ."])
        let b = MusicSection(
            bars: 4, chords: ["F", "G", "Em", "Am"], drums: groove, fill: fill,
            bass: "R..RR.R.R..RR.RO", pad: "x...............", stab: "..x...x...x...x.",
            arp: "0123432101234321",
            lead: ["C6 . . . A5 . . . C6 . D6 . C6 . A5 .",
                   "B5 . . . G5 . . . D5 . G5 . B5 . . .",
                   "B5 . . . G5 . E5 . . . G5 . B5 . . .",
                   "C6 . B5 . A5 . . . E5 . . . A5 . _ ."])
        let c = MusicSection(
            bars: 4, chords: ["Dm", "Em", "F", "G"], drums: groove, fill: fill,
            bass: "RrrRrrRrRrrRrrRr", pad: "x.......x.......", stab: "x..x..x...x..x..",
            arp: "0.1.2.3.4.5.4.3.")
        return MusicSpec(tempo: 132, thresholds: [0, 0.12, 0.25, 0, 0.5, 0.32, 0.72, 0.85],
                         sections: [a, b, c], order: [0, 0, 1, 0, 2, 1], kit: .punchy, bassStyle: .pluck,
                         padStyle: .warmPad, stabStyle: .brightStab, arpStyle: .marimba, leadStyle: .pluck,
                         bassLow: 38, chordLow: 55, arpLow: 69, bassGain: 0.75, padGain: 0.75, stabGain: 0.75,
                         arpGain: 0.85, leadGain: 0.85)
    }()

    // ARCADE — chip-flavored and bouncy, softened (filtered squares, gentle noise drums).
    static let arcade: MusicSpec = {
        let groove: [DrumLine] = [
            d(.kick, L.kick, 1, "x.....x...x.....x.....x...x...x."),
            d(.snare, L.backbeat, 0.7, "....x.......x..."),
            d(.hat, L.perc, 0.5, "x.x.x.x.x.x.x.x.", pan: 0.2),
            d(.hat, L.extra, 0.35, ".x.x.x.x.x.x.x.x", pan: -0.2),
        ]
        let fill: [DrumLine] = [
            d(.kick, L.kick, 1, "x.....x...x....."),
            d(.snare, L.extra, 0.7, "........xxx.x.XX"),
            d(.tom, L.extra, 0.55, "...........x.x..", pan: 0.2),
            d(.hat, L.perc, 0.5, "x.x.x.x.x.......", pan: 0.2),
        ]
        let a = MusicSection(
            bars: 4, chords: ["C", "Am", "F", "G"], drums: groove, fill: fill,
            bass: "R.O.R.O.R.O.R.O.", pad: "x.......x.......",
            arp: "0240240240240242",
            lead: ["E5 . G5 . C6 . . . B5 . G5 . E5 . . .",
                   "A5 . . . E5 . A5 . C6 . . . B5 . A5 .",
                   "F5 . A5 . C6 . . . A5 . F5 . . . G5 .",
                   "G5 . . . B5 . D6 . . . . . _ . . ."])
        let b = MusicSection(
            bars: 4, chords: ["F", "G", "Em", "Am"], drums: groove, fill: fill,
            bass: "R..R..R.R..R..O.", pad: "x...x...x...x...",
            arp: "0123432101234321",
            lead: ["A5 . . . C6 . . . D6 . C6 . A5 . . .",
                   "B5 . . . D6 . . . G6 . . . D6 . B5 .",
                   "G5 . B5 . E6 . . . D6 . B5 . G5 . . .",
                   "A5 . . . . . . . E5 . A5 . C6 . _ ."])
        return MusicSpec(tempo: 140, thresholds: [0.2, 0, 0.2, 0, 0.42, 0.3, 0.66, 0.82],
                         sections: [a, b], order: [0, 1, 0, 1], kit: .chip, bassStyle: .chip,
                         padStyle: .chipChord, stabStyle: nil, arpStyle: .chipArp, leadStyle: .chipLead,
                         bassLow: 40, chordLow: 57, arpLow: 72, bassGain: 0.7, padGain: 0.6, arpGain: 0.6, leadGain: 0.7)
    }()

    // LOUNGE — smooth and swung: electric piano comping, round walking bass, brushes, a vibraphone line.
    static let lounge: MusicSpec = {
        let groove: [DrumLine] = [
            d(.kick, L.kick, 0.6, "x.......x......."),
            d(.rim, L.backbeat, 0.5, "....x.......x...", pan: -0.15),
            d(.shaker, L.perc, 0.45, "xgogxgogxgogxgog", pan: 0.3),
            d(.hat, L.extra, 0.35, "..x...x...x...x.", pan: -0.25),
        ]
        let fill: [DrumLine] = [
            d(.kick, L.kick, 0.6, "x.......x......."),
            d(.snare, L.extra, 0.55, "..........o.x.ox"),
            d(.shaker, L.perc, 0.45, "xgogxgogxgogxgog", pan: 0.3),
        ]
        let a = MusicSection(
            bars: 4, chords: ["Dmaj7", "Bm7", "Em7", "A7"], drums: groove, fill: fill,
            bass: "R...3...5...n...", pad: "x.....x.........",
            arp: "......0.2.....4.",
            lead: ["F#5 . . . A5 . . . C#6 . . . A5 . . .",
                   "D6 . . . . . B5 . . . A5 . F#5 . . .",
                   "G5 . . . B5 . D6 . . . . . E6 . . .",
                   "C#6 . . . . . A5 . G5 . . . E5 . _ ."])
        let b = MusicSection(
            bars: 4, chords: ["Gmaj7", "F#m7", "Em7", "A7"], drums: groove, fill: fill,
            bass: "R...5...O...n...", pad: "x.....x...x.....",
            arp: "....0.2.....3...",
            lead: ["B5 . . . D6 . . . F#6 . . . D6 . . .",
                   "C#6 . . . A5 . . . F#5 . . . E5 . . .",
                   "D5 . E5 . G5 . B5 . . . . . A5 . . .",
                   "G5 . . . E5 . . . C#5 . . . _ . . ."])
        return MusicSpec(tempo: 96, swing: 0.16, thresholds: [0, 0, 0.3, 0.1, 0.38, 0.55, 0.72, 0.85],
                         sections: [a, b], order: [0, 0, 1, 0], kit: .brush, bassStyle: .round,
                         padStyle: .ep, stabStyle: nil, arpStyle: .vibes, leadStyle: .vibes,
                         bassLow: 36, chordLow: 55, arpLow: 67, bassGain: 0.8, padGain: 0.9, arpGain: 0.6, leadGain: 0.8,
                         crash: false, riser: false, level: 1.26)   // +2 dB: the soft brushes / EP sat ~3 dB under the rest
    }()

    // STUDIO — lo-fi: dusty laid-back drums, warm wobbly keys, sub bass, vinyl crackle, a music-box melody.
    static let studio: MusicSpec = {
        let groove: [DrumLine] = [
            d(.kick, L.kick, 0.85, "x.........x.....x......x..x....."),
            d(.snare, L.backbeat, 0.6, "....x.......x..."),
            d(.hat, L.perc, 0.4, "x.ox..o.x.ox..o.", pan: 0.2),
            d(.shaker, L.extra, 0.3, "..g...g...g...gg", pan: -0.25),
        ]
        let a = MusicSection(
            bars: 4, chords: ["Fmaj7", "Em7", "Dm7", "Cmaj7"], drums: groove,
            bass: "R.......5...R...", pad: "x.........x.....",
            arp: "......4.....2...",
            lead: ["A5 . . . C6 . . . E6 . . . . . . .",
                   "D6 . . . B5 . . . G5 . . . . . . .",
                   "F5 . . . A5 . . . C6 . . . D6 . . .",
                   "E6 . . . . . . . G5 . . . . . _ ."])
        let b = MusicSection(
            bars: 4, chords: ["Bbmaj7", "Am7", "Gm7", "C7"], drums: groove,
            bass: "R.......R...5...", pad: "x.........x.....",
            arp: "....3.....1.....",
            lead: ["D6 . . . F6 . . . A5 . . . . . . .",
                   "C6 . . . E5 . . . G5 . . . . . . .",
                   "Bb5 . . . D6 . . . F5 . . . G5 . . .",
                   "E5 . . . G5 . . . Bb5 . . . _ . . ."])
        return MusicSpec(tempo: 84, swing: 0.2, thresholds: [0, 0.1, 0.2, 0.15, 0.3, 0.55, 0.72, 0.8],
                         sections: [a, b], order: [0, 1], kit: .dusty, bassStyle: .sub,
                         padStyle: .lofiEP, stabStyle: nil, arpStyle: .musicBox, leadStyle: .musicBox,
                         bassLow: 36, chordLow: 53, arpLow: 72, bassGain: 0.8, padGain: 0.95, arpGain: 0.6, leadGain: 0.75,
                         crash: false, riser: false, crackle: true)
    }()

    // PARTY — upbeat house: four-on-the-floor, offbeat octave bass, piano stabs, a pluck hook.
    static let party: MusicSpec = {
        let groove: [DrumLine] = [
            d(.kick, L.kick, 0.85, "x...x...x...x..."),
            d(.clap, L.backbeat, 0.8, "....x.......x..."),
            d(.openHat, L.perc, 0.5, "..x...x...x...x.", pan: 0.2),
            d(.hat, L.extra, 0.4, "gog.gog.gog.gogx", pan: -0.25),
        ]
        let fill: [DrumLine] = [
            d(.kick, L.kick, 1, "x...x...x...x..."),
            d(.clap, L.extra, 0.7, "....x...x.x.xxxx"),
            d(.openHat, L.perc, 0.45, "..x...x.........", pan: 0.2),
        ]
        let a = MusicSection(
            bars: 4, chords: ["G", "D", "Em", "C"], drums: groove, fill: fill,
            bass: "..R...O...R...O.", pad: "x...............", stab: "x..x..x...x..x..",
            lead: ["D5 . G5 . B5 . . . A5 . G5 . . . D5 .",
                   "F#5 . . . A5 . . . D6 . . . A5 . F#5 .",
                   "G5 . B5 . . . E6 . D6 . B5 . . . G5 .",
                   "E5 . G5 . C6 . . . B5 . . . A5 . _ ."])
        let b = MusicSection(
            bars: 4, chords: ["C", "D", "Bm", "Em"], drums: groove, fill: fill,
            bass: "..R.R.O...R.R.O.", pad: "x.......x.......", stab: "x..x..x.x..x..x.",
            lead: ["E6 . . . D6 . C6 . . . B5 . C6 . . .",
                   "D6 . . . A5 . F#5 . . . A5 . D6 . . .",
                   "D6 . . . B5 . F#5 . . . B5 . D6 . . .",
                   "E6 . . . B5 . G5 . E5 . . . . . _ ."])
        return MusicSpec(tempo: 124, thresholds: [0, 0.1, 0.15, 0.05, 0.35, 0.3, 0.65, 0.8],
                         sections: [a, b], order: [0, 0, 1, 0, 1, 1], kit: .house, bassStyle: .house,
                         padStyle: .warmPad, stabStyle: .housePiano, arpStyle: nil, leadStyle: .pluck,
                         bassLow: 38, chordLow: 55, arpLow: 67, bassGain: 0.75, padGain: 0.6, stabGain: 0.85, leadGain: 0.85,
                         stabLayer: MusicLayer.arp)
    }()
}
