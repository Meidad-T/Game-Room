# Color Contest — working notes

Status: **stage 1 (BUILD, first pass) done** — rules + tests, analyzer, all 5 screens, picker, timer, bot, DEBUG flags.

## Files
- `ColorContestRules.swift` — palette (24 everyday colors), State/Move, turn order, scoring, bot, mask/luma codecs.
- `ColorContestGame.swift` — descriptor (id `color-contest`, party, rulesVersion 1, accent 0xF28C28), icon (dot grid).
- `ColorContestAnalyzer.swift` — sender-side photo analysis (128x128 sRGB -> CIELAB, ΔE76 <= 24, 4x4 px per cell,
  cell matched if >= 8/16 px), 16x16 luma (L* of 8x8 blocks -> 0...15), per-cell avg colors, center-square crop,
  6 procedural test "photos" (`demoImage(0...5)`: park, sunset, brick wall, beach, lavender field, coffee table).
- `ColorContestArt.swift` — RENDERING ONLY: textures (bg, glow, disc, glass card, pills, photo glyph),
  `ColorContestLabel` (SF Pro/Mono via attributed text), `ColorContestDotGrid` (1024 sprites, wave/shimmer).
- `ColorContestStage.swift` — screens, timeline (tweens/events on a clock advanced by dt*speed), picker, timer.

## Rules (as implemented)
- Turn order (`R.order`): R1 s0, R1 s1, R2 s1, R2 s0, R3 s0, R3 s1. Round point = more matched cells; tie = none.
  After step 4 (R2 done) points differ -> win; after step 6 points differ -> win else draw.
- Move `{m, l, ms}`: m = base64 128 B mask (LSB-first, cell = row*32+col, row 0 = top), l = base64 128 B luma
  (low nibble = even cell), ms 0...46000. validate: game not over, step in range, correct seat, ms range,
  exact decoded lengths (string length pre-checked <= 172 before decoding). Empty mask = time-out.
- State keeps every pick (cells, m, l, ms) so the stage can draw the friend's grid on reveals.
- Scoreboard: "N pts" per seat, status "Round 2 • Leaf Green" / "Tiebreaker • …" / "Game over". Never '%'.
  `fingerprint` includes per-round cells/ms (hash only travels).
- Bot: seeded circles until 5-60% coverage, luma = vertical gradient + noise. URL: longest ~2035 chars (< 4500).

## Stage flow
- `show`: finished -> final summary; my turn -> intro (activated when input enabled); else waiting (my latest card,
  or the static reveal if both played it).
- `animate`: my move -> analysis (photo -> dots -> wave + counter -> burst); if I was 2nd in the round -> reveal
  (my card springs left, friend's grid waves in on the right, result). Friend's move: if I already played that round
  -> reveal; else sealed card ("Friend picked their photo — your turn"). Last round -> final summary after a hold.
- After a mid-turn reveal (I'm 2nd in R1 then 1st in R2), the reveal stays with a "Next round" pill.
- Timer: 45 s, start persisted in UserDefaults `colorContest.start.<seed>.<round>.<seat>` (removed on submit).
  At 0 the picker is dismissed and the empty move is submitted. ms > 46000 at photo arrival -> time-out move.
- Picker: PHPicker (.images, limit 1) sheet [.medium, .large], hero shrinks into the strip above the sheet.

## DEBUG flags (Lab)
- `-colorDemo YES` — generated photos instead of the picker (seat 0 gets the best-matching scene, seat 1 the runner-up;
  `-colorDemoImage N` forces one).
- `-colorDemoAuto YES` — auto-taps "Choose a photo" (1.3 s) and "Next round" (1.6 s). Combine with `-auto YES -delay 4`
  so the stage's pick beats the host bot (full pipeline incl. analysis + reveal).
- `-colorDemoFreeze T` — freeze the animation clock T s after an animation starts (screenshots).
- `-colorReplayDemo N` — the Lab never replays on one device: replay the last N moves like a friend's turn (sealed/
  reveal paths). Runs only on the first manual turn (`-autoTurns K` -> turn K+1). E.g.
  `-auto YES -autoTurns 1 -colorReplayDemo 1` (sealed), `-autoTurns 2 -colorReplayDemo 2` (reveal then sealed).

## Verified
- 12 unit tests + contract test. Screens shot: intro, analysis (photo / mid-wave / end), reveal (live), sealed,
  final, picker sheet with countdown, time-out.

## Next / ideas
- Load big photos via `loadFileRepresentation` + ImageIO thumbnail (memory in the Messages extension).
- Polish: diagonal light sheen during the wave, swatch ring tick marks, iPhone SE layout check, Messages compact mode.
- Analyzer tuning: ΔE 24 is generous (Leaf vs Grass Green both match lawns); consider 20-22 + chroma weighting.
