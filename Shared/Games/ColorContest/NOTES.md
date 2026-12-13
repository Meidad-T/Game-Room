# Color Contest — working notes

Status: **stage 2 (POLISH + VERIFY) done** — see "Stage 2" below. Contact sheet: `re/shots/color_final.jpg`.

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
- Timer: 45 s, start persisted in UserDefaults dict `colorContest.roundStarts` ["seed.round.seat": epoch] (entry removed
  whenever an own move for that round is animated — picker, time-out or Lab bot; entries > 7 days pruned on write).
  At 0 the picker is dismissed and the empty move is submitted. ms > 46000 at photo arrival -> time-out move.
- Picker: PHPicker (.images, limit 1) sheet [.medium, .large], hero shrinks into the strip above the sheet.

## DEBUG flags (Lab)
- `-colorDemo YES` — generated photos instead of the picker (seat 0 gets the best-matching scene, seat 1 the runner-up;
  `-colorDemoImage N` forces one).
- `-colorDemoAuto YES` — auto-taps "Choose a photo" (1.3 s) and "Next round" (1.6 s). Combine with `-auto YES -delay 4`
  so the stage's pick beats the host bot (full pipeline incl. analysis + reveal).
- `-colorDemoFreeze T` — freeze the animation clock T s after an animation starts (screenshots). Only on the first
  manual turn when `-autoTurns K` is set (instance K+1). The sim runs slower than wall time: sleep generously.
- `-colorDemoAreaHeight H` / `-colorDemoAreaWidth W` — lay out inside a smaller play area (bottom-anchored), e.g.
  `375 x 500` ~ iPhone SE inside Messages. NOTE: in zsh pass flags literally (an unquoted `$A` is not word-split).
- `-colorReplayDemo N` — the Lab never replays on one device: replay the last N moves like a friend's turn (sealed/
  reveal paths). Runs only on the first manual turn (`-autoTurns K` -> turn K+1). E.g.
  `-auto YES -autoTurns 1 -colorReplayDemo 1` (sealed), `-autoTurns 2 -colorReplayDemo 2` (reveal then sealed).

## Verified
- 14 unit tests + contract test. Screens shot: intro, analysis (photo / mid-wave / end), reveal (live), sealed,
  final, picker sheet with countdown, time-out.

## Stage 2 (polish + verify)
- Photo loading: `loadFileRepresentation` + ImageIO thumbnail (<= 1024 px, EXIF transform) -> no full-size decode in the
  Messages extension; falls back to `loadObject(UIImage)`. Test: `testPhotoThumbnailIsDownsampled`.
- Counter is now SYNCED to the wave: it counts matched dots the front has lit (`ColorContestDotGrid.litCount`), and the
  wave arrival is shaped so the swept AREA eases out (1-(1-t)^2) -> counts fast, then settles; ends exactly on the
  score (`testCounterEndsOnTheExactScore`). Same for the friend's reveal counter.
- Unmatched dots: tonal gray from perceptual lightness (L*), same scale for my photo and the friend's 16x16 luma, so
  both reveal cards read alike; small swell as the front passes. Sealed shimmer uses the plain diagonal.
- Final: the two point numbers sit right above their names (loser dimmed), compact metrics when the area is short.
- `ColorContestLabel.fit(maxWidth)` on titles/names (long names on 375 pt).
- Verified (screens): intro (+ friend chip), photo -> dots -> mid-wave -> end, reveal + result, sealed, final,
  time-out, all at full size and at a 375 x 500 area (intro / analysis / reveal / final fit above the panel zone).

## Next / ideas
- Analyzer: ΔE 24 is generous (Leaf vs Grass Green both match lawns; lower ocean counts as Sky Blue). Consider 20-22 +
  lower L weight once real photos are tried on device.
- Swatch ring tick marks; Messages compact mode (host decides presentation).
