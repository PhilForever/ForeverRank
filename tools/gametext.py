"""The Forever client's spell descriptions, rendered outside the game.

The client stores each description as a template ("Heals a friendly target for
$s1.") and fills in the numbers when it draws a tooltip. This module reads the
build's own tables (CSV exports from wago.tools), and fills the templates in the
same way with made-up numbers. The numbers depend only on a seed and on what they
stand for, so one seed gives the same numbers in every language.

Ranges, durations and number formats come from the client's own GlobalStrings for
the language, as they do in the game.
"""
import csv, functools, re, urllib.request, zlib
from pathlib import Path

csv.field_size_limit(10**9)

LOCALES = ["enUS", "deDE", "esES", "esMX", "frFR", "ptBR", "ruRU", "koKR", "zhCN", "zhTW"]
LOCALE_TABLES = ["Spell", "SpellName", "GlobalStrings"]
SHARED_TABLES = ["SpellEffect", "SpellMisc", "SpellDuration", "SkillLineAbility", "SkillLine", "SpellPower"]
SOURCE = "https://wago.tools/db2/{table}/csv?build={build}&locale={locale}"


class Tables:
    """The client tables of one build, read from a folder of CSV exports."""

    def __init__(self, folder):
        self.folder = Path(folder)

    def path(self, table, locale=None):
        return self.folder / (f"{table}.{locale}.csv" if locale else f"{table}.csv")

    def download(self, build, log=print):
        """Fetch whatever is missing from wago.tools."""
        self.folder.mkdir(parents=True, exist_ok=True)
        wanted = [(t, None) for t in SHARED_TABLES] + [(t, l) for l in LOCALES for t in LOCALE_TABLES]
        for table, locale in wanted:
            target = self.path(table, locale)
            if target.exists() and target.stat().st_size > 0:
                continue
            url = SOURCE.format(table=table, build=build, locale=locale or "enUS")
            log(f"  fetching {target.name}")
            request = urllib.request.Request(url, headers={"User-Agent": "ForeverRank tools"})
            with urllib.request.urlopen(request, timeout=120) as response:
                target.write_bytes(response.read())

    @functools.lru_cache(None)
    def rows(self, table, locale=None):
        with open(self.path(table, locale), encoding="utf-8", newline="") as handle:
            return list(csv.DictReader(handle))

    @functools.lru_cache(None)
    def spell_text(self, locale):
        return {int(r["ID"]): r for r in self.rows("Spell", locale)}

    @functools.lru_cache(None)
    def spell_names(self, locale):
        return {int(r["ID"]): r["Name_lang"] for r in self.rows("SpellName", locale)}

    @functools.lru_cache(None)
    def strings(self, locale):
        return {r["BaseTag"]: r["TagText_lang"] for r in self.rows("GlobalStrings", locale)}

    @functools.lru_cache(None)
    def effects(self):
        out = {}
        for r in self.rows("SpellEffect"):
            if r["DifficultyID"] == "0":
                out[(int(r["SpellID"]), int(r["EffectIndex"]) + 1)] = r
        return out

    @functools.lru_cache(None)
    def durations(self):
        """Spell ID -> duration in milliseconds (0 or less: no fixed duration)."""
        table = {int(r["ID"]): int(r["Duration"]) for r in self.rows("SpellDuration")}
        out = {}
        for r in self.rows("SpellMisc"):
            if r["DifficultyID"] == "0":
                out[int(r["SpellID"])] = table.get(int(r["DurationIndex"]), 0)
        return out

    @functools.lru_cache(None)
    def player_spells(self):
        """Spells a class can learn that cost mana and have a description: the
        spells ForeverRank can be asked about."""
        lines = {int(r["ID"]): r for r in self.rows("SkillLine")}
        taught = set()
        for r in self.rows("SkillLineAbility"):
            line = lines.get(int(r["SkillLine"]))
            if line and line.get("CategoryID") == "7":
                taught.add(int(r["Spell"]))
        costly = set()
        for r in self.rows("SpellPower"):
            if r.get("PowerType") == "0" and (int(r.get("ManaCost") or 0) > 0 or float(r.get("PowerCostPct") or 0) > 0):
                costly.add(int(r["SpellID"]))
        text = self.spell_text("enUS")
        return sorted(s for s in taught & costly if (text.get(s) or {}).get("Description_lang"))


def pick(seed, key, low, high):
    """A whole number from low to high that depends only on the seed and the key."""
    return low + zlib.crc32(repr((seed, key)).encode()) % (high - low + 1)


# What the single-letter tokens other than amounts and times stand for, and the
# numbers they are given: radius, chain targets, target cap, charges, stacks,
# proc chance, misc value, target level, range, amplitude, mana cost.
OTHER_TOKENS = {"a": (5, 45), "x": (2, 9), "i": (2, 9), "n": (2, 30), "u": (2, 9), "h": (5, 95), "q": (100, 899),
                "v": (10, 60), "r": (5, 45), "e": (2, 9), "c": (10, 500), "b": (2, 9), "f": (2, 9), "p": (2, 99)}
STATS = {"PL": (20, 60), "pl": (20, 60)}
FUNCTIONS = {
    "cond": lambda c, a, b: a if c else b, "gt": lambda a, b: a > b, "gte": lambda a, b: a >= b,
    "lt": lambda a, b: a < b, "lte": lambda a, b: a <= b, "eq": lambda a, b: a == b,
    "max": max, "min": min, "floor": lambda a: int(a // 1), "abs": abs,
    "clamp": lambda v, low, high: max(low, min(high, v)),
}


class Unreadable(Exception):
    pass


class Renderer:
    """Fills description templates in for one language and one seed.

    big          amounts of four digits and more, which get thousands separators
    separators   whether amounts carry the language's thousands separator
    branch       which branch conditionals take: "last" (the condition is false),
                 "first", or a tuple with one index per conditional in reading order
    long         durations under a minute become sixty times longer, so that the
                 client prints them in minutes
    female       which of two gendered forms to use
    raw          leave grammar marks such as "|4hour:hrs;" in the text, as the
                 client does until it draws the text; False resolves them
    """

    def __init__(self, tables, locale, seed=0, big=False, separators=True, branch="last", long=False, female=False,
                 raw=True):
        self.tables, self.locale, self.seed = tables, locale, seed
        self.g = tables.strings(locale)
        self.text = tables.spell_text(locale)
        self.names = tables.spell_names(locale)
        self.big, self.separators, self.branch, self.long, self.female = big, separators, branch, long, female
        self.raw = raw
        self.last = 2            # the last number rendered, for plural forms
        self.conditionals = []   # how many branches each conditional met had
        self.guessed = []        # math the evaluator could not read
        self.tokens = []         # every token that became a number, in reading order

    # -- numbers -------------------------------------------------------------------
    def pick(self, key, low, high):
        return pick(self.seed, key, low, high)

    def number(self, value, key=None):
        value = abs(value)
        self.last = value
        if abs(value - round(value)) < 1e-9:
            value = int(round(value))
            text = str(value)
            separator = self.g.get("LARGE_NUMBER_SEPERATOR") or ""
            if self.separators and separator and value >= 1000:
                text = f"{value:,}".replace(",", separator)
        else:
            text = f"{value:.1f}".replace(".", self.g.get("DECIMAL_SEPERATOR") or ".")
        if key:
            self.tokens.append((key, text))
        return text

    def scale(self, value):
        return value * 37 + 1000 if self.big else value

    # -- what the tokens stand for ---------------------------------------------------
    def spread(self, spell, index):
        effect = self.tables.effects().get((spell, index))
        return effect is not None and float(effect["Variance"] or 0) > 0

    def low(self, spell, index):
        return self.scale(self.pick(("s", spell, index), 100, 499))

    def high(self, spell, index):
        if not self.spread(spell, index):
            return self.low(spell, index)
        return self.low(spell, index) + self.scale(self.pick(("S", spell, index), 20, 199))

    def total(self, spell, index):
        return self.scale(self.pick(("o", spell, index), 100, 899))

    def period(self, spell, index):
        effect = self.tables.effects().get((spell, index or 1))
        real = int(effect["EffectAuraPeriod"] or 0) / 1000 if effect else 0
        if real and real != int(real):
            return self.pick(("t", spell, index), 0, 2) + 0.5
        return self.pick(("t", spell, index), 1, 5)

    def seconds(self, spell):
        """The spell's duration in seconds, or None when it has none. The real
        duration decides the unit and whether there is a fraction; the number
        itself is made up."""
        real = self.tables.durations().get(spell, 0) / 1000
        if real <= 0:
            return None
        if real < 60:
            value = self.pick(("d", spell), 10, 58)
            if real != int(real):
                value = self.pick(("d", spell), 1, 8) + 0.5
            if self.long:
                value *= 60
        elif real < 3600:
            value = self.pick(("d", spell), 2, 59) * 60
        elif real < 86400:
            value = self.pick(("d", spell), 2, 23) * 3600
        else:
            value = self.pick(("d", spell), 2, 9) * 86400
        return value

    def duration(self, spell):
        seconds = self.seconds(spell)
        if seconds is None:
            self.last = 0
            return self.g.get("SPELL_DURATION_UNTIL_CANCELLED", "until canceled")
        if seconds < 60: key, value = "SPELL_DURATION_SEC", seconds
        elif seconds < 3600: key, value = "SPELL_DURATION_MIN", seconds / 60
        elif seconds < 86400: key, value = "SPELL_DURATION_HOURS", seconds / 3600
        else: key, value = "SPELL_DURATION_DAYS", seconds / 86400
        text = self.number(round(value, 1), ("d", spell))
        return re.sub(r"%\.1[fF]|%d|%s", lambda m: text, self.g[key], count=1)

    def value(self, spell, letter, index):
        """The plain number a token stands for, as used inside ${...} math."""
        if letter in "sS":
            low, high = self.low(spell, index or 1), self.high(spell, index or 1)
            return (low + high) / 2
        if letter == "m": return self.low(spell, index or 1)
        if letter == "M": return self.high(spell, index or 1)
        if letter in "oO": return self.total(spell, index or 1)
        if letter in "tT": return self.period(spell, index)
        if letter in "dD":
            return self.seconds(spell) or 0
        low, high = OTHER_TOKENS.get(letter, (2, 99))
        return self.pick((letter, spell, index), low, high)

    def token(self, spell, letter, index, factor=1):
        """The text a token outside math becomes. $/2;s1 and $*3;s1 scale it."""
        if letter in "sS" and self.spread(spell, index or 1):
            low = self.number(round(self.low(spell, index or 1) * factor), ("s-low", spell, index or 1))
            high = self.number(round(self.high(spell, index or 1) * factor), ("s-high", spell, index or 1))
            return self.g["INT_SPELL_POINTS_SPREAD_TEMPLATE"].replace("%s", low, 1).replace("%s", high, 1)
        if letter in "dD" and factor == 1:
            return self.duration(spell)
        if letter == "z":            # the name of the place the hearthstone is set to
            return "Goldshire"
        value = self.value(spell, letter, index) * factor
        return self.number(round(value) if factor != 1 else value, (letter, spell, index))

    # -- wording that depends on a number or on the player ----------------------------
    def plural(self, forms, shown=None):
        """The form that goes with the last number rendered, or with the number shown."""
        n = abs(self.last)
        if shown is not None:
            digits = re.sub(r"[^\d]", "", shown.split(self.g.get("DECIMAL_SEPERATOR") or ".")[0]) or "0"
            n = int(digits) + (0.5 if (self.g.get("DECIMAL_SEPERATOR") or ".") in shown else 0)
        if self.locale == "ruRU" and len(forms) >= 3:
            if n != int(n): return forms[1]
            tens, hundreds = int(n) % 10, int(n) % 100
            if tens == 1 and hundreds != 11: return forms[0]
            if 2 <= tens <= 4 and not 12 <= hundreds <= 14: return forms[1]
            return forms[2]
        if self.locale == "frFR":
            return forms[0] if n < 2 else forms[-1]
        return forms[0] if n == 1 else forms[min(1, len(forms) - 1)]

    def escapes(self, text):
        """The grammar marks the client resolves when it draws a text:
        |4singular:plural; and, in Korean, French and Russian text,
        |1particle;particle; |2 (de) and |3-case(word)."""
        text = re.sub(r"(\d[\d.,]*)(\s*)\|4([^;]*);",
                      lambda m: m.group(1) + m.group(2) + self.plural(m.group(3).split(":"), m.group(1)), text)
        text = re.sub(r"\|4([^;]*);", lambda m: m.group(1).split(":")[0], text)
        text = re.sub(r"\|1([^;]*);([^;]*);", lambda m: m.group(1), text)
        text = re.sub(r"\|2 ?", "de ", text)
        return re.sub(r"\|3-\d+\(([^)]*)\)", lambda m: m.group(1), text)

    # -- ${...} math -----------------------------------------------------------------
    def evaluate(self, expression, spell):
        # Some templates carry a stray "$" in front of an operator, or one ")" too many.
        compact = re.sub(r"\$(?=[-+*/),])", "", expression.replace(" ", ""))
        tokens = re.findall(r"\d+\.?\d*|\$<\w+>|\$\d*[a-zA-Z]+\d*|[-+*/(),]", compact)
        if "".join(tokens) != compact:
            raise Unreadable(expression)
        while tokens.count(")") > tokens.count("(") and tokens[-1] == ")":
            tokens.pop()
        position = [0]

        def peek():
            return tokens[position[0]] if position[0] < len(tokens) else None

        def take():
            position[0] += 1
            return tokens[position[0] - 1]

        def primary():
            token = take() if peek() is not None else None
            if token is None:
                raise Unreadable(expression)
            if token == "(":
                value = total()
                if take() != ")": raise Unreadable(expression)
                return value
            if token == "-":
                return -primary()
            if re.fullmatch(r"\d+\.?\d*", token):
                return float(token)
            match = re.fullmatch(r"\$<(\w+)>", token)
            if match:
                return 1 + self.pick(("var", match.group(1)), 5, 95) / 100
            match = re.fullmatch(r"\$(\d*)([a-zA-Z]+)(\d*)", token)
            if not match:
                raise Unreadable(expression)
            ref, name, index = match.groups()
            if name in FUNCTIONS and peek() == "(":
                take()
                arguments = [total()]
                while peek() == ",":
                    take()
                    arguments.append(total())
                if take() != ")": raise Unreadable(expression)
                return FUNCTIONS[name](*arguments)
            if len(name) == 1:
                return self.value(int(ref) if ref else spell, name, int(index) if index else 0)
            if ref or index:
                raise Unreadable(expression)
            low, high = STATS.get(name, (100, 500))
            return self.pick(("stat", name), low, high)

        def product():
            value = primary()
            while peek() in ("*", "/"):
                if take() == "*":
                    value *= primary()
                else:
                    divisor = primary()
                    value = value / divisor if divisor else 0
            return value

        def total():
            value = product()
            while peek() in ("+", "-"):
                value = value + product() if take() == "+" else value - product()
            return value

        value = total()
        if peek() is not None:
            raise Unreadable(expression)
        return value

    # -- templates -------------------------------------------------------------------
    def render(self, spell, field="Description_lang", depth=0):
        row = self.text.get(spell)
        if not row or depth > 3:
            return ""
        text = self.expand(row.get(field) or "", spell, depth)
        return self.escapes(text) if depth == 0 and not self.raw else text

    @staticmethod
    def bracket(s, i):
        """s[i] == "[": the text up to the matching "]" and the index after it."""
        depth, j = 0, i
        while j < len(s):
            if s[j] == "[": depth += 1
            elif s[j] == "]":
                depth -= 1
                if depth == 0: return s[i + 1:j], j + 1
            j += 1
        return s[i + 1:], len(s)

    def choose(self, count):
        self.conditionals.append(count)
        if self.branch == "last": return count - 1
        if self.branch == "first": return 0
        index = len(self.conditionals) - 1
        return min(self.branch[index] if index < len(self.branch) else count - 1, count - 1)

    def expand(self, s, spell, depth):
        out, i = [], 0
        while i < len(s):
            c = s[i]
            if c != "$":
                out.append(c); i += 1
                continue
            rest = s[i + 1:]
            # $?condition[then]?condition[then][else]
            if rest.startswith("?"):
                j, branches = i + 2, []
                while True:
                    k = s.find("[", j)
                    if k < 0: break
                    content, j = self.bracket(s, k)
                    branches.append(content)
                    if j < len(s) and s[j] == "?":
                        j += 1
                        continue
                    if j < len(s) and s[j] == "[":
                        content, j = self.bracket(s, j)
                        branches.append(content)
                    break
                if branches:
                    out.append(self.expand(branches[self.choose(len(branches))], spell, depth))
                i = max(j, i + 2)
                continue
            # ${math}, with an optional .N for decimals
            if rest.startswith("{"):
                level, j = 0, i + 1
                while j < len(s):
                    if s[j] == "{": level += 1
                    elif s[j] == "}":
                        level -= 1
                        if level == 0: break
                    j += 1
                expression = s[i + 2:j]
                j += 1
                if re.match(r"\.\d", s[j:]): j += 2
                try:
                    value = self.evaluate(expression, spell)
                    value = int(value + 0.5) if value >= 0 else -int(-value + 0.5)
                except (Unreadable, ZeroDivisionError, TypeError, ValueError):
                    self.guessed.append(expression)
                    value = self.pick(("math", spell, re.sub(r"\s+", "", expression)), 100, 899)
                out.append(self.number(value, ("math", spell, expression)))
                i = j
                continue
            match = re.match(r"<(\w+)>", rest)
            if match:
                out.append(self.number(1 + self.pick(("var", match.group(1)), 5, 95) / 100, ("var", match.group(1))))
                i += 1 + match.end()
                continue
            match = re.match(r"@([a-z]+)(\d*)", rest)
            if match:
                kind, ref = match.group(1), int(match.group(2) or 0)
                if kind == "spelldesc": out.append(self.render(ref, depth=depth + 1))
                elif kind == "spellaura": out.append(self.render(ref, "AuraDescription_lang", depth + 1))
                elif kind == "spellname": out.append(self.names.get(ref, ""))
                i += 1 + match.end()
                continue
            # $lone:many;  $ghis:her;
            match = re.match(r"([lLgG])([^;:$\[\]]*(?::[^;:$\[\]]*)+);", rest)
            if match:
                forms = match.group(2).split(":")
                if match.group(1) in "lL": out.append(self.plural(forms))
                else: out.append(forms[min(1, len(forms) - 1)] if self.female else forms[0])
                i += 1 + match.end()
                continue
            match = re.match(r"([A-Za-z]{2,5})\b", rest)
            if match and (match.group(1).isupper() or match.group(1) in ("rap", "bh", "bc", "pl", "sp", "ap", "mws", "mwb")):
                low, high = STATS.get(match.group(1), (100, 500))
                out.append(self.number(self.pick(("stat", match.group(1)), low, high), ("stat", match.group(1))))
                i += 1 + match.end()
                continue
            match = re.match(r"(?:([*/])(\d+);)?(\d*)([a-zA-Z])(\d?)", rest)
            if match and match.group(4) not in "lLgG":
                factor = 1
                if match.group(1):
                    factor = int(match.group(2)) if match.group(1) == "*" else 1 / max(1, int(match.group(2)))
                ref = int(match.group(3)) if match.group(3) else spell
                out.append(self.token(ref, match.group(4), int(match.group(5)) if match.group(5) else 0, factor))
                i += 1 + match.end()
                continue
            if rest[:1] in "lLgG":      # a plural or gender mark without its forms
                i += 2
                continue
            out.append(c); i += 1
        return "".join(out)


def render(tables, spell, locale, **options):
    """The description of a spell as the client would draw it, and the renderer."""
    renderer = Renderer(tables, locale, **options)
    return renderer.render(spell), renderer
