# ForeverRank

## v0.7.0

### New

- Downranking limit. A new option says how far below your highest rank a spell's best rank may be: no limit, as before, or 1 to 5 ranks. Low ranks often give the most output per mana while doing too little to be worth casting: before gear, Wrath's Rank 1 is about twice as cheap per point of damage as Rank 6 and does about a quarter of its damage. With a limit of 2 ranks and Rank 6 as your highest, the best rank is the most mana-efficient of Ranks 4, 5 and 6.
- Set the limit under **Options → AddOns → ForeverRank** or with `/frank limit 2`. `/frank limit off` removes it. It is saved with your character and applies to all spells.
- With a limit set, the green badge, the tooltip and `/frank` name the best rank within it. The rank window still lists every rank, with the ranks below the limit greyed out. Each rank's own numbers do not change.

### Changed

- The data for the other game languages was checked against game build 1.60.1.71619. None of it had to change.

## v0.6.0

### New

- ForeverRank now works in every language of the Forever client, not only English: German, Spanish (Spain and Latin America), French, Brazilian Portuguese, Russian, Korean, and Simplified and Traditional Chinese. Tooltips, rank badges, `/frank` and the rank window show the same numbers there as on an English client. ForeverRank's own labels are still in English.
- Language support is new and could not be tried in the game in every language beforehand. If a spell gets no ForeverRank lines in your language, hover it, type `/frank debug` and post what it prints.

### Fixed

All of these came out of checking what ForeverRank reads from every class spell that costs mana, 1,282 of them.

- Totems no longer show their own health as healing. Stoneskin, Strength of Earth, Stoneclaw, Earthbind, Windfury, Grace of Air, Windwall, Tremor, Sentry, Decoy and the resistance totems now get no ForeverRank lines or badges, and neither does Searing Totem, whose description does not say how often it attacks. Flametongue Totem shows its damage per hit instead of a heal.
- Mend Pet, Drain Life, Siphon Life and Living Flame count every tick. Before, they showed a single tick or were left out. Drain Life and Siphon Life are listed with the damage spells.
- No more lines for spells that have no output of their own to measure: Demon Skin and Demon Armor (health regeneration), Create Soulstone, Feedback, Curse of the Elements, Blessing of Sacrifice, Oath of Light, Healing Rain, Divine Storm and Hammer of the Righteous.
- Earth Shield is treated as a heal, not as a damage spell.
- Measurements saved by earlier versions are taken again, so none of the old readings linger. If you update while inside a dungeon, the values are marked **Measured inside this instance** until you leave it once.

### Changed

- The message at login about an unsupported game language now only appears for a language ForeverRank has no data for.
- `/frank debug` also shows, on clients in another language, how the numbers of the spell's description were read.

## v0.5.0

### New

- Rank window. Left-click the minimap button or the AddOn Compartment entry, or type `/frank window`, to see every measured spell with its most mana-efficient rank. Click a spell to show all of its ranks with mana cost, estimated output, output per mana and output per cast second. The spells you open and the window's position are saved with your character.

### Changed

- On the minimap button and the AddOn Compartment entry, left-click now opens the rank window and right-click opens the options. `/frank` still prints the best-rank summary.

### Fixed

- Resurrection spells, fears such as Psychic Scream, and Inner Fire are no longer treated as heals or damage spells, so they get no tooltip lines, badges or window entries.
- Mana Burn counts the damage it deals instead of the mana it destroys.

## v0.4.1

### Fixed

- The best rank no longer changes when you enter a dungeon, raid or battleground. In dungeons the game's own spell tooltips appear to leave out the low-rank spell power penalty, which made Rank 1 look like the most efficient rank. ForeverRank now measures your spells outside instances only and keeps showing those values inside. They are saved with your character, so a reload inside an instance keeps them.
- Macro tooltips on action bars now find the macro's spell from the tooltip itself, from the action button, or from the spell name and rank the tooltip shows, whichever the game provides.

### New

- Macros on your action bars get the rank badge of the spell they cast.
- `/frank debug` describes the tooltip under your mouse, for bug reports.

## v0.4.0

### New

- Rank badges now appear on bar addons. Bars built on LibActionButton-1.0, such as Bartender4 and PrimeBars, and ElvUI's copy of it are supported, including buttons the addon creates or repages later. Other bar addons are found by a frame scan after each loading screen.
- Tooltips for spells cast by macros on your action bars now show ForeverRank's lines.
- Options panel under **Options → AddOns → ForeverRank**, an AddOn Compartment entry, and a minimap button. Left-click opens the options, right-click prints the best-rank summary.
- `/frank options`, `/frank minimap`, `/frank buttons` (rescan and report tracked buttons) and `/frank help`.
- Game clients in a language other than English now get a one-time message explaining that spell text is only read in English for now, instead of silently showing nothing.

### Fixed

- Channelled spells that ForeverRank did not know about, such as Blizzard and Volley, were treated as instant casts, which overstated their output per cast second. Channels are now also recognised from the "Channeled" line on the spell's tooltip.
- Ground-targeted spells ("target area", "area of effect") now note that output is shown per target.
