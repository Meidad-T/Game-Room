# TimeTap — working notes

Status: first version done (rules, stage, art, tests, Lab demos). `id` "time-tap", category `.new`,
`revealsScoresInBubble: true` (the live bubble shows the friend's total and the final "You win" / "You lost" at once —
knowing the score to beat is part of the fun), `supportsDaylight`, accent violet 0xB066F5, rulesVersion 3
(v3: two visible rounds + a hidden tiebreaker only on a tie; v2: random 0.50-15.00 s targets).

## Rules (TimeTapRules)
- 2 seats, 2 regular rounds, strict alternation, one Move per turn: R1 s0, R1 s1, R2 s0, R2 s1 (`step` 0...3;
  round = step / 2, seat = step % 2). Owner feedback: rounds 1 AND 2 both show the clock the whole time.
- After step 4: lower total wins. EQUAL totals -> TIEBREAKER (round index 2, `tiebreakerRound`): TB s0, TB s1
  (steps 4, 5) with the clock HIDDEN from GO; then lower total (incl. the tiebreaker) wins, still equal = draw.
  `regularSteps` = 4, `steps` = 6 (max). Helpers: `regularTotal`, `inTiebreaker` (tie pending / being played),
  `hasTiebreaker` (played or pending: the final table's TB row). State arrays stay 3 rounds wide.
- Targets from the seed (`SeededRandom(stream: 0x7A0000 + round)`), the SAME for both players in a round, hundredths:
  any value from 0.50 s to 15.00 s in hundredths (e.g. 1.74, 11.03) — same range every round, incl. the tiebreaker.
- Feel: the press is read on touch-DOWN from the touch's own timestamp, and the clock freezes on that exact time
  in the same frame (no count-up for your own press, even in the hidden tiebreaker).
- Visibility (`visibility(round:)`): R1 + R2 `.visible`; tiebreaker `.blind` (hidden from GO). Stage only; the TARGET
  stays fully visible in every round.
- Move `{r: step, p: press ms since GO}`. `validate`: game running, well-formed state, tiebreaker steps only when the
  regular totals are equal ("no tiebreaker"), right seat, `r == step`, `0 <= p <= target + 5000` (comparisons only;
  never traps on Int.min/max). No press by target + 5 s -> the stage submits `p = target + 5000`.
- Points = |p - target| in hundredths, rounded half away from zero (`signedMiss`; |ms| 5 -> 0.01). State keeps per
  [seat][round] press ms and the signed miss (negative = early). Early and late count the same. "PERFECT!" = miss <= 0.01 (it still adds its 0.01).
- The shown press time is `target + signed miss` (always consistent with the miss text; raw ms rounding could differ
  by 0.01 on exact half-hundredths when early).
- Scoreboard: total "1.17" (incl. the tiebreaker), detail "R2 0.17 late" (last round played; "R3" = tiebreaker),
  status "Round 2 of 2 · Target 3.41 s" / "Tiebreaker · timer hidden" / "Game over".
- Fingerprint overridden: phase + seed + step + targets + presses + offsets.
- Bot: target + seeded noise, 82% within a spread growing with the target and the round (the tiebreaker is hardest),
  else -1.4...+1.8 s; clamped to the cap. Valid in every state (incl. the tiebreaker).

## Anti-cheat / honesty
- **Press timing is self-reported** (like every timing game without a server): the phone measures `touch.timestamp -
  GO` and sends the ms. The receiver only range-checks it (`validate`). A modified client could send perfect presses;
  it can't change targets (seed) or the outcome math (re-run on the friend's phone).
- Anti-redo: at GO the stage writes `UserDefaults` dict `timeTap.roundStarts` ["seed.step": epoch]. If my turn opens
  and an entry for that step exists while no live round is running in this stage (Messages collapsed / app killed
  mid-round), the round is NOT offered again: "Round interrupted" -> after 1.8 s the cap move (5.00) is submitted.
  Closing during the intro / 3-2-1 is free (nothing is written before GO; losing input mid-intro cancels it). The entry is removed whenever an own move for that step
  is animated (live press, interruption, Lab bot); entries > 7 days are pruned on write.
- Within a live stage the clock keeps running if Messages collapses; coming back after the cap submits 5.00.

## Stage (TimeTapStage + TimeTapArt + TimeTapDisplay)
- Scene: a game-show stage at dusk: violet wall, flat curtain folds at the sides (farther = fainter), a few stars, the
  warm low glow, a floor plane with a thin warm stage edge, a soft spotlight beam + pool on the button. Daylight: lilac
  wall, pink curtains, pale floor, white beam.
- THE BUTTON (`TimeTapButtonNode`, 3/4 view, tilt 0.46): soft contact shadow, graphite plate (side band + top face with
  one soft shade + raised bezel ring + dark well), cap = bottom ellipse + side band (two-tone horizontal shade,
  stretched vertically so it can shrink) + bright red top with ONE lighter crescent and a subtle darker-red "TAP"
  (rounded heavy). Press: cap travels down in 0.06 s (side band shrinks to 22%), squashes 4.5% wide, springs back;
  heavy haptic; a flat ring ripple. Idle "tap me" = a faint ripple every 1.7 s while the round waits.
- Display: marquee frame (plum / coral by day) with warm bulbs that chase slowly (fast during intro + running,
  all flash on the target pop and on PERFECT), dark inset screen in TWO TIERS (owner feedback: the target must be big):
  - top "STOP AT": the round's target in big gold (`amber`) 7-seg digits over a soft gold wash, always shown while a
    round is on screen (intro, running incl. the hidden tiebreaker, result, reveal, interrupted). Built at the pop size
    (`popScale` 1.4) and shown at 1/1.4 in the tier; height = 78% of the clock digits, >= 40 pt (SE: ~45 pt).
    A blank tens slot is hidden (`hidesBlankLead`) and the number is centered on its lit digits.
  - hairline, then bottom "TIME": the clock (cool white `clock` digits, ~58-62 pt), READY? / 3·2·1 / GO! (mint), the
    result line; captions "TIME" / "YOUR TIME · R1" / "ALEX'S TIME · TB" (names > 12 chars shortened), corner
    "TOTAL x". Tiebreaker running: dashes "-.--", corner "TIMER HIDDEN" (coral), sub "Count the seconds in your head".
  Own 7-segment renderer (`TimeTapSevenSeg`: lit segments = white glow textures tinted; unlit = 6% ghosts; fixed
  decimal point, "-.--" dashes for hidden clocks). Words are SF Pro labels.
- Colors: target gold, clock white (never the same color); result tint = gold (perfect) / sky (early) / coral (late).
- Layout: banner pill + display + button + hint stacked and centered in `playArea`; display height from
  `TimeTapDisplay.height(width:clockHeight:)` (~225-235 pt; clock digits 19% of the screen width, 52-64 pt),
  button width <= 62% of the width / 270 pt and fitted to the height (iPhone SE in the expanded iMessage view verified:
  the display stays above `panelZone`). While the clock runs, any tap below the display counts as pressing the button.
- Banner pill: "ROUND 1" / "ROUND 2" / "TIEBREAKER" / "GAME OVER"; right after a tied round 2 (own press or the
  friend's reveal, and on the resting screen at step 4) it turns gold: "IT'S A TIE · TIEBREAKER NEXT" (pop + haptic).
- Own turn = AUTOMATIC ANIMATED INTRO (no "tap to start"), ~0.4 s after the round becomes playable: (after a friend's
  reveal: a "YOUR TURN" beat 0.75 s) -> "STOP THE TIMER AT" slides in (+ the round's rule and the friend's result for
  this round) -> the target POPS in big at the center (spring 0.4 -> ~1.08 -> 1, bulb flash, small gold burst, medium
  haptic) -> hold (0.45 s fixed + 0.5 s) -> it glides up into the STOP AT tier, "READY?" (0.7 s) -> 3 · 2 · 1 -> GO!
  -> running. ~5.9 s. Reduce Motion: fades instead of pops.
  TIEBREAKER intro: "IT'S A TIE!" (gold, "Both totals 1.17"; at step 4) or "YOUR TURN" (step 5 after the reveal) ->
  "TIEBREAKER" ("One more round decides it") -> THE WARNING: eye-off icon (drawn in code, blinks once) over "THE
  TIMER" / "WILL BE HIDDEN" (coral, ~25 pt heavy) + "Count the seconds in your head", held >= 1.5 s at normal speed
  (`introHold`, even after a skip tap) -> the usual title/pop/READY?/3-2-1. ~9.5 s.
  COUNTDOWN IN REAL SECONDS (owner feedback: get into the rhythm of seconds): "3" sets `countBase` (uptime); `update`
  shows "2" at +1.0 s, "1" at +2.0 s and GO at +3.0 s, and the clock's t = 0 IS that beat time (`goTime = countBase +
  3`), frame-accurate, no drift; a light haptic + pop per number, medium at GO. If the scene stalls/pauses > 0.25 s
  past a beat, the current number is re-anchored for one more full second (never jumps into a late GO).
  Timeline before the countdown = chained waits on `introClock` (an SKNode); `introID` invalidates a cancelled intro
  (`cancelIntro` also clears `countBase`); a relayout replays it.
  TAP TO SPEED UP (only before "3"): any tap sets `introClock.speed = 3` (later steps also animate at 1/3 duration);
  the 0.45 s post-pop hold and the 1.5 s hidden-timer warning run on `introHold` (speed 1). Once "3" is up, taps do
  nothing and the hint changes from "Tap anywhere to speed up" to "One beat = one second". A press that begins
  < 150 ms after GO is ignored if the last skip tap was < 0.3 s before GO (kept; a skip tap is now always >= 3 s before GO).
  Then press -> `submit` -> `animate` shows the verdict (only an interrupted round counts up 0 -> press).
- Friend's / bot's round (`animate` without a live press, also replays): the clock races 0 -> their press in 0.9 s,
  the button presses, verdict pops, 0.7 s hold (~1.9 s total), then my ready screen.
- Last move: verdict, then the GAME OVER card (rounds x players: miss texts, better miss bold, perfect gold; totals;
  the winner's column tinted in the seat color, total in gold + a small burst). The TIEBREAKER row ("TIEBREAKER" gold
  caption over "13.96 s · hidden") only when one was played, plus "DECIDED BY THE TIEBREAKER" under the totals (or
  "DRAW"). Kept above `panelZone` + 40.

## DEBUG flags (Lab)
- `-timeTapDemo intro|pop|ready|countdown|tiebreak|running|running2|hidden|result|perfect|reveal|tie|final|finaltb`
  - `intro` / `pop` / `ready` / `countdown` restart the auto intro; with `-timeTapFreeze YES` it holds on the title /
    the popped target / READY? / "2" ("2" ~4.6 s after the demo starts). `tiebreak`: a tied state (0.40 each) and the
    tiebreaker intro; frozen it holds on "THE TIMER WILL BE HIDDEN" (~3.4 s).
  - `running` (R1 clock at 0.87), `running2` (R2, visible clock at 1.43), `hidden` / `blind` (tiebreaker, hidden
    clock), `result` (+0.03 late), `perfect` (+0.004 -> PERFECT! burst), `reveal` (friend's R1 0.17 early, then the
    YOUR TURN beat + intro), `tie` (friend's R2 makes it a tie -> gold tie banner -> the tiebreaker intro; frozen: the
    banner), `final` (bots finish), `finaltb` (tie, then bots play the tiebreaker -> the table with the TB row).
  - Demos set the stage's state directly: the Lab HUD above still shows the real (step 0) match.
- `-timeTapFreeze YES` holds demo screens (intro stage / no intro after the reveal / clock stopped).
- The Lab never replays on one device (seen counts are shared): use `-timeTapDemo reveal` to see the friend reveal.

## Ideas / not done
- Sound (a click + a buzzer) would add a lot; the app has no audio layer yet.
- A per-round "best ever" record could live in RecordBook later.

## Sound (feature/sound)
- No background music (players count seconds). 3-2-1 ticks (the 1 a little higher), a crisp GO chime, the big
  button = a deep click (also on a friend's replayed press), target pop, tie / tiebreaker swishes, interrupted = soft
  "buh". Result sting: PERFECT = sparkle + chime, <= 0.10 s = chime, > 0.50 s / time out = soft "buh", else a blip.
