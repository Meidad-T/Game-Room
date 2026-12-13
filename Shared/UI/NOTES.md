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

## Lab review flags (DEBUG)
`-uiBubbles YES` bubble gallery · `-uiPass YES` pass screen · `-uiDrawer YES` iMessage drawer preview ·
`-labReplay YES` per-player stores (replays like two phones) · `-uiHoldTurn/-uiHoldResult YES` keep the Send /
result card · `-uiHoldBanner YES` keep the replay banner · `-uiWarn YES` show the warning badge ·
`-fourHover <col>` Four in a Row hover preview. Unit test `BubbleArtTests` writes `re/shots/bubbles_test.png`.

## Constants
HUD: chips 52 pt, radius 20, coveredHeight 92 (+34 with warning). Panel radius 28, buttons 54 pt. Picker tile
min 78 pt, spacing 10, card radius 20. Bubble 300×200 @3x, icon 100 pt.

## Next
- Tune other games' icons to `GameArt.duskTile` (their lanes). Consider SF Pro for `Theme.font` once games migrate.
- Real-device check of the Messages drawer + bubble in a chat (only previewed in the Lab here).
