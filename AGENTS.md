# Game Room — notes for AI assistants and developers

iMessage game pack (iOS 17+, Swift 5 mode, SpriteKit, no server). Start with:
- `docs/ADDING_A_GAME.md` — how to add a game (the only doc you need for that)
- `docs/ARCHITECTURE.md` — how the pieces fit
- `docs/ANTI_CHEAT.md` — why rules must be deterministic and moves must be raw inputs

Rules of the road:
- A new game = a new folder `Shared/Games/<Name>/` with a `GameRules`, a `GamePlugin`
  (`final class …: NSObject, GamePlugin`) and a `GameStage`. Do not edit Core/Engine/UI/Lab/
  MessagesExtension to add a game, and never add games to any list (discovery is automatic).
- Prefix every type with the game name (one module for all games).
- A party game (one phone passed around, nothing sent) = a folder with a `PartyGamePlugin` and its own UIKit
  screens; no GameRules (see "Party game" in `docs/ADDING_A_GAME.md`; example `Shared/Games/SpinTheBottle/`).
- Rules: inputs not outcomes; `SeededRandom` + `DetMath` only; quantized Int move fields;
  `validate` bounds everything; bump `rulesVersion` when replays would change.
- Look: follow `docs/DESIGN.md` ("Dusk & calm": flat, layered, Apple-like motion; no glossy 3D or cartoon style).
- Original art and names only (drawn in code with `GameArt`); no copied assets from other games.
- Verify with `tools/test.sh` (contract tests for every game) and the Lab:
  `tools/run_lab.sh -game <id> -auto YES` + `tools/shot.sh <name>` (screenshots in `re/shots/`).
- Xcode project uses synchronized folders: new files are picked up automatically, never edit
  `project.pbxproj` to add files.
