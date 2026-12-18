# Spin the Bottle — working notes

id `spin-the-bottle`, PARTY game (`PartyGamePlugin`: one phone passed around, nothing sent to the chat),
category .party, sortKey 20, seats = max players 12, accent 0x45C49F. UIKit, not SpriteKit.

## Flow
Intro (hero bottle turning once per 40 s, 4 rows with drawn glyphs, Start; "Continue · Dana, Sam +3" + New Game
when a save exists) -> Setup (one card per person: name, one truth, one dare, Suggest, "Next Person" + "Pass the
phone to your left" toast, Begin once >= 2 players, "Mix in starter cards") -> Play (table, flick OR tap the bottle)
-> Reveal "Truth or dare?" (Truth / Dare / "Surprise me") -> the card (Another One once per turn, Done) -> the chosen
player spins next. Players sheet (rename, swipe to remove (never below 2), Edit to reorder, Add Player = the setup
card + "Back to Game", mix switch, Reshuffle, New Game). Out of cards -> Play Again (same seats, fresh cards) or
Keep Going (starter cards).

## Files
- `SpinTheBottleGame` plugin · `SpinTheBottleViewController` root (model owner, save, top bar, screen swaps,
  sheets/alerts, DEBUG demo flags) · `SpinTheBottleIntroView` · `SpinTheBottleSetupView` + `SpinTheBottleEntryCard`
  · `SpinTheBottlePlayView` (status, hint, reveal flow) · `SpinTheBottleTableView` (table, chips, bottle, touch,
  CADisplayLink spin, haptic ticks) · `SpinTheBottleRevealCard` · `SpinTheBottlePlayersViewController` ·
  `SpinTheBottleArt` (bottle, table, glyphs, icon, 12 seat colours per look) · `SpinTheBottleChrome` (top bar,
  glass buttons, toast) · `SpinTheBottleSpin` (spin plan, seat angles, layout, flick tracker) ·
  `SpinTheBottleModel` (pure Foundation + `SpinTheBottleSave`) · `SpinTheBottleDeck` (30 + 30 starter cards, ids).

## Rules of the table
- The target is chosen BEFORE the bottle moves (`chooseTarget`): never the spinner; weight 0.3^(extra picks) so
  people picked less are much likelier; whoever spun before the spinner x0.5 (3+ players). Landing angle = seat
  centre +- 30% of half a seat (never ambiguous).
- Spin: `angle(t) = start + Θ(1 - (1 - t/T)^(p+1))`, p = 2.2, T in 3.4...6.8 s; the extra turns k are picked so
  ω(0) equals the release speed exactly (10...24 rad/s) and the bottle stops exactly on the target. Reduce Motion:
  1.8 s, one turn. Tap = small wind-up then 12...15 rad/s in a random direction.
- Draws: friends' cards first (never your own while theirs remain), then starters, then your own; no repeats until a
  kind is used up (then it reshuffles, never the same card twice in a row). Mix-in mode weighs starters 0.6.
  When all friends' cards of a kind are played: the out-of-cards card (once, until Keep Going).
- Save: `UserDefaults.standard` key `stb.game.v1` (the extension's own container, never the App Group), after every
  change + on host resign-active + `willMove(toParent: nil)`; dropped after 12 h or on a schema change.

## Messages
- Picking the tile expands and presents the party screen (`MessagesViewController.present` -> `makePartyScreen`);
  close = `closeGame()` (collapse). Collapsing dismisses the Players sheet / alerts. A message URL naming this game
  never opens it.
- The table view overrides `gestureRecognizerShouldBegin(_:)`: Messages' gestures may not begin while a spin drag is
  tracked or the bottle spins, nor for touches that start on the table disc (Apple's iOS 17+ advice for apps with
  manual touch handling). `touchesCancelled` spins anyway when the stroke was a clear flick (speed floor 13 rad/s).
- Setup: buttons ride `keyboardLayoutGuide`; the focused field is scrolled into view.

## DEBUG Lab flags
`-game spin-the-bottle` opens it. `-spinDemo intro|setup|play|spin|reveal|truth|dare|players|deckEnd|auto`,
`-spinPlayers N` (2...12; `intro` with N shows Continue; `setup` with N seats N players and focuses the next card),
`-spinFreeze 0..1` (with `spin`: still frame at that fraction, default 0.35), `-spinSeed N`. Demo players write
starter-deck lines as their own cards. Combine with `-themeMode daylight` and `-labFrame 375x667 -labTopInset 70`.
Demo runs overwrite the Lab's saved game.

## Status
- DONE: everything above; Tests/SpinTheBottleTests.swift (model, fairness, draws, save, spin plan, SE layout with
  12 players, tracker, deck) + Tests/PartyGameTests.swift (discovery, kept out of match contract, screens build).
- Needs a real iPhone in Messages: the resize gesture with flicks on the table, keyboardLayoutGuide inside the
  extension, haptic tick feel, whether Messages keeps the extension alive across a lock (save covers it).

## Sound (feature/sound)
- Music: "party" while players gather (intro + setup, 0.6), a soft bed at the table (0.22: truths and dares are
  read out loud); stopped when the game closes (`willMove(toParent: nil)`, the containers too).
- Effects: spin start whoosh, a whirr while it spins (a swish every half turn, higher / louder the faster), a tick as
  the neck passes a seat, the landing ding (+ a little glitter), truth / dare pick blip, card flip on the reveal, taps
  on Start / Continue / Done / Close, a pop per player added, GO on "Start the game".
