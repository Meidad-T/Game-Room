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
- Next (stage 2/3): wood-panel wall + spotlight, glossy sisal board w/ fiber texture + metallic spider, proper dart sprite
  (barrel + seat-colored flights, perspective shrink, thunk/wobble/shadow), juicier popups, turn total + darts-left UI,
  haptics, particles. Keep the input mapping and the simulate() usage below.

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
- Layout: number band radius `outer = min(playArea.w * 0.47, playArea.h * 0.33)`, double radius R = outer / 1.32,
  `ppu = R / 1000` points per unit, board center at (playArea.midX, playArea.minY + 0.60 * playArea.h).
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
- `-dartsDemo aim` — on the first local turn, starts a hold with the finger 70 pt under T20 and never releases
  (shows the live reticle + sway/fatigue).
- `-dartsDemo throw` — same, releases after 1.3 s through `endHold` (the touch path) — repeats for each dart.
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
