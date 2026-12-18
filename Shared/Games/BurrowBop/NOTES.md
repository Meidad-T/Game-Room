# Burrow Bop — working notes

Arcade "bop the mole" duel (id `burrow-bop`, category `.new`, rulesVersion 2, accent 0xF2B43A marigold, Daylight yes,
`revealsScoresInBubble: true` — score-attack: the live bubble shows the friend's score and the final "You win" / "You
lost" right away).

## v2 (rulesVersion 2) — what changed from v1
9 burrows (3 x 3), rounds "Fast" + "Frenzy" (much faster, way more moles), new traps hedgehog (-3) and bomb (-5) next to
the sleepy mole (-2), strict alternation (one round per turn), 200-tap cap, the friend's round opens on a score REVEAL
card (replay on request). v1 messages are refused by v2 phones (rules version), as intended.

## Files
- `BurrowBopRules.swift` — State/Move, turn order, mole schedule, the shared scorer (`Play`, `target`), `TapLog`, bot.
- `BurrowBopGame.swift` — descriptor + icon (a mole peeking out of its burrow on the dusk tile, two sparkles).
- `BurrowBopArt.swift` — RENDERING ONLY: palette (Dusk / Daylight), room, cabinet, marquee, screen meadow, burrows
  (back / front lip / crop mask), moles (normal / gold / sleepy, idle + bopped faces), hedgehog, bomb (+ `fuseTip`),
  explosion puff, paws, mallet, sparkle, 7-segment digits, inset panels, cards, START button.
- `BurrowBopStage.swift` — layout, round runner (intro / countdown / live / replay / summary / reveal / board), burrow
  node (`BurrowBopBurrow`, incl. the bomb's flickering fuse spark), 7-segment panel (`BurrowBopDisplay`), anti-redo store
  (`BurrowBopRoundStore`).
- `Tests/BurrowBopTests.swift` — 15 tests (schedule counts per kind / caps / fairness, Frenzy busier + accelerating,
  validate incl. 9 holes + 200 cap, scoring incl. hedgehog + bomb, alternation, descriptor reveal flag, TapLog, bots,
  live == apply, store, worst-case URL, contract).

## Rules (as implemented)
- 2 seats, 4 steps, each step = ONE 20 s round = ONE Move = one turn. Order (`R.order`, strict alternation): R1 seat 0,
  R1 seat 1, R2 seat 0, R2 seat 1. After step 4 the higher total wins, equal = draw. Seat 1 finishes the match, so seat 0
  gets the final "You win" / "You lost" bubble.
- Holes: 0-2 back row, 3-5 middle, 6-8 front (left to right).
- Final tuning (`profile`):
  | | Round 1 "Fast" | Round 2 "Frenzy" |
  |---|---|---|
  | pops | 44 = 32 waves (20 x 1, 12 x 2), evenly spaced ~0.57 s | 80 = 35 waves (8 x 1, 13 x 2, 10 x 3, 4 x 4), accelerating ~0.8 s -> ~0.27 s apart (`accel` 2) |
  | moles / gold | 40 incl. 4 gold | 70 incl. 7 gold |
  | traps | 4: 2 sleepy, 1 hedgehog, 1 bomb | 10: 4 sleepy, 3 hedgehog, 3 bomb |
  | time up | 0.50-0.80 s | 0.30-0.50 s |
  | max up at once | 3 | 5 |
  | waves | first 0.7 s, last start 18.5 s, jitter 90 ms, 60-140 ms between moles of a wave | first 0.5 s, last start 18.6 s, jitter 60 ms, 40-90 ms |
  Gold stays up 4/5 as long; sleepy + hedgehog +150 ms, bomb +200 ms (traps linger). First pop is always a normal mole.
  Same hole: 150 ms rest between pops. Everything ducks by 19 900 ms (rise times clamped to <= 19 680). Measured over
  300 seeds: up-at-once time share R1 0/1/2/3 = 10/45/37/8 %, R2 0/1/2/3/4/5 = 22/25/27/17/7/2 %; shortest pop 400 ms
  (R1 gold) / 240 ms (R2 gold). Perfect round: R1 48, R2 84.
- `schedule(seed, round, seat)` = pure function of the seed (`SeededRandom(seed, stream: 0xB0B0 + round*16 + seat)`),
  integer math only. FAIR: both seats get identical counts per kind (normal / gold / sleepy / hedgehog / bomb) and the
  same timing distribution, but their own holes and times (the replay can't be memorised).
- Values: normal +1, gold +3, sleepy (nightcap, closed eyes) -2, hedgehog (quills, grumpy brows) -3, bomb -5.
- Move `{r, t, h}`: r = step it belongs to, t = tap times (ms since the round started), h = hole tapped (0..<9).
  validate: game not over, step in range, right seat, r == step, equal lengths <= 200, every t in 0...20000, every h in
  0..<9, >= 25 ms between any taps (so strictly ascending), >= 60 ms on the same hole. Range checks before any
  subtraction (no traps on Int.min / Int.max). Absolute times (no delta encoding needed): worst case 4 x 200 taps =
  3889 chars (< 5000).
- Hit = `target(t, hole)`: the not-yet-bopped pop in that hole with `upMs + 90 <= t <= downMs + 60` (90 ms human
  reaction floor = anti-cheat; too-early taps are misses). `Play.tap` books it (score, hits, golds, traps, bombs, taps).
  `apply` runs `Play` over the move; the stage runs the SAME `Play` live and during replays, so the live score always
  equals the rules' score (`testLiveScorerEqualsApply`; the replay also prints a DEBUG line if they ever differ).
- `TapLog` (shared by stage + bot) turns raw finger taps into a valid list: two thumbs in the same frame -> the second
  tap is nudged +25 ms; a repeat on the same hole within 60 ms, anything after 20 s or past 200 taps is dropped.
- Scoreboard: totals; detail "R1 12" / "R1 12 · R2 18"; status "Round 1 · Fast" / "Round 2 · Frenzy" / "Game over".
  Custom fingerprint includes every tally field.
- Bot: per good mole hit chance 65-80 % (per round), reaction 210-430 ms (Fast) / 180-320 ms (Frenzy); sleepy and
  hedgehog tapped 12 %, bombs 8 %; ~8 % stray taps. Average bot round ~33 (Fast) / ~57 (Frenzy).
  Contract: 40 matches, longest URL 1219 chars.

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
- Burrows 3 x 3: front width = min(23.5 % of the field width, 29 % of its height, 104); middle row 0.9x, back 0.8x;
  column pitch 33 / 30.5 / 28 % of the width; rows at 15.5 / 42.5 / 69 % of the field height; nearer rows draw on top
  (zBase 10 / 20 / 30). iPhone SE iMessage frame: front burrow ~52 pt -> touch zone ~69 x 74 pt. Horizon moved up
  (17 % from the top) so the back row sits on grass.
- Touch zones (burrow + mole body above it) of neighbouring rows overlap: a burrow with something up wins over an
  empty one, then the nearest mole center (stage only; the Move records the chosen hole).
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
- Burrows: each = back (mound + dark opening with a lit far wall),
  SKCropNode (mask = everything above the opening's near edge) holding the mole, front lip (near half of the mound ring,
  two grass tufts), paws resting on the rim when fully up.
- Moles: rounded body, one side shade, belly, muzzle, nose, dot eyes, blush, two teeth. Gold = warm gold + sparkles
  (+ a twinkling sprite). Sleepy = lavender, closed eyes, "z z", blue nightcap with cuff and pom-pom, no teeth. Bopped
  = squeezed > < eyes. Heights are a pure function of the round clock (ease-out-back rise 150 ms, small wobble,
  120 ms duck; bopped: squash 40 ms, sink after 120 ms), so replays and Skip look identical.
- Hedgehog: zigzag quill dome (one side shade, four inner quill strokes) around a cream face, pointed snout, dark nose
  tip, dot eyes, blush, grumpy brows. Bomb: flat indigo ball with one shade, lavender cap, curled fuse, coral flame + a
  flickering star sprite at `fuseTip`; no paws; bopped = fuse burnt to a stub + sooty smudge.
- Hit: flat coral mallet swings in around its handle end (mirrored on the right half), +1 / +3 popup (white / gold),
  −2 / −3 / −5 in rose, three dizzy sparkles, small dust (gold: golden, hedgehog: quill-colored) burst; haptics medium /
  heavy / warning (sleepy, hedgehog) / error (bomb). Bomb: flat explosion puff (cream on coral discs, 0.5 s), a 0.22 s
  flash over the screen (Dusk 28 %, Daylight 45 %), one gentle 3 pt nudge of the field (no shaking). Miss: tiny dust
  puff. Taps outside any burrow just whiff the mallet (not recorded).
- Touch zones: the burrow + the mole body above it; nearest mole center wins. `isMultipleTouchEnabled` (two thumbs).
- Flow: intro card (round, FAST/FRENZY, one line, legend of all 5 kinds with values, blinking TAP TO START) -> tap
  anywhere -> 3 · 2 · 1 · GO! (badges) -> live -> TIME! -> submit -> summary card (count-up points, hits / gold / traps,
  1.9 s). Final move -> board card (GAME OVER, YOU WIN / NAME WINS / DRAW, R1 / R2 / TOTAL per player). Waiting -> board
  card ("NAME'S TURN").
- Friend's round = REVEAL (inside `animate`, input still off): card "<NAME> · ROUND n", big points in their seat color
  counting up over 1.5 s (the cabinet SCORE counts with it), a R1 / R2 / TOTAL table for both players (their new round
  + total count up too), a "WATCH REPLAY" pill and a blinking "PLAY ROUND n ›" ("PLAY ›" on narrow cards, "RESULTS ›" on
  the final move). Watch replay -> the old full replay ("<NAME>'S ROUND" banner -> 20 s -> TIME! -> summary; the host's
  Skip speeds it 8x). A tap anywhere else (after 0.35 s), or 4.5 s after the count-up, continues: completion -> host
  turns input on -> my intro (or the board after the final move). The touch is handled in `touchesBegan` before the
  `isInputEnabled` guard (phase `.reveal` only). Lab bot rounds of MY seat still replay in full.
- Room: Dusk = deep blue-violet wall, darker wainscot, warm string lights (only if there's wall above the cabinet),
  marquee light spill, floor + contact shadow. Daylight = pale blue -> cream wall, mint wainscot, pastel bunting,
  light-oak floor, pink cabinet, the screen stays dark-framed.

## DEBUG flags (Lab)
- `-burrowDemo fast|frenzy` — my turn shows a replay of a bot round (never submits); `-burrowFreeze S` freezes it S s
  into the round. `hit` = Frenzy frozen right after a hit while a gold mole, a bomb and a hedgehog are up (auto-picked,
  searches nearby seeds; the freeze comes late in the round, wait ~25 s). `reveal` = the friend's first round as it
  opens on my phone (bots played the steps before).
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
- v2: `burrow2_frenzy_hit` (Dusk Frenzy: gold + 2 bombs + hedgehog up, mallet bonks a back-row mole, +1),
  `burrow2_day_se_mid` (Daylight Frenzy, SE iMessage frame), `burrow2_reveal_se` (friend's round reveal, SE frame),
  `burrow2_se_intro` (intro legend with all 5 kinds, SE frame), `burrow2_live_summary` (real live path -> summary 40
  pts: 34 hits, 4 gold, 1 trap = live scorer), `burrow2_auto_final` (SE frame, `-auto YES -burrowSpeed 6` full match
  -> reveals auto-continue -> GAME OVER board + "You win!" card for seat 0).
- Not shot: bomb explosion puff/flash mid-animation, countdown, interrupted, waiting board, final-move reveal.

## Check on a device
- Feel of the reaction window / mole times (Fast 0.5-0.8 s, Frenzy 0.3-0.5 s, gold 4/5 of that — Frenzy golds are
  meant to be hard), touch zone size on the SE (3 x 3), two-thumb taps, haptics density in Frenzy (up to 5 moles), the
  bomb flash strength, the reveal's 4.5 s auto-continue (long enough to read?), and the interrupted flow.

## Sound (feature/sound)
- Music: "arcade" during a round (live and replayed): calm bed at the countdown, FAST 140 BPM / 0.55, FRENZY
  158 BPM / 0.72, every layer for the last 5 s; fades on TIME! (a low chime).
- Effects: countdown ticks + GO, a soft pop per mole as it rises (panned to its burrow, gold higher, bomb lower,
  quieter in Frenzy), bonk on a mole (gold + glitter), traps = a muffled bonk + soft "buh", bomb = a soft low boom
  (deep bonk + low splash, no blast), a mallet thump on empty dirt, ticks on the last 3 seconds.
