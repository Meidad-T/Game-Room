# Anti-cheat

Threat model taken from GameSeagull (a public jailbreak tweak for a popular iMessage game pack,
github.com/donato-fiore/GameSeagull). What it does and how Game Room answers each:

| GameSeagull hack | How it works | Game Room defense |
|---|---|---|
| "One dart win", "one cup win", "always hole in one", "win spoofer" | hooks ObjC methods that report results (`showScore2:`, `killCup:`, `GolfBall.hole`) so the client SENDS a fake outcome | **Outcomes are never sent.** Messages carry only inputs; the receiver re-runs every move with its own rules (`MatchEngine.replay`). A forged result simply doesn't exist on the friend's phone, and a mismatching fingerprint shows "Move rejected". Stats are computed from verified matches only. |
| "Disable wind", "50 ft target", "disable hard mode" | `setWind:`, `setTargetDistance:`, KVC `mode` changed client-side | All match conditions derive from the shared **seed** inside the rules, and the receiver recomputes them; a client that shoots with different wind gets a different result on the friend's phone. Rules are Swift value types (no ObjC methods / KVC to hook). |
| Darts aimbot, auto cup pong | sets the dart target / force vector directly | The input is aim + **hold time**; deterministic hand sway (from seed + dart index + hold time) is applied by the rules on both phones. `validate` bounds every input. (A perfect bot that simulates sway is still possible client-side — no client-only game can fully stop that.) |
| Always move cue ball | KVC `move_white = true` | Ball-in-hand is decided by the rules from the previous foul; a placement Move without ball-in-hand fails `validate` on the receiver ("Move rejected"). |
| Extended / always-on 8-ball lines | patches guide length in memory | Guide length is a Swift constant in the stage (no ObjC hook point). It only changes what the cheater SEES; can't be fully prevented client-side. |
| See enemy ships / reveal words | reads hidden data that's on the device | Pattern: `Commitment` (commit–reveal). Hidden data never leaves its owner's phone until the end; only a hash travels. (Use it for any hidden-information game.) |
| Disable timer | KVC on `shot_time` | Timers are enforced through tick counts inside the Move and checked by `validate`. |
| Re-doing a bad turn by closing before sending (classic, no jailbreak needed) | | The move is saved as **pending before it animates**; reopening restores it, and the picker resumes an unsent turn instead of starting a fresh match (`MatchStore`). |
| Opening an older bubble to replay from an earlier position | | `MatchStore.knownMoveCount` refuses older states ("Older move"). |
| Editing the message URL | | HMAC signature (`PacketSigner`) + replay validation. |
| Playing someone else's seat / forging your moves | | Turn order checked on every move; a message from someone else containing new moves for YOUR seat is rejected. |
| Injected tweak libraries | Substrate/libhooker/ElleKit/TweakInject/Frida | `DeviceIntegrity` scans loaded images; the flag travels with the turn and the friend sees "⚠︎ Friend's device looks modified". |

Local records (`RecordBook`) only count matches that opened cleanly (verified signature + full replay, no
"Older move" / forged / errored opens, never as a spectator), each match id once. The friend-face cache is
display-only: `GameSession.displayProfile(for:)` may show a friend's last profile on an unclaimed seat, but each
player still stamps only their own seat into the packet. Records are per device and not shared — editing them
fools only yourself.

Party games (one phone, `PartyGamePlugin`) send nothing, so none of this applies to them; their randomness is
for fairness at the table, not for verification.

Honest limits: without a server, a fully reverse-engineered client can still play "perfect"
inputs (aimbots) or hide from detection. What it can no longer do is *claim results its inputs
didn't earn*, change shared conditions, or redo turns.

Live bubbles and watched counts (`LiveBubbleSummary`, `MatchStore.watchedMoveCount`, the wire field `c`) are
display-only: they never feed rules, replay, the fingerprint or `known`. A transcript bubble shows only data this
phone verified (full replay) or produced itself, and applies the same "no new moves for my seat" rule as opening.

Live group play (docs/specs/LIVE_PLAY.md): entry timestamps are the sender's claims. Replay only enforces what can be
checked deterministically — non-decreasing times from the start, and a TIMEOUT entry at least `turnSeconds` after the
previous entry, claimed by another seat. A modified client can lie about "now" (e.g. claim early or win a race by an
earlier timestamp); fork choice then settles races the same way on every phone. It still can't make moves for your
seat (only timeouts), change the rules' outcome of any input, or rewrite earlier entries without losing fork choice.
