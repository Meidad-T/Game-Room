# Hoops — working notes

Status: **stage 1 of 3 done** (rules, physics, bot, tests, placeholder stage, first icon).
Next: stage 2 = real art + touch feel in `HoopsStage.swift` (arena, glossy floor, backboard, split rim, net
ripple, ball with seams/rotation/shadow, popups, particles). Stage 3 = polish/QA.

## Files
- `HoopsRules.swift` — State, Move, validate/apply/phase/scoreboard/fingerprint, hoop motion from seed, bot.
- `HoopsPhysics.swift` — constants, swipe -> launch mapping, `simulate(...)` (used by `apply` AND the stage),
  `HoopsHoopMotion`, `HoopsShot` / `HoopsFrame` / `HoopsEvent`.
- `HoopsGame.swift` — descriptor (id "hoops", rulesVersion 1, accent 0xFF7A1A, sortKey 10), icon,
  `HoopsGame.drawBall(ctx:center:radius:rotation:)` (shared CoreGraphics basketball).
- `HoopsStage.swift` — PLACEHOLDER (SKShapeNodes). Correct projection/layering/playback/input; replace the art.
- `Tests/HoopsTests.swift` — 19 tests (rules edge cases, validation, golden shot, mirror symmetry, physics sanity, bot).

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

Mapping (HoopsPhysics):
- power `p = clamp( |(sx,sy)|/1000 / (ms/1000) / 2.4 , 0.3, 2.2 )` — flick speed relative to 2.4 screen heights/s.
  e.g. 0.36 sh in 150 ms, 0.48 sh in 200 ms = ideal.
- speed factor `f = clamp(1 + 0.1·d + 1.0·d³, 0.6, 1.4)`, d = p - 1 (flat near 1 = forgiving).
- lateral `L0 = clamp(sx/sy, ±1.5) · 0.9` m at the rim; soft dead zone `L = L0·|L0|/(|L0| + 0.04)`.
  Inverse for aim guides/bot: `HoopsPhysics.swipeRatio(forLateral:)`.
- launch: elevation fixed 58°, horizontal direction toward (L, 4.3), speed = idealSpeed(dist + 0.04) · f,
  where idealSpeed passes the rim-height plane at that distance. Ideal speed ≈ 7.52 m/s, flight to rim ≈ 1.1 s,
  apex ≈ 4.0 m high at z ≈ 2.1.
- Static-hoop make window (straight): p ≈ 0.875...1.125 (swish ≈ 0.945...1.05), plus lucky banks at p ≈ 1.2–1.33.
  Lateral make window at p = 1: |L| <~ 0.15 m (swish <~ 0.1), banks off the board beyond.
- Simulated humans (Irwin–Hall noise): σp 0.15/σL 0.05 -> 64% static; σp 0.2 -> 54%; σp 0.25/σL 0.08 -> 40%.
- Stage camera note: lateralGain 0.9 assumes swiping "at" the hoop roughly works; if the art camera makes the
  hoop's on-screen offset feel different, tune `lateralGain` (and update the golden test; rulesVersion is still 1,
  game unreleased).

## Bot
`botMove`: picks a release tick (static 20...80, moving 20...220), predicts the hoop x at arrival (iterating on
flight time), searches 15 noise-free flicks with the real simulator (prefers swish), then adds human noise:
power σ 0.14 (relative), aim σ 0.06 m (static) / 0.11 m (moving). Measured: ~63% static, ~42% moving.
Bot matches: seat wins even (4000 matches: 1984 / 1994 / 22 draws), ~20% go to OT. Contract test: 40 matches OK, longest URL ~800 chars.

## Placeholder stage (to be replaced)
Camera: pinhole at (0, 2.4, -3.5) looking +z; focal fit so release is at 16% and rim at 60% of playArea.
Layering: ball over front rim when z < rimZ - rimRadius - 0.04; behind board when z > boardZ; else between rim halves.
`animate` re-runs `simulate(full: true)` with `hoopMotion(in: before)` and plays frames by `dt * speed`; events
drive haptics/popups. Idle: hoop moves with `idleTicks` (60 Hz, reset in `show`). Touch: start on the ball, end ->
Move (scene-height normalized), validated locally before `submit`.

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

## Ideas for the art stage
- Throttle "CLANK" popups (one per shot is plenty); use `.rim` strength for haptic intensity.
- Ball spin: compute in the stage from launch velocity (backspin ~ -v.z / r), it is not simulated.
- Replays: optionally animate the hoop gliding for min(t/60, 1.5) s before the release so the friend sees the timing.
