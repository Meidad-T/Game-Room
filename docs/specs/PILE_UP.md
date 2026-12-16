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

## Art & UI (docs/DESIGN.md "Dusk & calm" + Daylight; flat, layered, one soft shade, no gloss, no emoji)
- Cards: rounded rect (continuous corners), flat color face with ONE subtle lighter band, a big heavy SF Pro numeral
  or code-drawn action glyph (skip = circle with slash, reverse = two curved arrows, +N = bold "+N") centered in a
  soft rounded-square inset of a slightly lighter tint, small corner indices top-left / bottom-right. Wild: deep ink
  card with a flat 4-quadrant color wheel; +8: the wheel with a bold "+8"; Dump: slate grey card with a pour/bucket
  glyph and "DUMP". Card back: dusk-tile pattern with an original "PILE UP" mark.
- DUMP FILL ANIMATION: on color pick the grey card fills with the color like liquid rising from the bottom with a gentle
  wave crest (crop node + animated wave path), then a soft shimmer sweep + a few sparkles, ~0.9 s. Reduce Motion: fade.
- Table: calm felt-like flat surface in a dim room (Dusk) / bright pastel (Daylight). Center: draw pile (tap to draw),
  discard pile (top card big, a few under it slightly rotated), current-color ring, direction indicator (two curved
  arrows around the center, rotate on Reverse), pending stack badge "+16" (rose, pops on growth).
- Opponents (up to 7) on an arc at the top: avatar (profile) in a seat-colored ring, name, card-count badge, a 25 s
  timer ring on whoever must act (from `liveTurnChanged`), "Last card" badge, idle strikes as small dots, "Removed".
- My hand: a fan at the bottom (overlap more when many cards; horizontal scroll past ~12), playable cards lifted,
  others dimmed; tap to play (drag-free = no Messages gesture issues); a 25 s bar above the hand on my turn; the
  "Done" capsule above the hand in Dump mode; color picker = 4 big round color buttons in a glass card.
- Motion: cards fly from hand/deck to the pile with springy arcs; draws fly from the deck to the hand / to the
  opponent's badge; toasts ("Sam was skipped", "+4 → Lee · stack 12", "Lee ran out of time · 2/3", "Lee was removed").
- Icon: four fanned cards (coral, gold, mint, sky) with numbers on GameArt.duskTile — reads at 60 pt.
