# Sing It Back — working notes

Status: part 1 (audio + scoring ENGINE), part 2 (the GAME: rules, plugin, stage, mic, turn attachment), part 3 (the
demo SINGER: real spoken syllables sung in tune in a silly voice) and part 4 (FUNNIER: one syllable per round + a
looong glide, the glide scored from the contour) done.
Hear ONE silly syllable sung over and over with short and long notes ("la la laaaa la") ending in a very long GLIDE
(up to a squeak / down to a growl; R3 both), sung by the round's voice (Chipmunk / Opera Diva / Big Bear / Robot
Choir); sing it back; the score compares pitch (the glide included), rhythm and the sound. `id` "sing-it-back",
category `.music`, `revealsScoresInBubble: true`, `supportsDaylight`, accent pink 0xFF6FB1, rulesVersion 2 (v2 =
the one-syllable + glide phrases and the 55/30/15 score), sortKey 20. All types `SingItBack*`.

## Funnier (v2, owner: "it's fun but I want it more funny")
- Each round is ONE syllable (shared by both seats, a different vowel every round, R1 an easy ah / ee / oo one; pool
  `SingItBackPhrases.pool`: mee dee beep · hey meh · la ma na · no · boo goo doo boop — "bo" was dropped: the demo
  voices' "bo" classified as oh only 2-5/9), sung 5 / 6 / 8 times with eighths, quarters, dotted pairs (R2/R3) and
  held notes ("laaaa": R1 one 6-tick note, R2 one 6-8, R3 an 8 + a 6), big jumps (the old contour shapes), a rest in
  R2/R3, a breath (2 ticks), then the GLIDE: R1 one leg of 7-9 st over 1.5-1.8 s, R2 9-11 st over 1.8-2.2 s, R3 a
  DOUBLE glide (6-9 st one way, then 3-5 st further the other way: up to a squeak and down to a growl or the reverse)
  over 2.0-2.4 s. Each seat gets its own melody, glide start (+-1 st) and leg sizes (+-1 st). Longest phrase 7.1 s
  (cap 7.5 s: the 10 s contour covers lead + phrase + tail).
- The glide's path (`SingItBackPhrases.glidePath`, shared by score / synth / singer / staff): the start held to 12 %,
  the legs slide (60 permille hold at a turn), the end arrives at 85 % and is held (the demo voices wobble there).
- The real recording already goes to the chat with EVERY round's turn (turn attachment, `testEveryRoundsTurnCarries
  ItsRecording` plays a whole 6-turn match between two phones); now the flow says so: under my take "Your recording
  goes to the chat for <friend>", on their reveal "Their recording is in the chat — tap it to listen" (+ the round's
  voice re-sings their take: "Play their hum").

## Files
- `SingItBackPhrase.swift` — vowels (ee eh ah oh oo, a chain: neighbours = partial credit), consonants, the 17
  syllables (`SingItBackSyllable.all`, append-only), `SingItBackNote` (`legs` = the glide) / `SingItBackPhrase`
  (ticks = sixteenths), `SingItBackPhrases.phrase(seed:round:seat:)`, the glide path.
- `SingItBackVoice.swift` — `SingItBackFormants` (model table + measured Hillenbrand men/women/children) and the formant
  synth (the synthetic TEST singer, the "Robot Choir" voice and the fallback when speech gives no audio).
- `SingItBackSpeech.swift` — spoken syllables from Apple's built-in voice (`AVSpeechSynthesizer.write`), cached.
- `SingItBackSinger.swift` — the demo SINGER: voices (presets), syllable analysis, TD-PSOLA singing, vowel focus.
- `SingItBackAnalyzer.swift` — PCM -> `SingItBackFeatures` (+ `livePitch`, `level`).
- `SingItBackFeatures.swift` — the compact, quantized features (what the Move carries), packed text codec, bot imitation.
- `SingItBackScore.swift` — deterministic integer scoring from features.
- `SingItBackRules.swift` — `GameRules` (Move = features as Int fields, `apply` = engine score), verdict lines.
- `SingItBackGame.swift` — plugin + icon. `SingItBackStage.swift` — the flow + `SingItBackRoundStore` (anti-redo).
- `SingItBackStaff.swift` — the bubble staff (time/pitch mapping, playhead, sung line, per-note dots).
- `SingItBackAudio.swift` — audio session, PCM / file playback, `SingItBackRecorder` (mic tap, live pitch, window cut),
  AAC writer, tmp cleanup. `SingItBackArt.swift` — backdrop, bubbles, robots, pills, cards, bars, mic glyph.
- Tests: `Tests/SingItBackEngineTests.swift` (~25 s in Debug), `Tests/SingItBackAdversarialTests.swift` (~15 s),
  `Tests/SingItBackRulesTests.swift`, `Tests/SingItBackSingerTests.swift` (~20 s; skips if the system has no voice).

## Phrases (deterministic from the seed)
- Per round a TEMPLATE shared by both seats (`SeededRandom(stream: 0x514700 + round)`): bpm, the syllable
  (`syllables(seed:)`, stream 0x514A00), note starts/lengths, rest, slides, contour shape (zigzag / rocket / dive /
  arch / yodel / valley, levels 0...1000), repeats, the glide's direction(s), size and start level. Per seat
  (`stream: 0x514800 + round * 2 + seat`): melody range, exact semitones (shape +-2), the glide's start (+-1) and legs
  (+-1), root (demo key around C4). The lowest point of the whole phrase (the glide included) is semitone 0.
- R1: 5 notes + glide, 96-108 bpm, melody range 5-7. R2: 6 + glide, 100-112 bpm, 7-9, a rest + 1 slide. R3: 8 +
  double glide, 112-120 bpm, 8-10, a rest + 2 slides. Whole range (glide included) <= 17 st. At most 22 / 28 / 34
  ticks before the glide.
- Words on screen: `phrase.words` (long notes stretch: "laaa" 6 ticks, "laaaa" 8, "laaaaa" 12, the glide "laaaaa";
  "beeeep", "heyyy", "mehhh", "nooo"). The staff stretches less when the lane is tight (an 8-note R3 on an SE).

## Demo singer (SingItBackSpeech + SingItBackSinger; rendering only, OS math allowed)
Owner ask: the demo must be ACTUAL vocals with distinct ee / oo / ah / oh and the consonants, in a ridiculous voice.
- Voices available (iOS 17+ simulator, 68 voices): `com.apple.voice.super-compact.en-US.Samantha` (used in the simulator),
  Daniel / Karen / Moira / Rishi / Tessa (super-compact en-GB/AU/IE/IN/ZA), and the novelty voices Albert, Bad News,
  Bahh, Bells, Boing, Bubbles, Cellos, Wobble, Fred, Good News, Jester, Junior, Kathy, Organ, Superstar, Ralph,
  Trinoids, Whisper, Zarvox (no Eloquence voices). The Mac also has compact Samantha + Eloquence. Order tried:
  compact / super-compact / enhanced Samantha, then the system en-US voice, then any English voice. Novelty voices
  don't help: Bells / Cellos / Organ / Good+Bad News sing their OWN tunes, Bahh / Wobble / Jester shake the pitch,
  Fred / Ralph / Zarvox are the robot sound the owner disliked. Samantha is clear and PSOLA-friendly (~185 Hz).
- `SingItBackSpeech`: each syllable the phrase needs is spoken ONCE per voice into PCM (22.05 kHz Float32, offline,
  nothing plays), kept in memory + tmp/SingItBack/syl-<voice>-<n>-<version>.f32 (removed by the 24 h tmp clean-up),
  one utterance at a time on the main thread (the callbacks may come on any thread), 3 s timeout each, silent /
  < 0.1 s output = missing. Spellings (`spellings`, bump `version` on change): beeep dee mee hey meh lah kah rah mah
  nah bow row no boop doo boo goo — doubled letters ("rahh") made Samantha say "ra" like "rat"; "no" beats "noe".
  Memory warning -> `purge()` (back from the tmp files).
- `SingItBackSinger.unit(from:)` measures a sample once (cached per voice + syllable): YIN pitch (the analyzer's
  tracker), voiced runs, pitch marks (peaks of a zero-phase 900 Hz low-pass, polarity of the stronger peaks, one per
  period, search 0.8-1.2 T), the vowel onset (peak - 6 dB), the NUCLEUS (the 70 ms window in the first 60 % of the
  vowel that the classifier hears most clearly as the intended vowel, loud + steady), the tail (the coda of beep /
  boop: closure + release; the glide of hey / bo / ro / no: 90 ms; else none).
- VOWEL FOCUS (`vowelFocus`): an EQ pulling the nucleus toward the classifier's prototype of the vowel at a woman's
  formant scale (1.08-1.23): residual after level + tilt, +-10 dB, smoothed, a 255-tap linear-phase FIR, faded in from
  the vowel onset to the nucleus (the consonant stays as spoken). Samantha's "mah" / "nah" / "rah" were half "eh",
  "no" was "eh" / "oo", "doo" fronted toward "ee": recognition of the sung demo went 46 % -> 94 %.
- `render(_:units:style:)` = TD-PSOLA: per output pitch period one Hann grain of 2 source periods around the nearest
  source mark, at the exact pitch curve (flat: speech intonation removed), resampled by the formant scale (grains
  squeezed = smaller head). Time map: the consonant + transition play 1:1 (crisp), the nucleus ping-pongs at 0.4x so
  the vowel lasts the note (speed adjusted so it ends at the nucleus end, continuous into the tail), the tail closes
  it; grains in the nucleus are level-normalised (no wobble). Unvoiced parts (b/d/g/k/p bursts, h) are copied 1:1
  with a 4 ms voicing crossfade. A note ends before the next note's consonant (legato) or rings its coda into a rest;
  50 ms release on open vowels. Pitch curve: portamento into slides (and, Opera, into any jump >= 5 st), scoops (Big
  Bear: from 3.5 st under, 140 ms), vibrato on notes >= 0.3 s after a delay, a fall / flip on the last long note, the
  formants following the pitch a little (low notes deeper, high squeakier). Doubles (detuned 0.09 st, 14 ms late,
  formants +-4 %) and a small Schroeder room. Deterministic (tested), ~50-100 ms per phrase.
- Voices (`Preset`, title on screen as "VOICE · OPERA DIVA"): Chipmunk (+8 st, max MIDI 79, formants x1.15, 7.2 Hz
  vibrato, a double, flips up at the end), Opera Diva (demo key, 0.6 st vibrato from 90 ms, slow dramatic slides, reverb
  0.22), Big Bear (-10 st down to MIDI 45, formants x0.84, scoops, wobbly 4.4 Hz vibrato, falls off the last note),
  Robot Choir (the old formant choir). `preset(seed:round:)`: three different voices per match (shuffled), the robot
  replaces round 3's 30 % of the time, never first; the same on both phones.
- THE GLIDE (`Note.legs`): the legs eased (`glideEase` Chipmunk 0.35 / Opera 0.7 / Bear 0.5), an overshoot as it
  arrives (Chipmunk 1.2 st, Opera 0.6), then a big comic WOBBLE on the held end ("wah-wah-wah": Chipmunk 0.8 st at
  9 Hz, Opera 1.5 st at 5.2 Hz, Bear 1.2 st at 4.2 Hz, with a 20-40 % loudness tremolo); no vibrato / fall on a glide;
  the formants follow the MOVING pitch per grain, harder (x1.8, Bear x2.4: a squeak at the top, a growl at the
  bottom). The Robot Choir (formant synth) wobbles 0.9 st at 7 Hz. The game scores the demos' own glides 100
  (`testDemoSingsEveryNoteInTuneWithTheRightVowels`: path error <= 0.6 st along the slides). Listen:
  re/shots/sib2_demo_<voice>_r<n>.wav (seed 1: R1 goo, R2 no, R3 la; `TEST_RUNNER_SIB_WAV_DIR=<dir>` +
  `testWriteDemoWAVsForListening`).
- The friend's hum (`notes(of: features, phrase:, score:, style:)`): each sung note follows its 50 ms contour (octave
  slips folded by continuity, so a glide comes through whole), re-sung with a syllable that has the vowel that was
  HEARD (the phrase note's own syllable when right, else the same consonant: "beep" sung "oh" -> "bo"), in the round's
  voice; robot when speech fails. A glide the analyzer heard in pieces is re-sung as ONE note (no "la" per piece).
- Measured (simulator, 6 seeds x 3 rounds per voice; analyzer median pitch over 40-90 % of each plain note): Opera
  median 0.06 / max 0.23 st; Chipmunk 0.02 / 0.12 st; Big Bear 0.02 / 0.10 st (threshold 0.4 st); vowels 89-90 %
  (threshold 80 %), measured on a MIXED copy of each phrase: with one vowel per recording the analyzer's per-recording
  formant scale and the vowel can trade places for a cartoon voice (Big Bear x0.84 "la" heard as "oh"), which says
  nothing about the vowel being clear. Glide score of the demos: 100. Chipmunk is the hardest to classify (sparse harmonics up high; at +12 st / formants x1.3 it was
  69 %, so +8 / x1.15). No clicks (2nd-difference spike scan). Listen: re/shots/sib_demo_voice_<id>.wav
  (`TEST_RUNNER_SIB_WAV_DIR=<dir>` + `testWriteDemoWAVsForListening`).
- Fallbacks: no voice / no audio / a syllable missing -> the Robot Choir sings (shown as such); speech slower than 4 s
  at the demo -> the robot renders and sings; > 8 s -> no demo (ready buttons). Interruptions stop the playback ->
  ready ("Hear it again" works).

## Voice synth (rendering only, OS math allowed)
- Harmonic glottal source (band-limited additive, 1/k^tilt) at the note pitch with vibrato, slow drift and glides,
  shaped per harmonic by a 4-formant cascade; consonants: b/d/g/p closures + bursts, k aspiration, m/n nasal murmur,
  l/r liquids with formant transitions, h breath. `Style.robot` = 3-voice detuned "robot choir" (the Robot Choir voice
  and the fallback; the synthetic test singer everywhere in the tests).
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
  pitches, or >= 6 dB otherwise (vibrato / room wobble / slides don't split a note), at sharp pitch steps
  (>= 1 st, both sides steady, change >= 2.5x the wobble, concentrated in 30 ms), and at glided steps (`glideCuts`:
  two held stretches >= 1.5 st apart joined by <= 220 ms of portamento; clipping / compression flattens the dips) —
  but not inside one long glide (a slow slide looks "steady" for a few frames: two short stretches with the pitch
  moving the same way before, between and after them are not two notes; it chopped glides into ~180 ms pieces).
  Onset = vowel reaches peak - 6 dB.
  Pitch = median over 40-90 % of the note.
- Vowels: harmonic amplitudes (1024 FFT at the tracked f0) -> envelope on a 22-point log grid (200-4500 Hz), floor at
  peak - 40 dB, compared to model + measured-men prototypes sampled at the same harmonics, after removing level and a
  penalised tilt; one formant scale per recording (0.88...1.41), +-1 step per note. Confidence 0-9 from the margin.
  A (nearly) pure tone has no vowel (-1): all harmonics but the strongest <= -30 dB under it (a whistle, a sine).

## Features (`SingItBackFeatures`)
- `notes` (<= 24): `on` ms vs phrase start (x10), `dur` ms, `p` tenths of MIDI semitone (0 = none), `v` vowel
  (-1 unknown), `c` confidence 0-9. `contour` (<= 200, every 50 ms from `contourStart`): 0 silent, 1...63 =
  `contourBase + (level - 1) * 5` tenths (`contourPitch(level)`).
- `packed()` / `init?(packed:)`: URL-safe text, 6 + 7/note + 1/contour step chars (<= 374), hostile input -> nil;
  `isWellFormed` bounds every field (use in `validate`). Typical whole match (6 takes) = ~650 URL chars after the
  envelope's zlib+base64, worst case ~2.3 KB (of the 5 KB budget).
- `imitation(of:skill:rng:)` — bot take as features (deterministic from the rng): skill 1 -> >= 90, 0.1 -> ~40-60.

## Score (`SingItBackScore.score(features, phrase:)`, integers only)
Best global time offset (-600...+1500 ms) x median key shift (plain notes); order-preserving DP alignment (<= 700 ms
per note; the glide is matched to the note that STARTS it, by timing); per note PITCH (55 %: <= 0.5 st full, >= 3 st
zero, linear), RHYTHM (30 %: <= 120 ms full, >= 500 ms zero), SOUND (15 %, "words" in the code: vowel class; neighbour
35 %; consonants not judged). One syllable per round, so the sound weighs less than the old words (25 %).
THE GLIDE counts as 3 notes (a double glide 4; `weight`) and its pitch points come from the 50 ms CONTOUR
(`SingItBackScore.glide`), from where it was actually started or in the phrase's timing, whichever fits better:
- octave slips folded first (a sample > 4 st off the path that jumped > 9 st from the one before — the first one:
  from the glide's pitch span, so a note held at the END pitch is never folded down an octave into a fake rise —
  moves by octaves);
- FOLLOW: every 50 ms of the path vs the closest sung pitch within +-150 ms, after the glide's own key (median error,
  +-2 st): <= 1 st full, >= 4 st zero;
- RANGE per leg: the sung rise / fall from around its start to around its end vs the leg, AND the net gradual travel
  along the leg (small steps the right way minus back, jumps left out), the smaller one (<= 30 % -> 0, >= 70 % ->
  full): a straight held note gets NOTHING — at the start, the middle, the end, with vibrato, with a scoop or a jump
  into it from the note before (`testAStraightNoteGetsNoGlideCredit`: worst 0; before this a note held at the end
  pitch earned 33-41 glide points: the octave fold + the scoop);
- SMOOTH: jumps > 2.5 st in 50 ms or voice breaks inside it (one free, -30 % each further), times DIRECTION: moving back
  against the leg by more than a quarter of the way forward costs (as much back as forward = 0; jumps don't count
  here): a staircase of held notes or random music scores ~0, vibrato doesn't matter.
- glide points = follow x range x smooth; unmatched (sung legato from the note before) still earns its pitch points.
Extra notes beyond max(1, n/4) (not same-pitch fragments, not pieces inside the glide) cost 7 % each (floor 50 %).
Guards against not-singing: `melodyFactor` (plain notes: the matched sung notes' spread vs the tune's spread, octave
slips folded: >= 50 % -> full pitch points, <= 15 % -> 40 %) and `pitchGate` (a note's rhythm + sound count fully in
the TOTAL only from 500 pitch points, down to 30 %; the glide's gate is its glide points). Result: total / pitch /
rhythm / words (sound) 0-100, `glide` 0-100 (-1 = no glide) + per-note detail, `shift`, `offset`, `extras`.

## Measured (synthetic singer, tests + harness)
- Pitch: pure tones 80-1000 Hz at 16/44.1/48 kHz worst error 0.004 st; synth voices 82-990 Hz: 0 octave errors,
  worst 0.06 st.
- Vowels (5 notes x 3 voice types x 3 keys): model voices 97-100 %, with formant jitter 8 % + tilt +-0.4 + wide
  bandwidths + noise 93-99 %; voices from MEASURED formants 99 %, deviant 87-96 %.
- v2 phrases (one syllable + glide): good copies (other voice, +5/-7/-12 key, vibrato 0.35, +-60 ms, noise) min 100,
  avg 100, glide 100; in a room (RT60 0.4 s) min 86 avg 98 (was 73-80 on v1). The glide sung as a STRAIGHT held
  note: glide <= 10, total avg 70 (>= 18 under the good copy); the glide left out: avg 65 (>= 25 under); the wrong way
  round: glide <= 20; half the range: partial; an overshoot (10 st for 8): >= 70.
- Wrong vowels: sound 0-25, total 75-90 (the sound is 15 %). Random pitches: pitch avg ~31. Half the melody notes:
  ~ the kept weight. Silence / white noise: 0.
- Adversarial (`Tests/SingItBackAdversarialTests.swift`): monotone talker reading the syllables in rhythm avg 27,
  max 32; whistle (pure tone, 1.5-2 octaves up) sound 0, total <= 60; closed-mouth hum (rounds whose vowel isn't oo /
  oh) sound low, tune right; an octave up / down 94-100; clipped x3 87-100, x6 74-100; quiet (peak -34 / -44 dBFS)
  100; a good take over -10 dB background music 79-100; the music alone 36-44 (was 50 before the direction check).

## Rules (SingItBackRules)
- 2 seats, 3 rounds, strict alternation, ONE Move per turn: R1 s0, R1 s1, R2 s0, R2 s1, R3 s0, R3 s1 (`step` 0...5;
  round = step / 2, seat = step % 2). Highest total wins, equal = draw. Round score 0...100 = `SingItBackScore.score`
  of the move's features against that seat's phrase (`SingItBackPhrases.phrase(seed:round:seat:)`).
- Move `{r: step, x: take (0 sung, 1 no mic = skipped, 2 interrupted), s: contourStart, b: contourBase,
  n: [on, dur, p, v, c] x notes (flat Ints), k: contour levels}` — the analyzer's features, never the score.
  `R.move(step:features:take:)` / `R.features(of:)` convert (lossless, tested).
- `validate`: game running, well-formed state, right seat, `r == step`, `x` 0...2, `n.count % 5 == 0` and <= 24 notes,
  contour <= 200, `isWellFormed` (every range), times multiples of 10 ms, a skip carries no singing, and PLAUSIBILITY:
  every note and the contour lie inside this phrase's recording window [-leadMs (800), duration + tailMs (1000)]
  (+60 ms slack). Comparisons only (contract fuzz + own Int.min/Int.max tests).
- State: per [seat][round] `score` (-1 = not played), `parts` [pitch, rhythm, words], `take`. Fingerprint overridden.
- Scoreboard: total "194", detail "R2 87", status "Round 2 of 3 · mee ×6 + glide" / "Game over".
- Bot: `SingItBackFeatures.imitation(skill: 0.35...0.75)` clipped to the window (its contour follows the glide's
  path, shrunk / sometimes held straight at low skill): mean ~78, ~83 % of takes in 55-95.
- Message size: contract bot matches ~1220 URL chars; a typical sung match ~930; worst case (24 notes + a full-window
  random contour in all 6 turns, the longest-phrase seed of 400, UUID ids, named profiles) 3283 chars (< 5000,
  `testWorstCaseURLFits`).
- Verdicts (`R.verdict(score, take:, glide:)`): 95+ "Pop star!", 90 "Robot approved", 80 "Shower legend", 70 "Karaoke
  hero", 60 "Close-ish!", 45 "Creative remix", 30 "Interpretive dance", 15 "Was that a goose?", 1 "The robots are
  confused", 0 "Crickets..."; the glide's twist between 45 and 90: glide < 25 "Where did the swoosh go?", >= 90
  "Swoosh champion!".

## Microphone + audio (stage only)
- `NSMicrophoneUsageDescription` in Config/MessagesExtension-Info.plist, Config/GameRoom-Info.plist and (generated
  Info.plist) the Lab target's `INFOPLIST_KEY_NSMicrophoneUsageDescription` build setting (Debug + Release).
- Permission: `AVAudioApplication.requestRecordPermission` when the player taps "Sing it!" (the round start). Denied
  -> card "Turn on the microphone / for Game Room in Settings" + "Try again" + "Skip round (0)" (Move `x: 1`). No input
  device / engine start failure -> "No microphone found" with the same buttons.
- Session (`SingItBackAudio.setSession`): `.playAndRecord` + `.defaultToSpeaker` (+ A2DP) for the round (demo, count-in,
  recording); `.playback` for "Play mine back" / "Play their hum" taps; `.ambient` for the automatic reveal hum (the
  silent switch mutes it); back to `.ambient` + deactivate (notify others) when idle. The category is set only when it
  changes but the session is (re)activated on EVERY call (an interruption leaves it inactive with the same category).
  Interruptions (call, Siri) or an engine configuration change while recording = the take ends early and what was sung
  is scored; an interruption during the count-in = back to the ready buttons; a configuration change (route) or a
  stall (paused scene) during the count-in = the mic restarts, the count goes on (<= 3 restarts, then "No microphone
  found"). Never plays while recording (the mic would hear the demo).
- Recorder: `AVAudioEngine` input tap (hardware rate, channel 0), every sample kept with the first buffer's host time;
  live `livePitch` / `level` every ~35 ms on a background queue (readings drained on the main thread). At the end the
  stage cuts EXACTLY the window [GO - 800 ms, GO + duration + 1000 ms] (zeros where nothing was recorded; > 48 kHz is
  halved), analyses it off the main thread with `phraseStartMs = 800`, writes it as AAC .m4a (mono, >= 32 kHz input
  halved, 48 kbps; 24 kbps under 16 kHz, where the encoder refuses 48; else the encoder's choice; ~45-80 KB incl.
  AVAudioFile's 32 KB header room) to tmp/SingItBack/take-<seed>-<step>.m4a, saves the Move in the anti-redo store
  (still off the main thread: closing during "Listening back..." keeps the take), `attachToTurn(file, "Sing It Back -
  Round n.m4a")`, then submits (a Move `validate` would refuse goes as silence: never stuck). Files older than 24 h are
  removed when a stage sets up.
- Unsent turns: the core keeps a turn's attachments with its pending record (`MatchStore.Pending.attachments`), so a
  turn Messages restores unsent (closed before Send) still goes out with its recording; a re-sent saved take ("YOUR
  TAKE WAS SAVED") re-attaches its file (`reattachTake`).
- Turn attachment (core, docs/ARCHITECTURE.md "Turn attachments"): Messages sends the .m4a with
  `sendAttachment(_:withAlternateFilename:)` (fallback `insertAttachment`) before the game message; the Lab logs it.

## Stage (SingItBackStage + SingItBackStaff + SingItBackArt)
- Scene: a small concert stage. Dusk = deep violet -> plum gradient, stars, two soft spotlight cones, warm glow on a
  flat floor band; Daylight = pastel pink studio, soft clouds, white cones, pink floor. The robot choir (3 flat bots:
  rounded head, dark visor with two light dots, antenna with a gold tip, grill body; an LED mouth that opens with the
  sound) stands on the floor and bobs slowly.
- Staff (one glass lane): each note = a rounded bubble (SF Rounded heavy word, color by VOWEL — one syllable per round,
  so one color: ee sky, eh mint, ah gold, oh coral, oo violet; one soft bottom shade; the word is its own sprite ABOVE
  the sung line, with a halo in the bubble color, so a line through a bubble never strikes the word out), y by pitch
  (<= 15 pt per semitone, glide included in the range, faint grid every 2 st), x by time with a piecewise mapping
  (every note gets the width its word needs, the rest proportional to time: long notes are long, an 8-note R3 + its
  double glide fits an SE: the long notes stretch less when tight). Slides = a soft ribbon into the note. THE GLIDE:
  its bubble at the start, a thick ribbon (vowel color, 50 %) out from under it along the path, an arrow head where it
  arrives (85 %), a squiggle on the held end (the wobble), "squeak!" / "growl!" at each leg's end; after scoring a
  "GLIDE nn" pill at the arrow (mint >= 75 / gold >= 40 / rose). Caption above: "SING mee ×6 + A LOOONG GLIDE ↗".
- Own round: automatic intro ~0.4 s after the round becomes playable: ROUND n (gold pop) + "mee ×6, then a looong
  glide up to a squeak" (R3 "..., then up to a squeak, down to a growl") (+ "Friend scored 74 · beat it!") -> bubbles pop in (0.11 s stagger, light haptics) -> LISTEN: the
  round's voice sings (pre-rendered off the main thread; playhead from the player's time, bubbles hop, robots
  bob, mouths follow the envelope, the current word big below, "VOICE · CHIPMUNK" tag under the staff, hint "Chipmunk
  sings it first · tiny, squeaky, very excited"; "Warming up the choir…" while the syllables are first spoken; the demo
  is prerendered as soon as my turn shows) -> "Hear it again" / "Sing it!" (+ "Sung by Opera Diva · same sound +
  swoosh, any key"). "Hear it again" only exists before the mic starts (never while recording). Taps before the demo run the
  intro 3x faster.
- Count-in: the mic starts, 3 · 2 · 1 one REAL second each (CACurrentMediaTime, stall-safe like TimeTap), GO = note 1
  due = the round is COMMITTED. Recording: playhead, the live pitch line (octave-folded to the phrase, minus the running
  median key shift, so any key overlays the bubbles), the current word big, mic glyph with a level ring, auto stop at
  the end + 1 s. Then "Listening back…" (three pulsing dots) during the analysis.
- Take card (above `panelZone`): "YOUR TAKE" + "FRIEND 74 · TOTAL 194", the score counting up (gold >= 90), the verdict
  pop, PITCH / RHYTHM / SOUND bars filling, the hint "Your recording goes to the chat for <friend>" (when the .m4a was
  attached; skips / bots / no file: none), "Play mine back" (plays the .m4a; the playhead follows) — or "Play it re-sung"
  (the round's voice) when there is no file (Lab bots). The staff shows the analysed line (score's shift + offset removed) with a
  dot per note (mint nailed / gold close / rose missed; missed bubbles dim). >= 90: confetti + success haptic.
- Friend's round (`animate` of the other seat): "<NAME> · ROUND n", THEIR phrase bubbles pop in, their line draws in real
  time (the bubble being sung hops, its word pops up big) while the round's voice re-sings their contour with their
  syllables (`SingItBackSinger.notes(of: features…)`, `.ambient`; the drawing waits <= 2.5 s for it),
  then their take card with "Play their hum" (+ "Your turn" when it's my turn: my intro starts on that tap, so the
  reveal can be enjoyed). Hint: "Their recording is in the chat — tap it to listen" (sung takes only). Skip (speed 8)
  mutes the hum.
- Last move: the take card, then (2.4 s) the GAME OVER table: R1-R3 rows ("la + ↗"), per-player score + verdict
  (better bold, >= 90 gold, skips "0"), TOTAL, the winner's lane in the seat color + burst, "HIGHEST TOTAL WINS",
  "DRAW · SAME TOTAL".
- Anti-redo (`SingItBackRoundStore`, UserDefaults "singItBack.rounds" ["seed.step": {at, m}]): written at GO; the
  analysed Move is saved before submitting. Reopening my turn with an entry and no live take: a saved take is sent
  ("YOUR TAKE WAS SAVED"), otherwise "ROUND INTERRUPTED · It counts as 0" (Move `x: 2`), after 2.2 s. Closing before GO
  (intro, demo, ready, count-in) is free. Cleared when an own move animates; > 7 days pruned. A take finished while
  Messages is compact waits (`pendingMove`) and is submitted when input comes back.

## DEBUG flags (Lab; no microphone needed)
- `-singItBackVoice chipmunk|opera|bear|robot` forces the voice (demo + hums); `-singItBackRound 1|2|3` picks the
  round of the `phrase` / `demo` screens.
- `-singItBackDemo phrase|demo|countin|recording|analysis|verdict|reveal|final`, `-singItBackFreeze YES`:
  `phrase` (freeze: bubbles just popped in), `demo` (freeze: mid-song, at 55 % of the playback; the audio plays on but
  its end no longer moves the frozen screen to "ready"), `countin` (R2 count-in; freeze holds "2"),
  `recording` (a synthesized woman's take -5 st "arrives" in real time: live line + meter; freeze at 62 %),
  `analysis` (that take analysed -> ~100 "Pop star!" + confetti), `verdict` (a goofy take: wrong notes / vowels and no
  glide -> a low verdict, GLIDE 0), `reveal` (the friend's synthesized R2 take; freeze mid-drawing), `final` (bots finish -> table).
  Demos never write the anti-redo store, never attach files; the Lab HUD still shows the real match.

## Honest limits
- Features are claims from the sender's phone (like aimbot inputs): the friend recomputes the score, but a modified
  client could send perfect features. `validate` (ranges + recording-window plausibility) is the limit.
- The attached recording is display-only: nothing proves it is the audio the features came from.
- The live line folds octaves and removes a running key estimate; a singer who changes key mid-phrase looks off
  (the score's median shift also treats it as off).

## Review (break pass) — findings
Fixed: monotone talker scored up to 78 (guards above); whistles earned words (pure-tone check); clipped takes merged
legato notes (glide cuts: x6 seed case 38 -> 71); AAC writing threw at < 16 kHz input; the session stayed inactive
after an interruption (cached category short-circuited `setActive`); an engine configuration change during the
count-in left a dead mic (silent take = 0); a long count-in stall filled the 14 s buffer before GO (take = zeros);
closing during the analysis lost a sung take (saved on the main thread, after the stage was gone); a restored unsent
turn lost its recording (core: attachments now persist with the pending turn) and so did a re-sent saved take; the sung line struck out the bubble words; an invalid analyzer Move
would hang "Listening back..."; the hint "Their real voice is in the chat" showed for skips and bots; a mic that started
but delivered no sample scored a committed 0 (now: "No microphone found", the round isn't held against the singer).
Not bugs: receiver score determinism (integers only, URL round trip tested); URL size
(worst case on the longest-phrase seed 2902 chars < 5000); classic games (no attachments = the old insert path).
rulesVersion stays 1 (the game has not shipped; the scoring change needs no replay compatibility). v2 (funnier) bumped it
to 2: the phrases and the score changed, v1 replays would re-score differently.

## Open
- Real-device listening: the singer was tuned by analyzer + spectrogram (no ears in the loop); iPhones ship compact
  Samantha (same unit voice as the Mac's) — check that `pickVoice` finds it and the vowels sound as measured.
- Real-device tuning: mic latency / AGC / speaker bleed on actual iPhones (the analyzer was proven with the synth singer
  + simulated rooms; the Mac mic in the simulator works). Headphones are best (no speaker bleed).
- Known weak spot: a legato vowel change on a 1-semitone step in a reverberant room can merge two notes (one miss).

## Sound (feature/sound)
- No background music. Every playback (demo singer, hums, my take) follows the Sound effects switch live
  (`AVAudioPlayer.volume` 0 / 1, same timing: the staff, playhead and mouths still move); off = the hint "Sounds are off
  — tap your avatar to turn them on" while something would be heard. Session through the shared `GameAudioSession`
  (`.record` for a round, `.playback`, `relax()` — which no longer deactivates the session under a running core engine).
  The engine-configuration observer only reacts to the recorder's own engine (the core engine reconfiguring on the
  switch to play-and-record no longer ends a take).
