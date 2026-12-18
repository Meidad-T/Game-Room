# Darts (301) — working notes

id `darts`, rulesVersion 2, accent 0xE33B4E, sortKey 20, category .sports.

## Status
- Stage 4 (FLICK input, rulesVersion 2): DONE. Why: on a real iPhone inside iMessage, touch-and-hold + moving the
  finger triggered Messages' own swipe gesture and the expanded game collapsed. Now it plays like the popular
  iMessage dart games: flick the dart up. Hold-time sway, the reticle, the bed-under-reticle tag, "ARM GETTING
  TIRED!", `DartsSway`, `DartsArt.drawReticle` and `-dartsDemo aim/throw` are GONE.
  - Move is `{ sx, sy, ms }` (like Hoops): release velocity over the last 80 ms as a swipe vector in 1/1000 scene
    height. `DartsPhysics.aim(sx:sy:ms:)` maps slope -> x, release speed -> y (see "Throw simulation").
  - Stage uses the core `FlickTracker` (release speed, auto-release, survives Messages cancelling the touch).
  - Bot inverts the mapping (`DartsPhysics.flick(toward:)`) + slope/speed noise. Tests rewritten for the mapping.
  - Old in-flight v1 matches ask to update (expected).
  - NOT yet tuned on a real device: `idealSpeed` 3.0 / `gainY` 2.0 / `autoRelease` 0.18 H are first guesses.
    Watch out: with auto-release, the 80 ms velocity window often covers the whole stroke from rest, so very hard
    flicks measure lower than their peak (to read 5.6 sh/s = T20 the finger must cover 0.18 H in ~32 ms). If T20
    feels out of reach, lower `idealSpeed` or raise `gainY` (rules change: bump rulesVersion + golden), or raise
    `autoRelease` (stage only).
- Stage 1 (rules / physics / bot / tests): DONE (hold-to-aim model, rulesVersion 1 — superseded by stage 4).
  - `DartsRules.swift` — State/Move/validate/apply/phase/scoreboard/fingerprint/bot + stage helpers.
  - `DartsPhysics.swift` — board geometry + scoring, seeded sway curve, seeded scatter, `simulateThrow`, cosmetic flight frames.
  - `DartsGame.swift` — plugin + first icon (board + yellow dart in the bull).
  - `DartsArt.swift` — first-pass CoreGraphics board + dart (flat colors, wires, numbers). Art stage should replace/upgrade.
  - `DartsStage.swift` — PLACEHOLDER visuals but REAL input: hold-to-aim reticle 70 pt above the finger with live
    sway, release → `submit`, animate() re-runs `DartsRules.simulate` and flies the dart in, popups, board cleared at turn end.
  - `Tests/DartsTests.swift` — geometry, labels, rules edge cases (bust first/mid turn, exact zero, checkout on a single,
    round cap win/draw), validate rejections (incl. Int.min), determinism, golden throw, sway shape, perfect-release-hits-T20,
    flight path, bot believability. `tools/test.sh` passes (contract: 40 matches, wins ~[24,16], longest URL ~640 chars).
- Stage 2 (art / input / animation): DONE (input parts = hold model, replaced in stage 4).
  - `DartsArt.swift` — wood-plank bar wall (grain, knots, joints) + warm spotlight (screen blend) + vignette + black foam
    surround with red pinstripe and drop shadow (all in ONE wall texture keyed by board center/size); board with
    domed number band + chrome rims, sisal fiber speckle, 3-pass metallic spider (shadow/metal/shine), sheen;
    `bedPath` (wedge outline for the aim highlight); chunky dart (knurled barrel, seat-colored grip ring + flights with
    gloss/chevron, edge-on center flight); dart shadow; reticle; soft dot; ring; outlined glossy popup text; panel.
  - `DartsStage.swift` — full stage (see "Stage" below). `DartsGame.drawIcon` — final icon (red spotlight backdrop,
    board w/o numbers + band dots, big gold dart in the bull, sparkle).
- Stage 3 (polish + verification): DONE. See `README.md` (rules as implemented, controls, tuning, anti-cheat).
  - Board fits the screen: band radius `min(0.445 w, 0.33 h)`, surround `DartsArt.surroundScale` = 1.075 (was 0.47 / 1.1,
    which clipped the surround at the screen edges).
  - Card: wider (min(w - 32, 320)), result slots on the right (one per dart: "T20" gold / "D16" green / "5" white /
    "–"; the dart in hand's slot has a seat-colored edge), caption shortens long names with "…" (`setCaption`).
    Final caption: "NAME CHECKED OUT!" or "FINAL • 15 ROUNDS"; total = that turn's points.
  - (Hold model) Flight launched under the finger; since stage 4 it launches from the dart in hand. Flyer z 18 inside
    dartLayer so it passes over the card.
  - Single-score popups are white with a seat-colored outline (a white "5" next to the board's "5" was confusing).
  - Round-cap finish shows "GAME OVER!" / "DRAW!"; `R.boardDarts` now keeps the final turn's darts after the cap
    (was an empty board + "0" when reopening a finished capped match). Test added.
  - Robustness: the move's completion is stored in `pendingCompletion`; `finishAnimation()` calls it once.
    `layoutStage` → `abortAnimation()` mid-animation (iMessage resize) cancels the "preroll"/"settle" actions and
    calls the completion async, so the host can never hang on a removed flyer.
  - DEBUG flags cached (no UserDefaults read per frame). New flags: `-dartsDemo fx`, `-dartsArea WxH`.
  - Verified: iPhone SE (375x547 play area) and SE iMessage-expanded (375x470) via `-dartsArea`; everything fits.
- Ideas for later: sound (none in core yet), iPad/landscape layout, a lamp/chalkboard prop in the empty wall space on
  tall phones, a bespoke 180 celebration.
- KNOWN (core, not fixable here): every game's `NOTES.md`/`README.md` is copied to the app bundle root by the
  synchronized `Shared` folder, so two games with a `NOTES.md` fail the build ("Multiple commands produce …/NOTES.md").
  The project needs a membership exception for `*.md`. Also the HUD chip squeezes the player name ("Playe…")
  when the detail is long ("T20 T20 20").

## Stage (DartsStage)
- Scene graph: wall (z -10) | world (board z0, bedGlow z1, dartLayer z5: pins + flyer/ghost) — `world` is what shakes |
  fxLayer z30 (popups, flashes, dust, sparks, confetti) | card z20 (+outTag 21, hint 22) | hand z24 (the dart in hand).
  NOTE the host sets `ignoresSiblingOrder = true`: every child that must draw above its parent needs an explicit zPosition.
- Pin = SKNode at the landing point with "shadow" (z0) + "dart" (z1) sprites, anchor (0.5, 1) = tip. Lean: tail points
  toward a camera below the screen (`lean(at:dart:)`, ×0.55 + tiny jitter derived from the landing ints).
- Dart size = (0.24 R, 0.52 R) points (R = double radius in points). Textures 40×96 pt drawn at screen scale.
- Dart in hand: `hand` (at `restPoint` = tip, does the 0.22 s "reload" rise, action key "reload") > `handBody`
  (drag follow offset + tilt) > shadow + sprite. Stands on the card, tail 6 pt above it, scale `restScale` =
  clamp(room / dart height, 1.15, `P.flightStartScale` 1.6) where room reaches 0.25 dart heights into the surround.
  `refreshHand`: shown while the local player may throw; when input turns off it stays if the same seat is still up
  (our own / the bot's move is about to throw it), hidden otherwise (turn over, finished, friend's turn).
- animate(): if `move == liveMove` (the local player just flicked it) → fly at once from `liveRelease` (the hand pose
  captured before `submit`); else (bot / friend replay) `preRoll`: the seat's dart rises into the hand (skipped if it's
  already there), waits (0.42 s, 0.3 s replays, 0.12 s if ready), flicks 0.12 s along the move's (sx, sy) direction
  (same follow/tilt code as touches), then flies. Flight = `P.flightFrame` (0.3 s): position/lift/pitch; scale
  1 + (start − 1)(1 − progress)²; rotation turns from the hand's tilt to the velocity, then into the rest lean;
  a shadow "ghost" converges on the landing point. Impact: pin pops 1.18→1, damped wobble (0.55 s), world shake,
  sisal dust, bed highlight (gold; green double/25; red bust; fades 0.85 s), ring flash, sparks, popup, haptics
  (heavy for treble/bull, medium single/double, light miss; notification .error bust / .success checkout).
- Turn end: bust tints the pins red; 100+ → "TON n!", 180 → "180!" + confetti; after ~1 s the darts are pulled
  (slide + fade) then `show(after)` and completion. Match end: pins stay (winning turn), "CHECKOUT!" + confetti.
- Card (bottom): 3 dart icons (used from the left; the one in hand dims when it leaves), "<NAME> • THIS TURN", big
  turn total (BUST in red), gold "OUT: T17" tag right-aligned above the card (`oneDartOut`). Hint below it:
  "FLICK UP TO THROW" (pulsing; bounces on a non-flick or a touch above the flick zone).

## Units & geometry (DartsPhysics)
- Board units: **1000 = outer edge of the double ring**. Origin = bull, x right, **y UP** (toward the 20).
- Segment order clockwise from top: 20,1,18,4,13,6,10,15,2,17,3,19,7,16,8,11,14,9,12,5.
  Segment angle = `DetMath.atan2(x, y)` (0 = up, clockwise positive), 18° per segment, 20 centered on 0°.
- Rings (integer tests on r² in units², inclusive): bull 50 r<=37, outer bull 25 r<=94, treble 582...629,
  double 953...1000, r>1000 = miss (0). Inner single 94..582, outer single 629..953.
- `boardEdge = 1320`: cosmetic outer edge of the number band (beyond = wall).
- `DartsPhysics.target(n:m:)`: bed centers (treble r=605.5, double 976.5, big single 791, bull 0, outer bull r=65.5).
- `DartsHit(n, m)`: n 1...20 / 25 bull / 0 miss; m 0 miss,1,2,3 (bull = (25,2), outer = (25,1)). `.label` "T20"/"D3"/"5"/"BULL"/"25"/"0",
  `.popup` "T20 • 60" / "BULL!" / "25" / "MISS".

## Move (raw input) and validation
`Move { sx, sy, ms }` — the flick's release velocity as a swipe vector: sx/sy in 1/1000 of the SCENE height
(+x right, +y up), measured over `ms` milliseconds (the stage always sends 80). |(sx,sy)|/ms = screen heights/s.
validate: game not over, seat == next, dartInTurn < 3, `sxRange` -1500...1500, `syRange` 30...1500,
`msRange` 20...1500 (range checks first — no abs(), Int.min safe), then sx² + sy² <= (20·ms)² (`maxFlickSpeed`;
all products < 2^31 after the range checks).

## Throw simulation (apply AND stage use exactly this)
`DartsRules.simulate(move, in: before)` → `DartsPhysics.simulateThrow(sx:sy:ms:seed:dart: before.thrown)` → `DartsThrow`:
- `aim(sx:sy:ms:)`: ratio = clamp(sx / max(1, sy), ±`maxRatio` 0.8); speed = sqrt(sx² + sy²) / max(1, ms);
  p = speed / `idealSpeed` 3.0; u = (p − 1)/(p + 1) ∈ (−1, 1); x = ratio · `gainX` 2.0, y = clamp(u · `gainY` 2.0,
  ±`maxDrop` 1.6), both × 1000 units. Reference speeds: bull 3.0 sh/s, T20 5.6, D20 8.7, D3 1.0, wall below ~0.6.
  dy/d(ln speed) = gainY (1 − u²)/2 radii: relative speed error matters most near the bull (7 % ≈ 70 units).
  Sideways: 5° ≈ slope 0.0875 ≈ 175 units ≈ one segment at the treble ring (test `testFlickAngleAimsSideways`).
- `scatter = DartsPhysics.scatter(seed:, dart:)` (stream 0xDA275C000000 + dart, dart = darts thrown in the whole
  match, `state.thrown`): triangular, ±20 units per axis.
- landing = round(aim + scatter) to Int units → `score(x:y:)`. `t.aim` = noise-free point, `t.speed`, `t.ratio` kept
  for the stage/logs.
- Helpers: `flick(toward:)` exact inverse (slope, speed) for a target; `swipe(ratio:speed:)` → always-valid
  quantized (sx, sy, 80); `clampSwipe(sx:sy:ms:)` rounds a raw vector into the ranges, scaling a too-fast one down
  (stage + bot use it).

## Stage input (DartsStage, FlickTracker)
- Layout: number band radius `outer = min(area.w * 0.445, area.h * 0.33)`, double radius R = outer / 1.32,
  `ppu = R / 1000` points per unit, board center at (area.midX, area.minY + 0.60 * area.h) (`area` = playArea unless -dartsArea).
- touchesBegan: only when `canThrow` (input enabled, not animating, match on) and no touch is tracked (extra fingers
  ignored; a stale tracked touch in phase ended/cancelled is dropped); the touch must start below
  `flickTop` = area.minY + 0.55 · area.h (else the hint bounces). `flicks.begin`.
- touchesMoved: `flicks.move` → a Flick once the finger rose `autoReleaseDistance` = 0.18 · size.height → `release`;
  else `dragTo` (follow 0.5 × travel, capped 0.45 × dart height, dips at most 0.3 × that; tilt = −atan2(dx, dy)·0.8, ±0.55).
- touchesEnded: `flicks.end` → `release` or `snapBack(nudge: true)`. touchesCancelled (Messages took the touch):
  `flicks.cancel()` → `release` if the finger was clearly flicking, else snap back.
- `release(f)`: `move(for: f)` = `P.clampSwipe(f.vector(over: 0.08) / size.height · 1000, ms 80)`; stores `liveMove`
  + `liveRelease` (hand pose), haptic, `submit`. If the host refused it (no animate started) → snap back.

## DEBUG flags (DartsStage, #if DEBUG)
- `-dartsSlowmo 0.12` — forces scene speed (slow motion) to inspect flights/impacts in screenshots.
- `-dartsDemo flick` — each local dart (0.6 s after input is enabled): animates the drag follow for 0.14 s, then
  calls `release(_:)` with a synthesized `FlickTracker.Flick` (same path as touches). Script cycles
  T20 (0°, 5.6 sh/s), bull (0°, 3.0), T19 (−5.3°, 1.66); `-dartsDemoAngle deg` / `-dartsDemoSpeed sh/s` override.
- `-dartsDemo drag` — freezes a drag in progress (follow + tilt) once.
- `-dartsDemo fx` — every popup style at once, frozen (fxLayer paused) for art review.
- `-dartsArea 375x500` — lay out in a smaller bottom-centered rect (blue outline) to check SE / iMessage expanded.
  e.g. `NOBUILD=1 SIM_UDID=... tools/run_lab.sh -game darts -dartsDemo flick -seed 5eed`

## Rules details
- State: remaining[] live, turnStart (restore on bust), next, round (1...15), dartInTurn (0...2), darts[seat] = that
  seat's current/most recent turn (cleared on its next first dart), busted[seat], thrown (match dart counter), result.
- Bust = score > remaining: remaining = turnStart, busted, turn ends. Exact 0 → `.win` immediately (dart counts).
- Round cap: after seat 1's turn in round 15 → lower remaining wins, equal = draw.
- Scoreboard: score = remaining, detail = "T20 5 D3" (+ " BUST"), status "Round 3 • Dart 2 of 3";
  finished: "Checkout • Round N" or "15 rounds played".
- Fingerprint overridden: phase, round, dartInTurn, thrown, remaining, every dart (x:y:n×m) + bust flags.

## Bot
Target: rem > 60 → T20 (12% T19); 50 → bull; <= 20 → big single rem; multiple of 3 (<=60) → treble; even <= 40 → double;
41..60 → single (rem-40) to leave D20; else single (rem-20).
Flick: `P.flick(toward: target)` → (slope, speed); slope += gauss · σr, σr ∈ U(0.03, 0.05); speed ×= 1 + gauss · σs,
σs ∈ U(0.06, 0.08) (`botRatioSigma`, `botSpeedSigma`; gauss = Irwin–Hall(3) scaled to sd 1); `P.swipe` → valid Move.
Result (testBotPlaysBelievably, 120 matches): ~24.5 points/dart while > 100 left, ~18% T20, no capped matches,
wins [73, 47] (seat 0 throws first). Contract test: 40 matches, wins [23, 17], longest URL 465 chars.

## Golden
seed 0x5EED, first dart Move(0, 448, 80) → aim (0, 604.65), lands (2, 608) = T20. Second Move(-40, 251, 80) →
(-321, 66) = 14. If you change ANY physics constant, these change → bump rulesVersion and update the golden test.

## 2026-12-12 lead tuning after merge
- idealSpeed 3.0 -> 2.6 (bull ≈ 2.6, T20 ≈ 4.8, D20 ≈ 7.5 screen heights/s) and stage autoRelease 0.18 -> 0.45 of the
  scene height: darts now fire on LIFT for almost every flick, so FlickTracker measures the near-peak release speed
  (an early auto-release measured the accelerating start of the stroke and made T20 nearly unreachable).
  Cancel-by-Messages still throws via flicks.cancel(). Golden refreshed.

## 2026-12-13 "Dusk & calm" restyle (ART ONLY — rules, physics, input mapping, Move, rulesVersion untouched)
Before/after: `re/shots/darts_dusk.jpg` (top row before: auto + fx; bottom row after: auto, fx, 180, SE-expanded area).
Tests: 74 passed, darts SELFTEST OK (inline xcodebuild test).
- Wall (`DartsArt.drawWall`, one static texture, key `darts-wall-dusk-…` incl. the play-area top): plum gradient
  `wallTop` 0x221D31 -> `wallBottom` 0x15121F, planks = ±2.5 % tone steps + ink hairline seams + rare butt joints (no grain,
  no knots). ONE warm light: a slim picture lamp (`drawLamp`: wall plate, arm, ink capsule shade with a lit glow-colored
  underside) centered in the gap above the board when the gap is >= 30 pt; else the lamp is off-screen and the cone starts
  at the scene top. Cone = 6 stacked translucent trapezoids (soft edges), warm pool (`FlatArt.glow`, Theme.Dusk.glow
  0.16) on the wall, ink vignette. Surround = flat `surround` disc + soft ink shadow + 7 % hairline + lamp catch-light.
- Board (`drawBoard`): flat beds `cream` 0xE9DFCB / `charcoal` 0x2B2837, rings `rose` 0xD4677A (on charcoal) / `teal`
  0x3E978F (on cream), bull teal/rose; ONE pass of thin spider lines (`wire` @ 55 %, R·0.0045); hairline number ring;
  numbers SF Pro semibold (R·0.118) white @ 86 %; lamp light = warm radial on top + ink 20 % shade toward the bottom.
- Dart (`drawDart`, 40×96 texture, tip top-center): slim two-tone steel barrel (`steel`/`steelShade`) with faint grip
  lines and a seat-colored ring, two-tone dark shaft, flat seat-colored kite flights (left lit +8 %, right shade −16 %),
  edge-on center flight; no outlines, no gloss. Shadow = soft ink silhouette (pins 0.3, hand 0.35, flight ghost ≤ 0.28).
- Popups: `DartsStage.hitText` → "T20 · 60" (label gold/mint/white, points white 88 %, monospaced digits), "Bull · 50",
  "25", "5", "Miss" on a glass chip (ink 66 % + hairline tinted by the hit); "Bust" rose chip. Big moments via
  `callout` on a larger glass capsule: "Checkout", "180" (digits heavy 44), "Ton 140", "Draw", "Game over".
  Motion: fade + spring 0.86 -> 1 (`Motion.springScale`), 14 pt ease-out drift, fade + 0.97 out.
- FX: thin ring flash (no add blend), 2–5 pt dot bursts (`sparks`: treble 12, bull 18, double 8), checkout/180 =
  `celebrate` (36 + 20 palette dots from the board center; replaces the confetti rain), 6 sisal specks, world nudge
  1.2 / 2.2 pt (was 2.5 / 4), bed highlight = flat fill 34 % (gold / mint / rose) + 1 px white 65 % edge, fades 0.6 s.
- Chrome: turn card = glass (ink 55 %, radius 20, seat-colored hairline 32 %); caption small caps SF Pro 11 +1.4 kern
  ("PLAYER 1 · THIS TURN", "… · BUST", "… CHECKED OUT", "FINAL · 15 ROUNDS"); total `Theme.digits(26)`; slots = glass
  (white 6 %, radius 9, active = seat hairline), labels monospaced digits 14 (shrinks to fit). OUT tag = gold glass chip
  ("OUT  T17"). Hint = small caps 12 white 72 %, slow breathing pulse; nudge = 1.08 + spring back.
  All SKLabelNodes use `attributedText` (tracking + monospaced digits); `set(_:_:)` skips identical updates.
- Icon (`DartsGame.drawIcon`): FlatArt dusk sky + warm glow from the top, flat board (no numbers, band dots), one slim
  gold-flighted dart in the bull pointing to the top-right (kept inside the tile), one soft ink shadow.
- DEBUG `-dartsDemo fx` now shows every chip + 2 callouts, three stuck darts (both seats) and a lit T20 bed, frozen.
  NOTE: the `-dartsDemo flick` default script (T20 5.6 / bull 3.0 sh/s) predates the 2.6 idealSpeed retune, so it
  lands singles now; use `-dartsDemoSpeed 4.8 -dartsDemoAngle 0` for T20s (180 in one turn).
- Not changed: DartsPhysics `DartsHit.popup` (tested strings "T20 • 60"/"BULL!"); the stage builds its own text.

## Sound (feature/sound)
- No music (aiming). Release whoosh, board thunk (a duller thud off the board), bull / treble = glitter, double =
  blip, bust = soft "buh", checkout = chime (the host plays the fanfare). Haptics now via `hapticNotify`.
