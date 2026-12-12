# ForeverRank

## v0.6.0

### New

- ForeverRank now works in every language of the Forever client, not only English: German, Spanish (Spain and Latin America), French, Brazilian Portuguese, Russian, Korean, and Simplified and Traditional Chinese. Tooltips, rank badges, `/frank` and the rank window show the same numbers there as on an English client. ForeverRank's own labels are still in English.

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
