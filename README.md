# ForeverRank

ForeverRank compares the mana efficiency of learned spell ranks in **WoW: Forever**. It adds healing per mana (HPM), damage per mana (DPM), estimated output, and output per cast second to supported spell tooltips out of combat.

Calculations start with your live tooltip totals, which already include gear, talents, and rank scaling. ForeverRank does not add spell power or apply generic Classic coefficients a second time. The tooltip's **Tooltip** value shows efficiency before optional crit estimation; it is not an unscaled spell baseline.

## Rank comparisons and badges

The addon compares supported ranks in your learned spellbook. Hovering an unlearned spell does not add it to the comparison. It refreshes after gear, spellbook, player stat, aura, and talent changes. Tooltip calculations and badge refreshes defer during combat and rebuild afterward. Inside instances it keeps the values from outside (see [Dungeons, raids and battlegrounds](#dungeons-raids-and-battlegrounds)).

Rank badges appear on ranked spells in your action bars, and on macros that cast one:

- **Green:** The most mana-efficient rank in the comparison. With a [downranking limit](#downranking-limit), the most mana-efficient rank within it.
- **Gold:** The highest learned rank in the comparison, when it is not also the most efficient.
- **Grey:** Other learned ranks in the comparison.

The highest rank is not necessarily the highest throughput choice. Badges refresh when action bar pages or forms change, once out of combat.

Badges work on Blizzard's bars and on bar addons:

- Bars built on LibActionButton-1.0, such as **Bartender4** and **PrimeBars**, and ElvUI's own copy of it. Buttons these addons create or repage later are picked up as they change.
- Other bar addons whose buttons are named like `…Button1` and expose their action slot. ForeverRank scans for these shortly after each loading screen.

Run `/frank buttons` to rescan and see how many buttons ForeverRank tracks.

## Downranking limit

The most mana-efficient rank is not always worth casting. Some spells, damage spells above all, give the most output per mana at a rank far too weak to fight with. In the game's data, before gear, Wrath does 15 to 17 damage for 10 mana at Rank 1 and 56 to 63 damage for 80 mana at Rank 6. Rank 1 is about twice as cheap per point of damage, and takes almost four casts to do what Rank 6 does in one.

The **Downranking limit** option says how far below your highest rank a spell's best rank may be: no limit, which is the default, or 1 to 5 ranks. With a limit of 2 ranks and Rank 6 as your highest, the best rank is the most mana-efficient of Ranks 4, 5 and 6. The limit counts rank numbers down from the highest rank you know, whether or not you trained the ranks in between.

With a limit set:

- The green badge, the tooltip lines and `/frank` name the best rank within the limit. Where a rank below the limit is more mana-efficient still, the tooltip says **Best Within Your Limit** and **Best Rank Within Limit** in place of **Peak Mana Efficiency** and **Best Rank Known**.
- The [rank window](#rank-window) still lists every rank, with the ranks below the limit greyed out.
- Nothing is measured differently. Every rank keeps its own numbers.

The limit is one setting per character for all spells, heals and damage alike. Set it in the [options](#options) or with `/frank limit 2`. `/frank limit off` removes it.

## Rank window

Left-click the minimap button or the AddOn Compartment entry, or type `/frank window`, to open a window with every spell ForeverRank has measured: heals first, then damage spells, each with its most mana-efficient rank.

Click a spell to show all of its ranks, and click it again to hide them. For each rank the window lists the mana cost, the estimated output (the heal or damage of one cast), the output per mana, and the output per cast second. A bar shows how each rank's mana efficiency compares with the spell's most mana-efficient rank. The colors match the badges: green for the best rank, gold for the highest rank you know. With a [downranking limit](#downranking-limit) the window names the limit above the list, and the ranks below it are grey.

The spells you opened stay open, and the window stays where you dragged it. Both are saved with your character. Escape closes the window.

The window can be opened in combat. It then shows your last measurement and updates after the fight. Inside an instance it shows the values from outside, like the tooltips and badges do.

## Macros

A macro on your action bars counts as the spell it casts. Its button gets that spell's rank badge, and its tooltip gets the same lines as the spell itself. ForeverRank uses the spell the macro shows with `#showtooltip`, or otherwise the spell the macro would cast right now. A macro with conditions such as `[@mouseover]` or `[mod:shift]` follows whichever spell is current.

## Dungeons, raids and battlegrounds

Inside an instance ForeverRank measures nothing. It keeps showing the values it measured the last time you were outside. They are saved with your character, so they survive a reload or a relog inside the instance.

The reason is the game's own tooltips. In dungeons they leave out the penalty that low ranks pay on Spell Healing and Spell Damage, so a low rank reads far stronger than it lands. [One player's report on the Blizzard forums](https://us.forums.blizzard.com/en/wow/t/bug-report-downranking-heals/2426509) has a Rank 1 Rejuvenation that read 63 in the open world and 272 in a dungeon with the same gear, while its ticks stayed the same. Compared from those numbers, Rank 1 would win every comparison in a dungeon. The game also hides your crit chance from addons there.

What this means inside an instance:

- The best rank, the badges, and the numbers ForeverRank adds are the ones from outside. Gear, talents, or buffs you change inside are picked up once you leave.
- Where the game's tooltip disagrees with the outside measurement, ForeverRank's lines end with **Using values measured outside this instance.**
- A spell ForeverRank has never measured outside is read inside and marked **Measured inside this instance.** This happens when you install or update the addon while inside one. Leaving once fixes it.

## Estimates and supported effects

Supported descriptions include direct healing or damage, periodic totals, direct-plus-periodic effects, shields, and simple tick-based channels. Channelled spells use their full channel duration for output per cast second; ForeverRank recognises them from known spell families and from the "Channeled" line on the spell's own tooltip. Instant periodic effects use the global cooldown instead. Periodic output per duration second is an average, not the amount of an individual tick.

Optional crit estimation assumes critical hits produce **150%** of normal output. It applies to direct effects and selected periodic spell families, including Renew, Rejuvenation, Tranquility, Wild Growth, Riptide, and supported drains. Shields and unknown periodic families receive no crit adjustment. Spell-specific crit bonuses, conditional talents, triggered effects, hit chance, resistance, haste, and overhealing are not modeled, so these values are estimates. [Blizzard's beta notes](https://us.forums.blizzard.com/en/wow/t/wow-forever-beta-development-notes-%E2%80%93-updated-october-8/2360696/1) document several periodic crit changes; [the Warlock deep dive](https://worldofwarcraft.blizzard.com/en-us/news/24310968) describes drain crit bonuses.

AoE and chained effects show a single or primary-target amount. The addon does not assume a target count or multiply the first target's output across diminishing jumps.

Unsupported descriptions are omitted. These include ambiguous multi-effect output, damage-or-heal channels with an initial tick, self-and-enemy damage channels, and spells with ongoing mana consumption. Spells that are not cast for their output are left out too: resurrections, fears such as Psychic Scream, and Inner Fire. Mana Burn counts the damage it deals, not the mana it destroys.

Numbers that are not what a cast puts out are ignored: the health of a summoned totem, the health a soulstone revives with, health regeneration "per 5 sec" from Demon Skin and Demon Armor, and the damage Blessing of Sacrifice passes on to the caster. A spell with nothing else to measure then gets no ForeverRank lines, which is the case for most totems. Totems that attack or tick on their own, such as Searing Totem, Magma Totem and Healing Stream Totem, are left out as well, because their descriptions do not say how often they do. Flametongue Totem shows its damage per hit, like Flametongue Weapon.

Channels and drains that give an amount per second and their duration in a separate sentence count every tick: Drain Life, Siphon Life, Mend Pet and Living Flame. Drain Life and Siphon Life are listed as damage spells. Where no duration follows, as with Healing Rain, the spell is left out.

### Downranking

WoW: Forever gives ranks far below your level less benefit from Spell Damage and Spell Healing. ForeverRank does not apply its own formula for that penalty. It compares the totals the game prints in each rank's tooltip. In the open world those totals already carry the penalty: in [the forum report](https://us.forums.blizzard.com/en/wow/t/bug-report-downranking-heals/2426509) described under [Dungeons, raids and battlegrounds](#dungeons-raids-and-battlegrounds), the Rank 1 spell's ticks matched its open-world tooltip (63 with 222 Spell Healing), not the 272 its dungeon tooltip showed. Inside instances the game's tooltips leave the penalty out, which is why ForeverRank does not measure there.

### Languages

ForeverRank works in every language the Forever client has: English, German, Spanish (Spain and Latin America), French, Brazilian Portuguese, Russian, Korean, and Simplified and Traditional Chinese. The numbers are the same in all of them. ForeverRank's own labels, such as **Best Rank Known**, are in English everywhere.

English descriptions are read by their wording. The other languages word things differently and put the numbers in a different order: German says "Heals the target for 15 sec by 45" where English says "Heals the target of 45 damage over 15 sec". So for those languages `ForeverRank_Shapes.lua` lists, for each spell, which number in its description is the amount, which is the duration, and so on. That file is generated from the game's own text, and holds positions and spell IDs only (see [`tools/README.md`](tools/README.md)).

Three things follow from that:

- A spell gets the same reading in every language as in English, including where the English reading is imperfect.
- A description is only read when its numbers match what the file expects: how many there are and which of them are percentages. A description the game has changed in a patch, or changes through a talent in a way the file does not know, gets no ForeverRank lines until the file is regenerated for the new build. `/frank debug` shows what was expected and what was found.
- In a language the file does not cover, tooltips and badges stay empty, and ForeverRank says so once per character at login.

## Options

Open **Options → AddOns → ForeverRank**, type `/frank options`, or use the ForeverRank entry in the minimap's AddOn Compartment or the minimap button:

- **Show rank badges on action buttons**
- **Include estimated critical strikes**
- **Downranking limit**: no limit, or 1 to 5 ranks below your highest (see [Downranking limit](#downranking-limit))
- **Show minimap button** (drag it around the minimap edge)

On the minimap button and the AddOn Compartment entry, left-click opens the [rank window](#rank-window) and right-click opens the options.

## Slash commands

- `/frank` or `/foreverrank` — Refresh and print the most mana-efficient rank for each supported spell with multiple learned ranks. Run out of combat for a current summary.
- `/frank window` — Open or close the rank window. `/frank ranks` is an alias.
- `/frank options` — Open the options.
- `/frank badges` — Toggle action bar rank badges. `/frank bars` is an alias.
- `/frank crit` — Toggle estimated crit scaling.
- `/frank limit 2` — Set the [downranking limit](#downranking-limit) to a number of ranks from 1 to 5. `/frank limit off` or `/frank limit 0` removes it, and `/frank limit` alone shows it. `/frank downrank` is an alias.
- `/frank minimap` — Toggle the minimap button.
- `/frank buttons` — Rescan action bars and report how many buttons can show badges.
- `/frank debug` — Describe the tooltip under your mouse: what the game reports for it and which spell ForeverRank found. Hover a spell or an action button first. Useful in bug reports.
- `/frank help` — List these commands.

## Validation

From the addon directory, run the mocked regression suite with Lua 5.1:

```sh
lua5.1 tests/regression.lua
```

Alternatively, install the optional Python dependency with `python -m pip install lupa`, then run:

```sh
python tests/run.py
```

The suite checks parser totals, rank membership, refresh behavior, the measurements kept for instances, badge discovery on Blizzard and bar-addon buttons, macro and channel handling, the rank window, the options, the downranking limit, and the other client languages with controlled client mocks. The language tests read Flash of Light as the game shows it in each of the nine languages, and load the shipped `ForeverRank_Shapes.lua` the way the client does. The window's widgets are strict mocks: they only have the methods listed in `tests/widgets.lua`, which is generated from the game client's own API documentation, so a call the client does not have fails a test. It does not replace in-game validation of tooltip values, combat restrictions, or every spell's mechanics.
