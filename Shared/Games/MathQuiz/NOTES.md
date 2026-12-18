# Math Quiz — working notes

Status: first version done (rules, generation, stage, art, tests, Lab demos). `id` "math-quiz", category `.new`
(sortKey 5), `revealsScoresInBubble: true` (the time to beat is part of the fun), `supportsDaylight`, accent hot pink
0xFF4F9A, rulesVersion 2 (2 = creator-chosen levels).

## Rules (MathQuizRules)
- **Level (creator's choice)**: like Color Contest's round count, the match's FIRST move carries `d` (0 Easy / 1 Medium /
  2 Hard; required there, `validate` rejects anything else incl. Int.min/max), every later move must NOT carry it
  (even the same value). `apply` stores it in `State.level` (`defaultLevel` = Medium before the first move); the first
  move's taps are checked against the questions of its own `d`. It sets the templates of every round for both seats;
  the friend never picks. Scoreboard status "Round 2 of 2 · Hard" / "Game over · Hard" (no level before the first move).
- 2 seats, 2 rounds x 5 questions, strict alternation, ONE Move per turn = the whole 5-question round:
  R1 s0, R1 s1, R2 s0, R2 s1 (`step` 0...3; round = step / 2, seat = step % 2). Lowest total wins; equal = draw.
- Question time = ms from the options appearing to the first CORRECT tap (rounded to hundredths, so the shown round
  times always add up to the shown total) + 2 000 ms per wrong tap before it. No correct tap by 20 000 ms = 20 000 ms +
  its penalties ("time's up"). State keeps per [seat][round][question] `ms` (-1 = not played), `wrong`, `solved`.
- Generation (deterministic, `SeededRandom` only):
  - Slots: per level + round the seed shuffles that round's 5 templates (`levelKinds[level][round]`, each template in
    exactly one place) and draws each slot's `op2` (+ / −) variant, the SAME for both seats (stream 0x3A7100 +
    level*16 + round). Round 2 is a little harder than round 1 at every level. Integers only, answers 1...~450, no
    negatives (also not mid-way), exact divisions. Values use the usual precedence (`evaluate`: × ÷ first, then + −,
    left to right); the tokens read left to right exactly as written.
    - Easy R1: round fives/tens to 50-150 (55 + 45), round tens (110 − 10), 2-6 × 2-6 (5 × 6), by 10 / 5 / 2
      (110 ÷ 10, 40 ÷ 5), a 1-digit to 101-196 without a carry (3 + 104, either order). R2: 2-digit + 2-digit without
      a carry (34 + 25), without a borrow (68 − 23), 2-9 × 2-5 (7 × 4), by 2-5 (18 ÷ 3), round tens 100-390 + 11-59
      (240 + 36). ("110: 10" in the owner's brief may mean ÷ — both are in.)
    - Medium (= the original game minus the three-number question): R1 47 + 28, 82 − 37 (borrows), 3-9 x 4-9 (7 x 8),
      exact 9-90 ÷ 3-9 (81 ÷ 9), teen x 3-7 (14 x 6). R2 186 + 147, 312 − 147, teen x teen (13 x 15), division with a
      divisor or quotient >= 11 up to 256 ÷ 16, 21-39 x 3-9 (24 x 6).
    - Hard (three numbers, every question): R1 17 + 15 + 6, 7 x 8 ± 9 (product first), 25 + 6 x 7 / 90 − 6 x 7
      (x first), 84 − 27 + 15 / 45 + 28 − 19, 3 x 4 x 6 (2-4, 3-9, 2-6 any order). R2 47 + 38 + 26, 17 x 4 − 31 /
      13 x 6 + 27, 12 x 7 x 3 (11-15 x 2-9 x 2-3), 96 ÷ 8 + 15 / 50 − 72 ÷ 8 (÷ first), 250 − 7 x 8 / 150 + 7 x 8.
      Max ~405.
  - Operands: each seat its own (stream 0x3A7200 + level*16 + round*2 + seat); seat 1 re-rolls a slot until it differs from seat
    0's, so a friend's replay never shows your numbers (same difficulty, different questions).
  - Options: answer + 2 distinct distractors >= 1 within max(20, answer / 2): tens slips (±10), ±1/±2, neighbouring
    table products (± either factor; for a x b x c ± a pair's product), ±5 for the round Easy sums, swapped digits,
    the order-of-operations slips (strict left to right, a x (b ± c)) when they land close; shuffled per question
    (stream 0x3A7300 + level*16 + round*2 + seat).
- Move `{r: step, t: [[option, ms, option, ms, ...] x 5], d: level (first move only)}`. `validate`: game running, well-formed state, right seat,
  `r == step`, exactly 5 entries, each: even length <= 6, option 0...2, ms 0...20 000, first tap >= 250 ms (human floor),
  strictly ascending, each option at most once, nothing after the correct tap (so the correct one is last if present).
  Comparisons only — never traps on Int.min/Int.max (contract fuzz + own tests).
- Scoreboard: total seconds "9.82", detail "R1 9.82" (last round played), status "Round 2 of 2" / "Game over".
- Bot: per question 0.7 s up to 2.2 s (Easy R1) ... 5.0 s (Hard R2) (+1 s R2, +0.9 s per level), 14% a wrong tap first
  (+0.35-1.5 s). As the creator it picks a random level (`botMove(..., level:)` forces one for the Lab). Always valid.

## Anti-cheat / honesty
- **Tap timings are self-reported** (like every timing game without a server): the phone measures `touch.timestamp -
  options shown` and sends the ms. The receiver only range-checks (250 ms floor, 20 s cap, order, options) and re-scores.
  A modified client could send fast perfect taps; it can't change the questions (seed), the scoring, or claim a result.
- The level can't be re-picked after seeing questions: it is locked when the first question starts (stored with the
  taps, below) and the interrupted first round is submitted with THAT level.
- Anti-redo: the round is committed when its first question starts. From then on the taps are saved after every tap in
  `UserDefaults` "mathQuiz.liveRounds" ["seed.step": {t, at, d}] (`MathQuizRoundStore`). If my turn opens with an entry for
  that step and no live round in this stage (Messages killed mid-round), the round is NOT offered again: "ROUND
  INTERRUPTED" card -> after 2.2 s the stored taps are submitted (`interruptedMove`): answered questions count, the rest
  (incl. the one in progress, keeping its wrong taps) are time's up. A damaged entry degrades to "time's up". Closing
  during the intro / countdown is free (nothing written before the first question). Entries are removed when an own move
  for that step is animated; > 7 days pruned on write.
- Within a live stage the question clock keeps running if Messages collapses (taps resume when it comes back).

## Stage (MathQuizStage + MathQuizArt)
- Level picker (creator, match's first round, before the intro): glass card "CHOOSE THE LEVEL" / "For both of you,
  every round", three big pills (Easy mint, Medium azure, Hard tangerine-red; just the name, 23-26 pt — no example
  questions since the sound pass). The chosen pill is solid with a darker lift + white check, the
  others tinted 20% with an empty ring; tap = select (spring + selection haptic), white "Start" button -> normal intro.
  Default = the creator's last pick (`mathQuiz.level`), Medium at first. Leaving before the first question = nothing
  committed (the picker shows again next time). Fits SE in iMessage (pills 54-70 pt by height).
- Level badge (small pill in the level color): above "ROUND 1" in the intro, above the progress dots in the header,
  next to the round card title ("ROUND 1 · YOU [HARD]", also the friend's recap) and next to "GAME OVER".
- Scene: quiz room. Dusk = deep violet gradient, soft magenta glow behind the question, warm low glow; Daylight = pastel
  lilac -> peach with a white haze. ~10 flat rounded + − × ÷ glyphs (palette colors, 20% / 28%) drift and tilt slowly.
- Header (top of playArea): TIME (current question incl. penalties, mono rounded digits) · progress dots 1-5 (current =
  ring + gentle pulse, done = mint, rose if it had a penalty / time's up) · TOTAL (round total, gold).
- Question: SF Pro Rounded BLACK tokens, each its own color (first number coral, operator gold, second number sky, third
  number lavender, "= ?" mint). Tokens are white textures with one flat soft shade, tinted via `colorBlendFactor` (so
  "everything turns green/red" is a colorize). Size fits the width for both "13 × 15 = ?" and "13 × 15 = 195"
  (<= 112 pt, ~50% of the question zone).
- Build: boom, boom, boom — one token per beat (0.29 s; 0.24 s for multi-step), "= ?" as the last beat; spring pop with
  overshoot + a small burst in the token color + light haptic; then the 3 tiles pop up (stagger 0.05 s) and the clock
  starts the moment they appear (taps < 250 ms after are ignored: still popping in).
- Tiles: tangerine / violet / azure rounded tiles (never green/red), flat darker shade below for lift, big white rounded
  digits; >= 72 pt tall (72-100), in a row; above `panelZone` whenever the screen allows (SE in iMessage verified).
- Right: tile + question turn mint, "?" becomes the answer (tokens re-center), the question pops, soft mint glow behind +
  glyphs flash mint, confetti, success haptic, dot fills, "+1.84" pops and flies into TOTAL (counts up), after ~1 s the
  question + tiles slide out left and the next builds. Wrong: tile flashes rose then stays dimmed (muted) and locked,
  question flashes rose with a gentle 0.28 s shake, "+2 s" pops and floats up, the clock jumps +2.00 in rose, warning
  haptic; keep trying. Time's up (20 s): the answer shows in gold, "TIME'S UP", +20 s flies into the total.
- Intro per round (automatic, ~0.35 s after the turn opens; after a friend's reveal first a "YOUR TURN" beat): "ROUND 1"
  (gold) + "5 QUESTIONS · FASTEST WINS" / "BIGGER NUMBERS" + "Wrong answer = +2 s" + the friend's time for this round
  (or your total so far) -> READY? -> 3 · 2 · 1 (one real second each) -> GO! -> question 1. Taps before the countdown
  run that part 3x faster ("Tap to speed up").
- Own round done -> `submit` -> `animate` shows the ROUND card: 5 rows (number dot, "13 × 15 = 195", "+2 s" /
  "time's up", time; on SE width a long R2 question shrinks to make room for "time's up +4"), ROUND TIME in gold (counts up), match total (R2) or the other player's time. Friend's / bot's
  round = the same card as a recap (rows tick in 0.2 s apart, total counts up, ~2.2 s), then my intro. The card's
  completion runs on the scene, so a relayout mid-recap only rebuilds it statically.
- GAME OVER card: names, R1 / R2 / TOTAL per player (better value bold), winner column tinted in the seat color, winner
  total gold + burst, "YOU WIN · LOWEST TIME" / "DRAW · SAME TIME". Kept above `panelZone`.
- Icon: "7×8" in bubbly coral/gold/sky digits over three little answer pills (middle one mint) on `GameArt.duskTile`.

## DEBUG flags (Lab)
- `-mathQuizDemo picker|pick|intro|question|answers|correct|wrong|summary|reveal|final`, `-mathQuizFreeze YES`,
  `-mathQuizLevel 0|1|2` (the creator's level in every demo + the picker's default): `picker` (the level card), `pick`
  (taps Hard then Start through the real hit tests; freeze holds the intro title with the badge),
  `intro` (freeze: holds the ROUND title), `question` (freeze: stops mid-build after the second number), `answers`
  (freeze: clock stopped at ~1.8 s), `correct` / `wrong` (a simulated right / wrong tap; freeze pauses the scene a moment
  later to hold the green / red frame), `summary` (own round card with one penalty), `reveal` (friend's recap, then the
  YOUR TURN intro), `final` (bots finish -> GAME OVER). Demos never write the anti-redo store; the Lab HUD above still
  shows the real match.

## Ideas / not done
- "Watch replay" of the friend's round question by question (their taps in real time) — the recap card shows their
  questions and times instead.
- Sound (a pop per token, a ding / buzz) would add a lot; the app has no audio layer yet.

## Sound (feature/sound)
- Music: the core "quiz" track. A calm bed (0.2) comes in with the ROUND title, 0.3 on READY?, then every question
  restarts the build at 140 BPM / 0.38: while the clock runs it climbs to every layer in ~8 s and to 162 BPM over the 20 s
  (pushed 4x a second, `updateSound`); a right answer drops it to 0.3, time's up to 0.25; it fades out when the round is
  submitted (the host fades it on the Send card anyway).
- Effects: picker select (pitch per level) / Start tap, intro whoosh, 3-2-1 ticks + GO chime, a soft pop per question
  token (rising), correct (panned to the tile) / wrong ("buh-buh"), tick-tock every half second in the last 5 s (louder
  as it runs out), round card: a tick per row, then the round-end fanfare (`.win`, 0.75) on my own round — a friend's
  recap and the match's last round (the result card plays win / lose) get a sparkle.
