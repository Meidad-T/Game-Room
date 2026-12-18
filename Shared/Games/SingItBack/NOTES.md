# Sing It Back — working notes

Status: part 1 = the audio + scoring ENGINE (no plugin / stage yet). Hear a robot-choir phrase ("boop beep laaa"),
sing it back; the score compares pitch, rhythm and words. Category `.music` planned; all types `SingItBack*`.

## Files
- `SingItBackPhrase.swift` — vowels (ee eh ah oh oo, a chain: neighbours = partial credit), consonants, the 17
  syllables (`SingItBackSyllable.all`, append-only), `SingItBackNote` / `SingItBackPhrase` (ticks = sixteenths),
  `SingItBackPhrases.phrase(seed:round:seat:)`.
- `SingItBackVoice.swift` — `SingItBackFormants` (model table + measured Hillenbrand men/women/children) and the synth.
- `SingItBackAnalyzer.swift` — PCM -> `SingItBackFeatures` (+ `livePitch`, `level`).
- `SingItBackFeatures.swift` — the compact, quantized features (what the Move carries), packed text codec, bot imitation.
- `SingItBackScore.swift` — deterministic integer scoring from features.
- Tests: `Tests/SingItBackEngineTests.swift` (~20 s in Debug).

## Phrases (deterministic from the seed)
- Per round a TEMPLATE shared by both seats (`SeededRandom(stream: 0x514700 + round)`): bpm, note starts/lengths,
  rest, slides, contour shape (zigzag / rocket / dive / arch / yodel / valley, levels 0...1000), repeats.
  Per seat (`stream: 0x514800 + round * 2 + seat`): range, exact semitones (shape +-2), root (demo key around C4),
  syllables (k distinct vowels in a shuffled pattern).
- R1: 4 notes, 92-104 bpm, range 5-7, 2 syllables, ~1.6-2.3 s. R2: 6 notes, 100-112 bpm, range 10-12, 3 syllables,
  dotted values + a rest + 1 slide, ~3-4 s. R3: 8 notes, 108-120 bpm, range 14-18, 4 syllables, 2 slides + a long
  held note (8-12 ticks), ~4-5.5 s.
- Words on screen: `phrase.words` (long notes stretch: "laaaa", "beeeep", "heyyy", "mehhh", "bohhh").

## Voice synth (rendering only, OS math allowed)
- Harmonic glottal source (band-limited additive, 1/k^tilt) at the note pitch with vibrato, slow drift and glides,
  shaped per harmonic by a 4-formant cascade; consonants: b/d/g/p closures + bursts, k aspiration, m/n nasal murmur,
  l/r liquids with formant transitions, h breath. `Style.robot` = 3-voice detuned "robot choir" (the demo).
- `render(phrase:style:sampleRate:)`, or `performance(of: phrase, style:)` -> edit `[SungNote]` -> `render(_:style:sampleRate:)`.
- Test-singer options: transpose, formantScale (man 1.0 / woman 1.17 / child 1.3), vowelTable (measured data),
  formantJitter, bandwidth, tilt, vibrato, jitterMs, tempo, noise, leadIn/tail, choir.
- `performance(of: features)`: the robot re-sings a RECORDING from its features (follows the 50 ms contour, heard
  vowels) — a laugh-at-it replay that fits in the message. Re-analysing it scores like the original (tested).

## Analyzer (sender's phone only)
Mono Float PCM, any rate 16-48 kHz (resampled to 16 kHz), `phraseStartMs` = when note 1 was due in the recording.
- Pitch: YIN per 10 ms (vDSP_conv difference function, CMNDF, absolute threshold 0.15 else global min, octave-up guard
  on energy-normalised interpolated minima, parabolic refinement), voicing = aperiodicity <= 0.35 and level >=
  max(-58 dBFS, loudest - 35 dB); octave fold vs +-3 frame median, 1-frame gap fill, 5-frame median, runs >= 50 ms.
- Notes: voiced runs, cut at level dips >= 4.5 dB (broadband or pre-emphasised) between two steady different
  pitches, or >= 6 dB otherwise (vibrato / room wobble / slides don't split a note), and at sharp pitch steps
  (>= 1 st, both sides steady, change >= 2.5x the wobble, concentrated in 30 ms). Onset = vowel reaches peak - 6 dB.
  Pitch = median over 40-90 % of the note.
- Vowels: harmonic amplitudes (1024 FFT at the tracked f0) -> envelope on a 22-point log grid (200-4500 Hz), floor at
  peak - 40 dB, compared to model + measured-men prototypes sampled at the same harmonics, after removing level and a
  penalised tilt; one formant scale per recording (0.88...1.41), +-1 step per note. Confidence 0-9 from the margin.

## Features (`SingItBackFeatures`)
- `notes` (<= 24): `on` ms vs phrase start (x10), `dur` ms, `p` tenths of MIDI semitone (0 = none), `v` vowel
  (-1 unknown), `c` confidence 0-9. `contour` (<= 200, every 50 ms from `contourStart`): 0 silent, 1...63 =
  `contourBase + (level - 1) * 5` tenths (`contourPitch(level)`).
- `packed()` / `init?(packed:)`: URL-safe text, 6 + 7/note + 1/contour step chars (<= 374), hostile input -> nil;
  `isWellFormed` bounds every field (use in `validate`). Typical whole match (6 takes) = ~650 URL chars after the
  envelope's zlib+base64, worst case ~2.3 KB (of the 5 KB budget).
- `imitation(of:skill:rng:)` — bot take as features (deterministic from the rng): skill 1 -> >= 90, 0.1 -> ~40-60.

## Score (`SingItBackScore.score(features, phrase:)`, integers only)
Best global time offset (-600...+1500 ms) x median key shift; order-preserving DP alignment (<= 700 ms per note);
per note PITCH (50 %: <= 0.5 st full, >= 3 st zero, linear), RHYTHM (25 %: <= 120 ms full, >= 500 ms zero), WORDS
(25 %: vowel class; neighbour 35 %; consonants not judged). Extra notes beyond max(1, n/4) (not same-pitch fragments)
cost 7 % each (floor 50 %). Result: total / pitch / rhythm / words 0-100 + per-note detail (`pitchError` signed
tenths, `timing` signed ms, sung vowel), `shift`, `offset`, `extras`.

## Measured (synthetic singer, tests + harness)
- Pitch: pure tones 80-1000 Hz at 16/44.1/48 kHz worst error 0.004 st; synth voices 82-990 Hz: 0 octave errors,
  worst 0.06 st.
- Vowels (5 notes x 3 voice types x 3 keys): model voices 97-100 %, with formant jitter 8 % + tilt +-0.4 + wide
  bandwidths + noise 93-99 %; voices from MEASURED formants 99 %, deviant 87-96 %.
- Good copies (other voice, +5/-7/-12 key, vibrato 0.35, +-60 ms, noise): min 90, avg 99; harder (8 % formant
  jitter, tilt, 48/44.1 kHz): min 88; in a room (RT60 0.3-0.8 s): avg 93-97, min 73-80.
- Right pitch + wrong vowels: words 0-17, total 72-78. Random pitches: pitch avg ~27-31. One hummed note: 9-25.
  Half the notes: ~50. Silence / white noise: 0.

## Open (part 2)
- Mic capture (AVAudioEngine, iMessage extension needs NSMicrophoneUsageDescription) and playback; never play the
  demo while recording (the mic would hear it — that would be a free perfect score).
- The real audio can't fit in the URL: either attach it separately or use the robot replay (`performance(of: features)`).
- Features are claims from the sender's phone (like aimbot inputs): the friend recomputes the score, but a modified
  client could send perfect features. `isWellFormed` + plausibility checks in `validate` are the limit.
- Known weak spot: a legato vowel change on a 1-semitone step in a reverberant room can merge two notes (one miss).
