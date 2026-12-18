# Game Room architecture

An iMessage app with many small turn-based games. **No server**: each turn travels inside the
iMessage itself, so running costs are zero.

```
Shared/                      compiled into BOTH the Messages extension and the Lab app
  Core/                      pure Swift, no UI
    GameRules.swift          the protocol every game's rules implement
    MatchRecord.swift        match log, replay engine, signed/compressed wire format
    Integrity.swift          packet signing, injected-library detection, commit–reveal helper
    MatchStore.swift         per-device memory: unsent turns, newest seen move (+ `records`)
    RecordBook.swift         local win/loss records (game / chat / opponent) + friend-face cache, chat key
    SharedDefaults.swift     the App Group defaults (shared by the home-screen app and Messages)
    SeededRandom.swift       deterministic RNG (xoshiro256**)
    DetMath.swift            deterministic trig, Vec2/Vec3, fixed-point helpers
  Engine/
    GamePlugin.swift         GameDescriptor + GamePlugin (one per game)
    GameCatalog.swift        AnyGame + runtime discovery of all plugins
    GameSession.swift        a live match on this device (open / verify / submit / deliver)
    SelfTest.swift           the contract test every game gets for free
  UI/
    GameStage.swift          SpriteKit base class games subclass (+ GameStage+Sound.swift: playSound / startMusic ...)
    GameSound*.swift         sound: settings + API (GameSound), engine/session (GameSoundEngine), realtime mixer,
                             synthesized effects; GameMusic*.swift: tracks, instruments, bank + sequencer
    GameAudioSession.swift   the one audio-session policy (core sound + Beat Pads / Sing It Back's own engines)
    QuickSettingsView.swift  tap-my-avatar row: Music / Sound effects / Haptics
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
| `PartyGamePlugin` (per party game) | descriptor, icon, its own UIKit screens + local save | messages, sessions, rules, bubbles |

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

## Turn attachments (media sent with a turn)

A stage may send a media file to the chat together with the turn being played (Sing It Back: the player's real
voice recording, so the friend can hear it and laugh): `GameStage.attachToTurn(fileURL, filename:)` ->
`GameSession.attach` (kept per turn, replaced by filename, dropped once delivered; files that no longer exist are
skipped) -> `OutgoingTurn.attachments: [TurnAttachment]` -> the container. `MessagesViewController.deliver` sends each
one first with `MSConversation.sendAttachment(_:withAlternateFilename:)` (falls back to `insertAttachment` in the
compose field if Messages refuses), then inserts the game message exactly as before; live `deliverNow` sends them
alongside. The Lab transport only logs them (`GAMEROOM-ATTACH:`). Attachments are display-only: never in the packet,
replay, fingerprint or anti-cheat (the receiving game only reads the signed moves). Files live in the extension's tmp
directory and are cleaned up by the game that made them. They are kept with the unsent turn (`MatchStore.Pending.
attachments`, path + filename): a turn restored unsent (Messages closed before Send) goes out with them. Tests:
`Tests/SingItBackRulesTests.swift` (`testTurnAttachmentReachesTheTransport`, `testUnsentTurnKeepsItsAttachment`).

## Sound (effects + procedural music, no audio files)

One `AVAudioEngine` per process (`GameSoundEngine.shared`) with ONE `AVAudioSourceNode` that renders
`GameSoundMixer` (44.1 kHz stereo; the engine's main mixer converts to the hardware rate):
- **Mixer** (realtime core): 48 sample voices (linear-interpolated resampling = pitch), an effects bus, two music
  decks (crossfades), per-layer music gains, ducking under big effects, a soft limiter (ceiling -1 dBFS). Other threads talk to it
  through a locked inbox the render only *tries* to take (`os_unfair_lock_trylock`), so the audio thread never
  waits; no allocation in `render`. Voices hold their sample, so a buffer lives until its last voice ends.
- **Effects** (`GameSoundEffect`, `GameSoundEffectsRenderer`): synthesized once per process (`GameSound.prepare()`
  renders the library off the main thread when a host appears; any missing one renders on first use, each is tiny).
- **Music** (`GameMusicTrack` → `MusicSpec` data in GameMusicTracks.swift): sections of 16-step patterns (drums,
  bass roles, chord pad / stabs, arp ladder indices, lead notes), chord symbols, swing, 8 intensity layers.
  `GameMusicBank` renders the instruments a track needs (drums 44.1 kHz, tones 22.05 kHz; < 6 MB per track, the 2
  latest kept + the playing one) off the main thread and compiles the patterns into plain arrays; `GameMusicSequencer` (owned by the audio thread) runs a
  sample-accurate 16th-note clock with smoothed tempo + intensity and emits note events.
- **Lifecycle**: lazy start on the first sound; paused after 4 s of silence with no music wanted (a track kept while
  Music is off doesn't count); music fades + engine pauses on resign-active / background (app and Messages host
  notifications, and the extension's own `willResignActive`) and comes back on return;
  restarts after interruptions, route / configuration changes and media-services resets; every failure = silence.
  Session: ONE policy for everyone, `GameAudioSession` (Shared/UI/GameAudioSession.swift): resting `.ambient` +
  mixWithOthers; a game may `use(.playback)` / `use(.record)` (`.playAndRecord`, stops core music first) while it
  needs it and `relax()`s back;
  the session is only deactivated when the core engine isn't running; the core only turns the default `.soloAmbient`
  into `.ambient` (Sing It Back / Beat Pads keep theirs). Their own audio follows `GameSound.effectsEnabled` (muted, same
  timing) with a "Sounds are off — tap your avatar" hint.
- **Settings** (`SharedDefaults`): `gr.music`, `gr.soundEffects` (+ `gr.haptics`), `GameSound.settingsDidChange` for all
  three. Music off fades the track and keeps the request (it returns when music is on); effects off silences ringing
  effects within ~30 ms. Changed from the in-game quick settings (`QuickSettingsView`: tap my avatar circle in the
  HUD, the host's avatar button on `hidesHUD` stages, `QuickSettingsAvatarButton.mine()` on party screens) or the
  app's Settings.
- **Ownership**: `startMusic(owner:)`; stop / intensity / tempo from another owner are ignored, so a screen going away
  never stops the next one's music. `GameHostViewController` stops its stage's music on disappear / end of my turn /
  result (and plays `.win` / `.lose` there); containers stop any music when a party screen is removed.
- **Tests** (`Tests/GameSoundTests.swift`): under XCTest `GameSoundEngine.isOffline` = no hardware, tests render the
  mixer (and once through a real engine in manual rendering mode). With `/tmp/gr-sound-export` present the export
  test writes `sound_<track>.wav` + `sound_sfx.wav` to listen to.

## Turn flow + message bubbles (live, spoiler-free)

- **Two counters per match** in `MatchStore`: `known` (newest move count this phone has verified or sent — the
  anti-cheat / stale guard, unchanged) and `watched` (`MatchStore+Live.swift`: moves this phone has *watched* — its
  opening replay finished or skipped, or it played them). The opening replay starts at
  `min(n, max(watched, n - 16))` and never re-animates the local seat's own moves (`GameSession+Flow.swift`).
  `markDelivered` advances both, so re-opening my own sent/staged bubble never replays my round even when Messages
  skips `didStartSending`. A friend's record that extends my pending turn advances `known` over my verified moves and
  clears the lock (no false "Move rejected"); different moves for my seat are still `.forgedSeat`.
- **Shared template** (`BubbleRenderer.alternate`): every viewer and notification sees it, so it is spoiler-free —
  card art + game name + "<Name> played · Tap to watch" / "Match over · Tap to see who won", summary "Played <Game>".
- **Live bubbles** (`MSMessageLiveLayout`, template as the alternate): each phone draws its own bubble in a
  TRANSCRIPT-style MessagesViewController (`MessagesExtension/MessagesTranscript.swift`, never opens a game or the
  picker). It shows a verified `LiveBubbleSummary` (cached by packet tag `t` from `outgoingTurn` / `.open`, otherwise
  `AnyGame.liveSummary` decodes off the main thread) resolved by the pure `LiveBubbleState.resolve` decision table
  (`Shared/Core/LiveBubble.swift`): unwatched states show no score or result; watched finished = crown "You win" /
  calm X "You lost". Drawn by `LiveBubbleView` (fixed 3:2). Refreshes on `MatchStore.didChange`, `Theme.didChange`
  and a Darwin notification.
- **Capability gate**: packets carry an optional display-only `c` (sender client capability, 1 = live bubbles;
  not in replay or the fingerprint; older apps ignore it). A turn goes out live only if `AppConfig.liveBubbles`, the
  user's "Live bubbles" switch (`gr.liveBubbles`) and the friend's capability for this match (`MatchStore.peerCapability`)
  allow it, in a 1:1 chat only (every group member gets the bubble, and only the other player's app is known) — the
  first message of a match is always the template.

## Live group play (docs/specs/LIVE_PLAY.md)

Games with `GameDescriptor.live` (2–`seats` players) open in `LiveHostViewController` (Shared/UI): first the
`LobbyViewController` (lobby = a G-Set of joined members in the signed envelope's `l`, merged per match in
`MatchStore+LivePlay.swift`; seat order = host first, then join time, then id), then the normal game host once the
host's START packet (`st` = start ts, `p` = lobby order) exists. Every entry carries a claimed timestamp (`t`, deltas;
`MatchRecord.times`). Every local move is sent at once (`MatchTransport.deliverNow` → `MSConversation.send`, fallback
`insert` + "Tap Send" chip) and packets of the open match arrive through `didReceive` → `LiveReceiving.receiveLive` →
`GameSession.integrate`: extend / ignore / FORK CHOICE (`LiveChain.relation`: at the first differing entry the
earlier timestamp wins, then the smaller SHA-256 of the entry) — a total order, so every device converges. Live games
replace the `known` stale guard with this (the store keeps the latest accepted chain per match). Timeouts are ordinary
rules moves (`timeoutMove` / `isTimeout`) the next seat may claim once due (`LiveChain.claim`); replay checks their
timestamps (`>= previous + turnSeconds`) and claimant. The forged-seat rule still rejects new non-timeout moves for my
seat. Tests: `Tests/LiveSimTests.swift` (N virtual devices, skewed clocks, lossy reordering network).

## Records and friends' faces (local only)

No server and no contact access, so everything here is per device (`RecordBook`, App Group defaults, so the
home-screen app shows it too):
- **Chat key**: `MSConversation.localParticipantIdentifier` is the SAME in every chat on a device, so
  `conversationKey` / `chatKey` = `RecordBook.chatKey(local:remotes:)` (SHA-256 of my id + the SORTED
  `remoteParticipantIdentifiers`, 35 chars). Unsent turns are found per chat with it (`MatchStore.unsentTurn`).
- **Counting**: each finished match counts once (dedup by match id): at `markDelivered` when I finish it, once
  their final move has been watched when they do (`noteWatchedAll`: the drawer never spoils the replay). Per game (lifetime), per chat, per opponent (packet player id). Spectators, problems
  (stale / forged / errored opens) and `MatchTransport.countsRecords == false` (Lab Player 2) never count.
- **Friend faces**: on every verified open the other seats' profiles are cached by packet player id, and the
  opened message's `senderParticipantIdentifier` is linked to the packet's sender id (remote ids are per contact,
  so a friend met in a group is recognized in your 1:1 chat). `GameSession.displayProfile(for:)` shows that
  profile on the ONE unclaimed seat of a 1:1 match (HUD only — never written into a packet; groups never pre-fill).
- Shown in the Messages drawer header (`DrawerRivalry`: "5–3 vs Dana" + face), the result card eyebrow
  ("5–3 vs Dana", this game) and the home-screen app ("Your record" + "Rivals").

## Party games (one phone)

A second, one-time *kind* of game (Shared/Engine/PartyGamePlugin.swift): played on ONE phone passed around the
room; nothing is sent to the chat. `final class X: NSObject, PartyGamePlugin` (descriptor + `makeViewController` +
`drawIcon`) is discovered like any game; `AnyGame.kind == .party` (`isLocalOnly`). Containers call
`makePartyScreen(PartyContext(close:))` instead of `makeHost`: Messages `pick`/`present` (never `open` — a message
URL naming a party game shows the "newer version" error; `startNewMatch` ignores it), the Lab's `startNewMatch`.
Collapsing to compact dismisses any sheet the party screen presented and removes it (it saves in
`willMove(toParent: nil)`). Party games have no GameRules, replays, bubbles or contract test:
loops over rules/bubbles use `GameCatalog.matchGames`; a party game's `selfTest()` returns a failing report on
purpose. First party game: Spin the Bottle (Shared/Games/SpinTheBottle/NOTES.md).

## Why no CloudKit (yet)

A full match fits in a few hundred bytes to ~2 KB of URL (the contract test reports the size per
game and fails above 5000 chars). Live/real-time games or very long matches can add a
`MatchTransport`/storage that keeps big payloads in CloudKit's public database and puts only an id
in the message — without changing any game.
