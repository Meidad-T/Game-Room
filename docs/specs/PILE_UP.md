# Pile Up — game spec (wave 6, branch `game/pile-up`)

An original shedding card game for 2–8 players in a group or 1:1 chat, played LIVE (see docs/specs/LIVE_PLAY.md).
Genre like Crazy Eights; NOT Uno / Crazy 8 / GamePigeon: original name, card designs, art and wording (no "UNO"
call, no tilted white ellipse, no GamePigeon look). id `pile-up`, folder `Shared/Games/PileUp/`, types `PileUp…`,
category `.new`, `seats: 8`, `live: LivePlay(minSeats: 2, turnSeconds: 25)`, `revealsScoresInBubble: true`,
`supportsDaylight: true`.

## Deck (123 cards, built from the seed and shuffled with SeededRandom)
- 4 colors: coral red, sun yellow, leaf green, sky blue (house palette, distinct, color-blind-friendly icons/numbers).
- Per color (27): `0` ×1, `1`–`9` ×2 each, Skip ×2, Reverse ×2, `+2` ×2, `+4` ×1, `+6` ×1.
- Wild ×4 ("pick a color"), `+8` wild ×4 (multicolor, pick a color), Dump ×7 (wild, grey until a color is chosen).
- Deal 7 to every seat (seat order = lobby order, host first). Flip the first NUMBER card to start the discard pile
  (actions/wilds drawn for the start go back into the pile, deterministic). The host (seat 0) plays first.

## Turn
- Play one card matching the top's COLOR or SYMBOL (same number, or same action kind: Skip/Reverse/+2/+4/+6),
  or any wild (Wild, +8, Dump) — except while a stack is pending (below).
- Or tap the deck: draw 1. If the drawn card is playable it is played automatically (a wild asks for its color
  first); otherwise the turn passes. (You may draw even if you could play.)
- Skip: the next seat loses its turn. Reverse: direction flips (with 2 players it acts as Skip).
- Wild / +8 / Dump: the player picks the new color.
- Win: the first seat with 0 cards wins immediately (MatchResult.win). A seat with 1 card gets a "Last card" badge
  (no penalty mechanic).

## Stacking draw cards (+2, +4, +6, +8)
- Playing a draw card starts or grows the pending stack (total = sum of all draw cards in the chain).
- The next seat must either play a draw card whose value is >= the TOP draw card's value (ANY color; +8 is wild and
  sets the color) — so +2 only on +2, +4 on +2/+4, +6 on +2/+4/+6, +8 on anything — or take the whole stack (draw
  `total`, turn passes, no auto-play). No limit: a stack can go around the table many times.
- While a stack is pending, nothing else may be played (no Skip/Reverse/Wild/Dump/numbers).

## Dump (the signature card)
- Wild. Play it → pick one of the 4 colors (the grey card magically fills with that color — see Art).
- Then the SAME player keeps the turn and may play any of their cards of that color, one at a time, in any order
  (tap each) — numbers and colored actions alike. A small "Done" capsule above the hand ends it; it also ends
  automatically when they have no cards of that color left (or after their last card → win).
- Only the LAST dumped card's effect applies (Skip/Reverse/+N as if played normally; a +N starts a stack for the next
  seat). The top color after a Dump = the chosen color. Dumping zero cards (Done right away) = a plain color change.
- Not playable while a stack is pending.

## Timeouts (live)
- `timeoutMove(for:claimedBy:)` = a Move kind `.timeout(claimant)`. Effect: if a stack is pending the idle seat takes
  it, otherwise draws 1; turn passes; idle strike +1 (reset to 0 by any own non-timeout move). At 3 consecutive
  strikes the seat is REMOVED: its hand goes to the bottom of the draw pile, it's skipped forever, it can't win.
  If only one active seat remains, it wins. Mid-Dump timeout: the Dump ends (no last-card effect if nothing was
  dumped), then the timeout effect.

## Draw pile empty
- Reshuffle the discard pile except its top card (seeded stream by reshuffle count). If both are empty, draw what's
  left. Card count is conserved at 123 at all times (test invariant).

## Moves (raw inputs, Int fields, validate bounds everything)
`{k: kind (play/draw/pickColor/dumpDone/timeout), c: card id 0..<123, col: 0..3, cl: claimant seat}` — a card id
refers to a card the player holds (validate!). Colors chosen only when required. Never trust counts/outcomes.

## Scoreboard / bubble
- Lines: per seat card count ("5 cards", winner "Out!"); status "Dana's turn · +8 stack 16" / "Dana won".
- Bot: legal, sensible (stacks when it can, saves +8, uses Dump with >= 2 cards of a color, picks its most common
  color), always finishes; contract tests run it with 2...8 seats and random timeout claims.

## Art & UI (one physical scene: a top-down card table under one lamp; DESIGN.md restraint, no gloss, no emoji)
Owner feedback (Dec 2026) replaced the first "flat dusk" table: it read as generic / AI-made. The rule now: ONE coherent
scene, one light from above, real materials, few UI chips, short consistent shadows.
- Table: a big stadium table filling the screen: padded leather rail (espresso/oxblood by Dusk, warm tan by Daylight;
  cylindrical shading, a stitched seam), a thin brass inlay, felt (deep emerald by Dusk, fresh green-teal by Daylight)
  with a fine seeded grain, a warm lamp pool around the piles and a soft rail shadow. Dark wood floor (Dusk) / light
  oak (Daylight) around it. NO center ring, NO direction arrows going round, no marks on the felt.
- Cards: printed cards on ivory card stock (a slim paper rim around every face and back, which also separates
  overlapping cards) — flat ink lit from above (a touch lighter top, deeper bottom), faint paper grain, a fine inner
  border in the lighter tint, heavy SF Rounded numeral / code-drawn glyph (skip = circle with slash, reverse = two curved
  arrows, +N) on a soft rounded inset, corner indices with the color-blind shape (coral circle, sun triangle, leaf square,
  sky diamond). Wild: ink card with the 4-quadrant wheel; +8: the ring with "+8"; Dump: slate card with a pail + "DUMP".
  Back: deep navy, teal lattice with gold points, double gold frame, medallion with the "PILE UP" mark.
- DUMP FILL ANIMATION: the grey card fills with the color like liquid rising (wave crest, crop node), a shimmer sweep,
  sparkles and a pool of the color's light under the card, ~0.9 s. Reduce Motion: fade.
- Center (larger than my cards): the draw pile as a deck with stacked paper edges; the discard pile (top card big, a
  few under it slightly rotated). After a wild, a POKER CHIP of the chosen color (with its shape) rests on the wild's
  lower-left corner like a marker. A pending stack = the pot: a tower of red chips (one per 2 cards, max 10) in the gap
  between the two piles with "+12" under it; chips drop on with a small bounce as it grows.
- Opponents (up to 7) sit on the rail: 2-3 across the top, 4-8 around the upper rail and down its sides (smaller
  plates and fans as the table fills). Each: a round seat plate (profile avatar, fine ivory rim, name under it, idle
  strikes as tiny dots on the rim) and, in front of it on the felt, a FAN OF THEIR CARD BACKS — the fan is the count
  (up to 10 visibly separate, more = a tighter fan whose top back carries the count in its gold medallion — no tags;
  fans tighten so neighbours never collide and slide clear of long name labels). Last card = the single back with a
  gold edge glow; removed = plate greyed with "Out"; winner = gold.
- Turn: the seat to act gets a pool of lamp light on the felt in front of it, a soft halo, the 25 s timer ring on its
  plate and its name in warm gold (white by Daylight). A gold light ARROW (soft glow) sweeps along an egg-shaped track
  from the previous seat to the next (clockwise = seat order; the other way after a Reverse; over skipped seats; a full
  loop when the turn comes back), then rests as "from the last player to this one" with its head bending toward the
  player (into their fan; down at my cards). It is drawn over the fans so its head is never hidden. On my turn my side
  glows (breathing slowly), my hand rises a little and the prompt line turns gold; a thin timer bar sits under it (one
  line under the piles: "Your turn", "Stack +4 or higher, or take 12", "Dana's turn"...). The arrow's resting track
  passes under the prompt, right above my cards; while I dump, it hides (the Done capsule sits there).
- My hand: large cards along the near rail, sorted by color then value; one gently fanned row while it fits, then as
  many flat overlapping rows as needed (up to 9 per row, bottom row in front) — never scrolling; cards shrink only if
  even tight rows can't fit. Playable cards lifted (half as far in rows, so no index behind is hidden) with a slow
  idle bob, others dimmed toward a neutral shade (on my turn). The win tray fades the seat names it would cut in half.
- Nothing playable (or a stack I can't answer): my cards turn grey, the table dims around the deck, the deck lifts with
  a pulsing gold outline, a gold ripple keeps spreading from it and a gold "Draw" ("Take 12") button clipped over its
  bottom edge beats gently; the prompt says "No match · tap the deck to draw" ("Can't stack · tap the deck to take
  12"), and any tap on the deck draws.
- Taps only (drag-free = no Messages gesture issues): card -> play (wild -> the color picker: four poker chips on a felt
  tray -> ONE play move with the color); deck -> draw / take the stack; Dump mode: the ivory "Done" capsule under the
  prompt and the arrow's track.
- Motion: cards fly from hand/deck/fans to the pile on springy arcs; draws fly from the deck into my rows / onto a
  fan; the opening deal flies the cards out one by one; quiet captions for what happened ("Sam was skipped" + a small
  "Skipped" pill on the plate, "Lee took 12", "Lee ran out of time · 2/3"). Alive but calm: the lamp breathes, a few
  dust motes drift (Dusk), playable cards bob, a gold light sweeps the table for the winner. Reduce Motion: no deal,
  bob, motes or sweeps.
- Icon: four fanned cards (coral, gold, mint, sky) with numbers on GameArt.duskTile — reads at 60 pt.
