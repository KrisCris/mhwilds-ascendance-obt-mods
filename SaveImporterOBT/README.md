**English** | [简体中文](README.zh-CN.md)

# Save Importer (Ascendance OBT)

![Save Importer](images/cover.jpg)

> [!WARNING]
> **Not released yet.** Step 2 currently freezes the game for 1 to 2.5 minutes, and the game's
> freeze watchdog can crash it during that time. A fix is being worked on. There is no download
> until then; the code here is for testing.

A REFramework Lua mod, with a small REFramework plugin, for the Monster Hunter Wilds "Ascendance"
open beta (OBT). It copies your hunters from the full game's save into the beta in four steps,
and backs up the beta's saves first.

![The import window at step 3](images/window.jpg)

## What it does

- **Copies hunters from the full game.** Each full-game slot you tick goes into the beta slot with
  the same number. That beta slot must already hold a hunter. Beta slots you leave unticked keep
  their hunters. You can give the imported hunters new names.
- **Keeps the beta's own online IDs.** The imported hunter takes over the beta hunter's IDs, so the
  beta's servers never see the full game's IDs.
- **Strips the full game's online and social data:** recently met hunters, viewed name cards, the
  follow and block lists, other players in your quest records and rankings, squad IDs and similar
  server data. Your progress, name card, settings and your own record times stay.
- **Resets charm references.** The beta has no weapon charms, and one it doesn't know crashes it,
  so charms are set to "no charm". Layered armor the beta can't draw is reset too.
- **Backs up first.** Step 2 copies the beta's saves to
  `reframework/data/beta_save_backup/auto_<date>_<time>` before anything changes, and
  "Cancel and restore my beta saves" puts them back.
- **Content guard.** While installed, it repairs full-game data the beta can't use after every save
  load, such as weapon charms and Seikret outfits the beta lacks (those crash it at the title screen).

The full game's save is only read, never changed.

## Requirements

- The Monster Hunter Wilds "Ascendance" beta on Steam, and your full-game save
  (`Steam\userdata\<your id>\2246340\remote\win64_save`, files `data00-1.bin` and `data001Slot.bin`).
- [REFramework](https://github.com/praydog/REFramework). Tested with v1.5.9.1 (build 725).
- The helper plugin `reframework/plugins/BetaSaveImportHelper.dll`. It opens the folder picker,
  copies the save and makes the backup. Build it once with
  `reframework/plugins_src/BetaSaveImportHelper/build.cmd` (needs Visual Studio 2022 or newer with
  the C++ workload; the game must be closed).

## How to use (for testing)

![How to use the Save Importer](images/how-to.jpg)

1. Copy the `reframework` folder into the beta's game folder
   (`...\steamapps\common\MonsterHunterWildsBetatest`) and build the helper plugin.
2. Start the beta and stay at the title screen. Open the REFramework menu (**Insert** by default)
   → **Script Generated UI** → **Save Importer (Ascendance OBT)** → **Open the window**.
3. **Find your save:** use the usual Steam folder, or choose another one.
4. **Back up and load:** backs up the beta's saves, brings over your game settings and reads your
   hunters. This is the step that freezes the game for now.
5. **Choose hunters** and **Import.** When it says the import finished, quit and restart the beta.

**Details and log** at the bottom of the window lists every change. The log leaves out online IDs
and the Steam account number, so you can share it.

**Restoring a backup by hand:** quit the beta and copy the files from
`reframework\data\beta_save_backup\auto_<date>_<time>` back into
`Steam\userdata\<your id>\3065170\remote\win64_save`.

**Coming from VanillaExperience or BetaSaveImport?** Delete `reframework\autorun\VanillaExperience.lua`
and the `reframework\autorun\VanillaExperience\` folder (or `reframework\autorun\BetaSaveImport.lua`)
first. The helper plugin is the same.

## How it works

`SaveImporterOBT/import.lua` starts with a full description. In short: while the beta's own
"old save to character slots" converter loads, the mod points the save service at
`reframework/data/save_import`, so the full-game files are read straight from disk. It holds the
slot writer until you choose, skips the slots you didn't tick, and edits the loaded data just
before each write (IDs, names, clean-up). The beta writes the result through its normal save
path.

## License

[MIT](../LICENSE)
