# Home-screen app — notes (wave4/avatars, stage B)

The `GameRoom` target used to be an iMessage-only container (product type `application.messages`, no code), which
showed a "ghost" icon that did nothing. It is now a real app (`com.apple.product-type.application`) that still embeds
`GameRoomMessages.appex` exactly as before (Embed Foundation Extensions → PlugIns).

## Target setup (project.pbxproj)
- Sources + Frameworks phases added; synchronized groups `Shared` + `App` (all of Shared compiles in: the builder,
  theme, catalog icons and bubble art are reused as is). `EXCLUDED_SOURCE_FILE_NAMES = *.md` (NOTES files).
- Info.plist: generated + `Config/GameRoom-Info.plist` (launch screen color `LaunchBackground` = Dusk sky #12122A,
  in `App/Assets.xcassets`); `UIApplicationSceneManifest_Generation = YES`; compile condition `GAMEROOM_APP`.
- Entitlements: `Config/GameRoom.entitlements` (app) and `Config/GameRoomMessages.entitlements` (extension), both
  `com.apple.security.application-groups = [group.com.meidadtroper.gameroom]`, set via `CODE_SIGN_ENTITLEMENTS`.
  Simulator builds with `CODE_SIGNING_ALLOWED=NO` don't apply them → `SharedDefaults` falls back to standard
  defaults (each process keeps its own). On device: enable the App Group capability in Xcode signing (the group id
  must be registered for the team) and the avatar / look / haptics saved in the app reach Messages.
- The shared `GameRoom` scheme was left as is (created for the extension): Run asks which app to launch — pick
  Game Room for the app, Messages to debug the extension.

## Screens (UIKit, both looks; App/*.swift, types prefixed `App`)
- `GameRoomApp.swift`: app + scene delegates (re-read look and profile on foreground), `AppUI` helpers (app icon
  from `CFBundleIconFiles`, version, eyebrow, glass icon button).
- `AppHomeViewController`: room backdrop; top bar = my avatar (`AvatarButton`, opens the builder sheet) + gear
  (Settings sheet); hero "Play together in Messages"; How-to card = `AppHowToView` film + 3 synced steps
  ("Open a chat in Messages" · "Tap +, then Game Room" (First time? under More) · "Pick a game and play your turn");
  "Open Messages" pill (`sms:`); "Your avatar" card (Edit / Create); "Your record" + "Rivals" (`AppRecordsView.swift`,
  below); "In the box" grid of the visible games; privacy
  footnote. Rebuilt in place on `Theme.didChange` (inside the window cross-fade). iPad: centered 560 pt column.
- `AppHowToView`: 270×300 canvas, ~9 s loop — chat bubbles pop in · touch dot taps + · iOS 17-style app menu (blur,
  Camera / Photos / Stickers / Game Room / More) · tap Game Room · drawer slides up (transcript lifts above it) with
  the real game icons · tap Four in a Row · drawer drops, the real bubble art (`BubbleRenderer`) lands in the chat.
  Stops when off-window; Reduce Motion shows the final frame.
- `AppSettingsViewController` (page sheet): Look = two preview cards (Dusk / Daylight, drawn from the fixed palettes,
  ring + check like iOS Appearance; switching cross-fades the window), Haptics switch (`Haptics.isEnabled`), About
  (version, "Private by design"). Rebuilds itself on a look change.

- `AppRecordsSection` (`AppRecordsView.swift`): "Your record" glass card = Wins / Losses / Draws totals + one row per
  game played (icon, name, record); empty state text before the first finished game. "Rivals" = up to 5 people
  (`RecordBook.recentRivals`, merged by identical profile) with avatar, name, record. Reads `RecordBook.shared` (App
  Group, written by Messages), rebuilds on `RecordBook.didChange`; the scene delegate calls `reloadFromStore()` on
  foreground. Footnote adds "Your record stays on this device."

## DEBUG flags
`-appSheet avatar|settings` (with `-uiAvatarTab hair`) · `-appHowStep 0…3` freeze the film · `-appScroll N` ·
`-themeMode daylight` · `-avatarCode … -avatarName …` · `-appRecords demo` (sample records + rivals from a
separate demo book).
Run: build the `GameRoom` scheme, `xcrun simctl install <udid> build/dd/Build/Products/Debug-iphonesimulator/GameRoom.app`,
`xcrun simctl launch <udid> com.meidadtroper.gameroom [flags]`. Shots: `re/shots/app_*.jpg`.
