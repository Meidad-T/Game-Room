# Color Contest — working notes

Status: **v3 (rulesVersion 3) built** — rounds option, photos in moves, 503-color bank, sticker badge, side-by-side photo
reveal with +1 confetti. See "v3" at the bottom (it supersedes older notes where they disagree). Shots: `re/shots/cc4_*.jpg`,
`cc5_*.jpg`; final sheet `re/shots/color_final.jpg`.

## Files
- `ColorContestRules.swift` — palette (24 everyday colors), State/Move, turn order, scoring, bot, mask/luma codecs.
- `ColorContestGame.swift` — descriptor (id `color-contest`, party, rulesVersion 2, accent 0xF28C28), icon (dot grid).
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
  (low nibble = even cell), ms 0...92000 (90 s + grace). validate: game not over, step in range, correct seat, ms range,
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
- Timer: 90 s (was 45 until rulesVersion 2), start persisted in UserDefaults dict `colorContest.roundStarts` ["seed.round.seat": epoch] (entry removed
  whenever an own move for that round is animated — picker, time-out or Lab bot; entries > 7 days pruned on write).
  At 0: the last chosen photo is submitted (even if the gallery was reopened); none -> sad face + the empty move.
  Submitted ms is clamped to 90000.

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

## Stage 3 (owner redesign)
- `hidesHUD = true`: own header (top ~25% under the safe area): me left / friend right (52 pt tinted circle, seat ring,
  initial, round points, tiny name; active player = pulsing soft glow + halo), center = target color badge: a tilted
  pebble blob (`ColorContestArt.blob`, seeded per color) with name (white/ink by luminance) + hex (SF Mono 60%), caption
  above ("FIND THIS COLOR" on my turn, round title otherwise, "GAME OVER"). The blob's offset outline IS the timer
  (depletes clockwise from the top over 90 s; last 10 s rose + pulse). Hairline under the header. Points bump at the
  reveal result.
- Bottom sheet (rounded top, ~68% of the screen) below: on my turn an EMBEDDED PHPicker (child VC of
  `hostViewController`, `PHPickerConfiguration(photoLibrary: .shared())`, continuous selection, limit 1, no search /
  collections / staging / selection actions, edge to edge, framed to the sheet, dark in Dusk). It slides away on a pick
  and stays embedded for reopening (previous asset is deselected so it can be re-picked); removed on any screen change,
  input off, or scene removal. Old full-screen picker flow is gone.
- Chosen: big rounded photo card (spring) + blue back capsule (arrow.uturn.backward, reopens the gallery) + green Submit.
  Only Submit (or the time-out) analyzes; the analysis grows out of the same card (no fade), then either reveals or
  settles above the host panel (same layout as the waiting screen).
- Both looks: Daylight = light gray background, white sheet, #F2F2F7 cards, ink outline, light tonal dots.
- New DEBUG flags: `-colorHoldGallery S` (hold the open gallery, timer shows S s left), `-colorHoldChosen S` (demo photo
  chosen, held, no auto-submit), `-colorDemoTimeLeft S` (round starts with S s left: time-out / last-10-s checks).
  `-colorDemo YES` = generated photo becomes the chosen photo; `-colorDemoAuto YES` presses Submit 1.6 s later.
  Mid-wave: `-colorDemo YES -colorDemoAuto YES -colorDemoFreeze 2.3`. Time-up: `-colorDemoTimeLeft 4`.
- Verified (screens): gallery open (Dusk), chosen + buttons (Daylight), mid-wave (Dusk), last seconds (rose), time-up.
  NOT re-shot in the new layout: reveal, sealed, waiting, final (layout math checked for 393x852 and 375x667).
- Known: the system shows a one-time "Private Access to Photos" notice over the embedded gallery on first use; the
  embedded picker shows "Loading…" for a few seconds on a cold simulator; the Dusk gallery is system black.

## v3 (owner feedback, rulesVersion 3)
Files: `ColorContestPalette.swift` (color bank), `ColorContestPhoto.swift` (thumbnail codec, URL budget, photo cache) are new.
- **Rules.** Move `{m, ms, n?, p?}` (the 16x16 luma `l` is GONE — dots are rebuilt from the photo instead). `n` = rounds
  (2/4/6), REQUIRED on the first move, illegal afterwards (`State.planned`, 0 before the first move). Round k (1-based)
  is opened by seat 0 when odd, seat 1 when even (`R.slot(step)`, `R.firstSeat`); a turn = finish a round + open the
  next, so each message carries 1-2 photos. All planned rounds are played (no early end); tied after them -> ONE
  tiebreaker round (seat 0 first); still tied -> draw. Max 14 moves. `State.rounds` always has 7 rounds (colors drawn
  up front). Status "Round 2 of 4 • Dusty Rose" / "Tiebreaker • …" / "Round 1 • …" before the plan is known.
- **Photo `p`** (display only): base64 of `[flag] + JPEG` — 64 px center square, APPn stripped and the standard Huffman
  tables (Annex K, verified byte for byte against `ColorContestPhoto.standardTables`, captured from ImageIO) stripped
  (flag 1; receiver re-inserts). ~430 B of headers saved -> decent quality at 700-1300 B. validate: absent or <= 2000
  chars, padded base64, never traps. `wireCompacted` drops `p` (moves of earlier messages travel without photos).
  Score / fingerprint / phase never read `p` (`testWireCompactedStripsOnlyThePhoto`). State `Pick.p` keeps it when it
  travelled (display + cache harvest only).
- **URL budget.** At Submit (background), `ColorContestPhoto.encode` walks a quality ladder (0.72 … 0.1 at 64 px, then
  48 px) and keeps the best one for which `ColorContestPhoto.urlLength(before:move:seat:) <= 4300`: it rebuilds the
  record from the state exactly like the session sends it (earlier messages compacted, 36-char ids) and, if the turn
  continues, reserves a worst-case next move (noise mask + an equally big photo). No fit -> no photo (fallback dots).
  Measured (`testURLSizeWithPhotos`): 14-move match with photos longest 3874, worst-case noise masks 4220; photos
  >= 716 B. Contract (bots, no photos) longest 1692.
- **Cache** (`ColorContestPhotoCache`, main thread): Caches/ColorContestPhotos/<seed>-<round>-<seat> (the `p` payload),
  plus `<key>-hd` = 240 px JPEG of the local player's own pick (preferred). Stored on Submit, on every animated move
  with `p`, and harvested from every shown state. Files > 60 days pruned once per process. `-colorClearCache YES` wipes
  it (DEBUG).
- **Bank** (`ColorContestPalette.all`, 503 colors, unique names + hex): the 24 classics (exact hex), 38 OKLCH hue
  families x 10 modifiers (Pale/Light/Soft/—/Vivid/Deep/Dark/Dusty/Muted/Smoky, chroma as a fraction of the sRGB gamut
  max), ~70 earthy/everyday specials, 27 neutrals. Deterministic: DetMath sin/cos + Newton roots with fixed 90
  iterations (only + - * /), CIELAB computed the same way. `pick(7, seed:)` draws seeded colors with CIE76 ΔE >= 25
  to every earlier pick (`testColorsAreSeededAndClearlyDifferent`: 300 seeds). Changing the bank = bump rulesVersion.
  Preview tool used while tuning: a macOS harness rendering all swatches (not in the repo).
- **Analyzer**: ΔE 24, tightened for very dark (L* < 30 -> down to 19.5) and near-white (L* > 90 -> 21.5) targets.
  Solid frames of every bank color score 1024; ΔE >= 40 colors score 0 (`testAnalyzerWorksForEveryColor`).
- **Badge**: `ColorContestArt.sticker` — rounded quadrilateral, left edge shorter (top edge rises to the right, bottom
  dips slightly), r = 17% of the short side, tilt +0.03 rad, soft blurred shadow (`softShadow`). Thick 5 pt outline
  (white 96% Dusk / ink Daylight) traced on `sticker(grow:)` = the timer (depletes clockwise from mid-top; faint track
  underneath; last 10 s rose + pulsing width). After a submitted move the outline refills smoothly (results read clean).
- **Header circles** use `avatarImage(for:diameter:)` when non-nil (seat ring on top), else tinted disc + initial. Same
  for the mini avatars in the reveal name tags.
- **Rounds chooser**: creator's first move only — "ROUNDS [2|4|6]" segmented capsules at the top of the sheet (white /
  ink sliding thumb, spring); the gallery + chosen photo sit 56 pt lower on that turn (`turnInset`). Last choice is
  remembered (`colorContest.rounds`). Dims on Submit. Time-out move carries the choice too.
- **Reveal** (both played a round): I'm 2nd -> my chosen photo card springs from big to the left slot (no solo
  analysis); friend's move completing a round -> both cards pop in. Both PHOTOS (mine sharp, theirs the 64 px thumb,
  smoothly upscaled) with name tags (mini avatar + name) -> both pixelate together -> one diagonal wave across both
  with both counters synced to their lit dots -> winner gold / loser dimmed + title -> gold "+1" capsule on the winner
  card's corner -> 18 confetti pieces burst and fly on bowed curves into the winner's header circle; first arrival
  ticks the header points (pop) and pulses the circle. Tie: "Tie — no point", no badge. Sealed card unchanged (never
  shows their photo / score). Missing photo -> neutral dots that wave into target / gray.
- **Final**: up to 7 rows (row height adapts 28-58 pt; compact rows drop the round subtitle), each with both photo
  thumbnails (from the cache) + percentages.
- New DEBUG flags: `-colorRounds N` (preselect 2/4/6), `-colorClearCache YES`.
- Demo recipes: reveal = `-seed e8d -auto YES -delay 4 -autoTurns 1 -colorDemo YES -colorDemoAuto YES
  -colorDemoFreeze T` (T 1.75 photos, 3.6 mid-wave, 6.0 confetti); chooser = `-colorDemo YES -colorHoldChosen 62
  -colorRounds 4`; full match = `-auto YES -delay 4 -colorDemo YES -colorDemoAuto YES -colorRounds 4 -uiHoldResult YES`.

## v3 polish + verify
- Reveal: the two photos are held ~0.55 s longer side by side (seeing the friend's photo is the moment); the percentage
  counters fade in WITH the pixelation (no "0.0%" under the photos). Settled reveals (waiting screen) rebuild tonal dots
  from the cached photos instead of flat gray.
- Confetti: 22 slightly larger pieces; Daylight uses a tint of the winner's seat color instead of near-black ink.
- Final table: every cell has a thumbnail slot (a quiet rounded placeholder with a target-color dot when the photo
  never arrived, e.g. a Lab bot move) and percentages are always right-aligned.
- Verified (screens `cc5_*`): chooser + badge timer (Dusk, full size), chooser in the last 10 s at 375 x 520 (Daylight),
  side-by-side photos at 375 x 560 (Dusk), mid-wave (Dusk), +1 confetti (Daylight), sealed (Daylight), 4-round final
  with a placeholder (Dusk). Full 4-round demo match ran end to end. Tests + contract pass; iMessage app builds.
- Known: at very short areas (<= 560 pt) the reveal cards bottom out at 96 pt (the host panel keeps 150 pt).

## Sound (feature/sound)
- No music (photo hunting). Rounds chooser / photo picked = blips, back = tap, Submit = tap, time out = low chime, a
  soft tick each of the last 5 seconds, analysis wave = whoosh then a chime when the % lands, head-to-head: winner
  chime (mine) or pop, "+1" pop, glitter when the point lands in the header. Haptics now via `hapticNotify`.
