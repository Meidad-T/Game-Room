# Hoops — working notes

Status: **stage 3 of 3 done** (polish + verification). Rules/controls/tuning/anti-cheat summary for humans:
`README.md`. This file = working notes for the next agent.

## Stage 3 changes (polish/QA)
- FEEL: input mapping made more forgiving (was a ±12% power window, now ±18-20%): `powerSlope` 0.1 -> 0.05, `powerCurve`
  1.0 -> 0.7, `lateralDeadZone` 0.04 -> 0.08. Bot noise retuned to keep ~60-70% static / ~40% moving:
  `botPowerNoise` 0.2, `botAimNoiseStill` 0.08, `botAimNoiseMoving` 0.13. Golden test values updated (pre-release, so
  rulesVersion stays 1 — bump it on any change after shipping). New test `testStraightFlicksAreForgivingButSkillful`
  (simulated fingers: steady 72% / casual 55% / sloppy 35%).
- BUG: own live flicks on the moving hoop could trigger the replay pre-roll (the hoop "rewound" up to 1.2 s and glided
  back before the shot) because `t` was truncated to an Int tick (up to 0.033 m of hoop travel > the 0.015 m mismatch
  tolerance). Now the stage flags its own `submit` (`submittingOwnFlick`) and launches at once; `t` is rounded.
  Verified with the console (`HOOPS-ANIM ... own true`, DEBUG print).
- BUG: finished match on a moving round left the rail guide lights on; now `idleMotion(state)` = `.still` when finished
  (hoop eases to center).
- BUG: `HoopsArt.pill` cache key ignored the size (banner ribbons of different widths / 3-pip tray reused a stretched
  texture). Keys now include size, and colors are keyed by RGBA (`colorKey`) instead of `UIColor.hashValue`.
- Replay ghost flick capped to 14-24% of the play area height (a long flick used to draw a line across the court).
- Net mesh is not rebuilt on idle frames when nothing moves (static round).
- Layout: `HoopsCamera.fit(area, ballClearance:)` raises the release point if the resting ball would overlap the pip tray
  (iPhone SE / iMessage expanded); the hint label moved above the chevrons (below the ball is only the tray).
  DEBUG `-hoopsArea 375x503` lays the stage out in a smaller area (bottom-anchored) — verified SE-expanded size.
- Art: the key now ends at a (stylized) free-throw line `freeThrowZ` 2.65 with the half circle on the shooter's side, so
  glossy wood shows under the ball (before, the blue paint filled the whole lower half). Paint is translucent (grain shows).
  Apron behind the baseline reflects the LED board (flipped, squashed, alpha 0.13). Restricted arc radius 0.8.
- DEBUG `-hoopsForceReplay YES`: every move plays like the friend's turn (the Lab never replays on one device because
  the seen-move count is shared). `-hoopsFreeze` now also keeps popups on screen (screenshots).

## Files
- `HoopsRules.swift` — State, Move, validate/apply/phase/scoreboard/fingerprint, hoop motion from seed, bot.
- `HoopsPhysics.swift` — constants, swipe -> launch mapping, `simulate(...)` (used by `apply` AND the stage),
  `HoopsHoopMotion`, `HoopsShot` / `HoopsFrame` / `HoopsEvent`.
- `HoopsGame.swift` — descriptor (id "hoops", rulesVersion 1, accent 0xFF7A1A, sortKey 10), icon
  (`drawBall` delegates to `HoopsArt.drawBall`).
- `HoopsArt.swift` — RENDERING ONLY: `HoopsCamera` (projection) + all CoreGraphics textures (arena/floor
  background, board, overhead struts + truss, rim halves, rail lights, 24 backspin ball frames, pips, popup text).
- `README.md` — rules as implemented, controls, tuning constants, anti-cheat notes.
- `HoopsStage.swift` — the SpriteKit stage (layout, rack, playback, net mesh, juice, swipe input, DEBUG demo flags).
- `Tests/HoopsTests.swift` — 20 tests (rules edge cases, validation, golden shot, mirror symmetry, physics sanity, feel, bot).

## Match rules
- 2 seats. Round 1 (5 balls, static hoop): seat 0 then seat 1. Round 2 (5 balls, moving hoop): seat 0, seat 1.
- After round 2 (and after every OT round) if scores differ -> winner. Else overtime rounds 3..5 (3 balls each,
  moving hoop, slightly faster/wider). After round 5 still tied -> draw. Max 38 moves per match.
- Make = 1 point. Swish (no rim/board contact until the whole ball is below the rim) = flair only.
- State fields: `round` (1-based), `shooter`, `ball` (balls already shot this turn), `scores`, `rounds[seat][round-1]`,
  `turn` (this turn's results 0 miss / 1 make / 2 swish; EMPTY at the start of each turn, so for the pips while
  animating use `before.turn + [result]`), `last` (most recent shot result), `shots`, `result`.
- Scoreboard: score = points; detail "R1", "R2 • 2/3", "OT1 • 1/3", "Up next"; status "Round 2 of 2 • Ball 3/5",
  "Overtime 1 • Ball 1/3", "Final", "Final • OT2".

## World + physics (meters, seconds; deterministic)
Axes: x right, y up (floor y = 0), z forward toward the hoop. Shooter release point `(0, 1.9, 0)`.
- Fixed step `dt = 1/240`, max 4 s (960 steps). Semi-implicit Euler, gravity 9.81. No air drag.
- Ball radius 0.12.
- Rim: torus, centerline radius **0.24** (inner edge 0.23), tube 0.01, center `(hoopX, 3.05, 4.3)`.
  Restitution 0.6, Coulomb friction 0.22.
- Backboard: plane z = `boardZ` = 4.3 + 0.24 + 0.15 = **4.69**, x = hoopX ± 0.9, y 2.90...3.95 (1.8 x 1.05).
  Target square (visual): x ± 0.295, y 3.05...3.50. Restitution 0.74, friction 0.15.
- Floor: restitution 0.72, friction 0.25.
- Collisions: closest point on rim circle / board rectangle, push out, reflect the velocity RELATIVE to the moving
  hoop (hoop vx included), Coulomb friction on the tangential part.
- Make: ball center crosses y = 3.05 downward within 0.24 of the hoop axis (and never came UP through the ring).
  The `.make` event fires when the whole ball is through (center < 3.05 - 0.13); swish is decided then.
- Net (after a make, center within 0.42 + r below the rim): damps sideways velocity relative to the hoop by 0.94/step,
  pulls toward the axis, slows the drop (v.y *= 0.992/step). Mostly cosmetic.
- `simulate(..., full: true)` (stage): records `frames` at **120 Hz** (`frames[0]` = release, frame k = time k/120,
  each frame has `ball` (Vec3) and `hoopX`); runs until 0.6 s after the first floor bounce, ball out of the room
  (|x| > 7, z > 9, z < -4) or 4 s. `full: false` (apply/bot) stops once the outcome is final. Same steps, same outcome (tested).
- Events (`shot.events`, in order): `.rim` / `.board` / `.floor` (strength = impact speed m/s, only > 0.3/0.4,
  rim/board deduped within 30 steps = 0.125 s) and `.make` (strength 1 = swish, 0 = not). `event.frame` = index in `frames`.
  Ideal straight shot: make event at step 267 (1.11 s), first floor bounce ~step 381, total ~525 steps (2.2 s).

## Hoop motion (rounds >= 2)
`HoopsRules.hoopMotion(in: state)` -> `HoopsHoopMotion(amplitude, periodTicks, phase)`;
x(τ) = amplitude · DetMath.sin(phase + 2π τ / (periodTicks/60)), τ = seconds since the ball became ready.
Board, rim and net move together (x only). Seeded per (seed, round, ball) — NOT per seat, so both players face
identical hoops. Round 2: amplitude 0.55...0.65 m, period 165...195 ticks (2.75–3.25 s), random phase.
OT rounds: +0.04 m amplitude and -8 ticks period per OT round (amplitude capped at 0.75).
Each ball starts at its own phase -> the stage should EASE the hoop from the end-of-shot x to the next ball's
`x(atTick: 0)` while the next ball rolls in, then start the tick counter.
The motion repeats exactly every `periodTicks`, so the stage sends `t = ticksSinceReady % periodTicks`
(keeps t <= 1200 forever without a visual jump). Round 1: `.still` (t is irrelevant; send any 0...1200).

## Input -> Move (what the stage must send)
`Move { sx, sy, ms, t }`, all Ints:
- `sx`, `sy`: swipe displacement from touch-down to release in **1/1000 of the scene height** (SpriteKit coords:
  +y = up). sy must be 30...1100 (stage should ignore swipes with sy < ~40 — not a shot). |sx| <= 1500.
- `ms`: swipe duration in milliseconds, 40...1500 (clamp before sending).
- `t`: 60 Hz ticks since the ball became ready, modulo `periodTicks` (0...1200).
- validate also rejects > 20 screen heights/s (`sx²+sy² <= (20·ms)²`), wrong seat, game over.
Recommendation: start the swipe when the finger touches the ball; if the finger pauses (> ~120 ms without
moving) or moves down, restart the start point/time there — so `ms` is the flick itself, not the hold.

Mapping (HoopsPhysics) — NOTE stage 3 retuned slope/curve/dead zone (see "Stage 3 changes"); numbers below are stage 2:
- power `p = clamp( |(sx,sy)|/1000 / (ms/1000) / 2.4 , 0.3, 2.2 )` — flick speed relative to 2.4 screen heights/s.
  e.g. 0.36 sh in 150 ms, 0.48 sh in 200 ms = ideal.
- speed factor `f = clamp(1 + 0.1·d + 1.0·d³, 0.6, 1.4)`, d = p - 1 (flat near 1 = forgiving).
- lateral `L0 = clamp(sx/sy, ±1.5) · 1.5` m at the rim (lateralGain was 0.9 in stage 1; raised to 1.5 for the
  art camera so flicking roughly "at" a moved hoop works; golden test updated, rulesVersion still 1); soft dead zone `L = L0·|L0|/(|L0| + 0.04)`.
  Inverse for aim guides/bot: `HoopsPhysics.swipeRatio(forLateral:)`.
- launch: elevation fixed 58°, horizontal direction toward (L, 4.3), speed = idealSpeed(dist + 0.04) · f,
  where idealSpeed passes the rim-height plane at that distance. Ideal speed ≈ 7.52 m/s, flight to rim ≈ 1.1 s,
  apex ≈ 4.0 m high at z ≈ 2.1.
- Static-hoop make window (straight): p ≈ 0.875...1.125 (swish ≈ 0.945...1.05), plus lucky banks at p ≈ 1.2–1.33.
  Lateral make window at p = 1: |L| <~ 0.15 m (swish <~ 0.1), banks off the board beyond.
- Simulated humans (Irwin–Hall noise): σp 0.15/σL 0.05 -> 64% static; σp 0.2 -> 54%; σp 0.25/σL 0.08 -> 40%.
- With gain 1.5: a 0.6 m hoop offset is ~88 pt sideways over ~330 pt from ball to rim (ratio 0.27), the swipe
  ratio needed is ~0.4 -> players still lead/over-aim a bit (intended: timing matters). Straight-flick humans
  (harness, ratio sigma 0.06 ≈ 3.4°, power sigma 0.15): ~59% on the static hoop; sigma 0.04/0.12: ~72%.

## Bot
`botMove`: picks a release tick (static 20...80, moving 20...220), predicts the hoop x at arrival (iterating on
flight time), searches 15 noise-free flicks with the real simulator (prefers swish), then adds human noise:
power σ 0.14 (relative), aim σ 0.06 m (static) / 0.11 m (moving). Measured: ~63% static, ~42% moving.
Bot matches: seat wins even (4000 matches: 1984 / 1994 / 22 draws), ~20% go to OT. Contract test: 40 matches OK, longest URL ~800 chars.

## Stage (stage 2)
Camera (`HoopsCamera`, rendering only): pinhole at (0, 3.0, -3.2) looking +z, fitted so the release point is at
15% and the rim at 64% of `playArea` height (board <= 86% width). Two cosmetic warps, both identity at rim/board:
- ring warp: near the rim (Gaussian in z±0.36 m and y±0.45 m) points are shifted by K·(z - rimZ) so the ring reads
  as an ellipse of aspect `rimAspect` 0.25 (a rim-height camera sees it edge-on). Rim halves, net and ball all use
  `project`, so the ball goes through the ring exactly where the sim says.
- low-height squash: y below 2.45 m is smoothly compressed (factor 0.5) so the floor sits higher on screen (floor
  under the hoop at ~20% of the play area instead of ~13%). The ball uses `projectBall` (lifted by its bottom
  point) so a ball on the floor touches the drawn floor.
Scene: static background texture (arena gradient, roof lamps + cyan ribbon, raked crowd rows, light beams, LED ad
board "HOOPS / GAME ROOM", glossy plank floor, blue paint + lines, navy apron, overhead truss under the HUD).
The hoop HANGS from the truss (two struts, z=boardZ+0.12) — no floor stanchion (it cluttered the ball area).
Moving nodes are shifted per depth: struts s(poleZ)·x, board s(boardZ)·x, rim halves s(rimZ)·x; the net mesh
(12 strings × 4 levels diamond mesh, split front/back by z) is rebuilt every frame from 3D.
Layering (z): ballBehindBoard 5 < board 10 < ballBehindRim 11 < backRim 12 < backNet 13 < ballMid 20 < frontNet 28 <
frontRim 30 < ballFront 40. NOTE: the host sets `ignoresSiblingOrder = true` -> give siblings explicit zPositions.
Playback: `animate` re-runs `simulate(full: true)` with `hoopMotion(in: before)`; frames interpolated at display
rate, `dt * speed` (Skip works). Replays play at 1.2x and get a PRE-ROLL: hoop eases to x(t-lead) and glides to the
release tick (lead <= 1.2 s), and a ghost flick (glow dot + line along sx/sy) shows the friend's swipe. Bot/Lab
moves whose t doesn't match the idle hoop also get the pre-roll. Host `completion` fires early (make + 0.55 s or
first floor bounce + 0.4 s); the old ball keeps bouncing as a "spent" flight and fades. Then the next ball pops up
(0.4 s ease-out-back) while the hoop eases to the next ball's x(atTick: 0); ticks count only once ready.
Turn end: pips keep the finished turn + a "3 / 5" summary banner; fresh rack when input becomes enabled.
Juice: rim clank (haptic by strength, rim/net shake, sparks, one "CLANK!" per miss), board flash, make = net ripple
+ ring flash + confetti + small world shake + "SWISH!" (gold) / "BANK!" / "NICE!" + "+1"; "AIRBALL"; streak of
>= 2 makes -> flame trail, 3+ -> "ON FIRE!"; round banners ("ROUND 2 • the hoop moves!", "OVERTIME n");
haptics muted when speed > 2 (Skip). Pips: next (ring), made (green check), swish (gold glow + check), miss (red x).
Input: touch near the ball or anywhere in the bottom 36% of the play area; swipe restarts on a >120 ms pause or a
downward move; must still be moving at release (< 150 ms since last move); sy < 40 -> "not a shot" (label nudge).
Ball follows the finger (<= 0.55 × displacement, capped) with a trail; the flight blends that offset out in 0.16 s.
`t = Int(idleTicks) % periodTicks`. Move is validated locally before `submit`.
DEBUG flags (UserDefaults, Lab launch args): `-hoopsDemo aim` (frozen mid-swipe), `-hoopsDemo flick` (scripted
flick through the same begin/move/endSwipe path every ready ball; `-hoopsDemoSx/-hoopsDemoSy` in scene heights,
`-hoopsDemoMs`), `-hoopsSlow 0.3` (playback rate), `-hoopsFreeze 1.1` (freeze live shots at t seconds).
Verified: autoplay mid-turn, moving hoop + rail lights, fire trail, OT (3 pips), final panel, scripted flick
5/5 on the static hoop (`-hoopsDemo flick -hoopsDemoSx 0.004`), picker icon.

## Tuning helper
Outside the repo I used a swiftc harness: compile `Shared/Core/{GameRules,DetMath,SeededRandom}.swift` +
`HoopsPhysics.swift` + `HoopsRules.swift` + a `main.swift` printing power/lateral sweeps and bot rates
(`swiftc -O -o /tmp/tune ... && /tmp/tune`). Takes < 1 s. Golden values in the test were produced with -O on
macOS and match Debug on the simulator (bit-exact).

## Known issues / for the owner
- `NOTES.md` inside `Shared/` is copied into the app bundle root as a resource (synchronized folder). If several
  games each have a `NOTES.md`, the merged build will fail with "Multiple commands produce .../NOTES.md".
  Needs a core/project fix (membership exception for `*.md` under Shared) — not done here (ownership rules).
- In this agent sandbox `tools/test.sh` fails with "Failed to connect to ... testmanagerd.unix-domain.socket:
  Operation not permitted" (sandboxed script). The identical `xcodebuild ... test` command run directly passes
  (27 tests, hoops SELFTEST OK).

- `tools/test.sh` (run as a script file) fails in the agent sandbox: testmanagerd socket "Operation not permitted".
  The same xcodebuild command run inline (`bash -c 'xcodebuild ... test'`) passes: 28 tests, hoops SELFTEST OK.
- `README.md` is ALSO copied into the bundle (same multiple-producers risk as NOTES.md once several games have one).

## Next (ideas, not required)
- Sound is not implemented (only haptics) — rim clank / swish / crowd cheer would add a lot.
- Possibly a subtle aim guide while dragging (direction arrow) — currently a finger trail + ball follow only.
- Real-device playtest of the power window (only simulated fingers so far); tune `idealFlick` (2.4 sh/s) if players
  are consistently short/long.
- Apron behind the baseline is still a fairly plain band (hint label sits there); a painted logo could fill it.

## 2026-12-12 device feedback: flicks didn't register well (rulesVersion 2)
- Input now uses the core `FlickTracker` (Shared/UI/FlickTracker.swift): power = RELEASE speed over the last 80 ms,
  direction = whole stroke, fires on lift / after 17% of the screen height of upward travel / when Messages cancels
  the touch mid-flick. Start zone: anywhere in the lower 62% of the court. Move = (direction * releaseSpeed * 80 ms, ms 80).
- Power curve flattened: idealFlick 3.0 h/s, u = (p-1)/(p+1), factor 1 + 0.03u (u>=0) / 1 + 0.045u (u<0), minus
  0.9*(-0.5-u) below u=-0.5. Straight flicks from ~1.6 to ~9 screen heights/s score; skill = direction (±6°) + timing.
- Bot aim noise 0.17 (still) / 0.2 (moving) -> ~55% / ~47%. Golden test refreshed.

## 2026-12-13 "Dusk & calm" restyle (ART ONLY — rules, physics, input, Move, rulesVersion untouched)
Before/after: `re/shots/hoops_dusk.jpg` (2 before, 4 after). Tests: 74 passed, hoops SELFTEST OK.
- Scene (`HoopsArt.background`, static texture): FlatArt sky to the horizon + horizon/glow radial glows + stars;
  far skyline (0x3F3A6C, misted base); park tree line (`HoopsArt.trees`, 0x22344A); dark ground; two court lights
  (poles behind the fence at x ±2.35, z 12.5, warm lamp heads at 5.6 m + soft glow); chain-link fence at
  `fenceZ` 10 (height 3.3: thin diamond mesh white @10%, slim posts every 2.6 m, top rail); flat teal court
  (`courtFar` 0x355A63 -> `courtNear` 0x1D3A41), key `keyColor` 0x2E5F63, white @72% lines, warm light pools,
  far-court haze, ink vignette. Scenery sizes scale with `u = fenceBase - horizon` (works for any play area).
- Hoop: flat glass board (white frame `boardWhite`, panel 0xE6E2F2 @28%, thin white target square), slim pole
  (`poleZ` = baseline + 0.45, `poleColor` 0x3A3B60, right third one shade darker) replaces the overhead truss.
  Moving rounds show a floor track at the pole base (`rail` node: ink slot + mint line + mint end dots).
  Rim: flat `rimBack` 0xB9542A / `rimFront` 0xF27A3A, split rendering kept. Net: thin white lines (back 42%, front 90%).
- Ball: `FlatArt.flatBall` (0xEE7C3C, one soft shade) + thin seam lines (24 spin frames). Soft ink floor shadow.
- UI: tray = glass pill (ink @55% + hairline) with 26 pt flat ball dots (next = ring, make = mint check, swish =
  gold check, miss = dim ring + rose x). Popups are SF Pro textures (`HoopsArt.text`): "Swish" gold, "Nice" /
  "Bank shot" white, "+1" mint (right of the net), "Clank" (left of the rim), "Air ball", "On fire", "Perfect".
  Bursts = `Motion.burst` (mint/white, gold/glow/white for swish), thin ring flash, tiny shakes (1-1.2 pt).
  Banners = glass card (ink @60%, radius 20) with SF Pro title + subtitle and a seat-color dot.
  Hint "FLICK UP TO SHOOT" = 12 pt tracked SF Pro @72%, kept above the floor track.
- Icon: dusk tile + horizon glow, white glass board, orange rim, thin net, flat ball.
- New DEBUG flag: `-hoopsDemo banner|round` holds the turn-summary / round glass card (screenshots).
- Core issues found (not fixed, outside ownership): `FlatArt.trees` calls `ctx.fill(rect)` (clears the current
  path) before `fillPath()`, so only trunks render — Hoops uses its own `HoopsArt.trees`. `GameArt.icon` still adds
  a white top gloss to every icon (DESIGN.md says no gloss).

## Sound (feature/sound)
- No music (aiming). Throw whoosh, rim = ringing clank (bonk + low clink, by impact), backboard = hollow thud, floor =
  soft bounce (strong bounces only), make = net swish + chime (a clean Swish rings higher), air ball = soft "buh",
  3+ streak = glitter. Same sounds in the friend's replay (silent when skipped).
