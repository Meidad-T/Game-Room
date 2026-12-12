# 8 Ball — working notes

Game id `eight-ball`, rulesVersion 1. Stage 1 of 3 (rules, physics, bot, tests) is DONE.
Next: stage 2 = real art + touch controls (replace the placeholder `EightBallStage`), stage 3 = polish.

## Files
| File | What |
|---|---|
| `EightBallPhysics.swift` | `EightBallTable` (geometry), `EightBallPhysics.simulate` (THE simulation), `aimPreview` (ghost-ball cast), events/outcome types |
| `EightBallRules.swift` | `EightBallRules` (State/Move/validate/apply/scoreboard/fingerprint), `resolve` (physics + rules), placement checks, apply cache |
| `EightBallBot.swift` | bot: ghost-ball shot finder, pace model, ball-in-hand placement, safeties/kicks |
| `EightBallGame.swift` | plugin descriptor + icon, `EightBallArt.drawBall` (shared ball drawing) |
| `EightBallStage.swift` | PLACEHOLDER stage: flat table, balls, plays `frames`, tap-to-shoot |
| `Tests/EightBallTests.swift` | 17 tests incl. a FROZEN golden break (`testGoldenBreak`) |

## Units & coordinates (rules side)
- Meters / seconds. Origin = bottom-left corner of the playing surface at the cushion NOSE lines.
  x across 0...1.27 (`width`), y along 0...2.54 (`length`). Portrait: the break is from the bottom.
- Ball radius 0.028575. Balls: 0 cue, 1-7 solids, 8, 9-15 stripes. Groups: 0 open, 1 solids, 2 stripes.
- Head string y = 0.635 (break placement must be y <= that). Head spot (0.635, 0.635), foot spot (0.635, 1.905).
- Pockets (index = call number `k`): 0 bottom-left (0,0), 1 bottom-right (W,0), 2 left-middle, 3 right-middle,
  4 top-left (0,L), 5 top-right (W,L). Capture circles: `EightBallTable.pockets[k]` + `pocketRadius[k]`
  (corners r=0.062 centered on the corner; sides r=0.052 centered 0.028 behind the rail nose).
  `pocketAim[k]` = good aim point, `pocketAxis[k]` = unit vector into the pocket.
- Cushions = `EightBallTable.segments` (6 rail noses + 12 jaws). Corner cushions stop 0.085 from the corner,
  side mouth half-width 0.068. A ball collides when its CENTER comes within R of a segment.
- `EightBallTable.diamonds`: diamond spots on the nose lines (draw them out on the wood).

## Physics (`EightBallPhysics`, all constants there)
- Fixed step dt = 1/480 s, max 16 s per shot. Scalar Double math only, fixed ball order, fixed pair order.
- Cue speed = p/1000 * 6.0 m/s; the BREAK (state.isBreak) is struck x1.5 (`breakBoost`). Clamp 9.5 m/s
  (9.5 * dt = 19.8 mm < R: no tunneling).
- Each ball has velocity v and roll velocity w (spin as "velocity it would roll at"). Sliding (v != w):
  friction 2.0 m/s^2 pulls v toward w, w toward v at 5/2 the rate -> rolls at (5v + 2w)/7.
  Rolling resistance: decel = 0.3 + 0.18 * speed (m/s^2). Stop below 0.004 m/s.
- Ball-ball: equal mass, frictionless, restitution 0.95, w unchanged (=> natural follow / draw),
  time-of-impact back-off so the contact normal is exact (ghost-ball aiming is exact), up to 4 Gauss-Seidel passes/step.
- Cushions: restitution 0.8 on the normal part, tangent x0.94, w mirrored the same way.
- Pocketed the moment the center enters a capture circle. Safety nets: a ball outside the rails or resting
  behind a nose line drops into the nearest pocket.
- Spin input `s` -100...100 -> `spinFactor`: initial w = v * (1 + 0.6 s/100) for s>0 (follow, max 1.6),
  (1 + 2.2 s/100) for s<0 (draw, min -1.2). nil/0 = natural roll (w = v).
- Typical durations: median bot shot 2.4 s, p90 4 s, break ~3-4 s.
- `-O` and `-Onone` builds give bit-identical results (checked with a macOS harness).

## Move = raw input (validate bounds everything)
```
Move { dx, dy: aim unit vector * 10000 (len must be 9990...10010)   // table coords, +y = toward the rack
       p: 1...1000 power                                            // linear in cue speed
       bx, by: cue placement in 1/10 mm (only when state.bih != 0; both or neither)
       k: called pocket 0...5 — REQUIRED iff R.isOnEight(seat, state), forbidden otherwise
       s: spin -100...100 (optional; nil = natural roll) }
```
- Ball in hand: `state.bih` 0 none / 1 anywhere / 2 behind head string (break only). The cue ball is ALWAYS on the
  table in the state (after a scratch it's re-spotted near the head spot), so placement is optional: no bx/by = shoot
  from where it is. Legal spot check for the drag tint: `R.canPlaceCue(at:in:)` / `R.placementProblem(_:kitchen:in:)`
  (inside the cushions, not within pocketRadius+R of a pocket, >= 2R+0.2mm from every ball).
- JSON omits nil fields (a normal shot is `{"dx":..,"dy":..,"p":..}`). Full bot matches: longest URL ~1 KB.

## Suggested input -> move mapping (for the stage agent)
- Aim: keep an angle `theta` (Double). Drag anywhere on the felt: rotate theta by the drag component perpendicular to
  the cue->finger line divided by finger distance (feels like turning a dial around the cue ball), scaled down
  (x0.35) for precision; a fine-tune strip adds `dx_points * 0.0008 rad`. dir = (cos theta, sin theta) (rendering
  side may use Foundation trig; only the quantized dx/dy matter). `dx = Fixed.q(dir.x, 10_000)`.
- Power bar: pull distance u in 0...1 -> `p = max(1, Int((u^1.6) * 1000))` (fine control at low power). Release with
  u < 0.02 cancels.
- Ball in hand: drag the cue ball; tint with `R.canPlaceCue`; send bx/by = `Fixed.q(x, 10_000)` only if it moved.
- Calling the 8: when `R.isOnEight(state.turn, state)`, tap a pocket -> k; disable shooting until called.
- Aim guide: `R.aimPreview(state, aim: dir, cueAt: placement)` -> ghost ball, first ball, objectDir, cueDir.
  Draw deflection lines SHORT (e.g. 0.12-0.2 m) — long guides are what cheaters patch in.

## Animating (stage)
- `R.simulate(move, in: before, recordFrames: true)` = the exact simulation `apply` ran (test enforces this).
  `frames[f][ball]` positions every `EightBallPhysics.frameDt` (1/60 s), frames[0] = start (placement applied),
  last frame = final. `events` (t in s): `.ball(a,b,speed)`, `.cushion(a, segment, speed)`, `.pocket(a, pocket)`.
  Pocketed balls keep their capture point in later frames; hide/drop them at the pocket event.
- Play in `update(_:)` with dt * `speed` (Skip). Rolling illusion: rotate the number/stripe by displacement / R.
- `after.last` (EightBallRecap): potted, foul ("Scratch", "No ball hit", "Wrong ball first", "Hit the 8 first",
  "No rail after contact"), note ("Solids!", "Stripes!", "8 re-spotted", "8 ball sunk!", "8 ball sunk early",
  "Foul on the 8", "8 in the wrong pocket", "Shot limit reached"), continued.

## Rules implemented
Open table after the break; first legal pot (not on the break) assigns groups (first ball potted in time). Continue
while legally potting own group (any non-8 on an open table; any ball on the break). Fouls -> opponent ball in hand
anywhere: scratch, no ball hit, wrong first contact (open: anything but the 8; on the 8: only the 8), no cushion after
contact with nothing potted. 8: win only if on the 8, no foul, into the called pocket; otherwise loss. 8 on the break:
re-spotted at the foot spot (nearest free spot toward the foot rail, then the other way), breaker continues (unless foul).
Shot cap 150 -> draw. Scoreboard: "Solids"/"Stripes"/"Open" + "N left"/"On the 8"; status "Break" / "Ball in hand" /
"Call your pocket" / "Open table" / "Shot N"; when over: the final note.

## Bot (`EightBallBot`)
For each target x pocket: ghost ball, cut angle (cos >= 0.25), pocket acceptance angle (corner >= 0.5, side >= 0.62
along the pocket axis), clear cue and object paths, no rail scrape. Score = cut^2 * ease / distances; picks the best
(20%: second best). Pace from a coarse 1D version of the friction model (object ball arrives at 0.45 m/s).
Aim noise uniform +-0.0045 rad * (1 + 0.6 * cue distance). Stun/draw (s = -35/-15) on near-straight shots.
Ball in hand: tries spots behind the ghost ball (angles +-0.18/0.35 rad, 0.22-0.55 m). No shot: full-ball safety with
enough pace to reach a rail, else a one-rail kick. Break: random kitchen spot, aim at the apex, p 900-1000, s = -40.
40-match stats: wins ~[19, 21], avg 31 shots, ~2 fouls/match, ~0.6 balls potted per break.

## Performance
Tests run in Debug (-Onone). The hot loop uses unsafe buffers (transparent at -Onone). `apply` memoizes results
(`EightBallApplyCache`, exact-key, 600 entries) because the core replays the whole match on every message.
Contract test (40 matches): ~14 s together with four-in-a-row.

## Verification
- `tools/test.sh` — in this sandbox it failed with "Failed to establish communication with the test runner
  (Operation not permitted)" (testmanagerd socket blocked for scripts); running the same `xcodebuild ... test` command
  directly passes: 24 tests, SELFTEST eight-ball OK (40 matches, longest URL 1032).
- Lab: `tools/run_lab.sh -game eight-ball -auto YES -delay 0.5` plays full bot matches (screens re/shots/eight-ball_*.jpg).

## Known project issue (not fixable from a game folder)
`NOTES.md` inside `Shared/` is copied into the app + extension bundles as a resource (synchronized folder). Two game
folders with a `NOTES.md` will collide ("Multiple commands produce .../NOTES.md") — needs a membership exception for
`*.md` in project.pbxproj (core change), or per-game file names.

## Ideas / next
- Stage 2: wooden rails, felt texture, leather pockets, sphere-shaded rolling balls, cue stick + power bar, aim drag,
  fine-tune strip, ball-in-hand drag with tint, pocket call markers, group trays, popups for fouls/notes, haptics on events.
- Optional later: a spin control (field `s` already exists — no rules bump needed to use it).
- If ANY physics constant or rule changes: bump `rulesVersion` and refresh `testGoldenBreak`.
