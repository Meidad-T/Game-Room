# Darts (301)

`id "darts"` · category `.sports` · accent `0xE33B4E` · sortKey 20 · rulesVersion 1

Files: `DartsRules.swift` (rules + bot), `DartsPhysics.swift` (board geometry, scoring, sway, scatter,
flight), `DartsStage.swift` (SpriteKit stage), `DartsArt.swift` (CoreGraphics art), `DartsGame.swift`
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

## Controls

1. **Touch and hold anywhere.** A reticle appears 70 pt **above** your finger and follows it; the bed
   under the reticle lights up with a tag ("T20", "D16", "BULL", "OFF").
2. While you hold, your hand **sways** along a curve unique to this dart: first the arm settles in (the
   reticle glides up onto your aim over ~0.6 s), then it wobbles gently; after ~2.5 s fatigue sets in and
   the wobble grows (reticle turns orange → red, hint "ARM GETTING TIRED!").
3. **Release to throw.** The dart lands where the reticle was, plus a tiny hidden release scatter
   (≤ 20 board units ≈ 2–3 pt). Skill = steering with your finger and timing the release.
   A tap shorter than 0.1 s does nothing; holding 20 s throws automatically.

The bottom card shows the darts still in hand (seat-colored), whose turn it is, the running turn total,
one result slot per dart ("T20", "5", "–", the next dart's slot outlined), and a gold "OUT: T17" tag
when one dart can finish.

## Tuning constants (DartsPhysics — changing any of them changes outcomes: bump rulesVersion + golden test)

| constant | value | meaning |
|---|---|---|
| board units | 1000 = outer edge of the double ring | x right, y up, origin = bull |
| `maxAim` | 1600 | validated aim range per axis |
| `minHold` / `maxHold` | 6 / 1200 ticks (60 Hz) | 0.1 s … 20 s |
| `swayBase` | 30 units | steady wobble amplitude (per axis, peak) |
| `fatigueStart` | 2.5 s | then + 16 u/s + 10 u/s², capped at `swayMax` 280 |
| `settleMin…Max`, `settleTicks` | 55–100 units, 36 ticks | settle-in offset (from below) and its glide time |
| `driftHz`, `tremorHz` | 0.32–0.55, 1.05–1.60 Hz | the two sway sinusoids per axis (0.62 / 0.38 mix) |
| `scatter` | 20 units | triangular release scatter per axis |
| `flightTicks`, `flightArc`, `flightStartScale` | 18, 140 u, 2.6 | cosmetic flight (not scored) |

Stage-only (cosmetic, change freely): `reticleLift` 70 pt; band radius `min(0.445 w, 0.33 h)` of the
play area, board center at 60 % of its height; surround = 1.075 × band (`DartsArt.surroundScale`);
dart sprite 0.24 R × 0.52 R; bot/friend pre-roll 0.55 s (0.4 s on replays); end-of-turn pause ~1 s.

Bot (`DartsRules.botMove`): T20 while > 60 left (12 % T19), then checkout-minded targets (bull at 50,
single ≤ 20, treble/double finishes, set-up singles leaving 40 or 20). Release 40–150 ticks (8 %: 150–330),
corrects 65–100 % of the visible sway, Gaussian-ish hand error σ 65–120 units. ≈ 20 points per dart,
matches last ~5–7 rounds, both seats win.

## Anti-cheat notes

- **Move = raw input only**: `{ x, y, h }` — the finger aim point in board units (already offset by the
  70 pt reticle lift) and the hold time in 60 Hz ticks. No outcome is ever sent.
- `apply()` computes `landing = aim + sway(h) + scatter`, rounds it to whole units and scores it.
  `sway` comes from `SeededRandom(seed, stream: 0xDA275A000000 + darts thrown in the match)`, `scatter`
  from stream `0xDA275C000000 + …`, so both phones compute the identical landing and a resent/forged
  move can't re-roll the wobble. Only `DetMath.sin/cos/atan2` and plain arithmetic; no clocks.
- `validate()`: game not over, correct seat, < 3 darts in the turn, −1600 ≤ x, y ≤ 1600 (written without
  `abs()` so `Int.min` can't trap), 6 ≤ h ≤ 1200.
- The fingerprint covers phase, round, dart index, darts thrown, remaining scores and every stuck dart
  (x:y:n×m) plus bust flags.
- The stage never decides anything: `animate()` re-runs `DartsRules.simulate` (the same function
  `apply()` uses) for the live throw and for the friend's replay, and the live reticle is drawn at exactly
  `aim + sway(h)`.
- A cheat that is *not* preventable here: a modified client could compute the perfect `aim` to cancel
  the (seeded, visible) sway at release. The hidden ±20-unit scatter keeps even that from being a
  guaranteed treble on the ring edges, and the `senderLooksModified` HUD warning is the core's job.

## DEBUG launch flags (Lab)

- `-dartsDemo aim` — starts a hold with the reticle on T20 and never releases (reticle, sway, fatigue).
- `-dartsDemo throw` — same, but releases after 1.3 s through the touch path, for every dart.
- `-dartsDemo fx` — shows every popup style at once, frozen (art review).
- `-dartsSlowmo 0.12` — scene speed for inspecting the flight/impact in screenshots.
- `-dartsArea 375x500` — lays the stage out in a smaller rect (outlined in blue) to check iPhone SE /
  the iMessage expanded view on a big simulator.
