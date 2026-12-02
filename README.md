# ForeverRank

ForeverRank compares the mana efficiency of learned spell ranks in **WoW: Forever**. It adds healing per mana (HPM), damage per mana (DPM), estimated output, and output per cast second to supported spell tooltips out of combat.

Calculations start with your live tooltip totals, which already include gear, talents, and rank scaling. ForeverRank does not add spell power or apply generic Classic coefficients a second time. The tooltip's **Tooltip** value shows efficiency before optional crit estimation; it is not an unscaled spell baseline.

## Rank comparisons and badges

The addon compares supported ranks in your learned spellbook. Hovering an unlearned spell does not add it to the comparison. It refreshes after gear, spellbook, player stat, aura, and talent changes. Tooltip calculations and badge refreshes defer during combat and rebuild afterward.

Rank badges appear on ranked spells in your action bars:

- **Green:** The most mana-efficient rank in the comparison.
- **Gold:** The highest learned rank in the comparison, when it is not also the most efficient.
- **Grey:** Other learned ranks in the comparison.

The highest rank is not necessarily the highest throughput choice. Badges refresh when action bar pages or forms change, once out of combat.

Badges work on Blizzard's bars and on bar addons:

- Bars built on LibActionButton-1.0, such as **Bartender4** and **PrimeBars**, and ElvUI's own copy of it. Buttons these addons create or repage later are picked up as they change.
- Other bar addons whose buttons are named like `…Button1` and expose their action slot. ForeverRank scans for these shortly after each loading screen.

Run `/frank buttons` to rescan and see how many buttons ForeverRank tracks.

## Macros

Spells cast by macros on your action bars get the same tooltip lines as the spell itself. ForeverRank uses the spell the macro shows with `#showtooltip`, or otherwise the spell the macro would cast right now.

## Estimates and supported effects

Supported English (`enUS`) descriptions include direct healing or damage, periodic totals, direct-plus-periodic effects, shields, and simple tick-based channels. Channelled spells use their full channel duration for output per cast second; ForeverRank recognises them from known spell families and from the "Channeled" line on the spell's own tooltip. Instant periodic effects use the global cooldown instead. Periodic output per duration second is an average, not the amount of an individual tick.

Optional crit estimation assumes critical hits produce **150%** of normal output. It applies to direct effects and selected periodic spell families, including Renew, Rejuvenation, Tranquility, Wild Growth, Riptide, and supported drains. Shields and unknown periodic families receive no crit adjustment. Spell-specific crit bonuses, conditional talents, triggered effects, hit chance, resistance, haste, and overhealing are not modeled, so these values are estimates. [Blizzard's beta notes](https://us.forums.blizzard.com/en/wow/t/wow-forever-beta-development-notes-%E2%80%93-updated-october-8/2360696/1) document several periodic crit changes; [the Warlock deep dive](https://worldofwarcraft.blizzard.com/en-us/news/24310968) describes drain crit bonuses.

AoE and chained effects show a single or primary-target amount. The addon does not assume a target count or multiply the first target's output across diminishing jumps.

Unsupported descriptions are omitted. These include ambiguous multi-effect output, damage-or-heal channels with an initial tick, self-and-enemy damage channels, and spells with ongoing mana consumption.

### Downranking

WoW: Forever gives ranks far below your level less benefit from Spell Damage and Spell Healing. ForeverRank does not apply its own formula for that penalty. It compares the totals the game prints in each rank's tooltip, so the comparison includes the penalty to the extent that the game's tooltip numbers do.

### Languages

Spell numbers are read from English (`enUS`/`enGB`) game text. On other game languages, tooltips and badges stay empty, and ForeverRank says so once per character at login.

## Options

Open **Options → AddOns → ForeverRank**, type `/frank options`, or use the ForeverRank entry in the minimap's AddOn Compartment or the minimap button:

- **Show rank badges on action buttons**
- **Include estimated critical strikes**
- **Show minimap button** (drag it around the minimap edge)

On the minimap button and the AddOn Compartment entry, left-click opens the options and right-click prints the best-rank summary.

## Slash commands

- `/frank` or `/foreverrank` — Refresh and print the most mana-efficient rank for each supported spell with multiple learned ranks. Run out of combat for a current summary.
- `/frank options` — Open the options.
- `/frank badges` — Toggle action bar rank badges. `/frank bars` is an alias.
- `/frank crit` — Toggle estimated crit scaling.
- `/frank minimap` — Toggle the minimap button.
- `/frank buttons` — Rescan action bars and report how many buttons can show badges.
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

The suite checks parser totals, rank membership, refresh behavior, badge discovery on Blizzard and bar-addon buttons, macro and channel handling, and the options with controlled client mocks. It does not replace in-game validation of tooltip values, combat restrictions, or every spell's mechanics.
