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
    static func scoreboard(of state: State) -> Scoreboard      // what the HUD + bubble show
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

Call `submit(move)` when the local player acts (only when `isInputEnabled`). The host validates,
applies, saves it (anti-redo) and then calls your `animate`. The **same `animate` plays your friend's
moves during the replay**, so physics games should re-run their deterministic simulation inside
`animate` to get the exact trajectory `apply` computed. If you animate in `update(_:)`, multiply
dt by `self.speed` (the Skip button speeds replays up).

Useful: `localSeat`, `playerNames`, `color(for: seat)`, `haptic()`, `hostViewController` (present system UI such
as a photo picker), `GameArt` (gradients, cached textures, text), `Theme` + `Theme.Dusk` (palette, fonts),
`FlatArt` (sky, glow, stars, hills, trees, skyline, string lights, flat balls), `Motion` (springs, pops, eased
counters, particle bursts) and `FlickTracker` (robust flick-to-throw input that survives Messages stealing touches).

**Look and feel: follow `docs/DESIGN.md` ("Dusk & calm": flat, layered, sleek — no glossy 3D, no cartoon).**

All art is drawn in code (CoreGraphics → `GameArt.texture`). No image files needed.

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

## Checklist before you call a game done

- [ ] `tools/test.sh` passes (contract tests run your bot for 40 matches + tamper checks)
- [ ] Moves are inputs, outcome computed in `apply`; `validate` bounds every field
- [ ] No OS trig / random / time in rules; DetMath + SeededRandom only
- [ ] Replay of the friend's turn looks identical to the live turn
- [ ] Works on a small phone (iPhone SE size) and in the iMessage expanded view
- [ ] Icon looks good at 72 pt in the picker
