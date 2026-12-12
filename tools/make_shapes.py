"""Make ForeverRank_Shapes.lua: which number in a spell's description is which, for
every language the Forever client has besides English.

ForeverRank reads English descriptions by their wording. For the other languages
this tool takes the client's own description templates, fills them in with the same
made-up numbers in English and in the other language, lets the addon's English
reader say what the English text means, and finds the numbers that carry that
meaning in the other language's text. What it writes down is the position of those
numbers, not any of the game's text.

Every shape is then checked the way the game would use it: the generated file is
loaded into the addon itself, and for fresh numbers, large numbers, either gender,
grammar marks resolved or not, and durations in minutes the addon must read each
language's text exactly as it reads the English text.

Usage:  python tools/make_shapes.py --build 1.60.1.71346
Needs:  python -m pip install lupa
"""
import argparse, collections, itertools, json, sys
from pathlib import Path

import gametext

ROOT = Path(__file__).resolve().parents[1]
DERIVE_SEEDS = (1, 2, 3, 4, 5)
VERIFY_SEEDS = (11, 12, 13)
MODES = {"DIRECT": "D", "PERIODIC": "P", "HYBRID": "Y", "ABSORB": "A"}


class Addon:
    """ForeverRank itself, loaded through its own test harness."""

    def __init__(self, root):
        from lupa.lua51 import LuaRuntime
        self.lua = LuaRuntime(unpack_returned_tuples=True)
        g = self.lua.globals()
        g.FOREVERRANK_TEST_SOURCE = (root / "ForeverRank.lua").read_text(encoding="utf-8-sig")
        g.FOREVERRANK_WIDGET_API = (root / "tests" / "widgets.lua").read_text(encoding="utf-8")
        g.FOREVERRANK_SHAPES_SOURCE = "local _, ns = ... ns.shapes = {}"
        g.FOREVERRANK_HARNESS_ONLY = True
        self.harness = self.lua.execute((root / "tests" / "regression.lua").read_text(encoding="utf-8"))
        self.world = self.lua.eval("""function(harness, locale, strings, shapes)
            return harness.newWorld(nil, function(w)
                w.env.GetLocale = function() return locale end
                for name, value in pairs(strings) do w.env[name] = value end
                if shapes then w.addon = {shapes = {[locale] = shapes}} end
            end)
        end""")
        # Results cross into Python as short strings.
        self.parser = self.lua.eval("""function(world)
            local parse = world:private("ParseSpellValues")
            return function(text, spell)
                local r = parse(text, spell)
                if not r then return nil end
                return string.format("%s|%s|%.9g|%.9g|%.9g|%s|%s", r.kind, r.mode, r.directAvg, r.dotAvg, r.duration,
                    r.isAoE and "a" or "", r.isChanneled and "c" or "")
            end
        end""")
        self.reader = self.lua.eval("""function(world)
            local read = world:private("ReadNumbers")
            return function(text)
                local values, marks = read(text)
                for i, value in ipairs(values) do values[i] = string.format("%.9g", value) end
                return table.concat(values, " "), marks
            end
        end""")

    def strings(self, tables, locale):
        names = ("SPELL_DURATION_SEC", "SPELL_DURATION_MIN", "SPELL_DURATION_HOURS", "SPELL_DURATION_DAYS",
                 "SPELL_CAST_CHANNELED", "DECIMAL_SEPERATOR", "LARGE_NUMBER_SEPERATOR", "INT_SPELL_POINTS_SPREAD_TEMPLATE")
        return self.lua.table_from({n: tables.strings(locale)[n] for n in names if n in tables.strings(locale)})

    def english(self, tables):
        """text -> what the addon makes of an English description, or None."""
        parse = self.parser(self.world(self.harness, "enUS", self.strings(tables, "enUS"), None))
        return lambda text: self.result(parse(text, 0))

    def numbers(self, tables, locale):
        """text -> (numbers, marks) as the addon reads them in this language."""
        read = self.reader(self.world(self.harness, locale, self.strings(tables, locale), None))

        def numbers(text):
            values, marks = read(text)
            return [float(v) for v in values.split()], marks
        return numbers

    def localized(self, tables, locale, packed):
        """(text, spell) -> what the addon makes of a description in this language
        when it has been given these shapes."""
        parse = self.parser(self.world(self.harness, locale, self.strings(tables, locale), packed))
        return lambda text, spell: self.result(parse(text, spell))

    @staticmethod
    def result(line):
        if line is None:
            return None
        kind, mode, direct, dot, duration, aoe, channeled = line.split("|")
        return {"kind": kind, "mode": mode, "direct": float(direct), "dot": float(dot), "duration": float(duration),
                "aoe": aoe, "channeled": channeled}


def same(a, b):
    return abs(a - b) <= 1e-6 * max(1.0, abs(a), abs(b))


def weight(value):
    text = f"{value:.6g}"
    return "" if text == "1" else "*" + text


def terms(readings, targets):
    """The numbers that add up to the targets in every reading: one number, or the
    middle of two, possibly scaled by a constant. Returns shape terms or None."""
    count = len(readings[0])
    candidates = [(j,) for j in range(count)] + list(itertools.combinations(range(count), 2))
    found = []
    for slots in candidates:
        ratios = []
        for values, target in zip(readings, targets):
            base = sum(values[j] for j in slots) / len(slots)
            if base <= 0:
                break
            ratios.append(target / base)
        if len(ratios) == len(readings) and ratios[0] > 0 and all(same(r, ratios[0]) for r in ratios):
            found.append((slots, ratios[0]))
    if not found:
        return None
    # Prefer the plain reading: one number as it stands, then a plain range.
    found.sort(key=lambda item: (not same(item[1], 1), len(item[0]), item[0]))
    slots, ratio = found[0]
    return "+".join(f"{j + 1}{weight(ratio / len(slots))}" for j in slots)


def ticks(readings, targets, durations):
    """A periodic amount given as one tick: tick x whole intervals in the duration."""
    count = len(readings[0])
    tick_slots = [(j,) for j in range(count)] + list(itertools.combinations(range(count), 2))
    intervals = [("slot", b) for b in range(count)] + [("fixed", q) for q in (1, 2, 3)]
    for slots in tick_slots:
        for kind, b in intervals:
            for c in range(count):
                if c in slots or (kind == "slot" and (b == c or b in slots)):
                    continue
                for values, target, duration in zip(readings, targets, durations):
                    interval = values[b] if kind == "slot" else b
                    if interval <= 0 or not same(values[c], duration):
                        break
                    tick = sum(values[j] for j in slots) / len(slots)
                    if not same(tick * int(values[c] / interval + 0.00001), target):
                        break
                else:
                    tick_terms = "+".join(f"{j + 1}{weight(1 / len(slots))}" for j in slots)
                    return f"t{tick_terms}/{b + 1 if kind == 'slot' else 'f' + str(b)}/{c + 1}", c
    return None


def explain(results, readings, marks):
    """The shape that turns each reading into its English result, or (None, why)."""
    first = results[0]
    if any((r["kind"], r["mode"], r["aoe"], r["channeled"]) != (first["kind"], first["mode"], first["aoe"], first["channeled"])
           for r in results):
        return None, "the English reading changes with the numbers"
    direct = periodic = duration = ""
    if any(r["direct"] != 0 for r in results):
        direct = terms(readings, [r["direct"] for r in results])
        if direct is None:
            return None, "the direct amount is not in the text"
    duration_slot = None
    if any(r["dot"] != 0 for r in results):
        periodic = terms(readings, [r["dot"] for r in results])
        if periodic is None:
            found = ticks(readings, [r["dot"] for r in results], [r["duration"] for r in results])
            if found is None:
                return None, "the periodic amount is not in the text"
            periodic, duration_slot = found
    if not direct and not periodic:
        return None, "no output"
    if any(r["duration"] != 0 for r in results):
        if duration_slot is None:
            for j in range(len(readings[0])):
                if all(same(values[j], r["duration"]) for values, r in zip(readings, results)):
                    duration_slot = j
                    break
        if duration_slot is None or not all(same(values[duration_slot], r["duration"]) for values, r in zip(readings, results)):
            return None, "the duration is not in the text"
        duration = str(duration_slot + 1)
    flags = ("D" if first["kind"] == "DAMAGE" else "H") + MODES[first["mode"]] + first["aoe"] + first["channeled"]
    return f"{flags};{marks};{direct};{periodic};{duration}", None


def branches(tables, spell, locale):
    """Every way the conditionals in a description can fall."""
    _, renderer = gametext.render(tables, spell, locale, seed=DERIVE_SEEDS[0])
    _, english = gametext.render(tables, spell, "enUS", seed=DERIVE_SEEDS[0])
    counts = max(renderer.conditionals, english.conditionals, key=len)
    if not counts:
        return ["last"]
    return list(itertools.islice(itertools.product(*(range(n - 1, -1, -1) for n in counts)), 16))


def derive(tables, spell, locale, english, numbers):
    """The shapes of one spell in one language: ([codes], [notes], shared). shared
    says that one shape stands for two readings that differ only in their flags."""
    codes, silent, notes = [], [], []
    for branch in branches(tables, spell, locale):
        results, readings, all_marks = [], [], set()
        for seed in DERIVE_SEEDS:
            results.append(english(gametext.render(tables, spell, "enUS", seed=seed, branch=branch)[0]))
            values, marks = numbers(gametext.render(tables, spell, locale, seed=seed, branch=branch)[0])
            readings.append(values)
            all_marks.add(marks)
        if len(all_marks) != 1:
            notes.append("the numbers in the text change places")
            continue
        marks = all_marks.pop()
        if all(r is None for r in results):
            silent.append(marks)
            continue
        if any(r is None for r in results):
            notes.append("English reads it only for some numbers")
            continue
        code, why = explain(results, readings, marks)
        if code is None:
            notes.append(why)
        elif code not in codes:
            codes.append(code)
    # The addon tells readings apart by their marks alone. Two readings with the
    # same marks are fine when they use the same numbers for the same things (the
    # first, the one without the talent, then stands for both), and not otherwise.
    by_marks, shared = {}, False
    for code in list(codes):
        flags, marks, *slots = code.split(";")
        known = by_marks.setdefault(marks, (flags[:2], slots))
        if known != (flags[:2], slots):
            return [], notes + ["two readings look alike"], False
        if code != next(c for c in codes if c.split(";")[1] == marks):
            codes.remove(code)
            shared = True
    if any(marks in by_marks for marks in silent):
        return [], notes + ["a reading English leaves alone looks like one it reads"], False
    return codes, notes, shared


def pack(shapes):
    """{spell: [codes]} -> the text the addon unpacks: one line per set of shapes."""
    groups = collections.defaultdict(list)
    for spell, codes in sorted(shapes.items()):
        if codes:
            groups["|".join(codes)].append(spell)
    return "\n".join(f"{codes}={','.join(map(str, spells))}" for codes, spells in sorted(groups.items(), key=lambda kv: kv[1][0]))


def write(path, build, packed):
    """One Lua file. Languages whose tables are identical share one string."""
    lines = [
        "local _, ns = ...",
        "",
        "-- Which number in a spell's description is which, for every language of the Forever",
        "-- client besides English. ForeverRank.lua explains the format (DecodeShape).",
        f"-- Generated by tools/make_shapes.py from build {build}. Do not edit by hand.",
        "",
        "ns.shapes = {}",
    ]
    sharing = {}
    for locale, text in packed.items():
        sharing.setdefault(text, []).append(locale)
    for text, locales in sharing.items():
        assert "]==]" not in text
        lines += ["", " = ".join(f"ns.shapes.{locale}" for locale in locales) + " = [==[", text + "]==]"]
    path.write_text("\n".join(lines) + "\n", encoding="utf-8", newline="\n")


VARIANTS = [
    ("fresh numbers", {}),
    ("large numbers", {"big": True}),
    ("large numbers without separators", {"big": True, "separators": False}),
    ("the other gender", {"female": True}),
    ("grammar marks already resolved", {"raw": False}),
    ("seconds turned into minutes", {"long": True}),
]


def verify(tables, addon, english, locale, packed, spells, shapes, shared):
    """Reads every spell in the language through the addon with the shapes loaded
    and compares with the addon's reading of the English text. Returns failures.
    For the spells in shared, the area and channel flags may differ by design."""
    localized = addon.localized(tables, locale, packed)
    failures = []
    checked = 0
    for spell in spells:
        if not shapes.get(spell):
            continue
        for branch in branches(tables, spell, locale):
            for name, options in VARIANTS:
                for seed in VERIFY_SEEDS:
                    want = english(gametext.render(tables, spell, "enUS", seed=seed, branch=branch, **options)[0])
                    text = gametext.render(tables, spell, locale, seed=seed, branch=branch, **options)[0]
                    got = localized(text, spell)
                    checked += 1
                    keys = [k for k in (want or {}) if not (spell in shared and k in ("aoe", "channeled"))]
                    if (want is None) != (got is None) or any(
                            not same(want[k], got[k]) if isinstance(want[k], float) else want[k] != got[k] for k in keys):
                        failures.append((spell, name, seed, branch, want, got, text))
    return checked, failures


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--build", required=True, help="the Forever build, e.g. 1.60.1.71346")
    parser.add_argument("--tables", type=Path, help="folder for the build's tables (default: tools/.tables/<build>)")
    parser.add_argument("--out", type=Path, default=ROOT / "ForeverRank_Shapes.lua")
    parser.add_argument("--report", type=Path, help="write what was left out, and why, to this JSON file")
    args = parser.parse_args()

    tables = gametext.Tables(args.tables or ROOT / "tools" / ".tables" / args.build)
    tables.download(args.build)
    addon = Addon(ROOT)
    english = addon.english(tables)
    spells = tables.player_spells()
    read_in_english = [s for s in spells if any(
        english(gametext.render(tables, s, "enUS", seed=DERIVE_SEEDS[0], branch=b)[0]) for b in branches(tables, s, "enUS"))]
    print(f"{len(spells)} class spells cost mana and have a description; the English reader gets an amount from {len(read_in_english)}.")

    # Math in a template that the renderer cannot work out gets a made-up value, which
    # is only safe while every language writes that math the same way.
    unread = set()
    for locale in gametext.LOCALES:
        for spell in spells:
            unread.update(gametext.render(tables, spell, locale, seed=DERIVE_SEEDS[0])[1].guessed)
    if unread:
        print(f"Note: {len(unread)} pieces of template math could not be worked out, for example: {sorted(unread)[0]}")

    packed, report, failed = {}, {}, False
    for locale in gametext.LOCALES[1:]:
        numbers = addon.numbers(tables, locale)
        shapes, left_out, shared = {}, {}, set()
        for spell in spells:
            codes, notes, one_for_two = derive(tables, spell, locale, english, numbers)
            shapes[spell] = codes
            if notes and spell in read_in_english:
                left_out[spell] = notes
            if one_for_two:
                shared.add(spell)
        packed[locale] = pack(shapes)
        checked, failures = verify(tables, addon, english, locale, packed[locale], spells, shapes, shared)
        have = sum(1 for s in read_in_english if shapes.get(s))
        print(f"{locale}: {have} of {len(read_in_english)} spells have a shape; "
              f"{checked} readings checked against English, {len(failures)} differ.")
        report[locale] = {"left_out": left_out, "failures": [list(map(str, f)) for f in failures[:50]]}
        failed = failed or bool(failures)
    if args.report:
        args.report.write_text(json.dumps(report, indent=1, ensure_ascii=False), encoding="utf-8")
    if failed:
        sys.exit("Some shapes do not read like English. Nothing was written.")
    write(args.out, args.build, packed)
    print(f"Wrote {args.out} ({args.out.stat().st_size // 1024} KB).")


if __name__ == "__main__":
    main()
