# Cup Pong — notes

id `cup-pong`, rulesVersion 1, category .sports. Files: `CupPongRules` (state/moves/bot), `CupPongPhysics`
(deterministic 3D sim + flick mapping), `CupPongArt` (camera + flat art), `CupPongStage` (render + input),
`CupPongGame` (plugin + icon). Tests: `Tests/CupPongTests.swift`.

## Done (first pass)
- Rules: 6-cup 3-2-1 racks, 3 balls a turn at the opponent's rack, cup removal, first to clear wins (mid-turn),
  deterministic re-rack (3 -> triangle 10/11/12, 2 -> pair 20/21, 1 -> single 30, all centered on `rackMidZ`),
  cap 15 turns each (more cups made wins, equal = draw). Scoreboard "N cups" per seat (own rack), detail "k made",
  status "Ball b of 3" / "Last turn • ..." / "Final".
- Physics (480 Hz, Vec3/DetMath): table bounce (e 0.64), rolling = dead ball, rim torus (e 0.42), cone outer wall,
  made = center drops through the rim plane inside the rim circle. `simulate(full:false)` (apply) and `full:true`
  (stage) give identical outcomes (tested); full adds 120 Hz frames + a visual tail (ball settles in the cup).
- Input mapping: flick -> landing point on the rim plane. Depth from release speed:
  `z = rackMidZ + 0.5 * (p-1)/(p+1)`, p = speed / 3.0 h/s (front cup p≈0.8, back row p≈1.3-1.6); weak (< 0.5)
  falls short fast. Lateral = sx/sy * 0.5 m (≈ on-screen direction toward a cup). Aim assist: a landing point within
  7.5 cm of a standing cup is pulled toward it (error x0.4 at center -> x1 at the edge). Fixed 36° arc through it.
- Feel (test): steady (12% speed, 3°) full rack ~68%, single cup ~60%; decent (20%, 5°) ~40% avg; bot ~32-35%.
- Stage: first-person camera (eye 1.4 m up, 1.2 m behind the near edge, looking at z=2.0), fit so the rack sits at 56%
  of the play area, 44% wide, apex below the top. Backyard: sky gradient + horizon glow, stars, far hills, tree line,
  near trees framing, picket fence, string lights, dark lawn, teal table with white lines, legs + shadow.
  Cups: mouth sprite (behind ball) + body sprite (in front), depth-sorted; flat red + white rim band, 2-tone.
  Ball: flat white with one shade + table shadow. Throw starts drawing where its projection reaches the rest ball
  (the true release is below the screen) -> seamless hand-off. Effects: rim wobble + sparks, wall nudge, table
  ripple, splash ring + droplets + small burst, cup sinks & fades, "N cups left" pill, re-rack spring slide,
  "Rack cleared" burst on win. Pips in a glass tray. Haptics on release/rim/wall/make/win.
- Rack switch: the table shows the rack being thrown at (thrower's view). Turn change -> cups fade, new rack springs in.

## Done (polish pass)
- Pines in `treeLine` are 3 stacked tiers on a short trunk (calmer than one triangle). Dropped the transverse
  mid-table line (it hugged the bottom edge on tall phones). Removed unused `softGlow`.
- Idle ambience: 8 fireflies (`CupPongArt.firefly`, cached 24 pt texture) drift + pulse over the lawn on both sides
  of the table, never over the rack. Built once per layout (no per-frame textures anywhere).
- "Flick up to throw" shows only until the local player's first throw on this stage.
- Made cup: the ball fades out first (0.12 + 0.2 s), then at 0.3 s the cup's mouth + body move into an
  `SKEffectNode` and sink/fade as ONE flat shape (before, the half-faded body showed the rim behind it).
- One pill per make: "N cups left", plus " · Re-rack" at 3 / 2 / 1 left (the separate "Re-rack" pill is gone;
  the slide + light haptic still happen at the end of the throw).
- Status "Last turn • Ball b of 3" now for BOTH seats' final turn (was seat 1 only). Test extended.
- Verified: idle / flight / make / re-rack / turn change / bot replays at 402x874, `-cupArea 375x520` and
  `375x430` (shorter iMessage view; rack + hint still fit). Final sheet: `re/shots/cups_final.jpg`.

## DEBUG flags (Lab)
- `-cupDemo flick` throws every ready ball through FlickTracker + shoot. `-cupDemoSlot 5` aims at a slot (default
  cycles the standing cups), or raw `-cupDemoSx 0.02 -cupDemoSy 0.30 -cupDemoMs 120` (scene heights).
- `-cupDemo aim` freezes a drag. `-cupSlow 0.1` slows the whole stage. `-cupFreeze 0.45` freezes live throws at T s.
- `-cupForceReplay YES` plays own moves as replays. `-cupArea 375x520` lays out inside a smaller area.

## Next / known
- First-mover advantage (bots: seat 0 wins ~65%). Spec says "first to clear wins"; a rebuttal turn for seat 1
  would equalize turns — owner decision.
- FlatArt.trees (core) only renders trunks (CGContext.fill(rect) clears the pending path) -> own `CupPongArt.treeLine`.
- Possible polish: own cups small at the near end; ghost flick during replays; ball-in-cup bob visible from above.

## Sound (feature/sound)
- No music (aiming). Toss whoosh, table = light ping-pong tick by impact, rim = plastic clink, cup side = tap,
  into a cup = plop + splash + chime, re-rack slide, rack cleared = glitter. Haptics now via `hapticNotify`.
