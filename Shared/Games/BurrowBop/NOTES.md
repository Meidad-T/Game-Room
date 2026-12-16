# Burrow Bop — working notes

Arcade "bop the mole" duel (id `burrow-bop`, category arcade, rulesVersion 1, accent 0xF2B43A marigold, Daylight yes).

## Files
- `BurrowBopRules.swift` — State/Move, turn order, mole schedule, the shared scorer (`Play`, `target`), `TapLog`, bot.
- `BurrowBopGame.swift` — descriptor + icon (a mole peeking out of its burrow on the dusk tile, two sparkles).
- `BurrowBopArt.swift` — RENDERING ONLY: palette (Dusk / Daylight), room, cabinet, marquee, screen meadow, burrows
  (back / front lip / crop mask), moles (normal / gold / sleepy, idle + bopped faces), paws, mallet, sparkle, 7-segment
  digits, inset panels, cards, START button.
- `BurrowBopStage.swift` — layout, round runner (intro / countdown / live / replay / summary / board), burrow node
  (`BurrowBopBurrow`), 7-segment panel (`BurrowBopDisplay`), anti-redo store (`BurrowBopRoundStore`).
- `Tests/BurrowBopTests.swift` — 13 tests (schedule, fairness, validate, scoring, TapLog, bots, live == apply, store,
  worst-case URL, contract).

## Rules (as implemented)
- 2 seats, 4 steps, each step = ONE 20 s round = ONE Move. Order (`R.order`): R1 seat 0, R1 seat 1, R2 seat 1,
  R2 seat 0 (seat 1 plays both of its rounds in one turn). After step 4 the higher total wins, equal = draw.
- Round 1 "Easy": 16 single moles ~1.2 s apart, up 900-1250 ms, 2 gold, never more than 2 up (mostly 1).
  Round 2 "Frenzy": 32 moles in 16 waves of 1/2/3 (4/8/4, shuffled), waves accelerate (~1.5 s -> ~0.9 s apart),
  up 450-750 ms, 4 gold, 3 sleepy, at most 3 up at once. Gold stays up 3/4 as long, sleepy 150 ms longer.
  First mole is always normal. Same hole: 150 ms rest between pops (no overlap). Everything ends by 19 900 ms.
- `schedule(seed, round, seat)` = pure function of the seed (`SeededRandom(seed, stream: 0xB0B0 + round*16 + seat)`),
  integer math only. FAIR: both seats get identical counts (pops / gold / sleepy) and the same timing distribution, but
  their own holes and times (the replay can't be memorised).
- Values: normal +1, gold +3, sleepy (nightcap, closed eyes) -2.
- Move `{r, t, h}`: r = step it belongs to, t = tap times (ms since the round started), h = hole tapped (0-2 back row
  L->R, 3-5 front row). validate: game not over, step in range, right seat, r == step, equal lengths <= 160, every
  t in 0...20000, every h in 0..<6, >= 25 ms between any taps (so strictly ascending), >= 60 ms on the same hole.
  Range checks before any subtraction (no traps on Int.min / Int.max).
- Hit = `target(t, hole)`: the not-yet-bopped pop in that hole with `upMs + 90 <= t <= downMs + 60` (90 ms human
  reaction floor = anti-cheat; too-early taps are misses). `Play.tap` books it (score, hits, golds, decoys, taps).
  `apply` runs `Play` over the move; the stage runs the SAME `Play` live and during replays, so the live score always
  equals the rules' score (`testLiveScorerEqualsApply`; the replay also prints a DEBUG line if they ever differ).
- `TapLog` (shared by stage + bot) turns raw finger taps into a valid list: two thumbs in the same frame -> the second
  tap is nudged +25 ms; a repeat on the same hole within 60 ms, anything after 20 s or past 160 taps is dropped.
- Scoreboard: totals; detail "R1 12" / "R1 12 · R2 18"; status "Round 1 · Easy" / "Round 2 · Frenzy" / "Game over".
  Custom fingerprint includes every tally field.
- Bot: per good mole hit chance 65-80 % (per round), reaction 220-480 ms; sleepy tapped 12 %; ~8 % stray taps.
  Contract: 40 matches, longest URL 713 chars. Worst case (160 taps in all 4 rounds): 3072 chars (< 5000).

## Anti-redo (aborted round)
Color Contest persists the round START time so reopening doesn't reset its 90 s. A 20 s reflex round needs more: a
player must not be able to quit a bad round and get a fresh one. Chosen: from GO on, the round's taps are saved after
every tap in UserDefaults (`burrowBop.liveRounds`, key `"<seed>.<step>"` -> `{t, h, r, at}`). If my turn opens and an
entry exists (Messages collapsed, app killed, input taken away mid-round), the stage shows "ROUND INTERRUPTED · Taps
so far count: N pts" and submits the recorded taps 2.2 s later (time counts as expired). Entries are removed when an
own move for that step is animated, and pruned after 3 days. Closing during the 3-2-1 countdown (before GO) is free:
nothing about the moles has been shown yet. Backgrounding the app pauses the SKView, which simply pauses the round
clock (moles are on the same clock, so a pause gives no advantage).

## Stage
- Layout: a cabinet as wide as the play area (side margins 7 pt), screen bottom just above the panel zone (+16) when
  there's room (min screen 220 pt), screen height <= 1.05 x width — extra height on tall phones becomes room wall above.
  The control deck + base sit in the panel zone (the Send / result card covers them after the turn) and run down to
  the scene bottom (decor only behind the home indicator).
- Cabinet (2.5D from flat planes): darker side panels with a thin marigold T-molding, lighter front face, marquee in a
  darker frame with its underside strip, screen recess = 4 planes (top darkest, sides mid, sill lightest), bezel,
  slanted control deck (wider toward the viewer) with joystick, two buttons and a START button (pulses on the intro),
  deck lip, recessed lower body with a coin door and two warm coin-slot lights, kick plate.
- Marquee: warm cream panel, tiny bulbs on both edges, "BURROW BOP" in black-weight SF Pro, slanted, kerned.
- Screen: dark display bar (TIME left, SCORE right, "ROUND 1 / EASY" between) over a tiny meadow (Dusk: stars,
  horizon glow; Daylight: sky + cloud), two hill layers, mowed lanes, faint scanlines + vignette.
- 7-segment digits drawn in code (`BurrowBopArt.digit`): slight italic, unlit segments at 9 %, lit ones with a soft
  glow. TIME amber, rose for the last 5 s (bump each second, selection haptic for 3-2-1); SCORE mint (bump on hits).
- Burrows: 2 rows x 3, back row 0.86x and closer together. Each = back (mound + dark opening with a lit far wall),
  SKCropNode (mask = everything above the opening's near edge) holding the mole, front lip (near half of the mound ring,
  two grass tufts), paws resting on the rim when fully up.
- Moles: rounded body, one side shade, belly, muzzle, nose, dot eyes, blush, two teeth. Gold = warm gold + sparkles
  (+ a twinkling sprite). Sleepy = lavender, closed eyes, "z z", blue nightcap with cuff and pom-pom, no teeth. Bopped
  = squeezed > < eyes. Heights are a pure function of the round clock (ease-out-back rise 150 ms, small wobble,
  120 ms duck; bopped: squash 40 ms, sink after 120 ms), so replays and Skip look identical.
- Hit: flat coral mallet swings in around its handle end (mirrored on the right half), +1 / +3 / −2 popup, three
  dizzy sparkles, small dust (gold: golden) burst; haptics medium / heavy / warning. Miss: tiny dust puff. Taps outside
  any burrow just whiff the mallet (not recorded).
- Touch zones: the burrow + the mole body above it; nearest mole center wins. `isMultipleTouchEnabled` (two thumbs).
- Flow: intro card (round, EASY/FRENZY, one line, legend of mini moles with values, blinking TAP TO START) -> tap
  anywhere -> 3 · 2 · 1 · GO! (badges) -> live -> TIME! -> submit -> summary card (count-up points, hits / gold / sleepy,
  1.9 s). Friend's (or Lab bot's) round: "<NAME>'S ROUND" banner -> replay -> TIME! -> summary. Final move -> board card
  (GAME OVER, YOU WIN / NAME WINS / DRAW, R1 / R2 / TOTAL per player). Waiting -> board card ("NAME'S TURN").
- Room: Dusk = deep blue-violet wall, darker wainscot, warm string lights (only if there's wall above the cabinet),
  marquee light spill, floor + contact shadow. Daylight = pale blue -> cream wall, mint wainscot, pastel bunting,
  light-oak floor, pink cabinet, the screen stays dark-framed.

## DEBUG flags (Lab)
- `-burrowDemo easy|frenzy` — my turn shows a replay of a bot round (never submits); `-burrowFreeze S` freezes it S s
  into the round. `hit` = Frenzy frozen right after a hit while a gold and a sleepy mole are up (auto-picked).
  `replay` = Frenzy as the friend's round. `countdown` (frozen on "2"), `summary`, `interrupted` (no auto-submit),
  `board`.
- `live` — the REAL live path: intro -> countdown -> a bot finger taps the burrows through `liveTap` (touch zones,
  TapLog, store, live scorer) -> TIME! -> real `submit` -> host -> summary. Checks live score == rules (HUD detail).
- `-burrowSpeed X` — replays X times faster (quick `-auto YES` runs).
- Examples: `tools/run_lab.sh -game burrow-bop -burrowDemo hit -seed 51`, add `-themeMode daylight`, or
  `-labFrame 375x667 -labTopInset 70` for the iPhone SE iMessage frame.

## Gotchas
- The host sets `ignoresSiblingOrder = true`: every label on a card / every popup shadow has an explicit zPosition
  (`text()` puts labels at z 2). Without it the translucent card drew over its own text.

## Verified (shots in re/shots/)
- `burrow_easy_dusk` (Easy, gold hit), `burrow_frenzy_hit` (Frenzy: gold + sleepy up, mallet bonks a normal mole, +1),
  `burrow_day_mid` (Daylight Frenzy), `burrow_se_intro` (iPhone SE iMessage frame, intro card — taken before the z fix,
  so its text looks faded), `burrow_auto_final` (SE frame, `-auto YES` full match -> GAME OVER board + result card),
  `burrow_live_summary_day` (live path -> summary + "Turn complete").
- Not shot: countdown, interrupted, waiting board, Daylight SE.

## Check on a device
- Feel of the reaction window / mole times (Easy 0.9-1.25 s, Frenzy 0.45-0.75 s, gold 3/4 of that), touch zone size on
  the SE, two-thumb taps, haptics density in Frenzy, and the interrupted flow (collapse Messages mid-round, reopen).
