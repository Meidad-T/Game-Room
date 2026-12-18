# Adding a game to Game Room

Game Room is built so that **a game is one folder**. You never edit the core, the picker, the
Messages extension or any list of games. Drop a folder into `Shared/Games/`, build, and the game
appears in the iMessage drawer, gets the shared HUD / send flow / replays / anti-cheat, and is
automatically covered by the contract tests.

Read `Shared/Games/FourInARow/` first. It's the reference implementation (~300 lines).

## The three files

```
Shared/Games/YourGame/
  YourGameRules.swift   // enum YourGameRules: GameRules   — pure logic, Foundation only
  YourGameGame.swift    // final class YourGameGame: NSObject, GamePlugin — descriptor + icon
  YourGameStage.swift   // final class YourGameStage: GameStage<YourGameRules> — SpriteKit view
```
Split further when it grows (e.g. `YourGamePhysics.swift`, `YourGameArt.swift`). Keep every type
name prefixed with the game name: all games compile into one module.

### 1. Rules (`GameRules`)

```swift
enum HoopsRules: GameRules {
    struct State: Codable, Equatable { ... }   // everything needed to continue the match
    struct Move: Codable, Equatable { ... }    // ONE player input (a shot, a disc drop, a throw)

    static func newMatch(_ setup: MatchSetup) -> State
    static func validate(_ move: Move, by seat: Seat, in state: State) -> MoveCheck
    static func apply(_ move: Move, by seat: Seat, to state: State) -> State
    static func phase(of state: State) -> MatchPhase           // .turn(seat) or .finished(result)
    static func scoreboard(of state: State) -> Scoreboard      // what the HUD + live bubble show (never the shared template)
    static func botMove(for seat: Seat, in state: State, rng: inout SeededRandom) -> Move
}
```

**A turn can contain several moves.** The core keeps letting the same seat move until `phase`
returns another seat (or `.finished`). At that moment the player gets the **Send** button and the
whole turn goes out as one iMessage. Examples: Four in a Row = 1 move per turn; Darts = 3 throws;
Hoops = 5 shots; 8 Ball = keep shooting while you pot your balls.

**Hard rules (these make anti-cheat work — the receiving phone re-runs every move):**

1. **Moves are raw inputs, never outcomes.** A basketball Move is the swipe, not "made it". A darts
   Move is the aim point + hold time, not "triple 20". `apply` computes the outcome.
2. **Deterministic.** Same state + same move ⇒ bit-identical result on every phone, every OS:
   * randomness only from `SeededRandom(seed: state.seed, stream: <something like the move index>)`
     — never `random()`, `shuffled()`, `randomElement()`, `Date()`, timers;
   * no `sin/cos/atan2/exp/pow` from the OS math library in anything that affects the outcome —
     use `DetMath.sin/cos/atan2/...`; `+ - * / squareRoot()` are fine;
   * fixed time step simulations (e.g. 1/240 s), never frame-time based;
   * use `Vec2` / `Vec3` (plain Doubles), not SIMD types (which may fuse multiply-adds).
3. **Quantize Move fields to Ints** (`Fixed.q(value, 1000)`) — exact through JSON and small URLs.
4. **`validate` rejects everything a hacked client could send that a real player couldn't**: and must
   never trap on hostile values (`Int.min`, `Int.max` — e.g. `abs(Int.min)` crashes; compare ranges instead).
   The contract test fuzzes every Move field with extreme values.
   out-of-range numbers, NaN, moving when it's not your turn, aiming outside the board, inputs
   faster than a finger, etc.
5. Store the seed in your `State` (`var seed: MatchSeed`) if you need randomness.
6. `botMove` must always return a valid move, and bots must always finish a match
   (the contract test plays 40 bot-vs-bot matches). Add a round/turn cap so matches always end.
7. All match randomness (rack order, wind, hoop motion) comes from the seed, so re-opening a turn
   can't re-roll conditions, and the friend's phone sees the exact same conditions.

### 2. Plugin (`GamePlugin`)

```swift
final class HoopsGame: NSObject, GamePlugin {
    typealias Rules = HoopsRules
    static let descriptor = GameDescriptor(id: "hoops", name: "Hoops", tagline: "...",
                                           category: .sports, rulesVersion: 1, accent: 0xFF8A1F, sortKey: 10)
    static func makeStage() -> GameStage<HoopsRules> { HoopsStage() }
    static func drawIcon(in ctx: CGContext, rect: CGRect) { ... CoreGraphics art ... }
}
```
* `id` is permanent (it's inside every message ever sent). Lowercase, digits, dashes.
* Bump `rulesVersion` whenever a change would make OLD moves replay differently (physics constants,
  scoring). Phones refuse to mix rules versions and ask the friend to update.
* Discovery is automatic: being an `NSObject` + `GamePlugin` is the registration.
* `isHidden: true` keeps a work-in-progress game out of the iMessage picker (still in the Lab).
* `category: .new` lists a game in the "New" section (first in the picker) while it's fresh.
* `revealsScoresInBubble: true` (score-attack games) lets the live bubble show the friend's score and the final
  "You win" / "You lost" without waiting for the replay. Default: spoiler-free until watched.

### 3. Stage (`GameStage<Rules>`)

A SpriteKit scene. Scene size == view size in points, origin bottom-left. The HUD covers the top;
keep important content inside `playArea`.

| Override | When |
|---|---|
| `setUp()` | once, build nodes |
| `layoutStage()` | size / playArea changed |
| `show(_ state)` | jump to a state (no animation) |
| `animate(move, by:, from:, to:, isReplay:, completion:)` | animate ONE move; call `completion()` once |
| `inputEnabledChanged()` | `isInputEnabled` flipped |
| `allowsMessagesResize(at:)` | may Messages' resize/collapse pan take a touch that began at this scene point? Default: only while input is off or from the top strip (see `GameSKView`) |

Call `submit(move)` when the local player acts (only when `isInputEnabled`). The host validates,
applies, saves it (anti-redo) and then calls your `animate`. The **same `animate` plays your friend's
moves during the replay**, so physics games should re-run their deterministic simulation inside
`animate` to get the exact trajectory `apply` computed. If you animate in `update(_:)`, multiply
dt by `self.speed` (the Skip button speeds replays up).

Useful: `localSeat`, `playerNames`, `color(for: seat)`, `haptic()`, `playSound(_:)` / `startMusic(_:)` (see Sound), `hostViewController` (present system UI such
as a photo picker), `GameArt` (gradients, cached textures, text), `Theme` + `Theme.Dusk` (palette, fonts),
`FlatArt` (sky, glow, stars, hills, trees, skyline, string lights, flat balls), `Motion` (springs, pops, eased
counters, particle bursts) and `FlickTracker` (robust flick-to-throw input that survives Messages stealing touches).

**Look and feel: follow `docs/DESIGN.md` ("Dusk & calm": flat, layered, sleek — no glossy 3D, no cartoon).**

All art is drawn in code (CoreGraphics → `GameArt.texture`). No image files needed.

## Sound (effects + music, all synthesized in code)

Every stage gets sound for free from the core (Shared/UI/GameSound*.swift, GameMusic*.swift). No audio files: effects
and music are synthesized at runtime, original. Every call is a silent no-op when the player turned it off (tap your
own avatar → Music / Sound effects / Haptics, or the app's Settings), when audio is unavailable, or while a replay is
fast-forwarded (Skip). Never block on audio, never check the settings yourself.

```swift
playSound(.correct)                                  // GameSoundEffect, balanced library levels
playSound(.pop, volume: 0.7, pitch: 1.2)             // volume 0...2, pitch = rate multiplier, pan: -1...1
playSound(.bonk, at: node.position)                  // panned a little toward a scene point
startMusic(.quiz, tempo: 136, intensity: 0.3)        // GameMusicTrack; tempo nil = the track's own BPM
setMusicIntensity(0.9)                               // 0 calm bed ... 1 every layer; smoothed (up ~0.5 s, down ~0.2 s)
setMusicTempo(150)                                   // glides there
stopMusic(fade: 0.8)
```
- **Effects** (`GameSoundEffect`): `tap`, `select`, `pop`, `whoosh`, `correct`, `wrong`, `tick`, `go`, `win`, `lose`,
  `cardFlip`, `cardSlide`, `chipClink`, `splash`, `stir`, `bonk`, `sparkle`. Repeated `tap` / `pop` / `bonk` /
  `chipClink` / `cardFlip` / swishes cycle through a few fixed pitch variants on their own; musical cues (`tick`,
  `correct`, `win`...) always sound the same. Big cues (`win`, `lose`, `correct`, `wrong`, `go`) duck the music.
- **Music** (`GameMusicTrack`): `quiz` (game-show energy, A minor ~132 BPM), `arcade` (bouncy chip-flavored, ~140),
  `lounge` (smooth swung jazz chords, ~96, card games), `studio` (lo-fi chill, ~84), `party` (upbeat house, ~124).
  Each is a few 4-bar sections with variations, fills and risers; `intensity` brings in layers in this order:
  chords → bass → kick/percussion → claps/snare/stabs → arpeggio → lead hook → extra (16th hats, fills, crashes).
  Typical quiz: `startMusic(.quiz, intensity: 0.35)` when a question appears, raise it as the clock runs
  (`setMusicIntensity(0.35 + 0.65 * elapsed / limit)`), drop it on a correct answer (`setMusicIntensity(0.3)`).
- **The host does the rest**: it fades your music when the screen goes away, when your turn is over (Send /
  Waiting card) and on the result card, where it also plays `.win` / `.lose` for the local player (override
  `playsResultSounds` → `false` if you play your own). Sounds during your friend's replay are welcome — the same
  `animate` runs, so the same sounds play.
- **Quick settings**: with the score bar, tapping your own avatar circle opens the row. With `hidesHUD`, the host
  adds a small avatar button top-left; move it with `override var quickSettingsButton` (`.topTrailing`,
  `.at(scenePoint)`) or return `.hidden` and call `showQuickSettings(below: myAvatarRectInScene)` from your own
  header (Color Contest does).
- Party games / UIKit screens: `GameSound.play(...)`, `GameSound.startMusic(..., owner: self)`,
  `GameSound.stopMusic(owner: self)`; `QuickSettingsAvatarButton.mine()` is a drop-in "my avatar" button that opens
  the quick settings (Spin the Bottle's top bar). Containers stop the music when a party screen is removed.
- Games with their own audio engine (Beat Pads, Sing It Back) can keep it, but go through the shared session policy
  `GameAudioSession` (`use(.ambient / .playback / .record)`, `relax()`) — never `AVAudioSession.setCategory` /
  `setActive(false)` yourself, or you cut the core sounds — and follow the player's switch: `GameSound.effectsEnabled` off
  = play silently (mute the output, keep the timing) and say so ("Sounds are off — tap your avatar to turn them on"),
  `GameSound.settingsDidChange` tells you when it flips. Listening games get no background music.
- Haptics: only `haptic(_:)` / `hapticNotify(_:)` / `hapticSelection()` (or `Haptics.*` in UIKit screens) — they respect
  the Haptics switch. A prepared `UISelectionFeedbackGenerator` for fast ticks must check `Haptics.isEnabled` first.

## Run it

```
tools/run_lab.sh -game hoops                 # Lab app, pass & play on one simulator
tools/run_lab.sh -game hoops -auto YES       # bots play both sides (watch the whole match)
tools/run_lab.sh -game hoops -autoLocal YES  # bot plays player 1, you play player 2
tools/shot.sh hoops_1                        # screenshot -> re/shots/hoops_1.jpg
tools/test.sh                                # unit + contract tests for every game
```
Env vars: `SIM_UDID` (which simulator), `DD` (DerivedData folder). The Lab uses the exact same
host + signed-message path as iMessage: every hand-over encodes the turn into a message URL and the
next player opens it as a received message.

To try it in real iMessage, run the `GameRoom` scheme on a device (or the simulator, choosing the
Messages app), open a chat, tap **+** → **More** → **Game Room**.

## Live group game (2–8 players, real time)

Opt in with `live:` on the descriptor (full contract: docs/specs/LIVE_PLAY.md). The core then gives you the lobby,
variable seats, auto-send after every move, live receive, the 25 s clock, timeout claims and fork choice:

```swift
static let descriptor = GameDescriptor(id: "pile-up", ..., seats: 8, live: LivePlay(minSeats: 2, turnSeconds: 25))
```
- Rules: `newMatch(setup)` gets `setup.seats` = the started player count (`minSeats...seats`). Add a timeout Move
  (encode the claimant) and implement `static func timeoutMove(for seat: Seat, claimedBy: Seat) -> Move?` +
  `static func isTimeout(_ move: Move) -> Bool`. The core enters it as `SeatedMove(seat: idleSeat, ...)` (so
  `validate(by: idleSeat)` must accept it on that seat's turn) and `apply` decides the effect (strikes, removal,
  last player standing wins). The core validates its timestamp and claimant; never read clocks in the rules.
- Stage: usually `hidesHUD = true` (you draw the table for N seats: `playerNames`, `avatarImage(for:diameter:)`).
  Optional hooks: `liveTurnChanged(seat:deadline:)` (timer ring), `liveClaimChanged(_:)`, `liveToast(_:)`
  (+ `drawsLiveToasts`); `liveTurnSeat` / `liveDeadline` / `liveClaim` hold the latest values. In claim mode the host
  already shows the post-timeout state and the next `submit` sends the claimed timeouts + your move together.
- Lab: `-game <id> -labLobby 4` (lobby, bots join, play vs bots), `-labLive bots -labSeats 5 -labIdle 2` (an idle bot:
  timer, claims, removal), `-labSeats 3` (pass & play). Reference: `Lab/LabCountGame.swift` (Lab-only demo).

## Party game (one phone)

For games played on one phone passed around the room (nothing sent to the chat), make a folder with a
`final class <Name>Game: NSObject, PartyGamePlugin` and its own UIKit screens instead of rules/stage/plugin:
- `descriptor` (`seats` = max players; `rulesVersion` unused), `makeViewController(context:)` returning your root
  view controller, `drawIcon` (on `GameArt.duskTile`, like match games).
- Call `context.close()` to leave (save first). The screen is a child view controller: it can present its own
  sheets/alerts; Messages dismisses them when it collapses. Save your state yourself (the extension's
  `UserDefaults.standard`, with an expiry) after every change and in `willMove(toParent: nil)`.
- Support Dusk and Daylight; layouts must fit an iPhone SE in the expanded view (`-labFrame 375x667 -labTopInset 70`)
  with the keyboard up. Views that track drags override `gestureRecognizerShouldBegin(_:)` and return `false` for
  Messages' gestures while they own the touch (and treat `touchesCancelled` as a release).
- No contract test runs for party games: add your own unit tests (see Tests/SpinTheBottleTests.swift) and add DEBUG
  Lab flags so every screen can be screenshotted. Example: Shared/Games/SpinTheBottle/.

## Checklist before you call a game done

- [ ] `tools/test.sh` passes (contract tests run your bot for 40 matches + tamper checks)
- [ ] Moves are inputs, outcome computed in `apply`; `validate` bounds every field
- [ ] No OS trig / random / time in rules; DetMath + SeededRandom only
- [ ] Replay of the friend's turn looks identical to the live turn
- [ ] Works on a small phone (iPhone SE size) and in the iMessage expanded view
- [ ] Icon looks good at 72 pt in the picker
