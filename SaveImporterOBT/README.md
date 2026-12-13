**English** | [简体中文](README.zh-CN.md)

# Save Importer (Ascendance OBT)

![Save Importer](images/cover.jpg)

A REFramework Lua mod, with a small REFramework plugin, for the Monster Hunter Wilds "Ascendance"
open beta (OBT). It copies your hunters from the full game's save into the beta in four steps,
and backs up the beta's saves first.

**Download:** [SaveImporterOBT-v1.0.0.zip](https://github.com/KrisCris/mhwilds-ascendance-obt-mods/releases/tag/SaveImporterOBT-v1.0.0)

> [!WARNING]
> At step 2 the game can stop responding for up to two minutes. Leave it running. Read the
> [known issue](#known-issue) before you import.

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

The importer only reads the full game's save folder and never writes to it.

## Requirements

- The Monster Hunter Wilds "Ascendance" beta on Steam, and your full-game save
  (`Steam\userdata\<your Steam ID>\2246340\remote\win64_save`, files `data00-1.bin` and
  `data001Slot.bin`).
- [REFramework](https://github.com/praydog/REFramework). Tested with v1.5.9.1 (build 725).
- The helper plugin `reframework/plugins/BetaSaveImportHelper.dll`, which is in the zip. It opens
  the folder picker, copies the save and makes the backup. To build it from source instead, run
  `reframework/plugins_src/BetaSaveImportHelper/build.cmd` (needs Visual Studio 2022 or newer with
  the C++ workload; the game must be closed).

## Install

Copy the `reframework` folder from the zip into the beta's game folder
(`...\steamapps\common\MonsterHunterWildsBetatest`). The zip holds
`reframework/autorun/SaveImporterOBT.lua`, the `reframework/autorun/SaveImporterOBT/` folder and
`reframework/plugins/BetaSaveImportHelper.dll`.

## How to use

![How to use the Save Importer](images/how-to.jpg)

1. Start the beta and stay at the title screen. Open the REFramework menu (**Insert** by default)
   → **Script Generated UI** → **Save Importer (Ascendance OBT)** → **Open the window**.
2. **Find your save:** use the usual Steam folder, or choose another one.

   ![Step 1: find your save](images/step1.jpg)

3. **Back up and load:** backs up the beta's saves, brings over your game settings and reads your
   hunters. The game can stop responding for up to two minutes here; see the
   [known issue](#known-issue).

   ![Step 2: back up and load](images/step2.jpg)

4. **Choose hunters** and **Import.** When it says the import finished, quit and restart the beta.

   ![Step 3: choose the hunters](images/step3.jpg)

The Steam account number and the hunter and Palico names are blurred in these screenshots.

**Details and log** at the bottom of the window lists every change. The log leaves out online IDs
and the Steam account number, so you can share it.

## Known issue

- At step 2 the game can stop responding for up to two minutes. Leave it running, and don't click
  or drag the importer window while it's frozen.
- If Windows offers to end the program, don't. Close that box with its X.
- In one test the game crashed shortly after this freeze (the game's own freeze watchdog). The
  hunters were fine.
- Before writing anything, the importer backs up the beta's saves to
  `reframework/data/beta_save_backup/auto_<date>_<time>`. To restore them by hand, close the beta,
  then copy those files, except `remotecache.vdf`, into
  `Steam\userdata\<your Steam ID>\3065170\remote\win64_save`. Steam uploads them at the next launch.
- The importer only reads the full game's save folder and never writes to it.
- It needs the helper DLL, and the beta must be at its title screen.

## How it works

`SaveImporterOBT/import.lua` starts with a full description. In short: while the beta's own
"old save to character slots" converter loads, the mod points the save service at
`reframework/data/save_import`, so the full-game files are read straight from disk. It holds the
slot writer until you choose, skips the slots you didn't tick, and edits the loaded data just
before each write (IDs, names, clean-up). The beta writes the result through its normal save
path.

## License

[MIT](../LICENSE)
