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
