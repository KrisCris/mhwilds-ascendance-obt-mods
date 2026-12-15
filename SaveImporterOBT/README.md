**English** | [简体中文](README.zh-CN.md)

# Save Importer (Ascendance OBT)

![Save Importer](images/cover.jpg)

A REFramework Lua mod, with a small REFramework plugin, for the Monster Hunter Wilds "Ascendance"
open beta (OBT). It copies a hunter from the full game's save into the beta in four steps,
and backs up the beta's saves first.

**Download:** [SaveImporterOBT-v1.0.3.zip](https://github.com/KrisCris/mhwilds-ascendance-obt-mods/releases/tag/SaveImporterOBT-v1.0.3)

## What it does

- **Copies a hunter from the full game.** Tick one full-game hunter, from any slot. It goes into
  beta slot 1, the beta's only hunter slot, and replaces the beta hunter there, so create a hunter
  in the beta first. You can give the imported hunter new names.
- **Imports saves from another Steam account.** A save only loads under the Steam account that
  saved it. When another account saved yours, the mod converts its copy of the save for the
  account that plays the beta; the full game's save isn't changed. Finding which account saved it
  can take a while on slower PCs, and a progress bar shows how far it is.
- **Keeps the beta's own online IDs.** The imported hunter takes over the beta hunter's IDs, so the
  beta's servers never see the full game's IDs.
- **Strips the full game's online and social data:** recently met hunters, viewed name cards, the
  follow and block lists, other players in your quest records and rankings, squad IDs and similar
  server data. Your progress, name card, settings and your own record times stay.
- **Removes pendants.** The beta has no pendants, and one it doesn't know crashes it, so any
  pendant on your weapon is removed. Layered armor the beta can't draw is reset too.
- **Removes name card photos.** Photo panels and a photo background point at photo files the
  importer doesn't copy, and the beta can't read them, so they are removed. You can set new photos
  in the beta.
- **Backs up first.** Step 2 copies the beta's saves to
  `reframework/data/beta_save_backup/auto_<date>_<time>` before anything changes, and
  "Cancel and restore my beta saves" puts them back. The mod asks the game where it keeps the
  beta's saves. If they aren't where Steam keeps them and the game doesn't say, step 2 lets you
  choose the folder, or, after a second confirmation, import without a backup.
- **Repairs on every load.** While installed, the mod repairs full-game data the beta can't use
  after every save load, such as pendants and Seikret outfits the beta lacks (those crash it at the
  title screen). It also removes name card photos whose files aren't in the beta's save folder,
  before the game goes online. That fixes hunters imported with 1.0.0 or 1.0.1.

The importer only reads the full game's save folder and never writes to it.

![An imported hunter at the beta's save select](images/result.jpg)

## Requirements

- The Monster Hunter Wilds "Ascendance" beta on Steam, and your full-game save
  (`Steam\userdata\<your Steam ID>\2246340\remote\win64_save`, files `data00-1.bin` and
  `data001Slot.bin`).
- [REFramework](https://github.com/praydog/REFramework). Tested with v1.5.9.1 (build 725).
- The helper plugin `reframework/plugins/BetaSaveImportHelper.dll`, which is in the zip. It opens
  the folder picker, copies the save, converts a save from another Steam account, makes the backup
  and lists the beta's save files, so the mod can check name card photos. To build it from source instead, run
  `reframework/plugins_src/BetaSaveImportHelper/build.cmd` (needs Visual Studio 2022 or newer with
  the C++ workload; the game must be closed).

## Install

Copy the `reframework` folder from the zip into the beta's game folder
(`...\steamapps\common\MonsterHunterWildsBetatest`). The zip holds
`reframework/autorun/SaveImporterOBT.lua`, the `reframework/autorun/SaveImporterOBT/` folder,
`reframework/plugins/BetaSaveImportHelper.dll` and its licence notices.

## How to use

![How to use the Save Importer](images/how-to.jpg)

1. Start the beta and stay at the title screen. Open the REFramework menu (**Insert** by default)
   → **Script Generated UI** → **Save Importer (Ascendance OBT)** → **Open the window**.
2. **Find your save:** use the usual Steam folder, or choose another one. The step says whether
   the Steam account that plays the beta saved it; if another account did, the mod converts its copy.

   ![Step 1: find your save](images/step1.jpg)

3. **Back up and load:** backs up the beta's saves, brings over your game settings and reads your
   hunters. This can take a minute or two. If the beta's save folder isn't found, choose it here.

   ![Step 2: back up and load](images/step2.jpg)

4. **Choose a hunter** and **Import.** It goes into beta slot 1. When it says the import finished,
   start the game from the title screen to play it. To import another hunter, restart the beta first.

   ![Step 3: choose the hunter](images/step3.jpg)

The hunter and Palico names are blurred in these screenshots. Since 1.0.3 the window doesn't show
Steam account numbers.

**Details and log** at the bottom of the window lists every change. The log leaves out online IDs
and the Steam account number, so you can share it.

**Restoring the backup by hand:** close the beta, then copy the files from
`reframework/data/beta_save_backup/auto_<date>_<time>`, except `remotecache.vdf` and
`beta_save_folder.txt`, into the beta's save folder. `beta_save_folder.txt` in the backup names that
folder; it is usually `Steam\userdata\<your Steam ID>\3065170\remote\win64_save`.

## Known issues

- Step 2 can take a minute or two, and the game doesn't respond until it finishes. Wait for it, and don't click the window in the meantime.
- Imported with 1.0.0 or 1.0.1 and the beta says it couldn't read the photo set in your hunter profile, crashes when you enter a lobby or stays on a black screen at start: update to 1.0.2.
- If the black screen stays with 1.0.2, restore the backup by hand (see above) and import again with 1.0.2.

## How it works

`SaveImporterOBT/import.lua` starts with a full description. In short: while the beta's own
"old save to character slots" converter loads, the mod points the save service at
`reframework/data/save_import`, so the full-game files are read straight from disk. When another
Steam account saved them, the plugin first re-encrypts those copies for the account that plays the
beta, and checks the result before using it. It holds the
slot writer until you choose, moves the hunter you ticked to where the writer takes beta slot 1
from, skips the other slots, and edits the loaded data just before the write (IDs, names,
clean-up). The beta writes the result through its normal save path.

## Changes

- **1.0.3:** saves from another Steam account can be imported: the mod converts its copy of the save
  for the Steam account that plays the beta, and the full game's save isn't changed. When the beta's
  saves aren't where Steam keeps them, the mod uses the folder the game saves to, or asks you for
  it; if no backup can be made, you can import without one after a second confirmation. The window
  no longer shows Steam account numbers.
- **1.0.2:** removes the photo panels and photo background from the imported hunter's name card. The
  photos aren't copied, so the beta showed "couldn't read the photo set in the hunter profile",
  and players reported a black screen at start or a crash entering a lobby. The mod
  removes such photos from hunters imported with 1.0.0 or 1.0.1 when the save loads.
  Step 2 no longer fails on some REFramework versions (could not take a reference on a new string).
  After an import you can start the game straight from the title screen; no restart needed.
- **1.0.1:** imports one hunter, from any full-game slot, into beta slot 1 (the beta has one hunter
  slot). Before, each ticked slot went into the beta slot with the same number.
- **1.0.0:** first release.

## License

[MIT](../LICENSE). The helper plugin's save conversion is ported from
[MandarinJuice](https://github.com/mi5hmash/MandarinJuice) by Michał Gębicki (MIT License), and it
uses REFramework's plugin API header (MIT License). See
[NOTICE.md](reframework/plugins_src/BetaSaveImportHelper/NOTICE.md).
