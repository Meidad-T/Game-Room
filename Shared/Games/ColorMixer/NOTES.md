# Color Mixer — working notes

Status: v1 playable (science + rules + studio stage + art + tests + Lab demos). `id` "color-mixer", category `.fun`,
rulesVersion 1, accent lagoon 0x23B5C8, `revealsScoresInBubble: true` (knowing the friend's round score is part of the
fun), `supportsDaylight`. Shots (main checkout): `re/shots/color_mixer_1.jpg` (pour, rings, stir, brush stroke),
`color_mixer_2.jpg` (score, 100 + confetti, friend reveal + YOUR TURN, final), `color_mixer_3.jpg` (Daylight, iPhone SE).

## Files
- `ColorMixerColor.swift`, `ColorMixerPigments.swift`, `ColorMixerScore.swift`, `ColorMixerTargets.swift` — the color
  science (deterministic Kubelka–Munk paint model, CIEDE2000 -> 0...100 score, seeded reachable targets). Tests:
  `Tests/ColorMixerScienceTests.swift`. API used by the game:
  - `ColorMixerPaint.mix([r, y, b, w, k] tenths of ml) -> ColorMixerColor?` (only ratios matter; nil = empty/invalid),
    `ColorMixerPaint.pure[pigment]` (swatches).
  - `ColorMixerScore.score(target:mix:) -> Int` 0...100.
  - `ColorMixerTargets.match(seed:) -> [[ColorMixerTarget]]` ([round][seat]: `color`, `recipe`, `paints`);
    `target(seed:round:seat:)`.
  - `ColorMixerColor`: `r g b`, `hex` "#RRGGBB", `rgb24`, `lab`.
- `ColorMixerRules.swift` — GameRules (below).
- `ColorMixerGame.swift` — descriptor + icon (`ColorMixerArt.drawIcon`).
- `ColorMixerArt.swift` — RENDERING ONLY: studio backdrop, bucket back/front textures + geometry (`Bucket`), pots,
  pour can, stir stick + paint coat, brush + wet tip, paper card, chip/stroke/placeholder, pills, glass, star path, icon.
- `ColorMixerBucket.swift` — `ColorMixerBucketNode`: paint surface (rings), pour stream + can, ripples/splashes, stir.
- `ColorMixerCard.swift` — `ColorMixerCardNode` (comparison card) + `ColorMixerScoreRing`.
- `ColorMixerStage.swift` — flow, layout, input, mix/reveal timelines, celebrations, final table, pour persistence,
  DEBUG demos.

## Rules (ColorMixerRules)
- 2 seats, 3 rounds, strict alternation, one Move per turn: R1 s0, R1 s1, R2 s0, R2 s1, R3 s0, R3 s1 (`step` 0...5;
  round = step / 2, seat = step % 2). Each seat has its OWN target per round (same paint template, different amounts:
  the second player can't copy the first player's recipe from the replay).
- State: seed, `targets` [round][seat] 0xRRGGBB (from `ColorMixerTargets.match` at `newMatch`, ~1 ms), `step`,
  `scores` [seat][round] (-1 = not played), `mixes` [seat][round] 0xRRGGBB, `result`.
- Move `{s: step, r, y, b, w, k}` = the RAW poured amounts in tenths of a millilitre. `validate`: game running, state
  well-formed, right seat, `s == step`, every amount 0...3000 (300 ml), total 1...5000 (500 ml) — range checks before
  the sum, so Int.min/max never trap. `apply` mixes with `ColorMixerPaint.mix`, scores with `ColorMixerScore.score`
  against the stored target, stores score + mix color.
- Winner: highest SUM after round 3 (= highest average, both seats play 3 rounds); equal = draw.
- Scoreboard: per seat the average so far (rounded half up) + detail "R1 96 · R2 88" ("0" / "avg of 3 rounds" before
  round 1); status "Round 2 of 3" / "Game over". Fingerprint: phase + seed + step + targets + scores + mixes.
- Bot: the round's recipe at 20-120 ml with a seeded per-paint error (8-45%, sometimes a stray drop of an unused
  paint), retried until it scores 70...99 (last tries careful); always valid. Measured: 358/360 bot rounds in 70...99.
- Verdicts (`verdict`): 100 "Perfect match", 95+ "Nearly identical", 90+ "Excellent", 80+ "Great mix", 70+ "Good",
  50+ "Close-ish", else "Different color".

## Anti-cheat / honesty
- The move is the pour amounts; the outcome is recomputed on every phone (deterministic science). A hacked client can
  send any recipe (it could compute the perfect one from the seed) — like every self-reported input game without a
  server; it can't change targets or the score math.
- No preview: the bucket shows the paints UNMIXED (rings), never the mixed color, until MIX (which submits at once).
- Nothing is committed before MIX, so closing Messages mid-pour is harmless: the pour is kept in UserDefaults
  `colorMixer.pours` ["seed.step": [5 ml values, epoch]] and restored when the round reopens; removed when an own move
  for that step is animated; entries > 7 days pruned on write.

## Stage
- Scene: an art studio — Dusk: plum wall, warm lamp glow upper-left, a night window (stars, moon) at the right, flat
  prop silhouettes (brush jar, tins) on a warm wooden table, drifting dust motes in the lamp light. Daylight: warm white
  wall, a bright window with a cloud and a slanted window-light beam, light oak table, white motes.
- TOP: the paper card (tape strips, soft short shadow). Left half = target chip (exact color, rounded outer corners),
  right half = "your mix" (dashed placeholder) — the brush stroke's LEFT edge is straight and sits exactly on the seam
  (the chip extends 1 pt under it) so the two colors touch. Under each half: caption (tracked caps) + hex in SF Mono.
  The round is shown by the HUD status line ("Round 1 of 3"; `hidesHUDStatus` isn't wired in the host, so no banner of
  our own); a transient pill "YOUR TURN · ROUND 2 OF 3" pops after a friend's reveal.
- MIDDLE: the bucket (3/4 view, tilt 0.42, flat enamel, two ribs, a cream label with three paint dots, wire handle lying
  back with a wooden grip). Through the opening: inner wall, the floor when empty, the paint surface. Volume -> level by
  sqrt(ml / 300) (the first millilitres already show). Paint = "acrylic pour" rings: each pour lands near the back-center
  and pushes older paint outward (ring areas = poured volumes, newest in the middle), wobbly blob edges, a thin darker
  rim, two tendrils per pour curling into the older rings and a few "cells" of the paint underneath; the whole surface
  turns very slowly. Same paint poured twice in a row grows the same ring; > 28 rings fold the oldest.
- BOTTOM: five pots (pigment-colored bodies, one soft shade, cream lip, wet paint inside) with "12.4 ml" under each
  (monospaced digits; 0 = faint), Reset (glass pill) and MIX (primary pill, 35% while empty). Pots do a small wave every
  ~3 s while the bucket is empty.
- POUR (long-press a pot): the pot squeezes + a colored halo; a small can (metal, band in the paint color) tips in over
  the bucket (-102°) and a ribbon falls from its lip to the impact point: quadratic curve (parabola from the lip
  direction), width 1.8-10.4 pt with the flow, tapering, sine wobble growing downward, one soft shade stripe, rounded end;
  a small impact mound (paint piling up, darker rim, breathing), ripples on the surface (tilted rings) and a splash
  crown of 2-4 drops that grows with the flow; a soft additive glow pools under the pouring pot. Flow = 0.5 + 19.5 * min(1, t/2)^2 ml/s
  (taps give drops: every press is at least 0.1 ml). Selection haptic every 0.25 ml (slow) / 1 ml (fast), <= 14/s.
  Release: the tail falls in, a drop or two from the lip, the can tips back. Limits: 300 ml per paint, ~500 ml total
  (hint + warning haptic). Touch moves are ignored (a hold is never a drag); cancelled = release.
- MIX -> `submit`, then `animate` (own live move): pots/buttons sink away; the wooden stir stick dips in and loops
  around the visible back of the surface (2.6 turns, 1.25 s), the rings orbit/stretch, spiral marbling bands (two per
  poured color, largest volumes first) wind up around a vortex, and the mixed color (from the rules) grows out of the
  middle as an organic front that swallows the bands (covers everything by ~85%); the stick lifts out coated in the mix. The brush flies in, dips (ring),
  its tip takes the mix, flies to the card and sweeps the stroke from the seam rightward (0.72 s, mask reveal; dry-brush end of tapering
  bristle lanes, the middle band solid so the comparison is exact); the mix hex
  fades in. The bucket sinks away and the score ring pops in right under the card: count 0 -> score, ease-out
  (1 - (1-t)^3.4, 0.7-1.8 s), ring color: gold 100 / mint 90+ / sky 70+ / dim < 70, verdict under the number.
  100: number pop + success haptic + confetti (40 paper bits in paint colors) + 8 gold stars + a burst at the seam.
  90-99: pop + 4-6 sparkles + medium haptic. 70-89: light haptic. < 70: calm, nothing.
- Friend's / bot's / replayed round (`runReveal`, ~2.5 s): card slides to their target ("ALEX'S TARGET" | "ALEX'S MIX"),
  the wet brush sweeps their stroke (0.45 s), their score ring counts (0.85 s). No recipe shown. Then (my turn) the
  YOUR TURN pill beat (0.85 s) and my round: the card slides out/in, my target paints in left->right, the bucket rises
  empty, pots spring up staggered.
- Lab autoplay playing MY seat: the bot's paints go in instantly, then the normal stir/brush/score.
- Round summary (resting screen = card + score ring): once both players have played a round, a line under the ring
  "ROUND 1   You 96 · Alex 88" (seat colors, better score bold) — only where it fits above `panelZone` (not on SE;
  the HUD shows the averages and "R1 96 · R2 88" anyway).
- Last move: after the score, 1.0 s, then the GAME OVER card: rows R1-R3 x players (tiny touching target|mix chip +
  score; better score bold, 100 gold), AVERAGE (winner gold; one decimal when the rounded averages tie but the sums
  don't), the winner's column lane in the seat color + burst; DRAW.
  Kept above `panelZone` + 40.
- Layout (`layoutStage`): card at the top of `playArea` (height 20% of it, 106-134), pots + buttons at the bottom,
  bucket width = min(66% width, 270, free height / 1.22) standing behind the pots; the can sits under the card; score ring
  just under the card and above `panelZone`. Verified iPhone SE in iMessage (`-labFrame 375x667 -labTopInset 70`) and
  a 6.1"/6.7" phone, Dusk + Daylight.
- A relayout mid-animation settles on the resting screen and releases the host's completion (`pending`).

## Break pass (adversarial review) — `Tests/ColorMixerBreakTests.swift`
Measured on 2,400 targets (400 matches); all asserted:
- Look-alike pixels never score low: 45k pairs with ΔE00 < 2.5 (random sRGB neighbours + near-recipes), lowest 97.
- Different-looking never scores high: 21k mixes scoring > 90 are all within OKLab 0.053, ΔL* 6.2, hue 16.8° (C > 20);
  every one of 1.4k pairs with OKLab > 0.09 scores <= 90.
- No universal recipe: the best single color over the whole sRGB cube (#737575) averages 28.9; mid grey 18.7, brown
  22.1, "everything" 21.9. A pure paint never beats 76 on a target (white 57, black 67).
- Precision: the tightest single-paint tolerance for 90+ is ±18%; a 0.3 ml slip of every paint is fine at <= 56 ml
  (median 6 ml); scaled so the smallest paint is 1 ml, one tap (0.1 ml) more/less of any paint keeps 90+.
- Leniency: 6.4/6.5 vs 6.2/6.3 (or crossed 6.3/6.2) = 100 for every pair of paints; every paint ±3% in all sign
  patterns on 1,200 targets: lowest 98.
- Gamut: 102/2,400 targets touch a clipped channel, ±3% there still >= 95 (lowest 100); along every two-paint line the
  largest ΔE00 between 0.5% steps is 1.73 (no clipping jumps). Hue arcs hold for all pairs/triples (red+blue never
  green, yellow+blue never red, tints/shades stay in their family); R+Y+B is never more vivid than the best two;
  greys C < 1.5.
- Rules: duplicated / stale / future / copied moves, tampered states, hostile JSON, extreme-but-legal matches; bot
  deterministic, 240 rounds in 71...99.
Fixed in this pass: Reset while the old paint drained (0.4 s) swallowed the next pour visually (it landed in the
draining puddles and vanished with them while the ml labels kept it) -> the old paint now drains as a detached snapshot
and the bucket is empty at once (`-colorMixerDemo reset`); a corrupted stored pour (NaN / over-full) is clamped so it
can't produce an illegal move; the pot hit areas no longer reach 4 pt into the Reset/MIX row. Visual: vortex stir
(spiral marbling bands wind up in the poured colors while the mix front grows from the middle as an organic blob),
dry-brush stroke end (tapering bristle lanes + flecks + edge skips, solid middle band), soft additive glow under the
pouring pot (was a flat olive ellipse), impact mound + bigger splash crown at high flow, faint wall shade on the back
edge of the paint, ring areas now follow the poured volumes inside the rim (a big first pour of white was hidden).

## DEBUG flags (Lab)
- `-colorMixerDemo pour|bucket|mix|stroke|score|perfect|low|reset|reveal|final` (+ `-colorMixerFreeze YES` to hold the key frame,
  or `-colorMixerFreezeAt T` seconds after launch-layout): pour = yellow pouring at full flow over red/blue; bucket =
  five paints as rings; mix / stroke / score = a decent mix of the round's target (stir / brush mid-stroke / final
  score); perfect = the exact recipe -> 100 + confetti; low = a clearly wrong mix (< 70); reset = Reset then an
  immediate pour (the new paint must stay); reveal = the friend's bot round (then the YOUR TURN beat:
  `-colorMixerFreezeAt 3.75`); final = bots finish -> table. Demos set the stage state directly (the Lab HUD keeps the
  real step-0 match). Freeze = `world.speed = 0` + the update loop stops.
- Add `-seed c0ffee` for the same match on every launch (comparable shots).
- Examples: `tools/run_lab.sh -game color-mixer -colorMixerDemo perfect -colorMixerFreeze YES`,
  `... -labFrame 375x667 -labTopInset 70`, `... -themeMode daylight`, `-auto YES` (full bot match incl. stir/brush).

## Ideas / not done
- Sound (pour glug, stir, brush swish) — no audio layer in the app yet.
- A "best match" record per player (RecordBook) and a practice mode.
- Icon is drawn on the dusk tile in both modes (like TimeTap).

## Sound (feature/sound)
- Music: "studio" (lo-fi) from the start of my round (0.4), 0.6 while it mixes, back to 0.35 after the score; also
  under a friend's reveal. The host fades it on the Send card.
- Effects: a splash when a pot starts pouring and a pour sound every ~0.3 s (louder / lower as the flow ramps up),
  reset = whoosh, MIX = tap, two stirs, the brush dips (small splash) and swishes, soft ticks every 5 points while the
  score counts up (rising), 100 = fanfare + glitter, 90-99 = glitter, 70-89 = soft chime, < 70 = calm.
