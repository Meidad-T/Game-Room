# Game Room design system — "Dusk & calm"

The owner's brief: sleek, modern, Apple-like, something people fall in love with. **Not cartoonish, not glossy 3D.**
Simple, but never ugly. Reference feeling: a calm evening outdoors — layered flat scenery, soft twilight light,
quiet details (stars, fireflies, string lights), smooth springy motion. Original art only.

## 1. Principles

1. **Flat, not glossy.** No specular highlights, no bevels, no emboss, no plastic shine, no thick black outlines,
   no heavy drop shadows. Round objects get at most ONE soft two-tone shade (light side / shadow side), never a
   white "gloss" blob.
2. **Atmospheric depth.** Scenes are 3–5 layers of flat shapes (sky, far hills/skyline, mid trees, near ground).
   Farther layers are lighter, bluer and lower-contrast; near layers are darker and richer. That's the whole 3D trick.
3. **Restraint.** One warm light source (sunset glow / lamp / string lights). Few colors per scene. Generous empty
   space. Text only where it helps.
4. **Calm motion, joyful moments.** Idle motion is slow and subtle (stars twinkle, fireflies drift, a flag sways).
   Big moments (score, win) get a crisp spring pop + a small, tasteful particle burst — never screen-shaking chaos.
5. **Native feel.** SF Pro (system font), frosted-glass chrome, continuous corner radii, haptics on every
   meaningful moment.

## 2. Palette (tokens in `Theme.Dusk`)

| Token | Hex | Use |
|---|---|---|
| `skyTop` | #12122A | top of the sky / deepest background |
| `skyMid` | #2A2452 | mid sky |
| `skyLow` | #5B4677 | lower sky / haze |
| `horizon` | #E8957A | warm sunset glow at the horizon (use as a soft radial glow, not a band) |
| `glow` | #FFC9A1 | lamp light, sun disc, warm highlights |
| `farHill` | #3A3463 | farthest layer |
| `midHill` | #2B2752 | middle layer |
| `nearHill` | #1C1A38 | nearest dark layer / silhouettes |
| `forest` | #234A4C | trees (cool teal-green) |
| `grass` | #355C47 | ground, grass |
| `mist` | #9C93C9 @ 30% | haze between layers |
| `ink` | #0E0D1F | darkest details |
| `coral` | #FF8A6B | seat 0 / warm accent |
| `sky` | #7CC6FF | seat 1 / cool accent |
| `mint` | #7FE0C2 | success / "made it" |
| `gold` | #FFD27A | wins, highlights |
| `rose` | #FF6F86 | misses, warnings (sparingly) |

Text: white at 100% (primary), 70% (secondary), 45% (tertiary). Never pure black backgrounds.

## 3. Type

- **SF Pro** (system font, default design — *not* rounded for UI text). Weights: semibold for labels,
  bold for titles, heavy only for giant score numbers.
- Numbers: `UIFont.monospacedDigitSystemFont` / `.monospacedDigit()` so counters don't jitter.
- Small labels: uppercase, +1.2–2 pt letter spacing, 11–13 pt, 70% white.
- Hex codes and technical values: SF Mono (`UIFont.monospacedSystemFont`).
- SpriteKit labels: `Theme.skFontName(.bold)` (SF Pro). Avoid outlines/strokes on text; use a soft 1-2 pt shadow
  at 30% only when text sits on busy art.

## 4. Chrome (shared UI)

- **Glass**: `UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))`, 1 px hairline border
  white @ 10–14%, corner radius 22–28 (continuous). In SpriteKit, approximate with a dark translucent fill
  (`Theme.Dusk.ink` @ 55%) + hairline.
- **Primary button**: solid white pill, dark text (`ink`), 52–56 pt tall, no drop shadow; pressed = scale 0.97.
  **Secondary**: glass pill, white text.
- Player chips: small circular avatar ring in the seat color, name in 70% white, score in bold white, active player =
  thin seat-colored ring + gentle glow, no big scaling.
- Spacing grid 4/8/12/16/24. Corner radii 12 (small), 20 (cards), 28 (sheets).

## 5. Motion (helpers in `Motion.swift`)

- UIKit: `UIView.animate(withDuration: 0.5, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0.3)`.
  Entrances: fade + scale 0.96→1 + 8–12 pt rise. Exits: fade + scale to 0.98, 0.2 s.
- SpriteKit: `SKAction.spring(...)` helpers — `Motion.popIn`, `Motion.springScale(to:)`, `Motion.springMove(to:)`.
  Counters ease out (fast then slowing near the final value). Particles: small (2–5 pt) dots/sparks, 0.4–0.9 s life,
  max ~40 per burst, colors from the palette.
- Haptics: light on input, medium on hits, success notification on wins.

## 6. Scenes (per game)

Every game has a scene built from `FlatArt` helpers (sky gradient, glow, stars, hill/skyline/tree layers), plus
its own props. Suggested settings:

| Game | Setting |
|---|---|
| Hoops | outdoor court at dusk: city skyline silhouettes or park trees, a chain-link fence, warm court lights |
| Darts | a cozy wooden wall at night, one warm lamp cone on the board, framed details in silhouette |
| 8 Ball | top-down table in a dim room; felt with a soft lamp vignette; flat balls with numbers |
| Four in a Row | board standing on a meadow at dusk with fireflies |
| Cup Pong | backyard table at dusk, string lights, trees behind |
| Color Contest | almost no scenery: deep dusk gradient, the target color is the hero |

Do: limited palette, clear silhouettes, readable gameplay objects (gameplay contrast beats atmosphere).
Don't: glossy spheres, bevels, neon signage overload, thick outlines, emoji, cartoon faces, busy textures, fake 3D
extrusions, rainbow gradients.

## 7. Icons

Flat glyph of the game's hero object on a dusk-gradient tile (rounded by the core), 2–4 colors, one soft shade,
no gloss. Must read at 60 pt.
