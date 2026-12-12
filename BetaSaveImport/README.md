# BetaSaveImport

Imports your Monster Hunter Wilds save (settings and hunters) into the Ascendance open beta,
using the beta's own "old save to character slots" converter. A REFramework Lua mod, plus an
optional REFramework plugin for the folder picker and automatic backups.

## What you need

- The beta (Steam app 3065170) with [REFramework](https://github.com/praydog/REFramework) installed.
- Your base-game save: `Steam\userdata\<your id>\2246340\remote\win64_save`
  (`data00-1.bin` and `data001Slot.bin`). The mod only reads it.
- For the helper plugin: Visual Studio 2022 or newer with the C++ workload, to build it once.

## Install

1. Copy the `reframework` folder into the beta's game folder
   (`...\steamapps\common\MonsterHunterWildsBetatest`).
2. Optional, recommended: run `reframework\plugins_src\BetaSaveImportHelper\build.cmd` with the
   game closed. It finds Visual Studio itself and puts `BetaSaveImportHelper.dll` into
   `reframework\plugins`. Without the plugin you copy the two save files and back up the beta's
   saves by hand.

## Use

Start the beta, stay at the title menu, open the REFramework menu and then
**Base Save Import (beta)**:

1. **Select save folder...** opens a folder picker at the base game's save folder. Confirm it;
   the mod checks that both files are there.
2. **Load hunters from this save** backs up the beta's saves to
   `reframework\data\beta_save_backup\auto_<date>_<time>`, imports the base game's settings and
   reads its hunters.
3. Tick the hunters to import. Base slot N replaces the beta hunter in slot N, which must
   already exist: the imported hunter keeps that beta hunter's online IDs. Optionally give
   the hunter and Palico new names. **Cancel** puts the backup back.
4. When it says SUCCESS, quit and restart the beta.

A progress bar shows each step. The game can stop responding for a few seconds while it writes
a slot; let it finish.

## What changes on import

- **Online IDs.** The hunter's HunterId and short ID, and the account's UserId in the settings,
  stay the beta's own. The beta's servers never see the base game's IDs.
- **Online and social data is cleared:** recently met hunters and what you did together,
  name cards you viewed, the follow list, the block list, other players in your quest
  best-time records and ranking entries, temp-ban session IDs, squad IDs, login-bonus sync data
  and pending server-delete requests. Each record is reset with the game's own `init()`.
  Your progress, name card, settings and your own record times stay. A renamed hunter's
  old name is replaced in your own records too.
- **Gear the beta doesn't have.** The beta ships no weapon charms, and a charm it doesn't
  know crashes it (the loadout preview, for example). Charms are set to "no charm". The
  Kinsect appearance fields the base game didn't have get the beta's default. Layered armor
  the beta can't draw is reset. Box gear, decorations, items and Palico gear are checked
  against the beta's data and models; anything unknown is logged and kept.

The **Log** section in the menu lists every change.

## Content guard

Keep the mod installed. After every save load it repairs base-game references the beta can't
build: weapon charms, and Seikret outfits whose models the beta lacks (these crash the beta at
the title screen). The game saves the fixes on its own a few seconds after starting.

## A hunter imported with an earlier version

**Clean up a hunter imported with an earlier version** in the same menu applies the import's
clean-up to a beta slot as it is now and saves it, after a backup. Your block list is kept
there, because it can't tell base-game blocks from players you blocked in the beta.

## Restoring a backup

With the plugin, a cancelled or failed import restores the backup by itself. By hand: quit the
beta and copy the files from `reframework\data\beta_save_backup\auto_<date>_<time>` back into
`Steam\userdata\<your id>\3065170\remote\win64_save`.

## How it works

See the comments at the top of `reframework/autorun/BetaSaveImport.lua`. In short: while the
converter loads, the mod points the save service at `reframework/data/save_import`, so the
base files are read straight from disk. It holds the slot writer until you choose, skips the
slots you didn't tick, and edits the loaded data just before each write (IDs, names,
clean-up). The beta writes the result through its normal save path and stamps the files itself.
