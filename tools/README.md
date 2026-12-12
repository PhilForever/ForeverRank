# Tools

## `make_shapes.py`: the other client languages

ForeverRank reads English spell descriptions by their wording. For every other language of the Forever client it uses `ForeverRank_Shapes.lua`, which says for each spell which number in its description is which. This tool generates that file. Run it again whenever a new game build changes spell descriptions.

```sh
python -m pip install lupa
python tools/make_shapes.py --build 1.60.1.71346
```

`--build` is the Forever build to read, as [wago.tools](https://wago.tools/builds?search=wowf) lists it for the product `wowf`. The tool downloads that build's spell and string tables from wago.tools into `tools/.tables/<build>/` once, and writes `ForeverRank_Shapes.lua` next to `ForeverRank.lua`. `--report file.json` also writes down which spells were left out and why.

### What it does

The client stores each description as a template, such as `Heals the target of $o1 damage over $d.`, with the same placeholders in every language, and fills in the numbers when it shows a tooltip.

1. `gametext.py` fills the templates in the way the client does, in English and in another language, with the same made-up numbers. Ranges, durations and number formats come from the client's own strings for the language.
2. The addon itself, loaded through its test harness, reads the English text. That says what the spell is: for example a heal over time of 45 over 15 seconds.
3. The tool finds the numbers that carry that meaning in the other language's text, and writes down their positions: `HP;nn;;2;1` is a heal over time whose description has two plain numbers, with the total second and the duration first.

Nothing of the game's text ends up in the file: only positions and spell IDs.

### What it checks

Before it writes the file, the tool loads the shapes into the addon and reads every spell in every language again, with numbers it did not use before: three sets of fresh numbers, numbers large enough to get thousands separators (with and without them), the other grammatical gender, grammar marks resolved or left in the text, durations turned from seconds into minutes, and each wording a spell can have with and without a talent. In every case the addon must read the language's text exactly as it reads the English text. If one reading differs, nothing is written.

A spell is left out of a language when its shape cannot be told for certain: when the amount English reads is not a number in that language's text, or when two wordings of one description have the same count of numbers and need different readings.

### Limits

- The shapes follow the English reader. A spell English reads wrongly is read the same wrong way in every language, and a spell English does not read has no shape.
- Only spells that classes learn and that cost mana are covered.
- The file belongs to one game build. When a patch rewords a description so that its numbers change in count or order, that spell gets no ForeverRank lines in other languages (or, if only the order changed, wrong ones) until the file is regenerated.
- Whether the tool fills in templates exactly as the client does has been checked against Wowhead's rendering of the same templates and against Flash of Light captured from the game in nine languages. It has not been checked in game for every spell.
