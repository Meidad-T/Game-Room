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

Honest limits: without a server, a fully reverse-engineered client can still play "perfect"
inputs (aimbots) or hide from detection. What it can no longer do is *claim results its inputs
didn't earn*, change shared conditions, or redo turns.
