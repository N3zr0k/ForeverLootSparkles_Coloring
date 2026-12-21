# Changelog

## 2.5.0

- Outside cities and inns and out of combat, herbs, ore, corpses and footlockers now sparkle at full reach: soft targeting looks up to 60 yards anywhere in the game's targeting area without a hard range cutoff, and object nameplates show up to 60 yards also while you stand still (before: only while moving).
- In cities, inns and combat your own game settings for interaction range and arc apply, so NPCs around you are no longer picked from afar or from the side.

## 2.4.4

- Internal cleanup: removed unused code. No change in game.

## 2.4.3

- Less CPU and memory use while the sparkles are on, mostly while a sparkle is showing and in combat.
- Fixed: a corpse could stop sparkling for the rest of the session if the game missed closing its loot window (see BUGFIX.md).
- Fixed: an interaction icon could stay hidden on a reused nameplate after "Hide interaction icons" was switched off (see BUGFIX.md).
- Fixed: if the game missed the start of a fight, a sparkle could stay visible during it.

## 2.4.2

- Fixed: safe self-cast let buffs land on guards and other NPCs in cities. Guards, townsfolk and quest givers no longer count as service NPCs (see BUGFIX.md).
- In cities and inns safe self-cast now also pauses on units in the mode "Only in combat".
- New option **Safe self-cast: NPCs left alone**: *All NPCs*, *Vendors, trainers, flight masters, innkeepers, bankers* (default), *Only vendors and repairers* or *No NPCs*.
- New option **Exempt no NPCs in cities and inns** (off): there every NPC pauses soft targeting, vendors included.

## 2.4.1

- Fixed: the sparkles could stay off after a fight or a loading screen when the game put the interact key or its object icons back to off (see BUGFIX.md). If you switch these off yourself in the game options, they stay off.

## 2.4.0

- While you move out of combat, herbs, ore and other objects now also sparkle when the game picks them further away: the distance up to which object nameplates are shown is raised to 60 yards. Standing still, in combat or with an NPC window open, your own game setting applies again, and it is always put back at logout.

## 2.3.9

- Fixed: after logging in (mostly right after starting the game) the sparkles sometimes stayed off until they were switched off and on again in the options (see BUGFIX.md).

## 2.3.8

- New sparkle category **Skinning**: if your character knows Skinning, corpses you can skin sparkle once their loot is gone, in leather brown by default, grey when your skill is too low.
- New option **Only your own professions** (on): herbs, ore and Skinning only sparkle if your character knows the profession; the options of the others are greyed out.
- New option **Sparkle color strength** (default 30 %) under "Color the sparkles": the colors now also stay visible on bright ground such as snow.
- Fixed: sparkling corpses now look as without this addon (grey name, interaction icon), plus the sparkle.

## 2.2.5

- Fixed: with the interact key on, safe self-cast kept switching the interact key off at the auction house and other NPCs, so the interact icon flickered and addons like Auctionator ran into errors (see BUGFIX.md).
- Safe self-cast is now a choice of three modes: **Off**, **Only in combat** and **In combat and on units**. If you had switched the interact key on yourself, "Only in combat" is used until you pick a mode.
- "In combat and on units" leaves NPCs that offer a service alone (vendors, auctioneers, bankers, flight masters, trainers, quest givers), so the interact key keeps working on them.
- No game settings are changed while an NPC, auction house or mailbox window is open.
- Hiding interaction icons is more reliable: only the icon itself is hidden, it comes back exactly as the game had it, and the NPC icon setting is left alone if it can't be read.

## 2.2.4

- Less CPU and memory use when hiding interaction icons, especially with "Hide all".

## 2.2.3

- Less CPU use: whether an object belongs to a quest is now remembered until your quest log changes, instead of being looked up several times a second for every nameplate.

## 2.2.2

- Fixed: soft targeting pause state was not reset when sparkles or safe self-cast were toggled (see BUGFIX.md).

## 2.2.1

- New `/flscolor target`: shows in chat what the addon sees on your current interaction target (name, object ID, cursor icon, category), to help with bug reports.

## 2.2.0

- New sparkle category: **Footlockers (lockpicking)**. Waterlogged, Battered, Dented, Scarlet, Rockjaw and Syndicate Footlockers sparkle as you approach them, in rogue yellow by default, with their own color swatch. Like other nodes they turn grey when your lockpicking skill is too low. On by default.

## 2.1.0

- New languages: Spanish (esES, esMX), Brazilian Portuguese (ptBR), Italian (itIT), Russian (ruRU), Korean (koKR) and Chinese (zhCN, zhTW), on top of English, German and French. The language follows your game client automatically.

## 2.0.3

- The color swatches now use the same frame and size as the checkboxes next to them.

## 2.0.2

- `/flscolor` opens the options again, on the Forever Loot Sparkles page, without the blocked function. If the game refuses, it tells you in chat where to find them.

## 2.0.1

- Fixed: `/flscolor` raised "ADDON_ACTION_BLOCKED ... OpenSettingsPanel()". The game no longer lets addons open the options window, so `/flscolor` now tells you in chat where to find the options.

## 2.0.0

- New name: "Forever Loot Sparkles - Herbs & Ores". The folder stays ForeverLootSparkles_Coloring, so your settings are kept; just replace the folder.
- Forever Loot Sparkles 2.0 removed the sparkles on herbs, ore veins, quest objects and corpses with loot. This addon now brings them back itself, with the same four checkboxes on the Forever Loot Sparkles options page and your colors.
- New "Safe self-cast" (on): spells cast without a target could land on a player or NPC that soft targeting had picked next to you. Soft targeting is now switched off in combat and whenever it picks a living unit, and back on once you have moved a few yards. Nodes and corpses keep sparkling.
- New "Hide the nameplate under the sparkle" (on): corpses and objects no longer show an empty nameplate or health bar, only the sparkle.
- Waits until Forever Loot Sparkles 2.0 has put back its old soft targeting settings after login, so the two addons don't fight over them.
- Still works with Forever Loot Sparkles 1.x: then it only colors its sparkles, as before.

## 1.2.4

- Fixed: NPCs without a nameplate (e.g. vendors and trainers) kept their interaction icon. The game draws that icon itself, so "NPCs" and "Hide all" now also switch off the game's setting for NPC interact icons. Your previous value is put back when you untick them.

## 1.2.3

- While "Hide all" is ticked, the greyed out icon checkboxes show a tick too. Your single choices are kept and come back when you untick "Hide all".
- `/flscolor icons` shows more detail.

## 1.2.2

- Fixed: with "Hide all" ticked, icons stayed visible over some NPCs (e.g. fishing supply vendors). "Hide all" now hides the icon on every nameplate, also when the game doesn't say what the unit is, and keeps it hidden when the game fades it in again.
- While "Hide all" is ticked, the single icon checkboxes are greyed out.
- `/flscolor icons` lists what the addon sees on the nameplates around you, to help with bug reports.

## 1.2.1

- "Hide interaction icons" now also covers NPCs such as vendors, trainers and quest givers: new checkbox "NPCs", and "Hide all" includes them.

## 1.2.0

- New section "Hide interaction icons": hide the game's interaction icon (gear, pickaxe, leaf, hand ...) over objects, either all at once or separately for herbs, ore veins, quest objects, corpses with loot and other objects such as fishing bobbers or chests.
- Forever Loot Sparkles needs these icons switched on for its sparkles, so they are only made invisible. The sparkles stay.

## 1.1.0

First release.

- Choose your own sparkle color for herbs, ore veins, quest objects and corpses with loot.
- The color swatches sit right next to the checkboxes on the Forever Loot Sparkles options page. Click one to open the game's color picker.
- New "Colors" section on the same page with a switch to turn coloring on or off and a "Reset colors" button.
- The sparkles still dim out of reach, brighten in reach and turn grey when an object can't be used.
- German (deDE) and French (frFR) translations of the Forever Loot Sparkles options, picked automatically from your client language.
- `/flscolor` opens the options.
- Requires Forever Loot Sparkles 1.3.1 or later. Its files are not changed.
