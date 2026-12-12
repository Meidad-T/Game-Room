# Darts (301)

`id "darts"` · category `.sports` · accent `0xE33B4E` · sortKey 20 · rulesVersion 2

Files: `DartsRules.swift` (rules + bot), `DartsPhysics.swift` (board geometry, scoring, flick → landing mapping,
scatter, flight), `DartsStage.swift` (SpriteKit stage), `DartsArt.swift` (CoreGraphics art), `DartsGame.swift`
(plugin + icon). Tests: `Tests/DartsTests.swift`. Working notes for the next developer: `NOTES.md`.

## Rules (as implemented)

- Both players start at **301**. A turn is **3 darts**; each dart subtracts its score.
- Reaching **exactly 0 wins immediately** (no double-out; the remaining darts of that turn aren't thrown,
  and the other player doesn't get a reply turn).
- Going **below 0 = BUST**: the turn ends at once and the score goes back to what it was at the start of
  that turn.
- **Round cap**: after 15 rounds each (seat 1's 15th turn), the lower remaining score wins; equal = draw.
- Scoring (standard board, numbers clockwise from the top 20,1,18,4,13,6,10,15,2,17,3,19,7,16,8,11,14,9,12,5):
  bull 50 (r ≤ 0.037 of the outer double radius), outer bull 25 (r ≤ 0.094), treble ring 0.582…0.629,
  double ring 0.953…1.000, outside = 0. Ring tests are integer comparisons on r² in board units; the
  segment angle uses `DetMath.atan2`.
- HUD: score = remaining points; detail = that seat's latest turn ("T20 5 D3", "+ BUST");
  status "Round 3 • Dart 2 of 3", then "Checkout • Round N" or "15 rounds played".

## Controls — flick up to throw

Built for iMessage: no press-and-hold, no long drags (moving a held finger used to trigger Messages' own
swipe gesture and collapse the game).

1. A dart **rests at the bottom center**, standing on the turn card. Hint: "FLICK UP TO THROW".
2. **Flick up** — the touch can start anywhere in the lower 55 % of the play area (on or near the dart is
   natural). While the finger moves, the dart follows it a little and tilts along the stroke (visual only).
3. The throw fires on lift-off, or **early** once the finger has travelled 18 % of the screen height
   upward (auto-release — instant, and it beats Messages' gesture), or when Messages cancels the touch
   mid-flick. Not a flick (a tap, a slow drag, sideways/downward) → the dart slides back and the hint bounces.
4. **Angle aims sideways, speed aims up/down**: a straight medium flick (≈ 3 screen heights per second at
   release) hits the bull, a harder one goes up toward the 20 / T20 (≈ 5.6 sh/s) and the double 20 (≈ 8.7),
   a softer one drops low (≈ 1 sh/s = the double 3). About 5° of stroke angle moves one segment at the treble ring.

The bottom card shows the darts still in hand (seat-colored), whose turn it is, the running turn total,
one result slot per dart ("T20", "5", "–", the next dart's slot outlined), and a gold "OUT: T17" tag
(right-aligned above the card) when one dart can finish. The bed that was hit lights up for a moment.

## Tuning constants (DartsPhysics — changing any of them changes outcomes: bump rulesVersion + golden test)

| constant | value | meaning |
|---|---|---|
| board units | 1000 = outer edge of the double ring | x right, y up, origin = bull |
| `idealSpeed` | 3.0 screen heights / s | release speed that lands at the bull's height |
| `gainY` | 2.0 radii | y = u · gainY, u = (p − 1)/(p + 1), p = speed / idealSpeed |
| `gainX` | 2.0 radii | x = clamp(sx / sy, ±maxRatio) · gainX |
| `maxRatio` | 0.8 (≈ 39°) | slope clamp — even wild sideways flicks stay on screen (\|x\| ≤ 1.6 radii) |
| `maxDrop` | 1.6 radii | y clamp (only reachable with forged slow durations) |
| `scatter` | 20 units (2 % of the radius) | triangular seeded release scatter per axis |
| `sxRange` / `syRange` / `msRange` | −1500…1500 / 30…1500 / 20…1500 | validated move fields |
| `maxFlickSpeed` | 20 screen heights / s | \|(sx, sy)\| / ms limit |
| `flickMs` | 80 | the stage always sends the release velocity over the last 80 ms |
| `flightTicks`, `flightArc`, `flightStartScale` | 18, 140 u, 1.6 | cosmetic flight (not scored) |

Stage-only (cosmetic or input feel, change freely — no rulesVersion bump): `flickZone` 0.55 of the play
area height, `autoRelease` 0.18 × scene height, drag follow 0.5 × finger travel capped at 0.45 × the dart's
height; FlickTracker defaults otherwise (min release speed 220 pt/s, min length 24 pt, ≥ 25 % upward).
Band radius `min(0.445 w, 0.33 h)` of the play area, board center at 60 % of its height; surround = 1.075 × band
(`DartsArt.surroundScale`); stuck dart 0.24 R × 0.52 R, dart in hand 1.15–1.6 × that (as big as fits between the
card and the board); bot/friend pre-roll: the dart rises into the hand (0.42 s, 0.3 s on replays), then a 0.12 s
flick along the move's stroke; end-of-turn pause ~1 s.

Bot (`DartsRules.botMove`): T20 while > 60 left (12 % T19), then checkout-minded targets (bull at 50,
single ≤ 20, treble/double finishes, set-up singles leaving 40 or 20). It inverts the mapping
(`DartsPhysics.flick(toward:)`) and adds a human hand: stroke slope error σ 0.03–0.05 and release-speed error
σ 6–8 % (drawn per dart, Gaussian-ish). ≈ 24 points per dart while > 100 left, ~18 % T20, matches end with a
checkout in ~4–6 rounds, both seats win (seat 0, who throws first, ~60 %).

## Anti-cheat notes

- **Move = raw input only**: `{ sx, sy, ms }` — the flick's release velocity as a swipe vector in 1/1000 of the
  scene height over `ms` milliseconds (fair across phone sizes). No outcome is ever sent.
- `apply()` computes `landing = aim(sx, sy, ms) + scatter`, rounds it to whole units and scores it. The
  scatter comes from `SeededRandom(seed, stream: 0xDA275C000000 + darts thrown in the match)`, so both phones
  compute the identical landing and a resent/forged move can't re-roll it. Only `+ − × ÷ squareRoot`, `DetMath`
  and integer ring tests; no OS trig, no clocks.
- `validate()`: game not over, correct seat, < 3 darts in the turn, `sx` −1500…1500, `sy` 30…1500 (must go up),
  `ms` 20…1500, and `sx² + sy² ≤ (20 · ms)²` (no finger is faster than 20 screen heights per second). The range
  checks come first (no `abs()`, so `Int.min` can't trap) and bound every product below 2³¹, so nothing overflows.
- The fingerprint covers phase, round, dart index, darts thrown, remaining scores and every stuck dart
  (x:y:n×m) plus bust flags.
- The stage never decides anything: `animate()` re-runs `DartsRules.simulate` (the same function `apply()`
  uses) for the live throw and for the friend's replay.
- Not preventable here: a modified client can send the perfect (sx, sy) for T20 every time. The hidden ±20-unit
  scatter keeps even that from being a guaranteed treble on the ring edges, and the `senderLooksModified` HUD
  warning is the core's job.

## DEBUG launch flags (Lab)

- `-dartsDemo flick` — every local dart is thrown by a scripted flick through `release(_:)`, the same code path
  real touches use (drag follow animated first). Default script: T20 (0°, 5.6 sh/s), bull (0°, 3.0),
  T19 (−5.3°, 1.66). Override with `-dartsDemoAngle 4` (degrees, + = right) and `-dartsDemoSpeed 4.2` (sh/s).
- `-dartsDemo drag` — freezes a drag in progress (dart follow + tilt), for screenshots.
- `-dartsDemo fx` — shows every popup style at once, frozen (art review).
- `-dartsSlowmo 0.12` — scene speed for inspecting the flight/impact in screenshots.
- `-dartsArea 375x500` — lays the stage out in a smaller rect (outlined in blue) to check iPhone SE /
  the iMessage expanded view on a big simulator.
