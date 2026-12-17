# Live group play (core) — spec

Status: SPEC for wave 6 (branch `core/live-play`). First user: Pile Up (2–8 players). Everything here is
game-agnostic: any future group game opts in through `GameDescriptor.live`.

Goals (owner's words, paraphrased): send a game to a 1:1 or group chat → a LOBBY shows everyone (joined, ready,
waiting) → the host taps a green Start capsule → play goes around the table, and every action is SENT
AUTOMATICALLY (no Send button) so it feels real time → a player has 25 s per action, otherwise the next player
may play and the idle player is skipped → 3 timeouts in a row = removed from the match.

Platform facts this relies on (Messages headers, iOS 17+):
- `MSConversation.send(_:completionHandler:)` sends without the compose field; "The app must be visible and have had a
  recent touch interaction since either last launch or last send to succeed." Every action here is a tap → OK.
  On failure fall back to `insert(_:)` and show a small "Tap Send" hint.
- `didReceive(_:conversation:)` is called for messages from other instances of this extension while OUR extension is
  active in that conversation → live updates when people have the game open. Others get normal bubbles/notifications.
- Remote participant ids are per contact on this device (see RecordBook); the extension never learns names except
  what players send (PlayerProfile) and the RecordBook friend cache.
- `MSSession`: one session per match so the transcript shows one bubble that keeps updating.

## 1. Descriptor

```swift
public struct LivePlay {           // nil on classic 2-seat turn-based games (unchanged behaviour)
    public var minSeats: Int        // e.g. 2; GameDescriptor.seats = max seats (e.g. 8)
    public var turnSeconds: Int     // 25 — per ACTION (each entry resets the clock)
    public init(minSeats: Int = 2, turnSeconds: Int = 25)
}
GameDescriptor.live: LivePlay?      // new init param, default nil
```
A live game: lobby before the match, variable seat count (`minSeats...seats`), auto-send after every local move,
live receive, per-entry timestamps, timeout claims, fork choice. Kicking idle players is a RULES decision (see 3).

## 2. Lobby (before any move)

- Host picks the game → a match id + seed are created and a LOBBY packet is sent at once (auto-send).
- Lobby state (on the wire, signed like every packet): host id, created ts, and the JOINED set:
  `[(playerID, profile, joinTs)]`. The host is always first. Others are ordered by (joinTs, playerID) — so every
  device that knows the same set computes the same seat order.
- Joining: a chat member opens the lobby (bubble or live), sees it, taps **Join** (= ready). Their device merges
  `joined ∪ {me}` with every lobby packet it has seen for this match (G-Set union, stored per match in MatchStore)
  and sends the merged lobby. Every device in the lobby screen receives lobby packets live and merges them.
- Start: only the host. Enabled when `joined.count >= minSeats`. The start packet fixes `players` (ids by seat),
  `profiles`, the seed and a start ts; from now on it is a normal match record whose `players.count == joined.count`
  and `R.newMatch(setup)` gets `setup.seats = players.count`. Join packets that arrive after start are ignored.
  Devices whose id is not in the started players become SPECTATORS ("This game started without you").
- Lobby UI (core, generic, `LobbyViewController` in Shared/UI, game accent + docs/DESIGN.md, Dusk + Daylight):
  game icon + name, a row per JOINED player (avatar from profile, name, green "Ready" check), then "Waiting…" spots for
  chat members who haven't joined (count = chat size − joined; show cached faces/names from RecordBook for known
  remote ids), host badge on the host. Buttons: **Join** (not joined), "Waiting for <host> to start…" (joined, not
  host), and for the host a green capsule **Start** (disabled until minSeats) at the bottom. Leave = Close (no
  "unjoin" in v1). The host may also cancel.
- Lab: `-labLobby N` shows a lobby with N simulated friends joining one by one (bots), so screenshots/tests work.

## 3. Entries, timestamps, timeouts

- Every move (entry) gets a claimed timestamp: `MatchRecord.times[i]` = epoch ms from the device that made it
  (wire `t`, parallel to `m`). Live games: required, non-decreasing; start ts = record `st`. Classic games: absent.
- The clock for the seat to act: `deadline = (last entry ts, or start ts) + turnSeconds*1000`.
- TIMEOUT entries are ordinary moves made "for" the idle seat: `R.timeoutMove(for: idleSeat, claimedBy: claimant)`
  returns the game's own Move value (nil = game has no timeouts) and `R.isTimeout(move)` recognises it. The entry is
  `SeatedMove(seat: idleSeat, move: timeoutMove)` so replay's `phase == .turn(entry.s)` check still holds and the
  RULES decide what a timeout does (Pile Up: take a pending stack or draw 1, turn passes, idle strike +1, 3
  consecutive strikes → removed). New GameRules hooks, both with defaults:
  `static func timeoutMove(for seat: Seat, claimedBy: Seat) -> Move?` (default nil),
  `static func isTimeout(_ move: Move) -> Bool` (default false).
- Core validation of a timeout entry (deterministic, from claimed timestamps): `ts >= previous entry ts +
  turnSeconds*1000`, claimant != idle seat, claimant is a seat of the match. A normal move has NO deadline (a late
  play is valid if nobody claimed first; fork choice settles races).
- Claiming: when `now >= deadline` the device of the seat that would act after the skipped seats may act. The core
  computes the skip chain by applying timeout moves to scratch states until `phase` reaches the local seat (stop if
  it loops or finishes). Timestamps: `ts_j = deadline_j` (earliest legal) for all skips but the last, the last one
  = `max(deadline_k, now - 1)`, so the local move at `now` is in its own fresh 25 s. The local player's first action
  submits `[timeouts..., move]` together (one auto-send). Only offered when the chain ends at the local seat.
- Forged-seat rule (existing) keeps rejecting new moves for MY seat in someone else's packet — EXCEPT timeout moves
  (anyone may claim my timeout).

## 4. Auto-send and live receive

- `MatchTransport` gains `deliverNow(_ turn: OutgoingTurn, completion: @escaping (Bool) -> Void)` (default: `deliver`
  + true). Messages: `conversation.send(message)` with the match's MSSession; stays expanded (no compact request);
  on error → `insert` + host shows "Tap Send to share your move" chip.
- Host (live games): no Send card. After EVERY local move (and lobby join/start) → `deliverNow`. Input stays enabled
  when it's still my turn (multi-move turns, e.g. Pile Up's Dump sequence).
- `MessagesViewController.didReceive(_:conversation:)`: if the open host/lobby is this match → `host.receiveLive(url,
  message)`. The session INTEGRATES the packet:
  - extends my chain (my entries are a prefix of theirs) → verify + animate only the new entries;
  - my chain extends theirs (theirs is older) → ignore;
  - diverge at index i → FORK CHOICE: the entry with the smaller timestamp wins; equal → smaller SHA256 of the
    entry's canonical JSON. If theirs wins: adopt it (jump to the new state with a short "<Name> was first" toast; my
    losing entries are dropped). If mine wins: ignore (they'll converge when they get any later message).
  - Opening a bubble uses the same integration against the stored chain (MatchStore keeps the latest accepted packet
    URL per live match), so a shorter WINNING fork is accepted even if it has fewer moves (live games replace the
    `known`-count stale guard with this rule; classic games keep the old guard unchanged).
- **Delivery robustness** (owner's real-device report: a friend's Ready only showed after reopening the game).
  `didReceive` only fires while our extension is active in that chat and can't be watched in the simulator, so:
  - every arrival is routed by `LiveInbox.route` (Shared/Engine/LiveDelivery.swift): the match on screen →
    `receiveLive`; anything else is KEPT — lobby packets merge into the store's union, chains become the match's
    unverified inbox candidate (`MatchStore.liveInboxURL`) — so a packet that lands before the screen is up, while
    another match shows, or in another extension instance (transcript bubble) is not lost;
  - while a live lobby / match is on screen `LiveHostViewController` polls every 2 s (main run loop, common modes,
    stopped when it disappears) and on appear / `didBecomeActive` / same-chat re-activation (`refreshLive`): the
    store's lobby union, the inbox candidate, and `MatchTransport.observedLivePackets` (Messages: the selected message,
    which Messages may refresh when the session's bubble updates). Each URL is integrated once; the lobby's `update`
    is a no-op when nothing changed, so polling is cheap and silent;
  - a re-activation in the same chat (e.g. back from another app) keeps the live screen and catches up instead of
    showing the picker; a message without a known session reuses the selected bubble's session (no second bubble);
  - Join shows my Ready at once; if `send` fails (staged with `insert`) the lobby shows the same "Tap Send to share"
    chip as the game (also for the host's own lobby / start), so nobody waits for a packet that never left;
  - hidden on-device diagnostics: triple-tap the top of a live lobby / match → a glass panel with the last 12 events
    (didReceive: kind, match, session tag, → screen / kept / dropped + why; poll hits; send ok / FAILED + error code;
    re-activation). In memory only, harmless in release. Lab: `-uiLiveDiagnostics YES`, `-labSendFails YES`.
- The stage gets live hooks: `liveTurnChanged(seat: Seat?, deadline: Date?)` (draw your own timer ring),
  `liveToast(_ text: String)` (optional), and the session exposes `canClaim(now:)` so the stage can show "Dana ran out
  of time — your turn".

## 5. Variable seats and everything that assumed 2

- `MatchCodec.decode`: live games accept `players.count` in `minSeats...seats`; classic stay `== seats`.
- `SelfTest` / contract tests: live games are played with random seat counts 2...max, including timeout entries
  (random claims) — matches must still always finish.
- HUD: live games normally `hidesHUD` (the stage draws the table); names/avatars for N seats via
  `stage.playerNames` / `avatarProvider` as today.
- RecordBook: N-player results (win = my seat won; loss otherwise; draw). LiveBubble/alternate: group chats already
  use the spoiler-free template; 1:1 live bubbles keep working for 2-seat live matches.

## 6. Tests the core MUST have (multi-device simulation harness, `Tests/LiveSimTests.swift`)

A tiny test-only live game (e.g. `LiveCountRules`: seats take turns adding 1..3, timeouts skip, 3 strikes kick, first
to 30 wins) + N virtual devices (separate MatchStores + transports, own clocks with ±2 s skew) exchanging packets
with random delays, reordering and drops. Cover: 2/3/5/8 players; simultaneous joins (union converges); start with
late joiners (spectators); auto-send chain; claims by the right seat; double claims; late play vs claim (earliest
wins); every device converges to the same final record; no device ever accepts a forged move for its seat;
kick after 3 consecutive timeouts; a 1-device-left win.
