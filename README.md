**English** | [简体中文](README.zh-CN.md)

# mhwilds-ascendance-obt-mods

REFramework Lua mods for the Monster Hunter Wilds "Ascendance" open beta (OBT). Each mod has its
own folder and works on its own.

| Mod | What it does | Status |
| --- | --- | --- |
| [<img src="SmithyUnlockedOBT/images/cover.jpg" width="240" alt="Smithy Unlocked"><br>**Smithy Unlocked**](SmithyUnlockedOBT) | Opens the smithy, which the beta switches off. Forge and upgrade as in the full game; master rank demo gear is free to forge, and everything can be made free. | [v1.0.0](https://github.com/KrisCris/mhwilds-ascendance-obt-mods/releases/tag/SmithyUnlockedOBT-v1.0.0) |
| [<img src="MapTravelOBT/images/cover.jpg" width="240" alt="Map Travel"><br>**Map Travel**](MapTravelOBT) | Travel from the world map outside a quest, from anywhere, the Grand Hub included. Only the regions that work in the beta are offered. | [v1.0.0](https://github.com/KrisCris/mhwilds-ascendance-obt-mods/releases/tag/MapTravelOBT-v1.0.0) |
| [<img src="SaveImporterOBT/images/cover.jpg" width="240" alt="Save Importer"><br>**Save Importer**](SaveImporterOBT) | Copies your hunters from the full game's save into the beta, keeping the beta's online IDs. | Not released yet: step 2 freezes the game for 1 to 2.5 minutes and can crash it. A fix is being worked on. |

## Requirements

- The Monster Hunter Wilds "Ascendance" beta on Steam.
- [REFramework](https://github.com/praydog/REFramework). Tested with v1.5.9.1 (build 725).

Each mod's settings are in the REFramework menu (**Insert** by default) → **Script Generated UI**.

## Download and install

Download a zip from [Releases](https://github.com/KrisCris/mhwilds-ascendance-obt-mods/releases).
Each zip has `modinfo.ini` and a `reframework` folder at its root, so Fluffy Mod Manager can install
it. To install by hand, copy the `reframework` folder into the beta's game folder
(`...\steamapps\common\MonsterHunterWildsBetatest`).

## Coming from VanillaExperience

These three mods replace the earlier **VanillaExperience** bundle (and **BetaSaveImport** before
it). Delete `reframework\autorun\VanillaExperience.lua` and the `reframework\autorun\VanillaExperience\`
folder (or `reframework\autorun\BetaSaveImport.lua`) before you install them.

The bundle's switches for the other hub facilities were dropped: only the smithy was verified in
game, the canteen didn't work, and the item shop was never locked in the beta.

## License

[MIT](LICENSE)
