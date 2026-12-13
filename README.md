# Game Room

An iMessage game pack: pick a game from the Messages app drawer, play your turn, send it; your
friend taps the bubble, watches your turn replay, plays theirs, sends it back. No server: every
turn travels inside the message, signed and verified.

Games so far: **Color Contest** (find the photo with the most of a color), **Cup Pong**, **Hoops**
(basketball shootout), **Darts** (301), **8 Ball** (pool), **Four in a Row** (the reference game for developers).
Look and feel: `docs/DESIGN.md` ("Dusk & calm").

## Run it on your iPhone (iMessage)

1. Open `GameRoom.xcodeproj` in Xcode.
2. Xcode ▸ Settings ▸ Accounts: make sure your Apple ID is signed in.
3. Select the **GameRoom** target and the **GameRoomMessages** target ▸ Signing & Capabilities:
   check "Automatically manage signing" and pick your team (currently `2QXFLP2P6X`).
4. Choose the **GameRoom** scheme, your iPhone as destination, press Run. When Xcode asks which app
   to launch, pick **Messages**.
5. In any iMessage chat: **+** ▸ **More** ▸ **Game Room**. Both phones need the app.

## Play without iMessage (Game Room Lab)

The **GameRoomLab** scheme is a normal app for pass-and-play on one phone, using the exact same
engine and signed-message path. Great for developing games:

```
tools/run_lab.sh -game hoops -auto YES      # simulator, bots play both sides
tools/run_lab.sh -game darts                # you play both sides
tools/test.sh                               # unit tests + contract tests for every game
```

## Adding games

One folder per game, no core changes, automatic discovery and testing — see
[`docs/ADDING_A_GAME.md`](docs/ADDING_A_GAME.md). Architecture: [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md).
Anti-cheat design (incl. the GameSeagull tweak's hacks and our answers): [`docs/ANTI_CHEAT.md`](docs/ANTI_CHEAT.md).

## Tools

- `tools/run_lab.sh`, `tools/shot.sh`, `tools/test.sh`, `tools/sheet` (contact sheets)
- `tools/make_icons.swift` — regenerates the iMessage / app icons
- `UITests/` — drives the real Messages app in the simulator (`GameRoomUITests` scheme). Note: on the
  iOS 27.2 simulator Messages loads the extension but doesn't display third-party app drawers, so
  test the iMessage UI on a device.
