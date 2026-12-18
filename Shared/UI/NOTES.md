# Shared UI — notes ("Dusk & calm" redesign, wave2/ui)

## Done (first pass)
- `HUDViews.swift`: `GlassView` (ultra-thin dark material + ink tint + 0.75 pt hairline, continuous corners),
  `UIMotion` (spring / enter / exit / burst), `ScoreHUDView` + `PlayerChip` (glass chips, seat-colored avatar ring
  with initial — "Player 2" -> "2", SF Pro name @70%, `Theme.digits` score with a gentle pop on change, active seat =
  thin glowing seat ring via a ring-shaped shadowPath, tracked-caps status line), rose `WarningBadge` (SF Symbol),
  `ActionPanel` (glass card, tracked-caps eyebrow, SF Pro bold title, styles: win = gold eyebrow/hairline/glow +
  burst, lose = calm, warning = rose), `PillButton` (filled = white pill + ink text; secondary = glass pill;
  `init(title:filled:color:)` still works, `color` is now optional), `ReplayBanner` (glass pill, pulsing seat dot, Skip).
- `GameHostViewController`: panel = spring fade + scale 0.96 + 14 pt rise (no off-screen slide), exit fade/scale 0.98;
  content changes while visible cross-dissolve; banner springs in/out; no emoji in titles; eyebrows (game name /
  "Match over" / "Couldn't verify"); success haptic + burst on a local win; HUD height grows when the warning shows.
- `PickerAndBubble.swift`: `BubbleRenderer` dusk card (icon + "GAME ROOM" + name + score + "Your move"/"Final" pill),
  captions "Your move · <status>" / "Final · a – b"; `GamePickerView` (adaptive 3–6 columns, subtle glass card per
  tile, tracked-caps headers, spring press); `RoomBackgroundView` (dusk sky + faint glow + stars, rendered per size);
  `GameDrawerView` (Messages compact header + grid, shared with the Lab preview).
- `Theme.swift`: icons lose the gloss (hairline instead); `GameArt.duskTile` (standard icon backdrop);
  `GameArt.roomBackdrop` / `roomBackground` are dusk now; `defaultIcon` is a dusk tile + SF Pro initial.
  **`Theme.skFontName` now returns SF Pro** via ".AppleSystemUIFont…" names (".SFUI-…" from
  `UIFont.systemFont().fontName` renders as Times in SKLabelNode!). Test: `testSpriteKitFontResolvesToSFPro`.
- `FlatArt.trees` bug fix: `ctx.fill(rect)` for trunks cleared the current path, so crowns never drew. Now `addRect`.
- Four in a Row: dusk meadow scene (sky, glow, stars, far hills, mist, tree line just above the board, meadow),
  flat periwinkle board + translucent ink back plate, flat discs with inner ring (`FourInARowGame.drawDisc`),
  gravity drop + damped settle, hover disc springs between columns + column highlight, hint under the board,
  fireflies + twinkling stars, win = breathing glowing capsule + burst + dimmed losers. New icon. Accent 0x7C7FE8.
- App icon (`tools/make_icons.swift`): dusk sky + hills, a speech bubble shaped like an arched doorway full of warm
  light, a small ink ball on the threshold. Regenerated App/Lab AppIcon + iMessage icon set.

## Done (second pass: polish + verify)
- Result / Send card: seat-colored score line (`ActionPanel.ScoreItem`, "● Player 1  9   ● Player 2  7"; plain
  status fallback when a game has no per-seat scores). Card a bit more compact (18/16/52/14) and sits 6 pt above the
  safe area (min 14 pt from the edge) -> ~167 pt tall, ~17 pt over `panelZone` on notch phones.
- Four in a Row: spare height goes first below the board (`panelClearance` 40) so the card never touches the board;
  cell floor 14 pt (no zero/negative cell on transient tiny layouts); `-fourHover` is DEBUG-only; losers dim to 0.6.
- Bubble: eyebrow/pill text 10.5 pt (reads at Messages' ~0.85x scale), pill 24 pt, softer rolling hills.
- Drawer: more air between the subtitle and the first section header. Messages error screen restyled (eyebrow +
  SF Pro, spring entrance) and now removed when the picker/game shows.
- Test `testActionPanelFitsSmallWidth` (buttons stay inside the card at SE width, card < 200 pt).
- Verified: notch phone + `-labFrame 375x667` (SE) + `-labFrame 375x667 -labTopInset 70` (SE, iMessage expanded).
  Final sheet `re/shots/ui_final.jpg` (Lab home, mid-game hover, result card, pass screen).

## Avatars (wave4/avatars) — details in `Shared/Avatars/NOTES.md`
- `ScoreHUDView.configure(names:localSeat:avatars:)`: `PlayerCircle` draws the player's avatar 3.5 pt inside the seat
  ring (`ScoreHUDView.avatarDiameter` = 43 pt), initial as fallback; inactive avatars dim slightly (0.84 / 0.9 day).
- Host: names prefer a friend's profile name over "Friend"; sets `stage.avatarProvider` (`GameStage.avatarImage`).
- `GameDrawerView.avatarButton` (top left, 36 pt) — the container presents `AvatarBuilderViewController.sheet()`.

## Shared settings + haptics (wave4/avatars stage B)
- `SharedSettings.swift`: `SharedDefaults.store` = App Group defaults (`group.com.meidadtroper.gameroom`) when the
  container exists, else standard. `Theme.mode` is stored there now (falls back to a pre-group value in standard);
  `Theme.reloadStoredMode()` re-reads it (Messages `willBecomeActive`, app foreground) and posts `didChange`.
- `Haptics.impact / selection / notify` gate every chrome haptic on `Haptics.isEnabled` (default on; the app's
  Settings switch). `GameStage.haptic(_:)`, new `hapticNotify(_:)` / `hapticSelection()` route through it.
  Game lanes still calling `UI*FeedbackGenerator` directly (CupPong, ColorContest, Darts, EightBall — 6 calls)
  should switch to the stage helpers so the switch silences them too.

## Messages resize gesture (wave5/touch)
- iOS 17+ Messages resizes/collapses an expanded app with a vertical pan that can start anywhere on the card. Apple's
  guidance for manual touch handling: override `UIView.gestureRecognizerShouldBegin(_:)` and return NO when the app owns
  the touch. `GameSKView` (the host's SKView) does that: foreign recognizers ask `GameStage.allowsMessagesResize(at:)`
  with the touch's START point. Default: allow while input is off (replays, waiting, results) or from the top strip
  (`messagesResizeEdge`, above `playArea`); block elsewhere. HUD / Send / Result card are sibling views -> always allowed.
  Color Contest also allows its own header. DEBUG logs `GAMEROOM-TOUCH ... allow|BLOCK` to confirm on a device.
- `isModalInPresentation` in MessagesViewController stays but does nothing for this (the card is a sheet in Messages).

## Records + friend faces (records lane)
- `RecordViews.swift`: `DrawerRivalry.make(book:chat:remotes:)` (1:1 = my record vs the friend across chats + their
  face; group = my record in this chat + up to 3 faces; nil on a first visit) and `DrawerFacesView` (30 pt disc /
  24 pt overlapping discs, avatar → initial → person glyph). `GameDrawerView.setRivalry(_:)` sets the faces (left of
  the theme toggle) and the subtitle — record FIRST ("5–3 vs Dana", "7–4 in this chat", "Pick a game to play with
  Dana") so tail truncation never cuts the numbers. Containers call it every time the drawer shows.
- Result card eyebrow = `GameHostViewController.resultEyebrow()`: "5–3 vs Dana" (this game, this match included,
  same one-line slot) or "Match over" (spectator / no single opponent / not counted).
- HUD names + avatars use `session.displayProfile(for:)` (pre-filled open seat in a 1:1 chat).
- `RecordDemo` (DEBUG) fills a separate demo book for review screens.

## Lab review flags (DEBUG)
`-uiBubbles YES` bubble gallery · `-uiPass YES` pass screen · `-uiDrawer YES` iMessage drawer preview ·
`-labReplay YES` per-player stores (replays like two phones) · `-uiHoldTurn/-uiHoldResult YES` keep the Send /
result card · `-uiHoldBanner YES` keep the replay banner · `-uiWarn YES` show the warning badge ·
`-fourHover <col>` Four in a Row hover preview · `-labFrame WxH` host in a centered WxH rect (small phones) ·
`-labTopInset N` extra top safe area (Messages expanded header) · `-uiRivalry YES|group|new|long` with `-uiDrawer`:
drawer header with rivalry data; with `-game`: Player 1 starts with a history vs Player 2 (result card eyebrow,
pre-filled seat). Unit test `BubbleArtTests` writes `re/shots/bubbles_test.png`.

## Live bubbles + spoiler-free template (FLOW lane)
- `BubbleRenderer` = `backdrop` + `iconTile` helpers (shared with `LiveBubbleView`) + `alternate` (the spoiler-free
  template: neutral "Tap to watch" / "Match over" pill, no score). `content(...)` is kept as a shim to `alternate`.
- `LiveBubbleView` (`LiveBubbleView.swift`): fixed 3:2 card (`LiveBubbleRenderer.fittingSize`: width min(max, 300)),
  states from `LiveBubbleState`; won = gold crown + "You win", lost = calm X + "You lost", draw neutral; avatar of the
  relevant seat. Drawn in the user's look (`Theme.withMode(Theme.userMode)`).
- Lab: `-uiLiveBubbles YES` = every state x Dusk/Daylight on light/dark chat backdrops (`Lab/LabLiveBubbles.swift`);
  `-uiBubbles YES` now shows the spoiler-free template.
- Settings: "Live bubbles" switch (Messages section), `LiveBubbleSettings.isEnabled`, key `gr.liveBubbles`, default on.
- Unverified on device: tap-to-expand from a transcript bubble (handoff fallback `LiveBubbleHandoff`), compose-field
  copy, MSSession collapsing with live layouts, notification text (`summaryText`). DEBUG logs: "GameRoom flow:".

## Constants
HUD: chips 52 pt, radius 20, coveredHeight 92 (+34 with warning). Panel radius 28, buttons 52 pt, ~167 pt tall. Picker tile
min 78 pt, spacing 10, card radius 20. Bubble 300×200 @3x, icon 100 pt.

## Next
- Tune other games' icons to `GameArt.duskTile` (their lanes). Consider SF Pro for `Theme.font` once games migrate.
- Real-device check of the Messages drawer + bubble in a chat (only previewed in the Lab here).

## Sound (feature/sound)
- Core sound system: `GameSound` (public API + settings `gr.music` / `gr.soundEffects`, `settingsDidChange` also
  posted by `Haptics.isEnabled`), `GameSoundEngine` (one AVAudioEngine + one AVAudioSourceNode, `.ambient` only over
  the default category, lazy start, idle pause, suspend/resume on resign/background, interruption / route /
  configuration / media-reset recovery, XCTest = offline), `GameSoundMixer` (48 voices, 2 music decks, ducking,
  limiter, trylock inbox), `GameSoundEffects` (17 synthesized effects), `GameMusicTracks` / `GameMusicInstruments` /
  `GameMusicBank` (5 procedural tracks, 8 intensity layers, sample-accurate sequencer), `GameStage+Sound`.
- Quick settings: `QuickSettingsView` (Music gold / Sound effects mint / Haptics sky; off = grey + strike / slashed
  symbol), `QuickSettings.toggle(in:below:)`, `QuickSettingsAvatarButton` (+ `.mine()` for UIKit screens). Host: tap
  my HUD circle; `hidesHUD` stages get the avatar button (`quickSettingsButton` placement; Color Contest = `.hidden`
  + its own "You" avatar). Lab flags: `-uiQuickSettings YES`, `-uiMusic <track>` (+ `-uiMusicIntensity 0.8`).
- Host plays `.win` / `.lose` on the result card (`playsResultSounds`), fades the stage's music at end of my turn,
  on the result and on disappear. Containers stop music when a party screen is removed.
- Mix tuned by measurement (no listening on the build machine): music RMS ~-17..-20 dBFS at intensity 0.5-0.95,
  energy kept above 120 Hz so phone speakers carry it (bass in octave 2-3 with harmonics, short kick tails).
- Sound pass (every game wired, see each game's NOTES "Sound"): Math Quiz quiz music builds with the clock; Burrow Bop
  arcade; Pile Up lounge (low); Color Mixer studio; Spin the Bottle party (lobby/setup, soft at the table); no music in
  TimeTap / aiming games / Beat Pads / Sing It Back. `GameAudioSession` = the one session policy (core engine + Beat Pads
  + Sing It Back). Every game haptic goes through `Haptics.isEnabled`.
- Review fixes: the idle engine pauses while Music is off (a kept request no longer keeps it awake); the Messages
  extension suspends sound on `willResignActive` (closing it / another chat / iMessage app: Messages stays active, no
  host-resign note) and resumes on `didBecomeActive`; `GameAudioSession.use(.record)` stops core music first; output
  ceiling -1 dBFS (limiter knee 0.7 -> 0.89 max, `testOutputNeverPassesMinusOneDBFS`); tracks within 2.5 dB at the same
  intensity (lounge +2 dB via `MusicSpec.level`; measured 1.7 dB at 0.5, 1.1 dB at 0.9; exported WAVs peak -2.9 to
  -5.9 dBFS, -15.9 to -17.0 LUFS); at most 2 compiled tracks cached (+ the playing one).
