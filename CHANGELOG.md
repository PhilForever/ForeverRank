# ForeverRank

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
