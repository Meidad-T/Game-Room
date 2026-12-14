# Game Room architecture

An iMessage app with many small turn-based games. **No server**: each turn travels inside the
iMessage itself, so running costs are zero.

```
Shared/                      compiled into BOTH the Messages extension and the Lab app
  Core/                      pure Swift, no UI
    GameRules.swift          the protocol every game's rules implement
    MatchRecord.swift        match log, replay engine, signed/compressed wire format
    Integrity.swift          packet signing, injected-library detection, commit–reveal helper
    MatchStore.swift         per-device memory: unsent turns, newest seen move, stats
    SeededRandom.swift       deterministic RNG (xoshiro256**)
    DetMath.swift            deterministic trig, Vec2/Vec3, fixed-point helpers
  Engine/
    GamePlugin.swift         GameDescriptor + GamePlugin (one per game)
    GameCatalog.swift        AnyGame + runtime discovery of all plugins
    GameSession.swift        a live match on this device (open / verify / submit / deliver)
    SelfTest.swift           the contract test every game gets for free
  UI/
    GameStage.swift          SpriteKit base class games subclass
    GameHostViewController   shared game screen: stage + HUD + replay + send/result panels
    HUDViews.swift           score chips, action panel, buttons, replay banner
    PickerAndBubble.swift    game picker grid + message bubble art
    Theme.swift              colors, fonts, CoreGraphics art helpers, texture cache
  Games/<Name>/              ONE FOLDER PER GAME (see ADDING_A_GAME.md)
MessagesExtension/           MSMessagesAppViewController — the only file that imports Messages
App/                         home-screen app (embeds the extension): welcome + how to play, avatar builder, settings
Lab/                         dev app: pass & play, bot autoplay, launch flags, self tests
Tests/                       core tests + contract tests over GameCatalog.all
tools/                       run_lab.sh, shot.sh, test.sh, sheet
```

## Responsibilities (single responsibility, open/closed)

| Piece | Knows about | Never knows about |
|---|---|---|
| `GameRules` (per game) | its own state/moves | UI, messages, other games |
| `GameStage` (per game) | drawing + touch for its game | messages, sending, replays flow |
| `GamePlugin` (per game) | descriptor, icon, which stage | anything else |
| `GameCatalog` | finding plugins at runtime | specific games |
| `GameSession` | verifying/applying moves, local persistence | UI, Messages framework |
| `GameHostViewController` | turn flow + shared HUD/panels | specific games, Messages framework |
| `MessagesViewController` | MSConversation/MSMessage/MSSession | specific games |
| `MatchTransport` protocol | the seam between host and container (iMessage or Lab) | |

Adding game #500 touches only `Shared/Games/Game500/`. Core changes are needed only for new
*kinds* of capability (e.g. 3+ player turn orders), and are made once for all games.

## A turn, end to end

1. Player taps a game in the drawer → `GameHostViewController` with `.new` → seat 0 = local
   participant id. (If an unsent turn of that game exists in this chat, it's resumed instead.)
2. Touch → stage `submit(move)` → `GameSession.submit`: `validate` → `apply` → the record (seed +
   all moves) is encoded and **saved as "pending" before the move animates**.
3. When `phase` says it's someone else's turn: **Send** → `MatchCodec.encode` → JSON → zlib →
   base64url → HMAC-signed URL → `MSMessage` (same `MSSession`, so the old bubble collapses) →
   inserted in the chat.
4. Friend taps the bubble → `MatchPacket.open` (signature) → `MatchCodec.decode` →
   `MatchEngine.replay` re-runs **every** move from the seed with the friend's own rules →
   fingerprint compared with the sender's → stage replays the unseen moves → their turn.

## Why no CloudKit (yet)

A full match fits in a few hundred bytes to ~2 KB of URL (the contract test reports the size per
game and fails above 5000 chars). Live/real-time games or very long matches can add a
`MatchTransport`/storage that keeps big payloads in CloudKit's public database and puts only an id
in the message — without changing any game.
