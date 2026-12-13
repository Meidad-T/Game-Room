# 8 Ball

`id: eight-ball` · name "8 Ball" · category `.sports` · accent `0x18A058` · sortKey 30 · `rulesVersion` 1

Top-down portrait pool table. Seat 0 (the match creator) breaks. Sink your group (solids 1-7 or stripes 9-15),
then call a pocket and sink the 8.

## Files
| File | What |
|---|---|
| `EightBallPhysics.swift` | table geometry (`EightBallTable`), the deterministic shot simulation, the ghost-ball aim cast |
| `EightBallRules.swift` | `GameRules`: State / Move / validate / apply / scoreboard / fingerprint, shot resolution, apply cache |
| `EightBallBot.swift` | the bot |
| `EightBallGame.swift` | plugin descriptor, icon, flat ball art (trays, icon) |
| `EightBallStage.swift` | SpriteKit stage: layout, controls, guide, playback, effects, DEBUG demo flags |
| `EightBallStageArt.swift` | code-drawn, cached textures (room, table, cue, controls, pills, trays) |
| `EightBallBallNode.swift` | a ball = sprite + fragment shader (flat ball, one soft shade; stripe/number roll) + shadow |
| `Tests/EightBallTests.swift` | 20 tests incl. a FROZEN golden break |

## Rules as implemented
- **Table**: playing area 1.27 m x 2.54 m (cushion nose to nose), ball radius 0.028575 m, 6 pockets
  (index = call number: 0 bottom-left, 1 bottom-right, 2 left side, 3 right side, 4 top-left, 5 top-right).
  Cushions are line segments (6 rail noses + 12 angled jaws). A ball is pocketed when its center enters the
  pocket's capture circle (corners r 0.062 on the corner, sides r 0.052 set 0.028 behind the rail).
- **Rack** (from the seed): triangle on the foot spot, 8 in the middle of row 3, back corners one solid + one stripe
  (which corner is which is seeded), the rest seeded-shuffled, 0.1 mm seeded jitter. Cue ball on the head spot,
  ball in hand behind the head string for the break.
- **Break**: any pot keeps the breaker at the table; the table stays open. The 8 on the break is re-spotted on the
  foot spot (nearest free spot toward the foot rail, then the other way) and the breaker continues unless they fouled.
  First-contact rules don't apply to the break.
- **Open table**: any ball except the 8 is a legal first contact. The first legal pot after the break claims a group
  (the first ball to drop, in time); the opponent gets the other group.
- **Turn**: continues while the shooter legally pots one of their group (any non-8 on an open table).
- **Fouls** (opponent gets ball in hand anywhere): scratch (cue ball pocketed), no ball hit, wrong first contact
  (opponent's group, or the 8 before your group is cleared, or anything but the 8 when you're on it), no ball touches
  a cushion after the first contact while nothing is potted. Balls potted on a foul stay down. After a scratch the
  cue ball is re-spotted near the head spot (the receiver may move it anyway).
- **The 8**: once your group is cleared you must call a pocket (`k`, required by `validate`). Win = 8 into the called
  pocket with no foul. Loss = 8 potted early (incl. together with your last group ball), into another pocket, or on a
  foul (e.g. scratching).
- **Safety cap**: 150 shots -> draw (bot matches average ~31 shots).
- **Scoreboard**: per seat "Open"/"Solids"/"Stripes" + "N left"/"On the 8"; status "Break" / "Ball in hand" /
  "Call your pocket" / "Open table" / "Shot N" (final note when the match is over).

## Move (raw input only)
```
Move { dx, dy   aim unit vector * 10000 (length 9990...10010)   // +y = toward the rack
       p        power 1...1000 (cue speed = p/1000 * 6 m/s; the break x1.5)
       bx, by   ball-in-hand placement in 1/10 mm — only when the state gives ball in hand (both or neither)
       k        called pocket 0...5 — required iff the shooter is on the 8, forbidden otherwise
       s        spin -100...100 (nil = natural roll; + follow, - draw) }
```
`validate` rejects: game over, wrong seat, out-of-range or non-unit aim, power outside 1...1000, spin outside
±100, placement without ball in hand / half a placement / off the table / behind-the-head-string violation on the
break / within pocket radius + R of a pocket / overlapping a ball, missing or out-of-range call on the 8, a call when
not on the 8.

## Physics (`EightBallPhysics`, all constants there)
Fixed step 1/480 s (max 16 s per shot), balls in index order, ball pairs in a fixed order, scalar Double math
(`+ - * /` and `squareRoot`, which IEEE makes exact) — no trig, no randomness, no time. Speed clamp 9.5 m/s
(19.8 mm per step < R: no tunneling).
| Constant | Value | Meaning |
|---|---|---|
| `maxCueSpeed` | 6 m/s | p = 1000 |
| `breakBoost` | 1.5 | break shot multiplier |
| `slideFriction` | 2.0 m/s² | sliding: v -> w (roll velocity), w -> v at 5/2 the rate, rolls at (5v+2w)/7 |
| `rollDecel` / `rollDrag` | 0.3 m/s² / 0.18 s⁻¹ | rolling deceleration = 0.3 + 0.18·speed |
| `ballRestitution` | 0.95 | ball-ball, equal mass, frictionless, time-of-impact back-off (exact contact normal) |
| `cushionRestitution` / `cushionTangentKeep` | 0.8 / 0.94 | rails |
| `stopSpeed` | 0.004 m/s | ball comes to rest |
| `spinFactor(s)` | 1 + 0.6·s/100 (follow), 1 + 2.2·s/100 (draw) | initial roll velocity as a multiple of the cue speed |
Shots last ~2-4 s (median bot shot 2.4 s, break 3-4 s). `-O` and `-Onone` give bit-identical results.
**Any change to a physics constant or a rule must bump `rulesVersion` and refresh `testGoldenBreak`.**

## Controls (stage)
- **Aim**: drag anywhere on the felt = turn a dial around the cue ball (rotation = angle swept by the finger x0.5,
  so a finger far from the cue ball gives fine control); a quick tap points the cue at the tap; the ribbed **FINE**
  wheel turns 0.0012 rad (0.07°) per point with selection ticks.
- **Power**: drag the **POWER** bar down from anywhere on it (the cue pulls back with it), release to shoot.
  p = round(u^1.6 · 1000) (fine control at low power); releasing under 3 % cancels. Ticks every 5 %.
  Knob travel is capped at 250 pt (full power is never a very long pull-down — inside iMessage a long downward drag
  can also start Messages' swipe-to-collapse). A cancelled touch never shoots and never changes the aim: power drops
  to 0, an unfinished ball-in-hand drag snaps back to the last legal spot.
- **Spin**: drag on the **SPIN** cue ball: dot up = follow, down = draw, steps of 10 (±10 snaps to center).
  Resets to center every turn. Replays show the friend's spin on the dot.
- **Ball in hand**: drag the cue ball (touch within ~2 ball diameters). Green ring = legal, red = illegal (snaps back
  to the last legal spot on release). The kitchen is tinted on the break. The legality check uses the exact quantized
  spot the move will carry (`R.canPlaceCue`).
- **Calling the 8**: when on the 8, the pockets pulse; tap one to call it (gold ring + 8 badge). The power bar reads
  CALL and refuses to shoot until a pocket is called.
- **Guide**: aim line to the ghost ball, ghost ring (red ring + X when the first ball hit would be a foul), and SHORT
  deflection lines (object ball 0.16 m, cue ball 0.09 m, both stopped at the cushions).
- Trays above the table show each seat's group (sockets for potted balls; the 8 glows when that seat is on it); the
  shooter's tray glows in their seat color.

## Animation
`animate` re-runs `R.simulate(move, in: before, recordFrames: true)` — the exact simulation `apply` ran (a test
enforces bit-identity) — and plays the 60 fps frames at real time × `speed` (Skip) × 1.15 for replays. Live shots
strike from the already pulled-back cue; replays (and Lab autoplay) get the full windup: cue ball slides to the
placement, cue + guide fade in, pull back to the move's power, strike. Events drive the juice: pocket = drop into the
hole + thin ring + small dot burst + ball badge + haptic, hard ball hits = soft flash + light haptic, rails = soft
haptic, the break gives the table a gentle 2 pt nudge. The recap pills are small glass pills with a status dot:
"Foul · reason" / "Solids" / "Stripes" / "8 ball sunk!" / "Nice shot" / "Double" / "Ball in hand · <name>"; a win gets a
warm glow + two small palette bursts.

## Look ("Dusk & calm", docs/DESIGN.md)
Dim dusk room (deep gradient + one warm lamp glow), flat dark-walnut rails with small warm diamonds, teal felt with
an elliptical lamp vignette (no cloth texture), pockets = plain dark circles, flat balls (one soft shade, no gloss,
SF Pro numbers), slim flat cue, thin guide + ghost outline, frosted-glass controls / trays / pills with tracked SF Pro
labels. Palette tokens: `EightBallStageArt` (felt/wood/glass) + `EightBallArt.colors` (balls) + `Theme.Dusk`.

## Bot
Ghost-ball shot finder over every (target, pocket) pair: cut angle (cos ≥ 0.25), pocket acceptance angle, clear cue
and object paths, no rail scrape; score = cut² · ease / distances (20 %: second best). Pace from a 1D version of the
friction model (object ball arrives at 0.45 m/s), aim noise ±0.0045 rad · (1 + 0.6 · cue distance), stun/draw on
near-straight shots. Ball in hand: spots behind the ghost ball. No shot: full-ball safety or a one-rail kick. Break:
random kitchen spot, at the apex, p 900-1000 with draw. 40-match contract run: wins [19, 21], 0 draws, longest 51 moves.

## Anti-cheat notes
- Moves carry only aim / power / spin / placement / call — never positions after the shot, pots or fouls. The
  receiver re-simulates every shot; a forged outcome simply doesn't exist on the other phone.
- The rack, the break and every collision come from the seed + the deterministic physics; nothing uses OS trig,
  randomness or time (the bot uses `SeededRandom` + `DetMath`).
- "Always move the cue ball": a placement without ball in hand fails `validate`. Placement legality (kitchen,
  pockets, overlaps) is re-checked by the receiver on the quantized spot.
- Extended guidelines are only a client-side view: the guide lengths are Swift constants in the stage (no ObjC/KVC
  hook point). A patched client can still draw long lines or play perfect inputs — no server-less game can stop that.
- `apply` is memoized (`EightBallApplyCache`, exact full-state keys, 600 entries) because the core replays the whole
  match on every message; the cache can never change a result (tested with it disabled).

## DEBUG launch flags (`#if DEBUG`)
- `-eight-ballDemo aim` freeze mid-aim with the power bar at 60 %
- `-eight-ballDemo shoot` scripted aim drag + spin drag + power pull + release through the touch handlers (logs
  `EIGHTBALL-DEMO submit Move(...)` via NSLog)
- `-eight-ballDemo place` ball in hand on the break dragged past the head string (red ring)
- `-eight-ballDemo eight` visual-only "on the 8": pocket rings, scripted call of pocket 5
- `-eight-ballDemo replay` a bot break through the replay animation path
- `-eight-ballDemo popups` the recap pills (foul + ball in hand, a pot, the win moment); add `-eight-ballPopup N`
  (0 / 1 / 2) to freeze on one for a screenshot
- `-eight-ballLayout se|imsg` lay out inside a simulated iPhone SE play area (375 x 547) or the SE inside the
  iMessage expanded view (375 x 491)
