# 8 Ball — working notes

Game id `eight-ball`, rulesVersion 1. Stage 1 (rules, physics, bot, tests) DONE. Stage 2 (real stage: art, input,
animation, icon) DONE. Stage 3 (polish + verification) DONE — see "Stage 3" at the bottom. `README.md` = the
player/maintainer-facing summary (rules as implemented, controls, constants, anti-cheat).

## Files
| File | What |
|---|---|
| `EightBallPhysics.swift` | `EightBallTable` (geometry), `EightBallPhysics.simulate` (THE simulation), `aimPreview` (ghost-ball cast), events/outcome types |
| `EightBallRules.swift` | `EightBallRules` (State/Move/validate/apply/scoreboard/fingerprint), `resolve` (physics + rules), placement checks, apply cache |
| `EightBallBot.swift` | bot: ghost-ball shot finder, pace model, ball-in-hand placement, safeties/kicks |
| `EightBallGame.swift` | plugin descriptor + final icon, `EightBallArt.drawBall` (flat ball art: trays, icon), `drawEightHero` |
| `EightBallStage.swift` | THE stage: layout, controls, aim guide, playback of `frames`, popups/fx, DEBUG demo flags |
| `EightBallStageArt.swift` | code-drawn textures (Dusk look): room, table (walnut/felt/cushions/pockets/diamonds), cue, glass power bar, wheel, pills, trays |
| `EightBallBallNode.swift` | one ball = sprite + SKShader (flat ball, one soft shade; stripe/number/cue dots ROLL with a quaternion) + shadow |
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

## Stage (stage 2) — how it works
- Layout (`layoutStage`): inside `playArea`: tray row on top (24 pt), hint row at the bottom (30 pt), a 46 pt control
  column on the LEFT (power bar on top, FINE wheel below), the table to its right; the group is centered.
  `scale` = points per meter (~233 on a 402x874 phone, balls ~13 pt). Visual rail = `EightBallStageArt.rail` 0.1 m
  (cushion rubber 0.037 m = where the jaws end, wood beyond). Pocket holes as drawn: `EightBallStageArt.holes`.
- `world` node sits at the table middle; all table art/balls/cue/fx are world-local (`scenePoint`/`tablePoint`).
  It shakes on the break / hard shots. The host uses `ignoresSiblingOrder`, so every node has an explicit zPosition.
- Balls: `EightBallBallNode` — the fragment shader computes a sphere normal per pixel, rotates it into ball space
  (attributes a_c0..a_c2 = rotation matrix columns), paints stripe caps (|b.y| > 0.55), number discs at ±z (sampling the
  number texture), red dots on the cue ball, then lighting (diffuse + specular + rim). `roll(by:)` = axis z x d, angle |d|/R.
  NOTE: SKShader turns `gl_FragColor = ...` into a `return`, so no early returns in the shader.
- Input -> Move (`currentMove`): dx/dy = Fixed.q(cos/sin(aimAngle), 10000); p = round(pull^1.6 * 1000) clamped 1...1000;
  bx/by only if the player dragged the cue ball (checked with the QUANTIZED spot via `R.canPlaceCue`); k = called pocket.
  `shoot` pre-validates with `R.validate` and pops the reason instead of silently failing.
  Aim: drag on the table = dial around the cue ball x0.5; quick tap = point at the tap; wheel = 0.0012 rad/pt.
  Power: drag the bar down (travel = bar height - 30), release; < 3 % cancels. Selection haptic ticks every 5 %.
  Ball in hand: touch within max(30 pt, 2 ball diameters) of the cue ball and drag; red ring = illegal, snaps back on release.
  Kitchen tint when bih == 2. On the 8: tap a pocket (white pulsing rings); the bar shows CALL and refuses until called.
- Guide: `R.aimPreview` with the quantized direction; ghost ring, red ring + X when the first ball would be a foul;
  SHORT deflection lines (object 0.16 m, cue 0.09 m). Drawn under the balls.
- Animation: `animate` re-runs `R.simulate(recordFrames:)`, then: windup (replays and live moves not made by the
  controls, e.g. Lab autoplay: cue ball slides to the placement, cue fades in with the guide, pulls back to the move's
  power, strikes) or a direct strike (live shot: the cue is already pulled back). `update` plays frames at real time *
  `speed` (replays x1.15) and fires events: pocket = drop into the hole + burst + ball badge + haptic; hard ball hits =
  flash + light haptic; rails = soft haptic. `finish` pops re-spotted balls back in, updates trays, shows the recap pills
  (FOUL · x / note / "Nice shot!" / "Double!" / "<name>: ball in hand"), confetti on a win, then calls completion.
- Trays: seat 0 top-left, seat 1 top-right; 7 group balls (sockets once potted) + the 8 (glows when on the 8); "OPEN TABLE".
- Lab caveat: pass & play shares ONE MatchStore, so the receiver has already "seen" the moves and the host skips the
  replay. Use `-eight-ballDemo replay` to watch the replay path.

## DEBUG demo flags (Stage, `#if DEBUG`, read from UserDefaults key `eight-ballDemo`)
- `-eight-ballDemo aim` — freeze mid-aim with the power bar pulled to 60 % (input affordance screenshot)
- `-eight-ballDemo shoot` — scripted table drag + power drag + release through the SAME touch handlers -> real submit
- `-eight-ballDemo place` — ball in hand: drag the cue ball past the head string (illegal red ring), freeze
- `-eight-ballDemo eight` — visual-only "on the 8" state: pocket rings, scripted tap calls pocket 5 (gold ring + 8 badge)
- `-eight-ballDemo replay` — a bot break through the replay animation path (windup, guide, REPLAY tag)
Combine with `-auto YES -autoTurns N` to get a mid-game local turn.

## Stage 3 (polish + verification) — what was done
- Rules re-reviewed against the spec (break, open table, group claim, continue, 4 fouls, 8 endings, re-spot, cap).
  No rule bugs found; added tests: 8 on the break + scratch (re-spot AND foul -> opponent BIH), first-contact
  fouls (8 first on an open table, wrong ball when on the 8, opponent group), legal no-pot = no foul, spin moves.
  20 EightBall tests + contract SELFTEST (40 matches, wins [19, 21], 0 draws, longest URL 1032) pass.
- SPIN control (bottom of the left column): drag the cue-ball face, dot up = follow, down = draw, steps of 10 -> `Move.s`.
  Resets each turn; replays show the mover's spin. Verified through the touch path (`-eight-ballDemo shoot` logs
  `s: Optional(-70)`). No rules change (s existed since stage 1).
- Shooter's tray glows in the seat color. Deflection lines stop at the cushions (they used to poke over the rail).
- Texture cache keys now include sizes (cue, power track/fill/knob, wheel, rib, tray back/socket/balls, room):
  before, a relayout (e.g. iMessage compact -> expanded) reused stale textures and the tray ball key was shared
  by 15/18/20 pt icons. Knob textures are cached per layout; the call marker is rebuilt only when it changes.
- Small layouts: `-eight-ballLayout se|imsg` (DEBUG) lays out in 375x547 / 375x491. Both fit: scale ~176 / ~156 pt/m,
  balls ~10 / ~9 pt, power bar ~230 / ~190 pt. Hint row grew to 34 pt so the pill never touches the rail.
- `tools/test.sh` in this sandbox still reports TEST FAILED without running anything (the script can't reach the
  test runner); the identical xcodebuild pipeline run inline passes (TEST SUCCEEDED, 28 tests).

## Still open / ideas
- Sounds (clack volume = event speed, pocket rattle, cushion thud) if the pack adds audio.
- Animate a potted ball flying into its tray slot.
- A short spin-aware cue path after contact (keep it short).
- Project: every game folder's `NOTES.md` / `README.md` is copied into the bundles as a resource -> "Multiple commands
  produce .../README.md" once two games have one. Needs a membership exception for `*.md` (core change).

## Stage 3 ideas (polish) — original list
- (DONE) Spin control.
- Sounds (clack volume = event speed, pocket rattle, cushion thud) if the pack adds audio.
- (DONE) SE + iMessage layout check.
- Maybe a short "cue ball path after contact" preview with spin; keep guides short.
- Tray: highlight the shooter's tray; animate a potted ball flying into its tray slot.
- If ANY physics constant or rule changes: bump `rulesVersion` and refresh `testGoldenBreak`.

## Stage 4 — "Dusk & calm" restyle (wave2/pool) — art + control styling only
No rules / physics / Move / rulesVersion / test changes. DONE:
- Room: deep dusk gradient (skyMid-ish -> skyTop) + one warm lamp glow (`Theme.Dusk.glow` @ 9 %) + a soft low contact
  shadow under the table. Texture at 1x (gradients only).
- Table: flat dark walnut rails (`wood` 0x2A1E1B, lamp-lit `woodLight` 0x3A2A24), one 6 % hairline, small flat warm
  diamonds (glow @ 55 %). Felt teal (`feltLight` 0x2B8270 / `feltColor` 0x226C5D / `feltDark` 0x174B42) with an
  ELLIPTICAL lamp vignette (radial gradient scaled 1 x 1.75) + a faint warm center; no speckle/weave. Cushions one
  flat tone 0x1A5A4D + nose hairline. Pockets = plain dark circles 0x0B0A12. Head string 8 % dashed.
- Balls: shader lighting replaced by ONE soft shade: `col * (0.76 + 0.24 * smoothstep(-0.25, 0.55, dot(n, L)))`,
  no specular / rim / bounce. Ivory 0xF4EFE4, SF Pro bold numbers, slate cue-ball dots (show the roll). Muted
  canonical ball colors in `EightBallArt.colors`. Shadow lighter + tighter. Tray/badge balls (`drawBall`) are flat
  with a crescent shade.
- Cue: slim (max(5, 0.026 m * scale)), flat bands (walnut butt, warm ring, maple shaft, ivory ferrule, slate tip),
  lower half 14 % darker; shadow alpha 0.2.
- Guide: width max(1, ballD * 0.08); aim line white 50 %, ghost outline 85 % (6 % fill), object line 80 %, cue line
  `Dusk.sky` 75 %, foul = `Dusk.rose` ring + X. Lengths unchanged (0.16 / 0.09 m).
- Controls: glass capsules (ink @ 58 % + white 12 % hairline). Power fill glow -> coral -> rose; white pill knob
  (26 pt) with grabber + chevron; drag number in `Theme.digits`. FINE wheel = glass + hairline ribs + warm center
  notches. SPIN = flat ivory face on a glass disc, coral dot. Labels = `Theme.label` (tracked uppercase SF Pro 9 pt),
  "CALL" in gold. Trays = glass, shooter = 1.3 px seat-color ring + soft glow.
- Power travel capped at `maxPowerTravel` = 250 pt (bar = 276 pt) so full power is never a huge pull-down (iMessage
  swipe-to-collapse); spare column height is split evenly around the FINE wheel. `touchesCancelled` resets power AND
  snaps an illegal ball-in-hand drag back to the last legal spot; the aim is never touched.
- Popups: small glass pills with a status dot (`Art.pill(text, fontSize:, dot:, strong:)`), spring in (fade +
  0.94->1 + 10 pt rise), drift up + fade out. Texts: "Foul · Scratch", "Ball in hand · <name>", "Solids", "Stripes",
  "Nice shot" / "Clean pot" / "Smooth" / "Lovely", "Double", "Triple", "8 ball sunk!" (gold, 18 pt).
- FX: pocket = thin ring + `Motion.burst` (8/14 dots, 2.2 pt); hit flash alpha <= 0.4; break nudge 2 pt (no shake on
  normal shots); win = warm glow + two palette bursts (no confetti). Idle pulses ease in/out (0.7-0.9 s).
- Icon: dusk tile + warm glow, teal felt ground plane, flat 8 ball + cue ball resting on it with contact shadows,
  no cue (it only read as a stub at 60 pt). (The core adds a light top gloss to every icon — not ours to change.)
- New DEBUG flag `-eight-ballDemo popups [-eight-ballPopup 0|1|2]` (recap pills + win moment).
- Verified: aim / shoot (touch path submits `Move(dx: -792, dy: 9969, p: 771, s: -70)`) / place / eight / popups /
  `-eight-ballLayout imsg` / autoplay; tests pass. Shots: re/shots/eightball_dusk.jpg (before: eb_before_*.jpg).
- Next ideas: potted ball flying into its tray slot; sounds.

## Wave 5 — iMessage collapse fix (no control changes)
- Dragging the power bar DOWN collapsed the expanded card (Messages' iOS 17 resize pan). Fixed in the shared host:
  `GameSKView.gestureRecognizerShouldBegin` refuses Messages' pan for touches that start below the top strip while it's
  our turn (`GameStage.allowsMessagesResize(at:)` default). Power / FINE / spin / table / ball-in-hand drags keep their
  touch; swiping from the top strip, the HUD or the Messages grabber still minimizes. `touchesCancelled` safety stays.
- Needs a device check (Lab has no Messages): look for `GAMEROOM-TOUCH ... BLOCK` in the console while pulling power.
  Fallback if it ever doesn't hold: power slides UP + FINE nudge buttons (plan in the wave-5 controls report).

## Sound (feature/sound)
- No music (aiming). Cue knock (firmer with power), ball-on-ball clack by speed (throttled to 30 ms so a break
  never clatters), cushion thud, pocket thunk + blip for one of my group, scratch = soft "buh", called pocket = blip.
  The prepared aim-tick generator now checks `Haptics.isEnabled` (`aimTick()`).
