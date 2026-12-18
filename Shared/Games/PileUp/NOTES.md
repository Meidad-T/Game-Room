# Pile Up — working notes

Live 2–8 player shedding card game (spec: `docs/specs/PILE_UP.md`, live core: `docs/specs/LIVE_PLAY.md`).
id `pile-up`, category `.new`, `seats: 8`, `live: LivePlay(minSeats: 2, turnSeconds: 25)`, Daylight supported.

## Files
- `PileUpCards.swift`, `PileUpEngine.swift`, `PileUpBot.swift` — the pure engine (stage 1). Piles are arrays whose END
  is the top. `PileUpAction {k, c, col, cl}` = raw inputs; `validate` bounds everything.
- `PileUpRules.swift` — the `GameRules` adapter (forwards to the engine / bot), scoreboard, timeout hooks, fingerprint.
- `PileUpGame.swift` — the plugin (descriptor, icon -> `PileUpIcon`).
- `PileUpArt.swift` — palette, card faces (+ grey "nothing playable" faces), card back, glyphs, the noise tile.
- `PileUpTableArt.swift` — the table (floor, leather rail, brass inlay, felt), poker chips, seat plates, light pools,
  spotlight, pointer, deck edges, timer shapes, pills / Done capsule.
- `PileUpCardNode.swift`, `PileUpDumpFill.swift`, `PileUpIcon.swift` — card node (flip, lift, idle bob, dim, grey,
  flights), the Dump fill, the icon.
- `PileUpTableLayout.swift` — card id -> face, hand sort order, pile poses, and all table geometry for one size: the
  table spec, seats on the rail (`SeatGeo`), piles / chips, prompt / timer / Done rows, hand rows, the arrow track.
- `PileUpSeatChip.swift` — one opponent: seat plate, name, strike dots, the fan of card backs (the count), the turn
  light pool + halo + timer ring, last-card glow, "Out", the "Skipped" pill.
- `PileUpStage.swift` — render (jump to a state), deck + no-move spotlight, chips, turn arrow, hand rows, touches,
  live hooks, timers, ambient (lamp breathing, dust motes).
- `PileUpStageMotion.swift` — `animate`: flights (hand/fan/deck -> pile, deck -> hand / fan, removed hand -> deck),
  landing effects (Dump fill + glow, chips, skips, winner sweep), toast lines from the engine's `log`, the opening deal.
- `PileUpOverlays.swift` — toasts, the color picker (chips on a felt tray), the winner tray + standings.
- `PileUpStageDemo.swift` — DEBUG Lab scenes.

## Rules adapter decisions
- Scoreboard lines: "5 cards" / "1 card" / "Out!" (winner) / "Removed". Status: "Player 3's turn · +4 stack 12",
  "Player 2 is dumping Sky", "Player 2 picks a color", "Player 1 won" (seat-index names; the stage uses real names).
- Fingerprint: phase, turn, direction, color, stack (total/top/cards), Dump, pending pick, strikes, removed,
  reshuffles, action count, every hand, the discard and draw piles in order (the default scoreboard-based one would
  miss card identities).
- Timeouts: `timeoutMove(for:claimedBy:) = .timeout(claimant:)` — a pure function of the claimant (the core matches
  claimants by comparing timeout moves). The engine decides the effect (take the stack or draw 1, strike, 3 = removed).

## Message size (live chains are sent whole with every action, never compacted)
- `PileUpAction` encodes compactly: zero fields are omitted (`{"c":45}` = play card 45, `{"k":1}` = draw); missing
  keys decode as 0; `validate` is unchanged (strict). Saved ~11 % (SelfTest longest URL 3828 -> 3404 chars).
- Long-tail matches still exceeded the limit (bots + 1-in-9 timeouts, 4 seats: a 625-move match = 4934 chars), so the
  engine has a SAFETY NET: `PileUpEngine.maxActions = 480` — after 480 actions the match ends as soon as no Dump /
  color pick is open, and the active seat with the fewest cards wins (ties: first in play order from the seat to act).
  The banner then says "Fewest cards after 480 plays". Average games are 65–115 actions, so real games never see it.
- Measured (`PileUpRulesTests.testMessageSizeOfLongGames`, realistic 36-char ids, profiles, live times):
  8 seats / 40 games: longest 3178 chars (348 moves); 4 seats / 60 games: 3914 chars (480 moves, capped);
  2 seats / 150 games: 2586 chars (317 moves); SelfTest (40 matches, 2–8 seats): longest 3404 chars (402 moves).

## Stage (poker-table redesign, Dec 2026 — owner: "looks AI generated"; spec "Art & UI")
- `hidesHUD`, `drawsLiveToasts` (host toasts such as "Dana was first" / "Sam ran out of time — your turn" come in via
  `liveToast` and are drawn in the toast slot above the piles).
- Art direction: ONE scene lit by one lamp from above (highlights on top, short shadows straight down), real materials
  (leather rail with a stitched seam, brass inlay, grained felt, wood floor), few UI chips. Both looks keep a green felt
  (Daylight = lighter teal felt, tan rail, light floor), so text on the table is white with a soft dark shadow.
- Layout (`PileUpTableLayout`): vertical bands = hand (room for ~1.4 rows reserved) | prompt + timer | piles | toast |
  far seats. The table's top rail sits under `playArea.maxY`; its near rail is behind my cards. Opponents are placed
  by arc length along the rail's centerline from the left side (above the piles) over the top to the right side; the
  span grows with the seat count (2 players: one seat on top; 8: all around the upper rail). Next seat = leftmost, so
  seat order runs clockwise. Plate 54 -> 40 pt and fan cards 32 -> 22 pt as seats grow (x0.9 on short screens); fans
  face the piles and start past the name label; `fanMaxWidth` = 86 % of the distance to the neighbouring fan.
  Sizes: piles 29 % of the width on tall screens (25 % / 22 % short, max 120), hand 21 % (20 / 19 %).
  Center row: deck at -0.76 pileW | the pot (stack chip tower, `stackBase`) in the gap | discard at +0.76 pileW; the
  color chip rests on the discard's lower-left corner. Under the piles: prompt (27 pt below), timer, then the arrow
  track's bottom (`trackRYBottom` = pileH/2 + 58), then the Dump "Done" capsule; `handTopLimit` is under the track.
  A side seat's fan slides along `facing` until it clears that seat's name label (`fitFan`, `fanPoint` follows).
- Hand rows (`hand(n)`): up to 9 per row (min overlap step 0.44 w, so every corner index shows), rows balanced with
  extras in the lower rows, bottom row in front (z = row * 200 + i * 10; `handOrder` = tap order, front first); row
  step 0.26-0.56 h to fit under `handTopLimit` (Dump: under the Done capsule); cards shrink (>= 0.55) only when even
  tight rows can't fit. One row = a gentle fan. 27 cards = 3 full-size rows on an iPhone 17 Pro.
- Turn arrow: a tapered ribbon + head (`arrowPath`) on an egg track around the piles (taller toward the far seats),
  in `PileUpArt.beam` (lamp + gold) with a stroke `glowWidth` halo, on z 210 (over the fans, under the spotlight and
  my hand). `trackAngle(seat)` (me = -pi/2). On a turn change it sweeps prev -> next in play direction (clockwise =
  decreasing angle for direction +1), over skipped seats, a full loop when the turn comes back (2-player skip /
  reverse), then rests up to 0.75 rad long ("from the last player") at alpha 0.85; at rest its last 0.42 rad bend
  outward (`hook`: 22 pt down at my cards, 13 pt into an opponent's fan) so the head points AT the player. Hidden
  while I dump (the Done capsule sits on the track). Reduce Motion: it jumps.
- Whose turn, besides the arrow: their seat's light pool + halo + timer ring + name in `beamText` (gold by Dusk,
  white by Daylight); mine: a breathing pool of lamp light over my cards (`meGlow`), hand up 5 pt, gold prompt.
- Nothing playable (`mustDraw`: my turn, no Dump / pick, no `canPlay` card): grey textures (`face(grey:)`), the
  `spot` overlay (z 250) dims all but the deck, the deck (raised to z 260) lifts with a pulsing gold outline, a gold
  ripple (`deckRipple`) and a gold "Draw" / "Take N" button (`drawTag`) clipped over its bottom edge that beats
  gently; taps anywhere around the deck draw. The deck has no caption otherwise (the prompt line explains).
- Chips: color chip only when the top is a Wild / +8 (a filled Dump shows its color itself), resting on the wild;
  stack tower (the pot, between the piles) = 1 chip per 2 cards (max 10), label "+N" under it, chips drop on.
- Cards: every face and back has a slim ivory card-stock rim (`paperRim`, 3.4 % of the width; the printed field is
  `fieldPath`). Big fans (> 10) show the count in the top back's medallion (`back(width:count:)`), not a label.
  Unplayable cards dim toward a neutral shade (not the felt green: yellow went olive); in rows the lift is halved.
- Taps only: card -> play (wild -> chip picker -> ONE play move with the color); deck -> draw / take the stack; a
  drawn wild opens a non-cancellable picker -> `pickColor`; Dump mode: "Done" capsule under the prompt -> `dumpDone`.
- `animate` uses the after-state's `log` to find the card that landed (played / dumped / autoPlayed) and set diffs of
  hands / counts for draws and removals; then `render(after)` + effects. The Dump fill runs on the pile's top card
  (`fillingCard` keeps `render` from resetting its face mid-fill).
- Opening deal: when a match with `actions == 0` is first shown (per seed), cards fly out round-robin (~1.2 s total);
  `dealing` blocks input / render; a move arriving mid-deal calls `cancelDeal()`. Not in demos (except `deal`), not
  with Reduce Motion.
- Toasts were trimmed: no "+4 → Lee · stack 12" (the chip tower + arrow show it) and no "X is on the last card" for
  others (the gold glow shows it); mine still says "Last card!".
- The host sets `ignoresSiblingOrder`: every node has an explicit z. Layers: table -10, ambient -8,
  center 0 (deck 0 / 260 when alive, pile 20+, color chip 70, stack 80+), seats 200, arrow 210, spotlight 250,
  hand 300, flights 2000, UI 3000. Cards step by 10 (their insides use -1...3).
- Wild colors of cards under the top are remembered for display only (`wildColors`).

## DEBUG flags (Lab)
- `-pileUpDemo table|stack|hand|picker|dump|dumpfill|claim|win|nomove|nostack|bighand|wild|wild8|theirs|deal` with
  `-labSeats N` (pass & play, no `-auto`): a crafted state (via `PileUpEngine.arranged`) replaces the real one; display
  only (taps don't submit). Toasts stay. `nomove` = nothing playable, `nostack` = a stack I can't answer, `bighand` =
  27 cards, `wild` / `wild8` = color chip (+ stack), `theirs` = an opponent's turn, `deal` = the opening deal.
- Live play: `-labLobby 5`, `-labLive bots -labSeats N [-labIdle K] [-auto YES]`; SE: `-labFrame 375x667
  -labTopInset 70`; `-themeMode daylight`.

## Ideas / not done
- Pile Up keeps its own green-felt world in both looks (the owner asked for a poker table); the icon is unchanged.
- No sound yet.

## Live simulation (`Tests/PileUpLiveSimTests.swift`)
- Full matches over the real live core: N devices (own MatchStores/transports, ±2 s clocks), 10-20 % drops, 30-2500 ms
  delays, bubble-tap catch-ups, flaky / idle / late bots, racing lobby joins (spectators), forged packets aimed at the
  seat to act, rigged deals (`PileUpStackDealRules`, `PileUpDumpDealRules`) for long stacks and Dumps.
- Found + fixed: with two active seats, a timeout mid-Dump after a dumped Skip / Reverse gave the turn straight back
  to the idle seat, so no claim was possible and the match hung. A timeout now always passes the turn (the stray
  "skipped" event is dropped); the SelfTest contract checks this for every live game.

## Sound (feature/sound)
- Music: "lounge", low (0.28, 0.42 while a stack is pending), under the whole live match (it doesn't stop
  between turns); stops when someone wins (the host plays the win / lose fanfare).
- Effects: card slide as a card flies to the pile + a snap when it lands, a swish per drawn card (a few at most),
  a soft slide for every other dealt card, chip clink as a stack grows (two when it's taken), a quick riffle on a
  reshuffle, the Dump pours (splash + stir), skip / reverse swish, time out "buh", wrong card "buh", wild / color pick
  blips, a glitter for the winner.
