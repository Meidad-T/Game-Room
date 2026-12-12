# Darts (301) — working notes

id `darts`, rulesVersion 1, accent 0xE33B4E, sortKey 20, category .sports.

## Status
- Stage 1 (rules / physics / bot / tests): DONE.
  - `DartsRules.swift` — State/Move/validate/apply/phase/scoreboard/fingerprint/bot + stage helpers.
  - `DartsPhysics.swift` — board geometry + scoring, seeded sway curve, seeded scatter, `simulateThrow`, cosmetic flight frames.
  - `DartsGame.swift` — plugin + first icon (board + yellow dart in the bull).
  - `DartsArt.swift` — first-pass CoreGraphics board + dart (flat colors, wires, numbers). Art stage should replace/upgrade.
  - `DartsStage.swift` — PLACEHOLDER visuals but REAL input: hold-to-aim reticle 70 pt above the finger with live
    sway, release → `submit`, animate() re-runs `DartsRules.simulate` and flies the dart in, popups, board cleared at turn end.
  - `Tests/DartsTests.swift` — geometry, labels, rules edge cases (bust first/mid turn, exact zero, checkout on a single,
    round cap win/draw), validate rejections (incl. Int.min), determinism, golden throw, sway shape, perfect-release-hits-T20,
    flight path, bot believability. `tools/test.sh` passes (contract: 40 matches, wins ~[24,16], longest URL ~640 chars).
- Stage 2 (art / input / animation): DONE.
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
  - Flight launches on screen under the finger (x from the move's aim, so replays match), big near the camera,
    flyer z 18 inside dartLayer so it passes over the card.
  - Single-score popups are white with a seat-colored outline (a white "5" next to the board's "5" was confusing).
  - Round-cap finish shows "GAME OVER!" / "DRAW!"; `R.boardDarts` now keeps the final turn's darts after the cap
    (was an empty board + "0" when reopening a finished capped match). Test added.
  - Robustness: the move's completion is stored in `pendingCompletion`; `finishAnimation()` calls it once.
    `layoutStage` → `abortAnimation()` mid-animation (iMessage resize) cancels the "preroll"/"settle" actions and
    calls the completion async, so the host can never hang on a removed flyer. `beginHold` ignores a second touch.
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
  fxLayer z30 (popups, flashes, dust, sparks, confetti) | card z20 (+outTag, hint) | fingerMark 39, reticle 40, bedTag 41.
  NOTE the host sets `ignoresSiblingOrder = true`: every child that must draw above its parent needs an explicit zPosition.
- Pin = SKNode at the landing point with "shadow" (z0) + "dart" (z1) sprites, anchor (0.5, 1) = tip. Lean: tail points
  toward a camera below the screen (`lean(at:dart:)`, ×0.55 + tiny jitter derived from the landing ints).
- Dart size = (0.24 R, 0.52 R) points (R = double radius in points). Textures 40×96 pt drawn at screen scale.
- animate(): if `move == liveMove` (the local player just released it) → fly at once; else (bot / friend replay)
  `preRoll`: reticle in the seat color replays the last 30 ticks of aim + sway(h) (0.55 s, 0.4 s on replays), then fly.
  Flight = `P.flightFrame` (0.3 s): position/lift/scale/pitch, nose along velocity blending into the rest lean;
  a shadow "ghost" converges on the landing point. Impact: pin pops 1.18→1, damped wobble (0.55 s), world shake,
  sisal dust, ring flash (gold treble, green double/25, red bull), sparks, popup, haptics
  (heavy for treble/bull, medium single/double, light miss; notification .error bust / .success checkout).
- Turn end: bust tints the pins red; 100+ → "TON n!", 180 → "180!" + confetti; after ~1 s the darts are pulled
  (slide + fade) then `show(after)` and completion. Match end: pins stay (winning turn), "CHECKOUT!" + confetti.
- Card (bottom): 3 dart icons (used from the left; the one in hand dims at throw start), "<NAME> • THIS TURN", big
  turn total (BUST in red), gold "OUT: T17" tag when a one-dart finish exists (`oneDartOut`). Hint below it:
  "TOUCH & HOLD TO AIM" (pulsing) → "RELEASE TO THROW" → "ARM GETTING TIRED!" (fatigue).
- Live aim: reticle tint white → orange → red with `DartsSway.amplitude`, bigger + translucent during settle-in;
  bed under the reticle glows (gold fill, `DartsArt.bedPath`) with a tag ("T20", "D16", "BULL", "OFF").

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
`Move { x, y, h }` — x,y = finger aim point in board units (Int, already offset by the 70 pt reticle lift),
h = hold ticks at 60 Hz from touch-down to release.
validate: game not over, seat == next, dartInTurn < 3, -1600 <= x,y <= 1600 (no abs(): Int.min safe), 6 <= h <= 1200.

## Throw simulation (apply AND stage use exactly this)
`DartsRules.simulate(move, in: before)` → `DartsPhysics.simulateThrow(x:y:h:seed:dart: before.thrown)` → `DartsThrow`:
- `sway = DartsPhysics.sway(seed:, dart:).offset(ticks: h)` (stream 0xDA275A000000 + dart index; dart index = darts
  thrown in the whole match, `state.thrown`).
- `scatter = DartsPhysics.scatter(seed:, dart:)` (stream 0xDA275C000000 + dart): triangular, ±20 units per axis.
- landing = round(aim + sway + scatter) to Int units → `score(x:y:)`. `t.reticle` = aim + sway (what the player saw),
  `t.landing` = stuck point.

### Sway curve (DartsSway.offset(ticks h))
offset = A(h) * (0.62 sin(w1 h + p1) + 0.38 sin(w2 h + p2)) per axis (independent x/y params) + settle * (1 - h/36)³.
- drift 0.32–0.55 Hz, tremor 1.05–1.60 Hz, phases 0..2π, all from SeededRandom per dart.
- A(h): `swayBase` 30 units while t <= 2.5 s; then 30 + 16 u + 10 u² (u = t - 2.5 s), capped at 280.
- settle-in: offset of 55–100 units, mostly from BELOW (arm rising), glides to 0 over 36 ticks (0.6 s).
  So a too-quick tap is inaccurate, 0.6–2.5 s is the steady window, then fatigue.
- `DartsSway.amplitude(ticks:)` is handy for a UI "steadiness" meter (reticle grows/turns red with fatigue).

## Stage input mapping (implemented in DartsStage, keep it)
- Layout: number band radius `outer = min(area.w * 0.445, area.h * 0.33)`, double radius R = outer / 1.32,
  `ppu = R / 1000` points per unit, board center at (area.midX, area.minY + 0.60 * area.h) (`area` = playArea unless -dartsArea).
- `aim(forFinger:)`: board = ((p.x - cx)/ppu, (p.y + 70 - cy)/ppu), clamp ±1600, `Fixed.q(_, 1)`.
- touchesBegan → `beginHold(at:time: touch.timestamp)` (stores sway = sway(seed, state.thrown));
  `update()` computes h = Int((systemUptime - t0) * 60) and draws the reticle at scene(aim + sway.offset(h));
  touchesEnded → h = Int((touch.timestamp - t0) * 60), clamp 1200; h < 6 = accidental tap, no throw; else submit.
  Auto-release at h = 1200 (20 s). Touch timestamps and `ProcessInfo.systemUptime` share a clock.
- animate(): `R.simulate(move, in: before)`; flight frames `DartsPhysics.flightFrame(t:)` (0.3 s: eased progress,
  arc lift up to 140 units, scale 2.6 → 1, pitch). On land: popup ("BUST!" when `R.isBust(t, by:, in: before)`),
  haptic. If `R.turnEnded(from:to:)` and not finished → wait 0.9 s, clear board (`show(after)`), completion.
- `show(state)`: draws `R.boardDarts(state)` (current turn darts, or the winning turn's darts).
- Helpers: `R.turnTotal`, `R.dartsLeft`, `R.turnDetail`, `R.isCheckout`.

## DEBUG flags (DartsStage, #if DEBUG)
- `-dartsSlowmo 0.12` — forces scene speed (slow motion) to inspect flights/impacts in screenshots.
- `-dartsDemo aim` — on the first local turn (0.3 s after input is enabled), starts a hold with the finger 70 pt under T20 and never releases
  (shows the live reticle + sway/fatigue).
- `-dartsDemo throw` — same, releases after 1.3 s through `endHold` (the touch path) — repeats for each dart.
- `-dartsDemo fx` — every popup style at once, frozen (fxLayer paused) for art review.
- `-dartsArea 375x500` — lay out in a smaller bottom-centered rect (blue outline) to check SE / iMessage expanded.
  e.g. `NOBUILD=1 SIM_UDID=... tools/run_lab.sh -game darts -dartsDemo throw -seed 5eed`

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
41..60 → single (rem-40) to leave D20; else single (rem-20). Release h 40–150 ticks (8%: 150–330, fatigue).
Aim = target − sway(h) × U(0.65, 1.0) + Gaussian-ish error σ ∈ U(65, 120) per axis (`botSigma`).
Result: ~20 points/dart while > 100 left, ~11% T20, matches ~5–7 rounds, both seats win (seat 0 ~55%).

## Golden
seed 0x5EED, first dart Move(0, 605, 90) → lands (-23, 621) = T20. Second Move(-210, 330, 400) → (-161, 369) = 5.
If you change ANY physics constant, these change → bump rulesVersion and update the golden test.
