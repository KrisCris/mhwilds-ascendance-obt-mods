# VanillaExperience

Gives the Monster Hunter Wilds: Ascendance open beta back what the full game has. A REFramework
Lua mod, plus an optional REFramework plugin for the save import's folder picker and backups.

- **Unlocks.** Turns back on hub facilities the beta switches off on purpose (smithy, item shop,
  canteen and more), fixes the smithy so it works in the beta, and lets the world map travel
  between the regions that work. Memory only: turning an unlock off puts the beta's own values
  back.
- **Import a save.** Copies your hunters from your full-game save into the beta. Each hunter keeps
  the beta's online IDs, loses the full game's online contacts, and gear the beta lacks is
  repaired.

## What you need

- The beta (Steam app 3065170) with [REFramework](https://github.com/praydog/REFramework) installed.
- For the import: your full-game save, `Steam\userdata\<your id>\2246340\remote\win64_save`
  (`data00-1.bin` and `data001Slot.bin`). The mod only reads it.
- For the helper plugin: Visual Studio 2022 or newer with the C++ workload, to build it once.

## Install

1. Copy the `reframework` folder into the beta's game folder
   (`...\steamapps\common\MonsterHunterWildsBetatest`).
2. Optional, recommended for the import: run
   `reframework\plugins_src\BetaSaveImportHelper\build.cmd` with the game closed. It finds
   Visual Studio itself and puts `BetaSaveImportHelper.dll` into `reframework\plugins`.
   Without the plugin you copy the two save files and back up the beta's saves by hand.

If you used the older BetaSaveImport mod, delete `reframework\autorun\BetaSaveImport.lua`:
VanillaExperience replaces it. The helper plugin is the same.

Open the REFramework menu (the backtick key, **`**, by default), then **Vanilla Experience** >
**Open the window**. The window has two pages, **Unlocks** and **Import a save**.

## Unlocks

Tick a group to turn it on. The choices are kept in
`reframework\data\VanillaExperience\unlocks.json` and come back the next time the game starts.

| Group | What it opens |
| --- | --- |
| Item shop | Buy items, ammo and coatings. |
| Smithy | Forge and upgrade weapons and armor. |
| Canteen and grill | Meals before a hunt, dining invitations and the grill. |
| Support ship and trading | The support ship, bartering, and trading and gathering with the Moribas. |
| Support desk | Bounties, Palico support and the fishing counter. |
| Workshop | Smelting and alchemy. |
| Other hub counters | Squad counter, messenger, training area, camp foreman, Poogie, arena, barrel bowling, Seikret customizing, guide change. |
| Private suite and its rooms | Experimental: these need areas the beta may not ship. |

For each group the mod clears the facility's "off in the beta" flag and lets the beta's menu
rules treat the facility as the full game does (online or offline, during a quest, and so on).
The beta has no dialogue for most facility NPCs, so after their "not ready yet" line the mod
opens the facility's menu directly.

Played through so far: the smithy and map travel. The other groups are less tested.

### Smithy

With the Smithy group on, the mod also fixes what stops the smithy from working in the beta:

- **Weapon trees.** The beta ships the full game's weapon trees but not all of their weapons, and
  opening a tree with a missing weapon crashes the game. Those slots are hidden.
- **Forging cutscene.** The beta can't load the smith's cutscene, so a confirmed craft would wait
  for it forever. The mod skips it.
- **Facility menu.** Without the NPC's conversation, the facility menu stayed on top of the
  forge screen and kept the controls. The mod closes it when the forge screen opens, and it
  comes back as usual when you leave.
- **Master rank demo gear is free to forge** (on by default). The beta's master rank weapons
  (one per weapon type) and five EX armor series have no recipes, so they can't be forged and a
  hunter imported from the full game doesn't have them. This gives each one a free recipe.
- **Everything at the smithy is free** (off by default). Every smithy recipe needs no materials
  and costs nothing.

### Map travel

**Travel from the world map outside a quest** lets the world map open in the field and the
Grand Hub, as in the full game, and travel from it. Most of the full game's regions don't work in
the beta (their scenes are missing, or they crash soon after loading), so the map offers only:

- Oilwell Basin
- the beta's new region
- the Grand Hub
- the Training Area

Up and down on the map move between these four (the game's own cursor links lead to the hidden
regions). Hovering a region doesn't crash on the base game's monsters, whose reward lists the beta
doesn't have.

## Import a save

Start the beta and stay at the title screen. Open the window and go to **Import a save**. The page
walks through four steps:

1. **Find your save.** **Choose folder...** opens a folder picker at the base game's save folder
   (or press **Use the usual Steam folder**). The mod checks that both files are there.
2. **Back up and load.** **Back up and load hunters** backs up the beta's saves to
   `reframework\data\beta_save_backup\auto_<date>_<time>`, imports the base game's settings and
   reads its hunters.
3. **Choose hunters.** Tick the hunters to import. Base slot N replaces the beta hunter in
   slot N, which must already exist: the imported hunter keeps that beta hunter's online IDs.
   Optionally give the hunter and Palico new names. **Cancel and restore my beta saves** puts
   the backup back.
4. **Import.** When it says the import finished, quit and restart the beta.

A progress bar shows what the mod is doing. Right after the hunters load, the game can stop
responding for up to two minutes while it switches back to the beta's saves; leave it running.
The window warns about this before it happens, and stays visible during the import even with
the REFramework menu closed.

### What changes on import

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

**Details and log** at the bottom of the page lists every change. The log leaves out online
IDs and the Steam account number in folder paths, so you can share it (**Copy the log**).

### Content guard

Keep the mod installed. After every save load it repairs base-game data the beta can't use:

- weapon charms, which the beta doesn't have;
- Seikret outfits whose models the beta lacks (these crash the beta at the title screen);
- a female hunter's layered armor, which the base game records in a different layout, so
  layered armor made in the full game shows as owned again.

The game saves the fixes on its own a few seconds after starting.

### Restoring a backup

With the plugin, a cancelled or failed import restores the backup by itself. By hand: quit the
beta and copy the files from `reframework\data\beta_save_backup\auto_<date>_<time>` back into
`Steam\userdata\<your id>\3065170\remote\win64_save`.

## How it works

Each file in `reframework/autorun/VanillaExperience/` starts with a description of what it
changes and why:

- `unlocks.lua`: facility flags and menu rules, facility talk, the smithy's cutscene and menu.
- `forge.lua`: weapon tree slots, demo gear recipes, free forging.
- `travel.lua`: which regions the world map offers, its cursor, and the reward guard.
- `import.lua`: the save import and the content guard. While the beta's converter loads, the mod
  points the save service at `reframework/data/save_import`, so the base files are read straight
  from disk. It holds the slot writer until you choose, skips the slots you didn't tick, and edits
  the loaded data just before each write (IDs, names, clean-up). The beta writes the result
  through its normal save path and stamps the files itself.
