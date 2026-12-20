**English** | [简体中文](README.zh-CN.md)

# Map Travel (Ascendance OBT)

![Map Travel](images/cover.jpg)

A REFramework Lua mod for the Monster Hunter Wilds "Ascendance" open beta (OBT). The beta seals the
world map outside a quest. This mod lets it open anywhere, the Grand Hub included, and travel from
it to a region and camp, as in the full game. It also brings large monsters to the regions, which the
beta leaves empty outside a quest.

**Download:** [MapTravelOBT-v1.1.0.zip](https://github.com/KrisCris/mhwilds-ascendance-obt-mods/releases/tag/MapTravelOBT-v1.1.0)

## Features

- **Travel from the world map outside a quest**, from anywhere, the Grand Hub included.
- **Only regions that work.** The map offers Oilwell Basin, the beta's new region, the Grand Hub
  and the Training Area. The full game's other regions are missing from the beta or crash it, so
  they are left off. The new region is offered even if your story hasn't opened it, for example
  on a hunter imported from the full game.
- **Large monsters in both regions** (on by default). An Araketa pack lives in the new region, and
  Teostra comes and goes in Oilwell Basin, about half an hour at a time. These are the monsters of the
  beta's own two quests, with the same difficulty.
- **Start the beta's quests in the field.** Attack Teostra or the pack's leader (the Alpha Araketa)
  until the quest begins, or pick it on the map or in the Environment Overview. If you're in the region
  and the monster is there, the quest starts where you stand and you stay in the field when it ends.
- **The pack comes back** about half an hour after a hunt while you're alone in the region, or the
  next time you arrive.

![The world map with English labels](images/world-map.jpg)

![The camp list with English labels](images/camp-list.jpg)

## Requirements

- The Monster Hunter Wilds "Ascendance" beta on Steam.
- [REFramework](https://github.com/praydog/REFramework). Tested with v1.5.9.1 (build 725).

## Install

Copy the `reframework` folder from the zip into the beta's game folder
(`...\steamapps\common\MonsterHunterWildsBetatest`).
The zip holds `reframework/autorun/MapTravelOBT.lua` and the `reframework/autorun/MapTravelOBT/`
folder.

## How to use

![How to use Map Travel](images/how-to.jpg)

1. Outside a quest, the world map now opens anywhere. Travel from it as in the full game.
2. Monsters show up the next time you arrive in a region.
3. To turn travel or the monsters off, open the REFramework menu (**Insert** by default) → **Script Generated UI**
   → **Map Travel (Ascendance OBT)**.

The settings are saved in `reframework/data/MapTravelOBT/settings.json`.

## Notes

- Monsters are only added to your own field, not to one you're visiting.
- If you abandon or fail a quest you started in the field, you return to the region's base camp.
- When the pack comes back, the region's small monsters and wildlife are replaced too.
- The mod changes game data in memory only. Turning travel off, or resetting scripts, puts the
  beta's own values back.
- It works on its own. It also works next to [Smithy Unlocked](../SmithyUnlockedOBT) and the
  [Save Importer](../SaveImporterOBT).

## How it works

- `MapTravelOBT.lua` keeps the beta's menu rules from disabling the world map outside a quest and
  shows the setting.
- `MapTravelOBT/travel.lua` decides which regions the map lists and lets you pick, links the map's
  up/down cursor between them, and keeps hovering a region from crashing on the full game's
  monsters, whose reward lists the beta doesn't have.
- `MapTravelOBT/field.lua` gives the regions the monsters of the beta's quests and brings the pack
  back after a hunt.
- `MapTravelOBT/quests.lua` starts the beta's quest for such a monster from an attack, the map or the
  Environment Overview, and keeps you in the field when it ends.

Each file starts with a description of what it changes and why.

## Changelog

- **1.1.0:**
  - Large monsters in the regions outside a quest: an Araketa pack in the new region, Teostra in
    Oilwell Basin.
  - Start the beta's quests for them by attacking, or from the map and the Environment Overview.
- **1.0.0:** first release.

## License

[MIT](../LICENSE)
