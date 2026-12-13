**English** | [简体中文](README.zh-CN.md)

# Smithy Unlocked (Ascendance OBT)

![Smithy Unlocked](images/cover.jpg)

A REFramework Lua mod for the Monster Hunter Wilds "Ascendance" open beta (OBT). The beta switches
the smithy off: the smith only says they aren't ready yet. This mod opens the smithy menu after that
line and fixes what stops forging from working in the beta.

**Download:** [SmithyUnlockedOBT-v1.1.0.zip](https://github.com/KrisCris/mhwilds-ascendance-obt-mods/releases/tag/SmithyUnlockedOBT-v1.1.0)

## Features

- **The smithy opens.** Talk to the smith as usual. When the beta's "not ready yet" line ends, the
  smithy menu opens. Forging and upgrading work as in the full game. This also works on a hunter
  started in the beta: the whole smithy menu is offered, with its Back button.
- **No hangs or crashes at the forge.** The forging cutscene, which the beta can't load, is skipped.
  The beta ships the full game's weapon trees without many of their weapons, and opening such a
  tree crashes the game: the 1650 weapon tree slots that have no weapon in the beta are hidden, so
  the trees open. Trying on Palico gear and the buttons of an empty Palico gear list no longer
  crash the game.
- **Master rank demo gear is free to forge** (on by default). The beta's master rank demo weapons
  (one per weapon type), EX armor (five series) and master rank Palico gear (six series) have no
  recipes, so nobody can forge them, and a hunter imported from the full game doesn't have them.
  This option gives each one a free recipe, and does the same for the 84 low and high rank weapons
  that have data but no recipe. Each weapon is at the end of the first row of its weapon tree; the
  armor and Palico gear are on the master rank tab.
- **Also add the gear the beta hides** (on by default, with the demo gear). The beta ships an EX
  armor set, eight kinsects and recolors of the starter insect glaive and bow without any data.
  Each borrows the name and stats of a similar piece and gets a free recipe.
- **Everything at the smithy is free** (on by default). The beta has no quests to earn materials
  with, so weapons, armor, Palico gear, kinsects and armor upgrades need no materials and cost no
  zenny. Turning it off puts the costs back.
- **Every recipe is unlocked** (on by default). Recipes no longer wait for a key item, a monster
  you've hunted, story progress or your hunter rank, so nothing at the smithy shows a padlock.
- **The full game's progress for a hunter started in the beta** (on by default). Such a hunter
  has none of the full game's story, and much of the smithy waits for it. The first time you talk
  to the smith, the hunter gets the full game's story flags and missions and hunter rank 100. The
  beta's master rank story and its new features are left alone, so the hunter still logs in. A
  hunter imported from the full game already has all of it, and nothing changes there.
- **Every layered armor piece is unlocked** (on by default). The layered armor list shows every
  piece the game has, not only the armor you've forged. The beta has no master rank layered armor,
  so the master rank EX armor is added as layered armor too. Paid DLC layered armor isn't included.

![The smithy menu with English labels](images/smith-menu.jpg)

![The armor forge page with English labels](images/forge.jpg)

## Requirements

- The Monster Hunter Wilds "Ascendance" beta on Steam.
- [REFramework](https://github.com/praydog/REFramework). Tested with v1.5.9.1 (build 725).

## Install

Copy the `reframework` folder from the zip into the beta's game folder
(`...\steamapps\common\MonsterHunterWildsBetatest`).
The zip holds `reframework/autorun/SmithyUnlockedOBT.lua` and the
`reframework/autorun/SmithyUnlockedOBT/` folder. When updating, replace the whole folder.

## How to use

![How to use Smithy Unlocked](images/how-to.jpg)

1. Talk to the smith. When the "not ready yet" line ends, the smithy menu opens.
2. To change the options, open the REFramework menu (**Insert** by default) → **Script Generated UI**
   → **Smithy Unlocked (Ascendance OBT)**.

Your choices are saved in `reframework/data/SmithyUnlockedOBT/settings.json`. If you changed a
setting in v1.0.0, that saved file keeps "Everything at the smithy is free" off until you tick it.

## Notes

- The mod changes game data in memory only and keeps the original values. Turning an option off,
  or resetting scripts, puts the beta's own values back. Gear you forged and the layered armor you
  wear stay in your save like any other.
- The full game's progress is the exception: it becomes part of the hunter's save the next time
  the game saves, and stays there. Untick "Give the hunter the full game's progress" before you
  talk to the smith if you don't want it.
- It works on its own. It also works next to [Map Travel](../MapTravelOBT) and the
  [Save Importer](../SaveImporterOBT).

## Known issues

- Some of the beta's master rank Palico pieces have no model, so the Palico shows without them.

## How it works

- `SmithyUnlockedOBT/unlock.lua` clears the smithy's "off in the beta" flag and story flag, lets
  the beta's menu rules treat it as the full game does, opens the smithy menu after the smith's
  beta line, gives a new save the full smithy menu, skips the forging cutscene, closes the facility
  menu when the forge screen opens, and guards the Palico gear screens.
- `SmithyUnlockedOBT/forge.lua` hides the weapon tree slots the game can't build, adds the demo and
  hidden gear and its recipes, makes forging free and takes the recipe conditions off.
- `SmithyUnlockedOBT/progress.lua` writes the full game's progress into a hunter started in the
  beta.
- `SmithyUnlockedOBT/layered.lua` makes every layered armor piece count as owned and adds the
  master rank layered armor.

Each file starts with a description of what it changes and why.

## License

[MIT](../LICENSE)
