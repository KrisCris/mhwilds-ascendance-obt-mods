**English** | [简体中文](README.zh-CN.md)

# Smithy Unlocked (Ascendance OBT)

![Smithy Unlocked](images/cover.jpg)

A REFramework Lua mod for the Monster Hunter Wilds "Ascendance" open beta (OBT). The beta switches
the smithy off: the smith only says they aren't ready yet. This mod opens the smithy menu after that
line and fixes what stops forging from working in the beta.

**Download:** [SmithyUnlockedOBT-v1.0.1.zip](https://github.com/KrisCris/mhwilds-ascendance-obt-mods/releases/tag/SmithyUnlockedOBT-v1.0.1)

## Features

- **The smithy opens.** Talk to the smith as usual. When the beta's "not ready yet" line ends, the
  smithy menu opens. Forging and upgrading work as in the full game.
- **No hangs or crashes at the forge.** The forging cutscene, which the beta can't load, is skipped.
  The beta ships the full game's weapon trees without many of their weapons, and opening such a
  tree crashes the game: the 1650 weapon tree slots that have no weapon in the beta are hidden, so
  the trees open.
- **Master rank demo gear is free to forge** (on by default). The beta's master rank demo weapons
  (one per weapon type) and EX armor (five series) have no recipes, so nobody can forge them, and a
  hunter imported from the full game doesn't have them. This option gives each one a free recipe.
  Each demo weapon is at the end of the first row of its weapon tree; the armor is on the master
  rank tab.
- **Everything at the smithy is free** (on by default). The beta has no quests to earn materials
  with, so weapons, armor, Palico gear, kinsects and armor upgrades need no materials and cost no
  zenny. Recipes still unlock as usual. Turning it off puts the costs back.

![The smithy menu with English labels](images/smith-menu.jpg)

![The armor forge page with English labels](images/forge.jpg)

## Requirements

- The Monster Hunter Wilds "Ascendance" beta on Steam.
- [REFramework](https://github.com/praydog/REFramework). Tested with v1.5.9.1 (build 725).

## Install

Copy the `reframework` folder from the zip into the beta's game folder
(`...\steamapps\common\MonsterHunterWildsBetatest`).
The zip holds `reframework/autorun/SmithyUnlockedOBT.lua` and the
`reframework/autorun/SmithyUnlockedOBT/` folder.

## How to use

![How to use Smithy Unlocked](images/how-to.jpg)

1. Talk to the smith. When the "not ready yet" line ends, the smithy menu opens.
2. To change the options, open the REFramework menu (**Insert** by default) → **Script Generated UI**
   → **Smithy Unlocked (Ascendance OBT)**.

Your choices are saved in `reframework/data/SmithyUnlockedOBT/settings.json`. If you changed a
setting in v1.0.0, that saved file keeps "Everything at the smithy is free" off until you tick it.

## Notes

- The mod changes game data in memory only and keeps the original values. Turning "Unlock the
  smithy" off, or resetting scripts, puts the beta's own values back. Gear you forged stays in your
  save like any other gear.
- It works on its own. It also works next to [Map Travel](../MapTravelOBT) and the
  [Save Importer](../SaveImporterOBT).

## How it works

- `SmithyUnlockedOBT/unlock.lua` clears the smithy's "off in the beta" flag, lets the beta's menu
  rules treat it as the full game does, opens the smithy menu after the smith's beta line, skips the
  forging cutscene, and closes the facility menu when the forge screen opens.
- `SmithyUnlockedOBT/forge.lua` hides the weapon tree slots the game can't build, adds the demo
  gear recipes and makes forging free.

Each file starts with a description of what it changes and why.

## License

[MIT](../LICENSE)
