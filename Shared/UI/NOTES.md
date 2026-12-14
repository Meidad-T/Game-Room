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

## Lab review flags (DEBUG)
`-uiBubbles YES` bubble gallery · `-uiPass YES` pass screen · `-uiDrawer YES` iMessage drawer preview ·
`-labReplay YES` per-player stores (replays like two phones) · `-uiHoldTurn/-uiHoldResult YES` keep the Send /
result card · `-uiHoldBanner YES` keep the replay banner · `-uiWarn YES` show the warning badge ·
`-fourHover <col>` Four in a Row hover preview · `-labFrame WxH` host in a centered WxH rect (small phones) ·
`-labTopInset N` extra top safe area (Messages expanded header). Unit test `BubbleArtTests` writes `re/shots/bubbles_test.png`.

## Constants
HUD: chips 52 pt, radius 20, coveredHeight 92 (+34 with warning). Panel radius 28, buttons 52 pt, ~167 pt tall. Picker tile
min 78 pt, spacing 10, card radius 20. Bubble 300×200 @3x, icon 100 pt.

## Next
- Tune other games' icons to `GameArt.duskTile` (their lanes). Consider SF Pro for `Theme.font` once games migrate.
- Real-device check of the Messages drawer + bubble in a chat (only previewed in the Lab here).
