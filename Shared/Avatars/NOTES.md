# Avatars — notes (wave4/avatars)

Personal (human) avatars ported from the owner's bRUSH app (`App/Features/Profile/Avatar/*`, read-only source).
No backend: my profile lives in UserDefaults and travels inside every match packet.

## Stage A (done)
- `Avatars.xcassets` (synchronized → compiled into the extension, the Lab and later the app): bRUSH's 104 part
  PNGs copied verbatim (534×534, alpha) under the namespaced folder `avatar/` → names `avatar/body_1`,
  `avatar/shirt_1`, `avatar/eyes_1`, `avatar/mouth_1`, `avatar/hair_1`, `avatar/facial_hair_1`. bRUSH's 21
  backgrounds (`profile/background_N`, 2883×1925, up to 7 MB each) are center-cropped to the square — exactly what
  bRUSH's `scaledToFill` in a square frame shows — and saved as 600 px JPEG (`avatar/background_N`, 1.6 MB total).
  Extension Assets.car is ~3.6 MB.
- `AvatarModel.swift`: `AvatarParts` (bg 1–21, body 1–7, shirt 1–16, eyes 1–7, mouth 1–8, hair 1–56, facial hair
  1–10; all but bg optional). Layer order = bRUSH `AvatarView`: background, body, shirt, eyes, facial hair, mouth, hair.
  CODE `v1.bg3.b2.s5.e1.m4.h17.f0` (`0` = none; always all keys). Parser: lowercase/trim, ≤ 64 chars,
  `[a-z0-9.]` only, needs `v<digits>` + ≥ 1 known key; unknown keys ignored (newer apps), out-of-range → none
  (bg → 1). `PlayerProfile` = wire string `"<code>|<name>"` (either side optional, "" = unknown), ≤ 64 chars,
  names sanitized (control/format chars and `|` dropped, spaces collapsed, ≤ 20 chars, zalgo stacks dropped).
- `AvatarRenderer.swift`: circular `UIImage` at any diameter (NSCache, 24 MB cost cap), thread-safe (option tiles
  render on a background queue). `optionTile` = current avatar with one part swapped, no backdrop; eyes / mouth /
  facial hair tiles zoom on the face, shirt on the torso (crop rects measured from the parts' alpha bounds).
  `ProfileStore` (same file): name + avatar code in `UserDefaults(suiteName: "group.com.meidadtroper.gameroom")` when
  the App Group container exists, else `.standard`; copies a pre-group profile over the first time the group appears.
  Posts `ProfileStore.didChange`.
- `AvatarBuilder.swift`: `AvatarBuilderViewController.sheet()` (page sheet, grabber, large detent, both looks):
  Cancel / "Avatar" / Save pill; big live preview disc (116–184 pt by height) with a soft glow and short shadow;
  name capsule + Shuffle pill; sliding-pill category tabs (Skin, Shirt, Eyes, Mouth, Hair, Facial Hair, Background);
  4/5/7-column option grid with a "None" tile, chosen = ring with a 4 pt gap (spring), press = 0.95 spring, haptics
  (selection on tabs, light on pick, medium on shuffle, success on save). Swipe-down = cancel. Starts from my saved
  avatar or a random one. `AvatarButton` = round avatar (or glass + person glyph) used in the picker headers.
- Wire: `WireMatch.a: [String]?` per seat, carried as `MatchRecord.profiles` (sanitized to seat count; entries that
  are malformed or over 64 chars become "" — cosmetic data never breaks a match). Omitted when all empty, so a
  profile-less packet has exactly the old layout; old apps ignore the key (JSONDecoder); wire format stays 1.
  Never part of the fingerprint or the rules.
- Session: `MatchTransport.localProfileCode` (default `ProfileStore.shared.wireProfile`) is stamped into MY seat on
  every submit and when the turn is sent; other seats keep what arrived. `GameSession.profile(for:)` shows my LIVE
  profile for my seat (a friend's packet can't restyle me).
- Host: HUD circles draw the avatar 3.5 pt inside the seat ring (initial fallback); a friend's profile name replaces
  "Friend" (we stay "You"); `stage.avatarProvider` is set, so `GameStage.avatarImage(for:diameter:)` works for games
  with their own header (Color Contest can adopt it in its lane).
- Entry points: avatar button top-left of the Lab home (44 pt, left of the title) and of the Messages drawer header
  (36 pt). Messages: compact → expands first, presents the sheet, collapses back when it closes; a compact
  transition dismisses the sheet.
- Tests (`AvatarTests`, 9): code round trip + forgiving parser, profile sanitizing, ProfileStore, every asset
  bundled + renders, profiles travel / are sanitized, old packets (no `a`, hand-written legacy JSON) still open,
  new packets readable by an old decoder, session stamps only its own seat.
- Memory: Lab footprint 16 MB on home → 19 MB in the builder's Hair tab.

## DEBUG flags (Lab)
`-uiAvatar YES` open the builder at launch (`-uiAvatarTab hair|eyes|…`) · `-avatarCode v1.bg5.b3.s8.e3.m2.h30.f2`
`-avatarName Dana` set my profile for the launch · `-labAvatar2 YES` Player 2 sends a fixed random avatar (use with
`-labReplay YES` to see two avatars). Shots: `re/shots/av_*.jpg`, sheet `re/shots/av_sheet_stageA.jpg`.

## Stage B (done)
- Home-screen app (see `App/NOTES.md`): welcome + animated how-to, avatar card, games, Settings; the builder is the
  same `AvatarBuilderViewController.sheet()`.
- App Group entitlements on the app + extension. `ProfileStore` now uses `SharedDefaults` (Shared/UI) for the group
  check (same migration from standard defaults); `reloadFromStore()` re-announces the profile — Messages calls it in
  `willBecomeActive`, the app on foreground, so an avatar saved in the other process shows up.
- Builder polish: tab bar fades at both edges (more tabs read as scrollable), faint pencil in the name capsule,
  haptics go through `Haptics` (Settings switch).
- Tests (`SharedSettingsTests`, 3): haptics switch default/persist, look stored in shared defaults + reload from the
  other process, profile store group id + reload notification. 122 tests total.

## Next
- Maybe a small avatar in the message bubble (left as is). Games with their own header (Color Contest) can adopt
  `stage.avatarImage(for:diameter:)` in their lane.
