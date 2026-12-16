# Pile Up — working notes

Live 2–8 player shedding card game (spec: `docs/specs/PILE_UP.md`, live core: `docs/specs/LIVE_PLAY.md`).
id `pile-up`, category `.new`, `seats: 8`, `live: LivePlay(minSeats: 2, turnSeconds: 25)`, Daylight supported.

## Files
- `PileUpCards.swift`, `PileUpEngine.swift`, `PileUpBot.swift` — the pure engine (stage 1). Piles are arrays whose END
  is the top. `PileUpAction {k, c, col, cl}` = raw inputs; `validate` bounds everything.
- `PileUpRules.swift` — the `GameRules` adapter (forwards to the engine / bot), scoreboard, timeout hooks, fingerprint.
- `PileUpGame.swift` — the plugin (descriptor, icon -> `PileUpIcon`).
- `PileUpArt.swift`, `PileUpCardNode.swift`, `PileUpDumpFill.swift`, `PileUpIcon.swift` — the art kit (stage 1).
- `PileUpTableLayout.swift` — card id -> face, hand sort order, pile poses, and all table geometry for one size.
- `PileUpSeatChip.swift` — one opponent on the top arc (avatar, ring, name, count badge, strikes / badges, timer ring).
- `PileUpStage.swift` — render (jump to a state), hand fan + scrolling, touches, live hooks, timers.
- `PileUpStageMotion.swift` — `animate`: flights (hand/opponent/deck -> pile, deck -> hand / badge, removed hand ->
  deck), landing effects (Dump fill, stack pop, Reverse, skip pops) and toast lines from the engine's `log`.
- `PileUpOverlays.swift` — toasts, the color picker, the winner banner + standings.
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

## Stage
- `hidesHUD`, `drawsLiveToasts` (host toasts such as "Dana was first" / "Sam ran out of time — your turn" come in via
  `liveToast` and are drawn in the toast slot between the arc and the piles).
- Layout (`PileUpTableLayout`): opponents left -> right in play order after me (the next seat is on the left, so
  play goes clockwise and the arrows turn clockwise; mirrored on Reverse). Chip size from the row width (44 pt for
  7 opponents on 375 pt). Hand card width = 16.5 % of the width (18 % on tall screens, 56–80 pt), pile cards 20 % (22 % tall, 54–96 pt, smaller when
  the center is short). Center = between the arc and the Done capsule; status line under the arrow ellipse, toasts
  above it.
- Hand: sorted by color, then kind/value, wilds last. Fan step 0.64 w down to 0.42 w, then a flat scrolling row
  (horizontal pan in the hand zone; `allowsMessagesResize` returns false there while the hand scrolls). When my turn
  starts, a wide hand scrolls to its first playable card. Playable = lifted, others dimmed (only on my turn).
- Taps only: card -> play (wild -> color picker -> ONE play move with the color); deck -> draw / take the stack
  ("Draw" / "Take 12" pill on the deck on my turn); a drawn wild opens a non-cancellable picker -> `pickColor`;
  Dump mode: "Done" capsule above the timer bar -> `dumpDone`.
- `animate` uses the after-state's `log` to find the card that landed (played / dumped / autoPlayed) and set diffs of
  hands / counts for draws and removals; then `render(after)` + effects. The Dump fill runs on the pile's top card
  (`fillingCard` keeps `render` from resetting its face mid-fill).
- The host sets `ignoresSiblingOrder`: every node has an explicit z. Layers: table -10, center 0, seats 200,
  hand 300, flights 2000, UI 3000. Cards step by 10 (their insides use -1...3).
- Wild colors of cards under the top are remembered for display only (`wildColors`).

## DEBUG flags (Lab)
- `-pileUpDemo table|stack|hand|picker|dump|dumpfill|claim|win` with `-labSeats N` (pass & play, no `-auto`): a
  crafted state (via `PileUpEngine.arranged`) replaces the real one; display only (taps don't submit). Toasts stay.
- Live play: `-labLobby 5`, `-labLive bots -labSeats N [-labIdle K] [-auto YES]`; SE: `-labFrame 375x667
  -labTopInset 70`; `-themeMode daylight`.

## Ideas / not done
- Strike dots are hidden while a seat shows the LAST CARD badge (one row under the name).
- No sound yet.

## Live simulation (`Tests/PileUpLiveSimTests.swift`)
- Full matches over the real live core: N devices (own MatchStores/transports, ±2 s clocks), 10-20 % drops, 30-2500 ms
  delays, bubble-tap catch-ups, flaky / idle / late bots, racing lobby joins (spectators), forged packets aimed at the
  seat to act, rigged deals (`PileUpStackDealRules`, `PileUpDumpDealRules`) for long stacks and Dumps.
- Found + fixed: with two active seats, a timeout mid-Dump after a dumped Skip / Reverse gave the turn straight back
  to the idle seat, so no claim was possible and the match hung. A timeout now always passes the turn (the stray
  "skipped" event is dropped); the SelfTest contract checks this for every live game.
