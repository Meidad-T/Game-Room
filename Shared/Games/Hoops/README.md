# Hoops

Basketball shootout for two players. id `hoops`, category `.sports`, accent `0xFF7A1A`, sortKey 10, rulesVersion 1.

## Rules (as implemented in `HoopsRules`)

- A turn = 5 balls (3 in overtime). One made basket = 1 point. A swish (the ball never touches rim or board
  before it is completely through) shows "SWISH!" but scores the same 1 point.
- Order: seat 0 round 1, seat 1 round 1, seat 0 round 2, seat 1 round 2.
- Round 1: the hoop does not move. Round 2: the hoop (board, rim and net together) slides side to side.
- After round 2, the higher total wins. On a tie, both seats shoot a sudden-death overtime round of 3 balls on the moving
  hoop (OT rounds are a little wider and faster). The first OT round that ends with different totals decides the match. After
  3 OT rounds still tied = draw. A match has at most 38 shots.
- HUD: score = points. Detail is "R1", "R2 • 2/3", "OT1 • 1/3" or "Up next". Status is "Round 2 of 2 • Ball 3/5",
  "Overtime 1 • Ball 2/3", "Final" or "Final • OT2".

## Controls

Flick the ball upward. You can start the touch on the ball or anywhere in the lower 36% of the court.
- **Speed** of the flick sets the power. The ideal is about 2.4 screen heights per second, for example a third of the screen
  in 150 ms. Too slow falls short and too fast clangs off the back rim or the board. The power curve is flat near the ideal
  (forgiving) and steep far from it.
- **Direction** aims sideways. A small sideways drift of a "straight" flick is mostly ignored (soft dead zone).
- **Timing** matters on the moving hoop. The shot is taken the moment you lift your finger, and the hoop keeps moving while
  the ball is in the air, so lead it, or aim at it while it pauses at either end.
- Pausing mid-drag or dragging down restarts the flick from there. A release with no motion, or a flick that is too short,
  is not a shot (the hint label nudges you).

## Physics (deterministic, `HoopsPhysics`)

Meters and seconds. x is right, y is up (floor y = 0), z points toward the hoop. The ball is released from (0, 1.9, 0).
Fixed step 1/240 s, max 4 s per shot, semi-implicit Euler, gravity 9.81, no air drag.

| Constant | Value |
|---|---|
| Ball radius | 0.12 |
| Rim | torus, centerline radius 0.24 (inner edge 0.23), tube 0.01, center (hoopX, 3.05, 4.3), restitution 0.6, friction 0.22 |
| Backboard | plane z = 4.69, 1.8 x 1.05 (y 2.90...3.95), restitution 0.74, friction 0.15. Target square is visual only |
| Floor | restitution 0.72, friction 0.25 |
| Make | ball center crosses y = 3.05 going down, inside the ring, and the ball never came up through it |
| Net | after a make it damps and centers the ball (cosmetic, but part of the deterministic sim) |
| Launch | elevation 58°, speed = idealSpeed(distance to rim + 0.04) x f(power) |
| Power | p = clamp(flick speed / 2.4 sh/s, 0.3, 2.2). f = clamp(1 + 0.05·d + 0.7·d³, 0.6, 1.4), where d = p − 1 |
| Aim | L0 = clamp(sx/sy, ±1.5) x 1.5 m at the rim. Soft dead zone L = L0·abs(L0)/(abs(L0) + 0.08) |
| Moving hoop | x(τ) = A·sin(φ + 2πτ/T). Round 2: A 0.55...0.65 m, T 165...195 ticks (≈3 s). Each OT round adds +0.04 m and −8 ticks |

Static make window for a straight flick: power ≈ 0.80...1.18 (swish ≈ 0.88...1.08). Sideways, a swipe ratio sx/sy within ±0.10
(≈ 6°) swishes, and up to ±0.16 can still roll in.
Simulated fingers on the static hoop (`testStraightFlicksAreForgivingButSkillful`): a steady player (speed σ 15%, direction σ 4°)
makes ≈ 72%, a casual one (20%, 5°) ≈ 55%, a sloppy one (30%, 7°) ≈ 35%.

## Bot

`botMove` picks a release tick, predicts where the hoop will be when the ball arrives, and searches 15 noise-free flicks with
the real simulator (it prefers swishes). It then adds human error: power σ 20%, aim σ 0.08 m (static) / 0.13 m (moving).
Measured accuracy is about 60–70% on the static hoop and 39–42% on the moving hoop. Both seats win about equally often, and
about 20% of matches go to overtime.

## Anti-cheat notes

- A Move is the raw flick: `{ sx, sy, ms, t }`. sx and sy are the swipe displacement in 1/1000 of the scene height (fair
  across phone sizes), ms is the duration and t is the release tick (60 Hz) since the ball became ready. Outcomes are never
  sent. `apply` re-runs the 3D simulation on both phones.
- `validate` rejects anything a finger can't produce: sy 30...1100 (must go up), |sx| <= 1500, ms 40...1500, t 0...1200
  (20 s), faster than 20 screen heights/s, a finished match, the wrong seat, or a ball index past the end of the turn.
- Hoop motion comes from the seed + round + ball index only (not the seat), so both players face identical hoops and
  re-opening a turn can't re-roll it. The motion repeats every T ticks, so the stage sends t modulo T.
- Only `DetMath` trig, `SeededRandom`, fixed-step integration and plain Double `Vec3` math affect outcomes. The golden-shot
  test freezes exact bit patterns. If it fails, old moves replay differently: bump `rulesVersion`.
- Limits: a modified client could always release at the perfect tick with the perfect flick (an aimbot). It can't claim a
  basket its flick didn't earn, change the hoop motion, or redo a turn.

## Rendering notes

`HoopsArt.swift` (camera + CoreGraphics textures) and `HoopsStage.swift` (SpriteKit) are rendering only. `animate` re-runs
`HoopsPhysics.simulate(full: true)` and plays the 120 Hz frames back, so live shots and the friend's replay show exactly
the trajectory the rules computed. Replays get a short pre-roll: the hoop glides to the release tick, and a ghost flick shows
the friend's swipe direction. DEBUG launch flags (Lab): `-hoopsDemo aim|flick`, `-hoopsDemoSx/-Sy/-Ms`, `-hoopsSlow`,
`-hoopsFreeze`, `-hoopsForceReplay YES` and `-hoopsArea 375x503`. See NOTES.md.
