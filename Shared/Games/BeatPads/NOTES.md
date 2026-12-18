# Beat Pads — working notes

Status: first version done (rules, patterns, scoring, audio synth, stage, art, tests, Lab demos). `id` "beat-pads",
category `.music`, `revealsScoresInBubble: true` (the score to beat is part of the fun), `supportsDaylight`, accent violet
0x8C6BFF, sortKey 10, rulesVersion 1.

## The game
Six pads in a ring, each its own SHAPE + COLOR + NOTE (C major pentatonic, so every sequence sounds musical; shapes keep
it playable for color-blind players), pitch rising clockwise from the left:
0 circle / coral C4 · 1 triangle / gold D4 · 2 square / mint E4 · 3 diamond / sky G4 · 4 star / violet A4 · 5 hexagon /
pink C5. Each round: LISTEN (the pattern plays ONCE on a beat grid: pads light + tones, a visible beat pulse) -> YOUR
TURN -> a 4-beat count-in in real tempo -> the player taps it back: the right pads AT the right times while a soft
metronome keeps going. Three rounds; highest total wins.

| Round | Notes | Tempo | Pads | Rhythm |
|---|---|---|---|---|
| 1 | 5 | 90 BPM | 4 of 6 (the others dimmed, not tappable) | quarter notes, up to 2 quarter rests |
| 2 | 8 | 105 BPM | all 6 | eighths + quarters + rests over 2 bars |
| 3 | 11 | 120 BPM | all 6 | syncopation (offbeat notes held over the beat) + 2-3 quick same-pad repeats |

## Rules (BeatPadsRules)
- 2 seats, 3 rounds, strict alternation, ONE Move per turn = the whole round: R1 s0, R1 s1, R2 s0, R2 s1, R3 s0, R3 s1
  (`step` 0...5; round = step / 2, seat = step % 2). Highest total wins; equal totals = draw.
- Patterns (deterministic, `SeededRandom` only):
  - RHYTHM: per round one of 6 hand-made templates (eighth-note ticks, `templates`), picked by stream 0xBEA700 + round —
    the SAME beat positions and tempo for both seats (a fair, equal difficulty).
  - PADS: each seat its own (stream 0xBEA800 + round*2 + seat): round 1's 4 pads in play are shuffled per seat; the
    sequence is a melodic walk in pitch order (mostly steps of 1-2, sometimes a leap up to 2/3/4 by round), no pad twice
    in a row except round 3's deliberate quick repeats; >= 3 distinct pads in R1, >= 5 in R2/R3 (bounded re-rolls).
    Seat 1 re-rolls until its sequence differs from seat 0's, so the friend's replay never gives your pattern away.
  - Note times = `tick * 30000 / bpm` ms (integer math, identical on every phone).
- Move `{r: step, t: [pad, ms, pad, ms, ...]}` — every tap of the round, ms since the count-in ended (= the downbeat of
  note 1). `validate`: game running, well-formed state, right seat, `r == step`, even length, <= 2 x notes + 4 taps,
  pad 0...5 AND in play this round, ms within -250 ... last note + 1500 (refinement of "0...": a first note hit a little
  early is legit and must score as "Early"), non-decreasing (two fingers may share a ms), >= 40 ms between taps on the
  same pad. Comparisons only, never traps on Int.min/Int.max (contract fuzz + own tests).
- Scoring (`align`, documented in the type comment):
  - ORDER-PRESERVING OPTIMAL ALIGNMENT (a tiny DP like a diff, <= 11 x 26 cells): each note matches at most one tap,
    a match needs the right pad and |Δt| <= 250 ms. The DP maximizes `Σ points + 5 · notes · matched` — the exact
    ranking of the final score (mean − 5 · unmatched) — with a fixed tie-break (match > skip note > skip tap), so every
    phone gets the same answer. Plain greedy in time order was rejected: in round 3's quick same-pad pairs, missing the
    first note and hitting the second would hand the tap to the first note (0 points) and miss both (test
    `testAlignmentPicksTheBestMatchForRepeatedPads`).
  - Per note: |Δt| <= 35 ms -> 100, then linear to 0 at 220 ms (`(200·(220−d) + 185) / 370`, rounded); a 220-250 ms
    match scores 0 but avoids the extra-tap penalty; no match (missed / wrong pad) -> 0.
  - Round score = round(mean of the notes) − 5 per unmatched tap (wrong pad or extra), floor 0. Range 0-100.
  - Judgement words (stage pops + card counts): Perfect <= 35 ms, Great <= 90 ms, then Early / Late, Miss.
- State keeps per [seat][round][note] `points` and signed `offsets` (`missed` = 9999), per [seat][round] `extras` and
  `scores` (-1 = not played).
- Scoreboard: total "247", detail "R2 91" (last round played) / "highest wins", status "Round 2 of 3 · 105 BPM" /
  "Game over". Fingerprint: phase + seed + step + points + offsets + extras + scores.
- Bot: per round a skill (timing spread ±30...112 ms, +12 per round) and a rush/drag bias, 3.5-6.5% slips per note
  (half forgotten, half a neighbouring pad), 3% extra taps; sorted, same-pad gaps enforced, clamped -> always valid.
  Round scores mostly 70-98 (mean asserted 72-95 in tests).
- URL: a full match is ~520 characters.

## Anti-cheat / honesty
- **Tap timing is self-reported** (like every timing game without a server): the stage measures `touch.timestamp` against
  the round's beat grid and sends ms. The receiver range-checks (pads in play, window, order, finger speed, tap count)
  and re-scores. A modified client could send perfect taps; it can't change the pattern (seed), the scoring, or claim
  a result.
- Anti-redo: the round is COMMITTED when LISTEN starts (hearing the pattern is the valuable part — closing and reopening
  must not give a second listen). From then on the taps are saved after every tap in `UserDefaults`
  "beatPads.liveRounds" ["seed.step": {t, at}] (`BeatPadsRoundStore`). Reopening my turn with an entry and no live
  round in this stage -> "ROUND INTERRUPTED" card -> after 2.2 s the stored taps are submitted (`interruptedMove`: taps
  that don't validate are dropped; the rest of the notes are misses). Closing during the intro (before LISTEN) is
  free. Entries are removed when an own move for that step is animated; > 7 days pruned on write.
  Verified in the Lab: kill mid-LISTEN, relaunch the same seed -> "interrupted step=0".
- Inside a live stage the round keeps running if Messages collapses; if it ends while input is off, the move waits in
  `pendingMove` and is submitted as soon as input comes back (`deliver`). The interrupted card's auto-submit goes the
  same way (before the review fix it called `submit` directly: with input off at that moment the move was dropped and
  the stage hung in `.done`). The finished round is passed through the `interruptedMove` sanitizer too, so the host
  can never reject it (an illegal move would be silently dropped and leave the round hanging).

## Audio (BeatPadsAudio — inside the game folder, no core change)
- `AVAudioEngine` + pools of `AVAudioPlayerNode` -> main mixer: 7 note voices + 3 click voices (round-robin, scheduled
  sample-accurately with `AVAudioTime(hostTime:)`), 6 instant voices for tap feedback (`.interrupts`, play at once).
- Pre-rendered buffers (mono, hardware rate): six mellow mallet tones (sine + soft triangle body, a fast-fading 4th
  partial and a tiny 10th "tine", 4 ms attack, decay ~0.42 s scaled by pitch, 1.15 s), count-in click (accent on the
  first beat), soft metronome tick, success chime (E5-G5-C6, bell partial), a muted miss thud (unused for now).
- Clock: sounds are scheduled at an UPTIME (`ProcessInfo.systemUptime` = the `UITouch.timestamp` clock) converted with
  `AVAudioTime.hostTime(forSeconds:)`, minus `AVAudioSession.outputLatency`, so the beat is HEARD on the grid the taps
  are measured against.
- Session `.ambient` + `.mixWithOthers` (silent switch respected; mixes with music). Engine starts in `didMove(to:)`,
  stops in `willMove(from:)`. Interruption ended / engine configuration change / route change / host (extension) or
  app became active with the engine stopped -> restart: category + `setActive(true)` again (needed after an
  interruption, and the category is gone after a media-services reset), the stale voices are stopped (no doubled
  sounds), and 0.1 s later the stage re-schedules what's still ahead (`onRestart`; the fresh voices render once first);
  media services reset -> rebuild the graph. Every call is guarded
  (`isRunning`), nothing throws or traps: without audio the game runs silently with visuals + haptics.

## Stage (BeatPadsStage + BeatPadsArt)
- Scene: calm music stage. Dusk = deep indigo gradient, a soft violet glow behind the ring, warm low glow, faint
  concentric sound rings, a few stars; Daylight = pale sky -> peach, white haze, no stars.
- Pads (`BeatPadsPad`): flat-top hexagon ring, radius = min((w − 16) / 2.8, h / 2.6, 140), pad = 0.8 x radius (SE in
  iMessage: ~100 pt pads). Socket = a hint (12-13 %) of the pad color over indigo (white by day) with ONE soft,
  shallow lower crescent, plus a thin rim in the pad's color (42-50 %, full while lit) — the earlier 20 % mix turned the
  warm pads muddy brown and the half-disc shade read as a hard horizon; flat shape glyph with a flat lift shade. Lit = crisp spring (1.16 -> 1), soft glow, expanding ring.
  Hit test: nearest active pad within 0.64 x pad size; multi-touch on; taps read on touch-down from the touch's own
  timestamp. Round 1's unused pads are dimmed and ignored.
- Center beat ring: a disc + thin ring that sends out a ripple on every beat (gold + stronger on the count-in) and shows
  LISTEN / YOUR TURN / 4 · 3 · 2 · 1 / GO / PLAY. Four beads on the ring (12, 3, 6, 9 o'clock) = the beats of the bar:
  each beat lights its bead (the downbeat a little bigger, gold on the count-in) — the meter is visible, not only
  heard. Beads only while a round's timeline runs.
- Header: banner pill ("ROUND 2 · LISTEN" / "YOUR TURN" (gold) / "PLAY" (mint)) + the rhythm strip (track, a tick per
  beat, playhead). LISTEN draws the notes in their pad colors as they play; they clear for YOUR TURN; during PLAY each
  note appears only when judged (mint >= 70 points, gold 1-69, rose miss) — the rhythm itself stays a memory task.
- Judgement chips: "PERFECT" (gold) / "GREAT" (mint) / "EARLY" (sky) / "LATE" (coral) / "MISS" (rose), 11 pt heavy
  caps on a small capsule (dark glass by dusk / white by day + a tint and hairline in the word's color) above (or
  below, bottom row) the pad; spring in (PERFECT bigger), 8 pt rise, fade. A newer chip on the same pad replaces the
  old one at once (round 3's quick repeats used to stack two words). A note whose window passed (+ 60 ms grace for
  touch delivery) pops a faint MISS on the pad that was due. No hint line during PLAY (the bottom chips need the room).
- Live judgement = the rules' scoring: every tap (and every closed note window) re-runs `R.align` on the taps so far;
  the chip shows the word of the note the new tap matched (MISS = matched nothing: extra / wrong pad, −5), the strip
  dots follow the alignment, so the screen always agrees with the card. A later tap may re-assign an earlier one
  (round 3: a late first tap of a quick pair first reads as an early second note; the real second tap moves it back
  and the dots update). Was a greedy "closest unjudged note on that pad" preview that could disagree with the card.
- Intro (automatic, ~0.35 s after the turn opens; after a friend's reveal first a "YOUR TURN" beat): "ROUND n" (gold)
  + "8 NOTES · 105 BPM · EIGHTHS + RESTS" + "Listen once, then play it back in time" + the friend's score for this round
  (or your total so far), ring dimmed; taps speed it up (x3). Then LISTEN on one continuous beat grid: 2 lead-in ticks,
  the pattern, "YOUR TURN", count-in, play, end at the last note + 0.9 s.
- Round card: "ROUND 3 · YOU", score counting up (gold), "POINTS · 120 BPM", one accuracy dot per note with its pad's
  shape in white, counts "6 Perfect · 3 Great · 1 Late · 1 Miss", extra taps line (rose), footer: match total + the
  other player's score for this round. Friend's / bot's round = the same card as a recap (~1.7-2 s), then my intro.
  Own round >= 70 -> chime.
- GAME OVER card: names, R1 / R2 / R3 / TOTAL (better value bold), winner column tinted, winner total gold + burst,
  "YOU WIN · HIGHEST SCORE" / "DRAW · SAME SCORE".
- Icon: coral circle, gold triangle and violet star pads (lit, soft glow, one shade) on a beat ring with a center beat
  dot, on `GameArt.duskTile` (pixel-checked at 60 pt in `testIconDrawsThreeLitPads`).

## DEBUG flags (Lab)
- `-beatPadsDemo intro|listen|countin|play|judge|summary|reveal|final`, `-beatPadsFreeze YES`, `-beatPadsRound 0|1|2`
  (round used by listen / countin / play / judge / summary; default 0): `intro` (freeze holds the ROUND title),
  `listen` (freeze ~4th note lit), `countin` (freeze on "3"), `play` (bot taps through the real tap path, freeze ~70%
  through), `judge` (freeze 0.1 s after the 3rd tap: pop at its peak), `summary` (own round card), `reveal` (friend's
  recap, then my intro; freeze holds the card), `final` (bots finish -> GAME OVER). Demos never write the anti-redo store
  and never submit; the Lab HUD above still shows the real match.
- `-beatPadsAutoTap YES`: in a REAL turn the stage plays its own round (bot taps fed through `registerTap`) and submits —
  checks intro -> listen -> count-in -> play -> submit end to end. Prints `BEATPADS:` lines to the console.

## Screenshots (re/shots/)
bp_listen (R2 listen, pad lit), bp_countin_day (Daylight count-in "3"), bp_play_se (R3 mid-play, SE in iMessage),
bp_summary (R3 card), bp_final, bp_reveal_se (friend recap, SE), bp_intro_day_se (Daylight intro, SE).
After the review pass: bp_play_chips (R2 play: judgement chips, beat beads, rimmed sockets), bp_play_day_se (Daylight
R3 play, SE), bp_countin_day_se (Daylight count-in, gold bead), bp_final_draw (GAME OVER after a full match played
through the real tap path, `-auto YES -delay 21 -beatPadsAutoTap YES`), bp_interrupted_card (relaunch after a kill
mid-LISTEN: the stored round is submitted, 5 misses).

## Review pass (findings)
- FIXED: interrupted card auto-submit with input off was dropped -> stage stuck in `.done` (now `deliver`).
- FIXED: a finished round is sanitized (`interruptedMove`) before `submit` (an illegal move would hang the round).
- FIXED: live judgement could disagree with the card (greedy "closest note on that pad"); now `R.align` on the taps so
  far, dots re-assign; misses wait 60 ms past the window (touch delivery) so a late-but-valid tap never shows MISS first.
- FIXED: audio restart didn't re-activate the session / re-set the category, kept stale voices, and nothing restarted
  the engine when the host came back without an interruption-ended note.
- FIXED (DEBUG): `-beatPadsAutoTap` used the same timing rng for both seats (every auto match was a draw).
- NOT A BUG: taps exactly at ±250 ms match (0 points, no penalty), ±251 = miss + extra; double tap on one note = the
  better tap counts, the other −5; a tap between a quick same-pad pair matches exactly one (fixed tie-break); taps
  before −250 ms (count-in) are never recorded (soft press) and would be illegal; equal totals = draw.
- NOT A BUG: clock mapping. Taps (`UITouch.timestamp`), events and audio (`hostTime(forSeconds:)` of the same uptime,
  minus `outputLatency`) share one clock; the metronome grid is within 1 ms of every on-beat note
  (`testMetronomeGridMatchesNoteTimes`), so tapping on the heard beat is Perfect (100). Bluetooth routes that
  under-report latency remain the calibration idea below.
- NOT A BUG: input — LISTEN, `.done`, card, interrupted and final modes ignore touches; intro taps only speed it up.

## Ideas / not done
- Calibration screen for Bluetooth headphones (tap along to 8 clicks, store an offset) — `outputLatency` covers wired
  / speaker well; some BT routes under-report.
- "Watch their round": replay the friend's taps with sound (would show the shared rhythm before you listen; the recap
  card deliberately spaces dots evenly instead).
- The miss thud is rendered but unused (wrong taps play their pad's note, which keeps the music intact).

## Sound (feature/sound)
- No background music (players must hear the pattern). Its own synth follows the Sound effects switch live
  (`BeatPadsAudio.muted` = main mixer at 0, everything still scheduled on time: playable silently, the pads light up);
  off = the hint "Sounds are off — tap your avatar to turn them on" during intro / listen / count-in. Session through the
  shared `GameAudioSession.use(.ambient)`.
