local addonName, ns = ...

-- Only spellbook scans populate these learned-rank caches. Tooltip evaluation is pure.
local rankCache, spellIDMap = {}, {}
-- Every learned spell's measurement by spell ID, ranked or not.
local spellResults = {}
local cacheDirty, scanPending = true, false
local badgePending = false
local requestedSpellData, familyNames, channelSpells = {}, {}, {}
local snapshotCrit = 0
-- Set by each scan: the caches hold the measurements saved outside the instance the player is in.
local insideInstance = false
-- True between leaving one map and arriving on the next, when nothing is measured.
local zoning = false
-- Redraws the rank window after a scan. Set in the Rank window section.
local RefreshRankWindow

local PREFIX = "|cff00ccff[ForeverRank]|r "
-- Raised whenever spells are read differently than before, so that measurements a
-- previous version saved are taken again instead of being shown inside instances.
local SNAPSHOT_FORMAT = 2
local NOTE_OUTSIDE = "|cffaaaaaaUsing values measured outside this instance.|r"
local NOTE_INSIDE = "|cffaaaaaaMeasured inside this instance.|r"
local ICON = "Interface\\Icons\\INV_Misc_Book_09"
local OPTION_DEFAULTS = {showBadges = true, includeCrit = true, showMinimapButton = true, downrankLimit = 0}
-- The downranking limit: how many ranks below the highest rank a character knows
-- may be picked as a spell's best rank. 0 leaves every rank in the running.
local MAX_DOWNRANK_LIMIT = 5
local DEFAULT_MINIMAP_ANGLE = 200

-- Blizzard's own bars. Bar addons are found at runtime (see DiscoverActionButtons).
local BLIZZARD_BUTTON_PREFIXES = {
    "ActionButton", "MultiBarBottomLeftButton", "MultiBarBottomRightButton",
    "MultiBarRightButton", "MultiBarLeftButton",
    "MultiBar5Button", "MultiBar6Button", "MultiBar7Button",
}
-- Bartender4, PrimeBars and most other bar addons share LibActionButton-1.0; ElvUI ships its own copy.
local ACTION_BUTTON_LIBRARIES = {"LibActionButton-1.0", "LibActionButton-1.0-ElvUI"}

-- Resolve family names from client IDs so eligibility also covers other ranks.
-- Forever uses the SoD IDs for Wild Growth, Riptide and Penance.
local PERIODIC_CRIT_FAMILIES = {
    139, 774, 740, 408120, 408521, 2944, 1949, 689, 1120, 5143,
}
-- Blizzard (10) and Volley (1510) descriptions never mention channelling. Other
-- channels are recognised by the "Channeled" line on their own tooltip.
local CHANNEL_FAMILIES = {
    5143, 689, 1120, 15407, 740, 402174, 10797, 5740, 16914, 1949, 10, 1510,
}

-- Their descriptions mention damage or health, but they are not spells to compare
-- by output: Inner Fire, Psychic Scream and Resurrection.
local NO_OUTPUT_FAMILIES = {588, 8122, 2006}

local function IsReadable(value)
    return not (issecretvalue and issecretvalue(value))
end

-- A downranking limit as it may be saved: a whole number of ranks, 0 for no limit.
local function ReadDownrankLimit(value)
    if type(value) == "number" and value >= 0 and value <= MAX_DOWNRANK_LIMIT and value == math.floor(value) then
        return value
    end
end

local function InitDB()
    if type(ForeverRankDB) ~= "table" then ForeverRankDB = {} end
    for key, default in pairs(OPTION_DEFAULTS) do
        if type(ForeverRankDB[key]) ~= type(default) then ForeverRankDB[key] = default end
    end
    if not ReadDownrankLimit(ForeverRankDB.downrankLimit) then
        ForeverRankDB.downrankLimit = OPTION_DEFAULTS.downrankLimit
    end
    if type(ForeverRankDB.minimapAngle) ~= "number" then ForeverRankDB.minimapAngle = DEFAULT_MINIMAP_ANGLE end
    -- The rank window: where the player left it, and which spells are opened in it.
    if type(ForeverRankDB.window) ~= "table" then ForeverRankDB.window = {} end
    if type(ForeverRankDB.window.expanded) ~= "table" then ForeverRankDB.window.expanded = {} end
end

local function IsEnglishClient()
    local locale = GetLocale and GetLocale()
    return type(locale) ~= "string" or locale:sub(1, 2) == "en"
end

-- Other client languages --------------------------------------------------------
--
-- English descriptions are read by their wording (ParseSpellValues). In other
-- languages the words differ and so does the order of the numbers, so
-- ForeverRank_Shapes.lua lists, for every spell and language, which number in the
-- description is which. That file is generated from the game's own text (see
-- tools/README.md). The words of a description are never looked at here.

local NO_BREAK_SPACE, NARROW_NO_BREAK_SPACE, FULLWIDTH_PERCENT = "\194\160", "\226\128\175", "\239\188\133"
local SHAPE_KINDS = {D = "DAMAGE", H = "HEAL"}
local SHAPE_MODES = {D = "DIRECT", P = "PERIODIC", Y = "HYBRID", A = "ABSORB"}

-- How many bytes of spacing start here. The client's languages put a plain or a
-- no-break space between a number and its "%" or unit, or nothing at all.
local function SpaceWidth(text, position)
    if text:sub(position, position) == " " then return 1 end
    if text:sub(position, position + 1) == NO_BREAK_SPACE then return 2 end
    if text:sub(position, position + 2) == NARROW_NO_BREAK_SPACE then return 3 end
    return 0
end

-- Every number in a description in reading order, plus one mark per number: "%"
-- for a percentage and "n" for anything else. A "." or "," in front of exactly
-- three digits groups thousands; in front of one or two digits it is the decimal
-- mark. Also returns the cleaned text and where in it each number ends.
local function ReadNumbers(text)
    local clean = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[^:|]*:", ""):gsub("|r", "")
        :gsub("|T.-|t", ""):gsub("|A.-|a", ""):gsub("|H.-|h", ""):gsub("|h", "")
        -- Grammar marks stay in the text until the client draws it: "2 |4hour:hrs;",
        -- Korean "|1particle;particle;", French "|2", Russian "|3-6(word)".
        :gsub("|4([^:;]*)[^;]*;", "%1"):gsub("|1([^;]*);[^;]*;", "%1"):gsub("|3%-%d+%((.-)%)", "%1"):gsub("|2", "")
    local values, marks, ends = {}, {}, {}
    local position = 1
    while true do
        local start, finish = clean:find("%d+", position)
        if not start then break end
        local digits = clean:sub(start, finish)
        while #digits <= 3 or digits ~= clean:sub(start, finish) do
            local width
            local separator = clean:sub(finish + 1, finish + 1)
            if separator == "." or separator == "," then
                width = 1
            elseif clean:sub(finish + 1, finish + 2) == NO_BREAK_SPACE then
                width = 2
            elseif clean:sub(finish + 1, finish + 3) == NARROW_NO_BREAK_SPACE then
                width = 3
            end
            local group = width and clean:match("^%d%d%d", finish + width + 1)
            if not group or clean:find("^%d", finish + width + 4) then break end
            digits, finish = digits .. group, finish + width + 3
        end
        local fraction = clean:match("^[%.,](%d%d?)", finish + 1)
        if fraction and not clean:find("^%d", finish + 2 + #fraction) then
            digits, finish = digits .. "." .. fraction, finish + 1 + #fraction
        end
        local index = #values + 1
        values[index], ends[index] = tonumber(digits), finish
        local after = finish + 1 + SpaceWidth(clean, finish + 1)
        marks[index] = (clean:sub(after, after) == "%" or clean:sub(after, after + 2) == FULLWIDTH_PERCENT)
            and "%" or "n"
        position = finish + 1
    end
    return values, table.concat(marks), clean, ends
end

-- Whether the character starting at this byte is a letter of a script that puts
-- spaces between words: Latin, Greek or Cyrillic, as opposed to Korean or Chinese.
local function IsSpacedLetter(text, position)
    local byte = text:byte(position)
    if not byte then return false end
    if byte < 128 then return text:find("^%a", position) ~= nil end
    return byte >= 195 and byte <= 211
end

-- What the client prints after a duration of a minute or longer, taken from its
-- own duration formats ("%.1f min", "%.1f |4hour:hrs;"). A spell's shape is made
-- for a duration in seconds, so it must not be used on one of these.
local longUnits = {}
for _, name in ipairs({"SPELL_DURATION_MIN", "SPELL_DURATION_HOURS", "SPELL_DURATION_DAYS"}) do
    local format = _G[name]
    local tail = type(format) == "string" and format:match("%%[%d%.%$]*%a(.*)$")
    local forms = tail and tail:match("|4([^;]*);")
    for form in (forms or tail or ""):gmatch(forms and "[^:]+" or ".+") do
        local unit = forms and tail:gsub("|4[^;]*;", function() return form end, 1) or form
        local skip = 1
        while SpaceWidth(unit, skip) > 0 do skip = skip + SpaceWidth(unit, skip) end
        unit = unit:sub(skip):gsub("%s+$", "")
        if unit ~= "" then
            -- A unit that ends in a letter ("min") has to end where its word ends.
            local last = unit:byte(#unit)
            longUnits[#longUnits + 1] = {text = unit,
                isWord = IsSpacedLetter(unit, last < 128 and #unit or #unit - 1)}
        end
    end
end

local function IsLongDuration(text, position)
    while SpaceWidth(text, position) > 0 do position = position + SpaceWidth(text, position) end
    for _, unit in ipairs(longUnits) do
        if text:sub(position, position + #unit.text - 1) == unit.text
                and not (unit.isWord and IsSpacedLetter(text, position + #unit.text)) then
            return true
        end
    end
    return false
end

-- "1*0.5+2*0.5" -> {{1, 0.5}, {2, 0.5}}: numbered slots of a description and their weights.
local function DecodeTerms(code)
    local terms = {}
    for slot, weight in code:gmatch("(%d+)%*?([%d%.]*)") do
        terms[#terms + 1] = {tonumber(slot), tonumber(weight) or 1}
    end
    return terms
end

-- One entry of ForeverRank_Shapes.lua: what a spell is, the marks its description's
-- numbers must have, and which numbers make up its direct amount, its periodic
-- amount and its duration.
local function DecodeShape(code)
    local flags, marks, direct, periodic, duration = code:match("^(%a+);([n%%]*);([%d%*%.%+]*);([^;]*);(%d*)$")
    local kind, mode = flags and SHAPE_KINDS[flags:sub(1, 1)], flags and SHAPE_MODES[flags:sub(2, 2)]
    if not kind or not mode then return nil end
    local shape = {kind = kind, mode = mode, marks = marks,
        isAoE = flags:find("a", 3, true) ~= nil, isChanneled = flags:find("c", 3, true) ~= nil,
        direct = DecodeTerms(direct), duration = tonumber(duration)}
    -- A periodic amount is either a total, or one tick repeated every interval for a duration.
    -- "t1/2/3": number 1 every (number 2) seconds for (number 3) seconds. "t1/f1/3": every second.
    local tick, interval, tickDuration = periodic:match("^t([^/]+)/(f?[%d%.]+)/(%d+)$")
    if tick then
        shape.tick, shape.tickDuration = DecodeTerms(tick), tonumber(tickDuration)
        if interval:sub(1, 1) == "f" then
            shape.interval = tonumber(interval:sub(2))
        else
            shape.intervalSlot = tonumber(interval)
        end
    elseif periodic:find("^[%d%*%.%+]*$") then
        shape.total = DecodeTerms(periodic)
    else
        return nil
    end
    -- Every number a shape points at has to exist in a description with these marks.
    local function exists(slot)
        return not slot or (slot >= 1 and slot <= #marks)
    end
    for _, terms in ipairs({shape.direct, shape.total or {}, shape.tick or {}}) do
        for _, term in ipairs(terms) do
            if not exists(term[1]) then return nil end
        end
    end
    if not (exists(shape.duration) and exists(shape.tickDuration) and exists(shape.intervalSlot)) then return nil end
    return shape
end

-- [spellID] = the shapes of that spell in the client's language: one, or one per
-- way the description can read. Nil on English clients and in languages the
-- shapes file does not cover.
local localeShapes
do
    local packed = type(ns) == "table" and type(ns.shapes) == "table" and ns.shapes[GetLocale and GetLocale()]
    if type(packed) == "string" and not IsEnglishClient() then
        localeShapes = {}
        for codes, ids in packed:gmatch("([^\n=]+)=([%d,]+)") do
            local shapes = {}
            for code in codes:gmatch("[^|]+") do
                shapes[#shapes + 1] = DecodeShape(code)
            end
            if #shapes > 0 then
                for id in ids:gmatch("%d+") do localeShapes[tonumber(id)] = shapes end
            end
        end
    end
    -- The other languages' tables are not needed after loading.
    if type(ns) == "table" then ns.shapes = nil end
end

local function IsSupportedClient()
    return IsEnglishClient() or localeShapes ~= nil
end

local function GetLanguageNotice()
    return string.format("ForeverRank does not know your game language (%s) yet, "
        .. "so its tooltips, badges and rank window stay empty.", tostring(GetLocale()))
end

-- Reads a description through its spell's shape. The marks must fit exactly, so a
-- description the game has changed since the shapes were made is left alone.
local function ParseByShape(text, spellID)
    local shapes = IsReadable(spellID) and localeShapes[spellID]
    if not shapes or not IsReadable(text) or type(text) ~= "string" then return nil end
    local values, marks, clean, ends = ReadNumbers(text)
    local function sum(terms)
        local total = 0
        for _, term in ipairs(terms) do total = total + values[term[1]] * term[2] end
        return total
    end
    local function inSeconds(slot)
        return not slot or not IsLongDuration(clean, ends[slot] + 1)
    end
    for _, shape in ipairs(shapes) do
        if shape.marks == marks then
            if not (inSeconds(shape.duration) and inSeconds(shape.tickDuration) and inSeconds(shape.intervalSlot)) then
                return nil
            end
            local periodic
            if shape.tick then
                local interval = shape.intervalSlot and values[shape.intervalSlot] or shape.interval
                if not interval or interval <= 0 then return nil end
                periodic = sum(shape.tick) * math.floor(values[shape.tickDuration] / interval + 0.00001)
            else
                periodic = sum(shape.total)
            end
            return {kind = shape.kind, mode = shape.mode, directAvg = sum(shape.direct), dotAvg = periodic,
                duration = shape.duration and values[shape.duration] or 0, isChanneled = shape.isChanneled,
                isAoE = shape.isAoE, aoeTargets = 1}
        end
    end
end

local function GetCritChance()
    -- Forever 70374 has a unified, argument-free spell-crit API.
    local chance = GetSpellCritChance and GetSpellCritChance()
    if not IsReadable(chance) or type(chance) ~= "number" then return 0 end
    return math.max(0, math.min(1, chance / 100))
end

-- In dungeons the game's spell tooltips leave out the low-rank spell power penalty,
-- and inside instances the player's stats are hidden from addons, so nothing read
-- there is used to compare ranks.
local function IsInsideInstance()
    if type(IsInInstance) == "function" then
        local ok, inside = pcall(IsInInstance)
        if ok and IsReadable(inside) and inside then return true end
    end
    local isActive = C_RestrictedActions and C_RestrictedActions.IsAddOnRestrictionActive
    local map = Enum and Enum.AddOnRestrictionType and Enum.AddOnRestrictionType.Map
    if isActive and map ~= nil then
        local ok, active = pcall(isActive, map)
        if ok and IsReadable(active) and active then return true end
    end
    return false
end

local function GetManaCost(spellID)
    local costs = C_Spell and C_Spell.GetSpellPowerCost and C_Spell.GetSpellPowerCost(spellID)
        or (GetSpellPowerCost and GetSpellPowerCost(spellID))
    if not costs then return nil end
    for _, info in ipairs(costs) do
        if IsReadable(info.type) and info.type == 0 and IsReadable(info.requiredAuraID)
                and (not info.requiredAuraID or info.requiredAuraID == 0
                    or (IsReadable(info.hasRequiredAura) and info.hasRequiredAura == true)) then
            -- An upfront cost alone does not describe a spell with ongoing mana consumption.
            if not IsReadable(info.costPerSec) or (info.costPerSec and info.costPerSec > 0) then return nil end
            if IsReadable(info.cost) and type(info.cost) == "number" and info.cost > 0 then return info.cost end
        end
    end
end

local function GetSpellMeta(spellID)
    local name, castSec, rankText = nil, 1.5, ""
    if C_Spell and C_Spell.GetSpellInfo then
        local info = C_Spell.GetSpellInfo(spellID)
        if info then
            name = info.name
            if IsReadable(info.castTime) and type(info.castTime) == "number" and info.castTime > 0 then
                castSec = info.castTime / 1000
            end
        end
    elseif GetSpellInfo then
        local sName, sRank, _, castMS = GetSpellInfo(spellID)
        name, rankText = sName, sRank or ""
        if castMS and castMS > 0 then castSec = castMS / 1000 end
    end
    if not IsReadable(name) or type(name) ~= "string" then return nil end
    if rankText == "" then
        rankText = (C_Spell and C_Spell.GetSpellSubtext and C_Spell.GetSpellSubtext(spellID))
            or (GetSpellSubtext and GetSpellSubtext(spellID)) or ""
    end
    if not IsReadable(rankText) or type(rankText) ~= "string" then rankText = "" end
    return name, castSec, rankText, tonumber(rankText:match("(%d+)"))
end

local function MatchesFamily(spellID, spellName, families)
    for _, id in ipairs(families) do
        if id == spellID then return true end
        if not familyNames[id] then
            local name = GetSpellMeta(id)
            if name then familyNames[id] = name end
        end
        if familyNames[id] == spellName then return true end
    end
    return false
end

local NUMBER = "(%d+%.?%d*)"
-- A number in front of one of these says how many or how far, not how much.
local COUNTED = {"enem%a+", "targets?", "charges?", "yards?", "yds?"}
-- Numbers that stand in a description without being what a cast puts out.
local NOT_OUTPUT = {
    -- What a summoned totem or a revived player has: "a Stoneclaw Totem with 50 health".
    {"with %d+%.?%d* health", "with COUNT health"},
    -- A rate that runs for as long as a buff lasts: "by 3 health per 5 sec".
    {"%d+%.?%d* health per %d+%.?%d*", "COUNT health per COUNT"},
    -- Damage someone takes that is passed on: "transfering 45 damage taken per hit to the caster".
    {"%d+%.?%d* damage taken", "COUNT damage taken"},
}

-- "45 damage", "15 Fire damage", "23 additional Fire damage": a number with no more
-- than a school between it and the word. Anything further apart, or in the next
-- sentence, is a different statement: "reducing resistances by 30 and increases
-- Magic damage taken", "armor by 315.  Each melee or ranged damage hit".
local function PlainDamage(text)
    for amount in text:gsub("additional ", ""):gsub("extra ", ""):gmatch(NUMBER .. "%s+%a*%s?damage") do
        if not amount:find("%.$") then return amount end
    end
end

local function ParseAmount(text)
    -- Percent-of-weapon/power values are not flat output. Keep slow percentages
    -- from interfering with otherwise readable damage amounts.
    text = text:gsub("%d+%.?%d*%%", "PERCENT")
    for _, counted in ipairs(COUNTED) do
        text = text:gsub("%d+%.?%d* (" .. counted .. ")", "COUNT %1")
    end
    for _, entry in ipairs(NOT_OUTPUT) do
        text = text:gsub(entry[1], entry[2])
    end
    local first, last = text:match(NUMBER .. " to " .. NUMBER)
    if first then return (tonumber(first) + tonumber(last)) / 2 end
    -- Remove timing clauses before looking for a flat amount introduced by 'for'.
    local amountText = text:gsub("for %d+%.?%d* sec", ""):gsub("for %d+%.?%d* min", "")
        :gsub("for %d+%.?%d* ho?u?r", ""):gsub("for %d+%.?%d* day", "")
    local amount = amountText:match("for " .. NUMBER)
        or amountText:match("causing " .. NUMBER)
        or amountText:match("causes? " .. NUMBER)
        or amountText:match("dealing " .. NUMBER)
        or amountText:match("deals? " .. NUMBER)
        or amountText:match("restores? " .. NUMBER)
        or amountText:match("regenerates? " .. NUMBER)
        or amountText:match("^%s*" .. NUMBER)
        or PlainDamage(amountText)
        or amountText:match(NUMBER .. "%s+health")
    return amount and tonumber(amount) or nil
end

local function ParsePeriodic(text)
    local start, finish, duration = text:find("over " .. NUMBER .. " sec")
    if start then
        local total = ParseAmount(text:sub(1, start - 1))
        if total then return total, tonumber(duration), false end
    end
    local interval
    start, finish, interval, duration = text:find("every " .. NUMBER .. " sec[^%.]-for " .. NUMBER .. " sec")
    if not start then
        start, finish, duration = text:find("each second for " .. NUMBER .. " sec")
        interval = "1"
    end
    if not start then
        -- "Transfers 10 health every 1 second from the target to the caster. Lasts 5 sec.",
        -- "25 health every second while you focus.  Lasts 5 sec.": the duration has its own sentence.
        start, finish, interval = text:find("every " .. NUMBER .. " sec")
        if not start then
            start, finish = text:find("every second")
            interval = "1"
        end
        duration = start and text:match("lasts " .. NUMBER .. " sec", finish)
        if not duration then start = nil end
    end
    if start then
        local tick = ParseAmount(text:sub(1, start - 1))
        interval, duration = tonumber(interval), tonumber(duration)
        if tick and interval and interval > 0 and duration and duration > 0 then
            return tick * math.floor(duration / interval + 0.00001), duration, true
        end
    end
end

local function ParseSpellValues(text, spellID)
    if localeShapes then return ParseByShape(text, spellID) end
    if not IsReadable(text) or type(text) ~= "string" or text == "" then return nil end
    -- "|4hour:hrs;" is a plural the client only settles when it draws the text.
    local clean = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|4([^:;]*)[^;]*;", "%1")
    repeat
        local changed
        clean, changed = clean:gsub("(%d),(%d)", "%1%2")
        if changed == 0 then break end
    until false
    local lower = clean:lower()
    -- Having "health" is not healing, and being "damaged" is not dealing damage.
    local padded = lower .. " "
    local healAt = padded:find("heal[^t]") or lower:find("restor") or lower:find("regenerat") or lower:find("recover")
    -- A drain "transfers 10 health" from its target: that is the damage it deals.
    local damageAt = padded:find("damage[^d]") or lower:find("transfers %d+%.?%d* health")
    if not healAt and not damageAt then return nil end
    if lower:find("mana") and not lower:find("health") and not damageAt then return nil end
    if lower:find("restores? %d+%.?%d* mana") then return nil end
    -- Multi-mode Penance and self/enemy Hellfire need dedicated effect handling.
    if lower:find("instantly") and lower:find("every") then return nil end
    if lower:find("damage to himself", 1, true) or lower:find("damage to herself", 1, true)
            or lower:find("damage to the caster", 1, true) then return nil end
    -- A resurrection brings its target "to life with N health". That is not a heal to compare.
    if lower:find("to life", 1, true) then return nil end
    -- Feedback deals "1 Shadow damage for each point of Mana burned": how much depends on the attacker.
    if lower:find("for each point of mana", 1, true) then return nil end
    -- A totem that "repeatedly attacks" for an amount does not say how often.
    if lower:find("repeatedly attacks", 1, true) then return nil end

    local kind = (damageAt and (not healAt or damageAt < healAt)) and "DAMAGE" or "HEAL"
    local isAoE = lower:find("party members") or lower:find("nearby") or lower:find("all enemies")
        or lower:find("enemies within") or lower:find("targets within") or lower:find("cone in front")
        or lower:find("jumps to") or lower:find("up to %d+ targets")
        or lower:find("target area") or lower:find("area of effect")
    local function result(mode, direct, periodic, duration)
        return {kind=kind, mode=mode, directAvg=direct or 0, dotAvg=periodic or 0,
            duration=duration or 0, isChanneled=lower:find("channel") ~= nil,
            isAoE=isAoE ~= nil, aoeTargets=1, lowerText=lower}
    end

    local absorbText = lower:gsub("%d+%.?%d*%%", "PERCENT")
    local absorb = absorbText:match("absorbs? " .. NUMBER .. ".-damage")
        or absorbText:match("absorbing " .. NUMBER .. ".-damage")
        or absorbText:match("absorbs? up to " .. NUMBER .. ".-damage")
    if absorb then
        -- Mana Shield consumes mana per point absorbed in addition to its cast
        -- cost. That total is not available from a flat power-cost entry.
        if lower:find("mana") then return nil end
        local parsed = result("ABSORB", tonumber(absorb))
        parsed.kind = "HEAL"
        return parsed
    end

    -- Split the direct clause before interpreting the periodic amount, including
    -- Fireball's 'and an additional' and Riptide's ', an additional'.
    for _, separator in ipairs({"and another ", "and an additional ", "and additional ",
            ", an additional ", "and "}) do
        local start, finish = lower:find(separator, 1, true)
        if start then
            local direct = ParseAmount(lower:sub(1, start - 1))
            local periodic, duration = ParsePeriodic(lower:sub(finish + 1))
            if direct and periodic then return result("HYBRID", direct, periodic, duration) end
        end
    end

    local periodic, duration = ParsePeriodic(lower)
    if periodic then return result("PERIODIC", 0, periodic, duration) end
    -- A tick value with an unrecognized schedule must not become a full cast.
    if lower:find("every %d") or lower:find("every second") or lower:find("each second") or lower:find("over %d") then
        return nil
    end
    local direct = ParseAmount(lower)
    -- Mana Burn: "For each mana destroyed in this way, the target takes 0.5 Shadow damage."
    local perMana = lower:match("for each mana %a+ in this way, the target takes " .. NUMBER)
    if direct and perMana then direct = direct * tonumber(perMana) end
    if direct then return result("DIRECT", direct) end
end

local function StripColors(text)
    return (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

local function LinesShowChanneled(lines)
    -- SPELL_CAST_CHANNELED is the client's own (localized) cast-time label.
    local label = IsReadable(SPELL_CAST_CHANNELED) and type(SPELL_CAST_CHANNELED) == "string"
        and SPELL_CAST_CHANNELED ~= "" and SPELL_CAST_CHANNELED or "Channeled"
    for _, line in ipairs(lines) do
        if type(line) == "table" then
            for _, text in pairs({line.leftText, line.rightText}) do
                if IsReadable(text) and type(text) == "string"
                        and StripColors(text):match("^%s*(.-)%s*$") == label then
                    return true
                end
            end
        end
    end
    return false
end

-- Channels spend their whole duration casting. Instant periodic effects only cost a global cooldown.
local function IsChanneledSpell(spellID, spellName, lines)
    if MatchesFamily(spellID, spellName, CHANNEL_FAMILIES) then return true end
    if channelSpells[spellID] ~= nil then return channelSpells[spellID] end
    if type(lines) == "table" and LinesShowChanneled(lines) then
        channelSpells[spellID] = true
        return true
    end
    -- A spell's own tooltip always carries its cast-time line once its data has loaded.
    local data = C_TooltipInfo and C_TooltipInfo.GetSpellByID and C_TooltipInfo.GetSpellByID(spellID)
    if type(data) ~= "table" or type(data.lines) ~= "table" then return false end
    local channeled = LinesShowChanneled(data.lines)
    if channeled or #data.lines >= 3 then channelSpells[spellID] = channeled end
    return channeled
end

-- Fills in the numbers shown to the player from a measurement's own fields, so a
-- saved measurement can follow the crit option without reading the game again.
local function ApplyCrit(result, critChance)
    local critMult = 1
    if result.mode ~= "ABSORB" and ForeverRankDB and ForeverRankDB.includeCrit then
        critMult = 1 + (critChance or GetCritChance()) * 0.5
    end
    local total = result.directAvg + result.dotAvg
    local effective = result.directAvg * critMult + result.dotAvg * (result.critPeriodic and critMult or 1)
    result.baseTotal, result.effectiveSingle = total, effective
    result.basePerMana, result.effPerMana = total / result.manaCost, effective / result.manaCost
    result.perCastSec = effective / result.execTime
    result.perTickSec = result.duration > 0 and effective / result.duration or result.perCastSec
    return result
end

local function EvaluateSpell(spellID, descText, critChance, tooltipLines)
    if not IsReadable(spellID) then return nil end
    local manaCost = GetManaCost(spellID)
    if not manaCost then return nil end
    local spellName, castTime, rankText, rankNum = GetSpellMeta(spellID)
    if not spellName or MatchesFamily(spellID, spellName, NO_OUTPUT_FAMILIES) then return nil end
    local parsed = ParseSpellValues(descText, spellID)
    if not parsed then return nil end
    if parsed.duration > 0 and not parsed.isChanneled then
        parsed.isChanneled = IsChanneledSpell(spellID, spellName, tooltipLines)
    end

    -- Live Forever descriptions already include gear, talents and rank scaling.
    return ApplyCrit({spellName=spellName, rankText=rankText, rankNum=rankNum, kind=parsed.kind, mode=parsed.mode,
        manaCost=manaCost, directAvg=parsed.directAvg, dotAvg=parsed.dotAvg, duration=parsed.duration,
        execTime=parsed.isChanneled and math.max(1.5, parsed.duration) or math.max(1.5, castTime),
        critPeriodic=MatchesFamily(spellID, spellName, PERIODIC_CRIT_FAMILIES),
        isAoE=parsed.isAoE, aoeTargets=1, isChanneled=parsed.isChanneled}, critChance)
end

local STORED_NUMBERS = {"manaCost", "directAvg", "dotAvg", "duration", "execTime"}

-- Whether a measurement read back from saved variables is complete enough to use.
local function IsStoredResult(entry)
    if type(entry) ~= "table" or type(entry.spellName) ~= "string" or type(entry.rankText) ~= "string"
            or type(entry.mode) ~= "string" or (entry.kind ~= "HEAL" and entry.kind ~= "DAMAGE")
            or (entry.rankNum ~= nil and type(entry.rankNum) ~= "number") then
        return false
    end
    for _, field in ipairs(STORED_NUMBERS) do
        if type(entry[field]) ~= "number" or entry[field] < 0 then return false end
    end
    return entry.manaCost > 0 and entry.execTime > 0
end

local function GetDownrankLimit()
    return ForeverRankDB and ReadDownrankLimit(ForeverRankDB.downrankLimit) or 0
end

-- "No limit", "1 rank", "2 ranks": a limit as the options and the rank window name it.
local function NameDownrankLimit(limit)
    if limit <= 0 then return "No limit" end
    return string.format("%d %s", limit, limit == 1 and "rank" or "ranks")
end

local function DescribeDownrankLimit(limit)
    if limit <= 0 then return "Downranking limit: none. Any rank can be a spell's best rank." end
    return string.format("Downranking limit: %s. A spell's best rank is picked from your highest rank "
        .. "and the %s below it.", NameDownrankLimit(limit), limit == 1 and "one" or tostring(limit))
end

-- A spell's best rank is its most mana-efficient one, and with a downranking limit
-- the most mana-efficient one of the highest rank and that many ranks below it.
-- Ties go to the higher rank. Returns the best rank and its efficiency, the highest
-- rank and its number, the number of measured ranks, the lowest rank number that
-- was in the running, and whether a rank below it is more mana-efficient still.
local function GetSpellRankLeaders(spellName)
    local ranks = rankCache[spellName]
    if not ranks then return nil, 0, nil, 0, 0, 0, false end
    local maxRank, maxRankNum, count = nil, 0, 0
    for name, data in pairs(ranks) do
        count = count + 1
        if data.rankNum > maxRankNum then maxRank, maxRankNum = name, data.rankNum end
    end
    local limit = GetDownrankLimit()
    local lowest = limit > 0 and maxRankNum - limit or 0
    local bestRank, bestEff, bestRankNum, peakEff = nil, 0, 0, 0
    for name, data in pairs(ranks) do
        if data.eff > peakEff then peakEff = data.eff end
        if data.rankNum >= lowest
                and (data.eff > bestEff or (data.eff == bestEff and data.rankNum > bestRankNum)) then
            bestRank, bestEff, bestRankNum = name, data.eff, data.rankNum
        end
    end
    return bestRank, bestEff, maxRank, maxRankNum, count, lowest, peakEff > bestEff
end

-- Action buttons --------------------------------------------------------------

-- Every button that may show a badge, in discovery order, and how it was found.
local actionButtons, actionButtonSources = {}, {}
local hookedLibraries = {}
local discoveryPending = false

local function TrackActionButton(button, source)
    if type(button) ~= "table" or actionButtonSources[button] then return false end
    actionButtonSources[button] = source
    actionButtons[#actionButtons + 1] = button
    return true
end

local function TrackBlizzardButtons()
    for _, prefix in ipairs(BLIZZARD_BUTTON_PREFIXES) do
        for i = 1, 12 do
            local button = _G[prefix .. i]
            if button then TrackActionButton(button, "blizzard") end
        end
    end
end

-- Bar addons name their buttons like PrimeBarsBar1Button1, BT4Button1 or ElvUI_Bar1Button1.
-- Pet, stance and possess buttons are CheckButtons too, but expose neither field below.
local function IsActionButtonFrame(frame)
    if type(frame) ~= "table" then return false end
    if type(frame.IsForbidden) == "function" and frame:IsForbidden() then return false end
    if type(frame.GetName) ~= "function" or type(frame.IsObjectType) ~= "function" then return false end
    local name = frame:GetName()
    if type(name) ~= "string" or not name:find("Button%d+$") then return false end
    if not frame:IsObjectType("CheckButton") then return false end
    return type(frame.action) == "number" or type(frame.GetAction) == "function"
end

local function ScanFramesForActionButtons()
    if type(EnumerateFrames) ~= "function" then return end
    local frame = EnumerateFrames()
    while frame do
        local ok, isButton = pcall(IsActionButtonFrame, frame)
        if ok and isButton then TrackActionButton(frame, "frame") end
        frame = EnumerateFrames(frame)
    end
end

local function HasActionInSlot(slot)
    local hasAction
    if C_ActionBar and C_ActionBar.HasAction then
        hasAction = C_ActionBar.HasAction(slot)
    elseif HasAction then
        hasAction = HasAction(slot)
    end
    return IsReadable(hasAction) and hasAction and true or false
end

-- Returns the action a button currently shows, as GetActionInfo would: actionType, id, subType.
local function ResolveButtonAction(button)
    local slot = button.action
    if not (IsReadable(slot) and type(slot) == "number" and slot > 0) then
        slot = nil
        -- LibActionButton keeps button.action at 0 until the button's contents
        -- change, so ask the button itself ("action", slot) before giving up.
        if type(button.GetAction) == "function" then
            local ok, kind, value = pcall(button.GetAction, button)
            if not ok or not IsReadable(kind) or not IsReadable(value) or type(value) ~= "number" then return nil end
            if kind == "action" then
                if value > 0 then slot = value end
            elseif kind == "spell" or kind == "macro" then
                return kind, value
            end
        end
    end
    if not slot or not HasActionInSlot(slot) then return nil end
    local actionType, id, subType = GetActionInfo(slot)
    if IsReadable(actionType) and IsReadable(id) and IsReadable(subType) then return actionType, id, subType end
end

local function FirstPositiveNumber(...)
    for i = 1, select("#", ...) do
        local value = select(i, ...)
        if IsReadable(value) and type(value) == "number" and value > 0 then return value end
    end
end

-- The spell a macro, given by index or name, would cast right now.
local function GetMacroSpellID(macro)
    if not GetMacroSpell then return nil end
    return FirstPositiveNumber(select(2, pcall(GetMacroSpell, macro)))
end

-- The spell an action casts: its own, or the one its macro resolves to right now.
local function GetActionSpellID(actionType, id, subType)
    if type(id) ~= "number" then return nil end
    if actionType == "spell" then return id end
    if actionType ~= "macro" then return nil end
    -- This client names the macro's current spell itself and says so in subType.
    -- Clients without a subType name the macro instead.
    if subType == "spell" then return id end
    if subType == nil then return GetMacroSpellID(id) end
end

local function GetButtonSpellID(button)
    return GetActionSpellID(ResolveButtonAction(button))
end

local function GetBadgeText(button)
    local spellID = GetButtonSpellID(button)
    local meta = spellID and spellIDMap[spellID]
    if not meta or meta.rankNum <= 0 then return nil end
    local best, _, highest, _, count = GetSpellRankLeaders(meta.spellName)
    if count <= 1 then return nil end
    local color = meta.rankText == best and "00ff00" or (meta.rankText == highest and "ffd100" or "aaaaaa")
    return string.format("|cff%sR%d|r", color, meta.rankNum)
end

local function UpdateButtonBadge(button, showBadges)
    local badge = button.foreverRankBadge
    local text = showBadges and GetBadgeText(button)
    if text then
        if not badge then
            badge = button:CreateFontString(nil, "OVERLAY")
            badge:SetFont(STANDARD_TEXT_FONT, 11, "OUTLINE")
            badge:SetPoint("TOPLEFT", button, "TOPLEFT", 2, -2)
            badge:SetJustifyH("LEFT")
            button.foreverRankBadge = badge
        end
        badge:SetText(text)
        badge:Show()
    elseif badge then
        badge:Hide()
    end
end

local function UpdateActionBarBadges()
    if InCombatLockdown() then return end
    TrackBlizzardButtons()
    local showBadges = ForeverRankDB and ForeverRankDB.showBadges and not cacheDirty
    for _, button in ipairs(actionButtons) do
        -- A misbehaving third-party button must not stop the remaining badges.
        pcall(UpdateButtonBadge, button, showBadges)
    end
end

local function QueueBadgeUpdate()
    if InCombatLockdown() or badgePending then return end
    badgePending = true
    local function refresh()
        badgePending = false
        UpdateActionBarBadges()
    end
    -- Native secure page reassignment may finish after the event handler runs.
    if C_Timer and C_Timer.After then C_Timer.After(0, refresh) else refresh() end
end

local function OnLibraryButton(_, button)
    TrackActionButton(button, "library")
    QueueBadgeUpdate()
end

local function HookActionButtonLibraries()
    local libStub = LibStub
    if type(libStub) ~= "table" or type(libStub.GetLibrary) ~= "function" then return end
    for _, major in ipairs(ACTION_BUTTON_LIBRARIES) do
        local lib = libStub:GetLibrary(major, true)
        if type(lib) == "table" then
            if type(lib.GetAllButtons) == "function" then
                local ok, buttons = pcall(lib.GetAllButtons, lib)
                if ok and type(buttons) == "table" then
                    for button in pairs(buttons) do TrackActionButton(button, "library") end
                end
            end
            if not hookedLibraries[lib] and type(lib.RegisterCallback) == "function" then
                hookedLibraries[lib] = true
                -- Buttons created or repaged later report themselves here.
                for _, event in ipairs({"OnButtonCreated", "OnButtonUpdate", "OnButtonContentsChanged"}) do
                    pcall(lib.RegisterCallback, addonName, event, OnLibraryButton)
                end
            end
        end
    end
end

local function DiscoverActionButtons()
    if InCombatLockdown() then
        discoveryPending = true
        return
    end
    discoveryPending = false
    TrackBlizzardButtons()
    HookActionButtonLibraries()
    ScanFramesForActionButtons()
end

local function QueueButtonDiscovery(delay)
    local function discover()
        DiscoverActionButtons()
        QueueBadgeUpdate()
    end
    if C_Timer and C_Timer.After then C_Timer.After(delay or 0, discover) else discover() end
end

-- Spellbook scans -------------------------------------------------------------

-- English text says by its wording which tooltip line is the description. In other
-- languages only the numbers are looked at, and a line such as "50 Mana" has
-- numbers too, so there the client has to mark the line as the description.
local function IsDescriptionLine(line)
    if not localeShapes then return true end
    local marked = Enum and Enum.TooltipDataLineType and Enum.TooltipDataLineType.SpellDescription
    if marked then return IsReadable(line.type) and line.type == marked end
    return IsReadable(line.wrapText) and line.wrapText == true
end

local function GetDescriptionFromLines(lines, spellID)
    for _, line in ipairs(lines or {}) do
        if type(line) == "table" and IsDescriptionLine(line) and ParseSpellValues(line.leftText, spellID) then
            return line.leftText
        end
    end
end

local function GetHeadlessSpellDescription(spellID)
    if C_Spell and C_Spell.GetSpellDescription then
        local description = C_Spell.GetSpellDescription(spellID)
        if IsReadable(description) and type(description) == "string" and description ~= "" then return description end
    end
    if C_TooltipInfo and C_TooltipInfo.GetSpellByID then
        local data = C_TooltipInfo.GetSpellByID(spellID)
        if data then return GetDescriptionFromLines(data.lines, spellID) end
    end
end

local function MeasureLearnedSpell(spellID)
    local name = GetSpellMeta(spellID)
    local description = GetHeadlessSpellDescription(spellID)
    local result = description and EvaluateSpell(spellID, description, snapshotCrit)
    if not result and (not description or description == "" or not name)
            and C_Spell and C_Spell.RequestLoadSpellData and not requestedSpellData[spellID] then
        requestedSpellData[spellID] = "pending"
        C_Spell.RequestLoadSpellData(spellID)
    end
    return result
end

local function StoreLearnedResult(spellID, result)
    spellResults[spellID] = result
    if result.rankText ~= "" and result.rankNum then
        rankCache[result.spellName] = rankCache[result.spellName] or {}
        rankCache[result.spellName][result.rankText] = {
            eff=result.effPerMana, avg=result.effectiveSingle, cost=result.manaCost,
            id=spellID, rankNum=result.rankNum, kind=result.kind,
        }
        spellIDMap[spellID] = {spellName=result.spellName, rankText=result.rankText, rankNum=result.rankNum}
    end
end

local function ForEachLearnedSpell(visit)
    local function visitReadable(spellID)
        if IsReadable(spellID) and type(spellID) == "number" then visit(spellID) end
    end
    if C_SpellBook and C_SpellBook.GetNumSpellBookSkillLines and Enum and Enum.SpellBookSpellBank then
        for i = 1, C_SpellBook.GetNumSpellBookSkillLines() do
            local skill = C_SpellBook.GetSpellBookSkillLineInfo(i)
            if skill and skill.itemIndexOffset and skill.numSpellBookItems then
                for slot = skill.itemIndexOffset + 1, skill.itemIndexOffset + skill.numSpellBookItems do
                    local item = C_SpellBook.GetSpellBookItemInfo(slot, Enum.SpellBookSpellBank.Player)
                    if item and item.itemType == Enum.SpellBookItemType.Spell
                            and not item.isPassive and not item.isOffSpec then
                        visitReadable(item.spellID)
                    end
                end
            end
        end
    elseif GetNumSpellTabs and GetSpellTabInfo and GetSpellBookItemInfo then
        for tab = 1, GetNumSpellTabs() do
            local _, _, offset, slots = GetSpellTabInfo(tab)
            for slot = offset + 1, offset + slots do
                local kind, id = GetSpellBookItemInfo(slot, "spell")
                if kind == "SPELL" then visitReadable(id) end
            end
        end
    end
end

-- The measurements last taken outside an instance, kept with the character's settings.
local function GetSavedSnapshot()
    local snapshot = ForeverRankDB and ForeverRankDB.snapshot
    if type(snapshot) == "table" and snapshot.format == SNAPSHOT_FORMAT and type(snapshot.spells) == "table"
            and snapshot.locale == (GetLocale and GetLocale()) then
        return snapshot
    end
end

local function ScanSpellbook()
    if InCombatLockdown() or zoning then
        cacheDirty = true
        return
    end
    InitDB()
    table.wipe(rankCache)
    table.wipe(spellIDMap)
    table.wipe(spellResults)
    cacheDirty = false
    local saved = GetSavedSnapshot()
    insideInstance = IsInsideInstance()
    if insideInstance then
        -- Nothing read in here can be trusted for comparing ranks, so every learned
        -- spell keeps its measurement from outside. One never measured outside is
        -- read in here and marked.
        snapshotCrit = saved and type(saved.crit) == "number" and saved.crit or GetCritChance()
        ForEachLearnedSpell(function(spellID)
            local result = saved and saved.spells[spellID]
            if IsStoredResult(result) then
                ApplyCrit(result, snapshotCrit)
            else
                result = MeasureLearnedSpell(spellID)
                if result then result.measuredInside = true end
            end
            if result then StoreLearnedResult(spellID, result) end
        end)
    else
        snapshotCrit = GetCritChance()
        local spells = {}
        ForEachLearnedSpell(function(spellID)
            local result = MeasureLearnedSpell(spellID)
            if result then
                StoreLearnedResult(spellID, result)
                spells[spellID] = result
            elseif saved and IsStoredResult(saved.spells[spellID]) then
                -- Unreadable right now, for example while a buff makes it free: keep
                -- its last measurement for the next instance.
                spells[spellID] = saved.spells[spellID]
            end
        end)
        ForeverRankDB.snapshot = {format = SNAPSHOT_FORMAT, locale = GetLocale and GetLocale(),
            crit = snapshotCrit, spells = spells}
    end
    UpdateActionBarBadges()
    if RefreshRankWindow then RefreshRankWindow() end
end

local function QueueSpellbookScan()
    local wasDirty = cacheDirty
    cacheDirty = true
    if InCombatLockdown() then return end
    if not wasDirty then UpdateActionBarBadges() end
    if scanPending then return end
    scanPending = true
    local function refresh()
        scanPending = false
        if cacheDirty then ScanSpellbook() end
    end
    if C_Timer and C_Timer.After then C_Timer.After(0.5, refresh) else refresh() end
end

-- Tooltips --------------------------------------------------------------------

-- Returns what to show for a spell and, inside an instance, a note on where it was measured.
-- descriptionLines may come from a macro tooltip. castLines must be the spell's
-- own tooltip lines (or nil), because they decide whether the spell is channelled.
local function GetTooltipResult(spellID, descriptionLines, castLines)
    local description = GetHeadlessSpellDescription(spellID) or GetDescriptionFromLines(descriptionLines, spellID)
    local live = EvaluateSpell(spellID, description, snapshotCrit, castLines)
    if not insideInstance then return live end
    local stored = spellResults[spellID]
    if not stored or stored.measuredInside then return live, live and NOTE_INSIDE end
    -- Only mention the outside measurement where the tooltip in here disagrees with it.
    local differs = not live or live.manaCost ~= stored.manaCost
        or math.abs(live.baseTotal - stored.baseTotal) > math.max(1, stored.baseTotal * 0.005)
    return stored, differs and NOTE_OUTSIDE or nil
end

local function AnnotateSpellTooltip(tooltip, spellID, descriptionLines, castLines)
    if cacheDirty then ScanSpellbook() end
    local result, note = GetTooltipResult(spellID, descriptionLines, castLines)
    if not result then return end
    local metric = result.kind == "HEAL" and "HPM" or "DPM"
    local throughput = result.kind == "HEAL" and "HPCT" or "DPCT"
    local tag = result.mode == "HYBRID" and " |cff88ccff[Direct+Periodic]|r"
        or (result.mode == "ABSORB" and " |cff88ccff[Shield]|r" or "")
    tooltip:AddLine(" ")
    tooltip:AddDoubleLine(string.format("|cff00ccffForeverRank|r (%s)%s:", metric, tag),
        string.format("|cffffffff%.2f|r |cffaaaaaa(Tooltip: %.2f)|r", result.effPerMana, result.basePerMana))
    if result.mode == "PERIODIC" or result.mode == "HYBRID" then
        tooltip:AddDoubleLine("Est. Output & " .. throughput .. ":",
            string.format("|cff00ff00%.0f|r |cffaaaaaa(%.1f/cast sec; %.1f/duration sec)|r",
                result.effectiveSingle, result.perCastSec, result.perTickSec))
    else
        tooltip:AddDoubleLine("Est. Output & " .. throughput .. ":",
            string.format("|cff00ff00%.0f|r |cffaaaaaa(%.1f/cast sec)|r", result.effectiveSingle, result.perCastSec))
    end
    if result.isAoE then tooltip:AddLine("|cffaaaaaaOutput shown per target.|r") end
    local known = spellIDMap[spellID]
    -- limited: the downranking limit keeps a more mana-efficient rank out of the running.
    local best, bestEff, _, _, count, _, limited = GetSpellRankLeaders(result.spellName)
    if known and best and count > 1 then
        if best == result.rankText then
            tooltip:AddDoubleLine("Downrank Status:", limited and "|cff00ff00Best Within Your Limit|r"
                or "|cff00ff00Peak Mana Efficiency|r")
        else
            tooltip:AddDoubleLine(limited and "Best Rank Within Limit:" or "Best Rank Known:",
                string.format("|cffffd100%s|r (%.2f %s)", best, bestEff, metric))
        end
    end
    if note then tooltip:AddLine(note) end
    tooltip:Show()
end

local function OnSpellTooltip(tooltip, data)
    if InCombatLockdown() or not data or not IsReadable(data.id) or not data.id then return end
    AnnotateSpellTooltip(tooltip, data.id, data.lines, data.lines)
end

local function ReadableText(text)
    return IsReadable(text) and type(text) == "string" and StripColors(text) or ""
end

-- The first line with text names what a tooltip shows. A spell's rank sits to its right.
local function GetTooltipTitle(lines)
    local spellName = Enum and Enum.TooltipDataLineType and Enum.TooltipDataLineType.SpellName
    for _, line in ipairs(lines) do
        local title = type(line) == "table" and ReadableText(line.leftText) or ""
        if title ~= "" then
            local rank = ReadableText(line.rightText)
            local isSpell = rank ~= "" or (spellName ~= nil and IsReadable(line.type) and line.type == spellName)
            return title, rank, isSpell
        end
    end
end

-- The learned spell a tooltip names. Without a rank, a macro casts the highest one.
local function FindLearnedSpell(spellName, rankText)
    local ranks = rankCache[spellName]
    if not ranks then return nil end
    local found = ranks[rankText]
    if not found and rankText == "" then
        for _, entry in pairs(ranks) do
            if not found or entry.rankNum > found.rankNum then found = entry end
        end
    end
    return found and found.id
end

-- The spell the tooltip's owner casts, when the owner is an action button.
local function GetOwnerSpellID(tooltip)
    local owner = tooltip:GetOwner()
    if type(owner) ~= "table" or (type(owner.IsForbidden) == "function" and owner:IsForbidden()) then return nil end
    return GetButtonSpellID(owner)
end

local function GetMacroTooltipSpellID(tooltip, data)
    local lines = type(data.lines) == "table" and data.lines or {}
    -- A #showtooltip macro nests the tooltip of what it shows and names it.
    local spellType = Enum and Enum.TooltipDataType and Enum.TooltipDataType.Spell
    for _, line in ipairs(lines) do
        local kind, id = type(line) == "table" and line.tooltipType, type(line) == "table" and line.tooltipID
        if not IsReadable(kind) or not IsReadable(id) then break end
        if kind then
            -- Anything but a spell, such as an item, is not for this addon.
            if kind ~= spellType then return nil end
            if type(id) == "number" and id > 0 then return id end
            break
        end
    end
    -- Otherwise the hovered action button knows which spell its macro casts now.
    local ok, spellID = pcall(GetOwnerSpellID, tooltip)
    if ok and spellID then return spellID end
    -- Last, the tooltip's own text: the spell it names, or the macro's name.
    local title, rank, isSpell = GetTooltipTitle(lines)
    if not title then return nil end
    if isSpell then return FindLearnedSpell(title, rank) end
    return GetMacroSpellID(title)
end

local function OnMacroTooltip(tooltip, data)
    if InCombatLockdown() or not data then return end
    local spellID = GetMacroTooltipSpellID(tooltip, data)
    if spellID then AnnotateSpellTooltip(tooltip, spellID, data.lines, nil) end
end

if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Spell, OnSpellTooltip)
    if Enum.TooltipDataType.Macro then
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Macro, OnMacroTooltip)
    end
end

-- Summary and help ------------------------------------------------------------

local function PrintSummary()
    InitDB()
    if InCombatLockdown() then
        QueueSpellbookScan()
        print(PREFIX .. "Rank comparisons refresh after combat. Run /frank out of combat for the current summary.")
        return
    end
    ScanSpellbook()
    print(PREFIX .. "Peak Mana Efficiency Summary (/frank help for commands):")
    if GetDownrankLimit() > 0 then print("  " .. DescribeDownrankLimit(GetDownrankLimit())) end
    if insideInstance and next(spellResults) then
        print("  You are inside an instance, so these are your values from outside it.")
    end
    local names = {}
    for name in pairs(rankCache) do names[#names + 1] = name end
    table.sort(names)
    local count = 0
    for _, name in ipairs(names) do
        local best, eff, highest, _, ranks = GetSpellRankLeaders(name)
        if best and ranks > 1 then
            count = count + 1
            local data = rankCache[name][best]
            print(string.format("  |cffffffff%s|r: |cff00ff00%s|r (%.2f %s, %.0f avg, %d mana) | Highest: |cffffd100%s|r",
                name, best, eff, data.kind == "HEAL" and "HPM" or "DPM", data.avg, data.cost, highest or best))
        end
    end
    if count == 0 then
        print("  No supported multi-rank healing or damage spells detected yet.")
        if not IsSupportedClient() then print("  " .. GetLanguageNotice()) end
    end
end

local function PrintHelp()
    print(PREFIX .. "Commands:")
    print("  /frank - Best rank of each supported spell")
    print("  /frank window - Open or close the rank window")
    print("  /frank options - Open the options")
    print("  /frank badges - Toggle action bar rank badges")
    print("  /frank crit - Toggle estimated critical strikes")
    print(string.format("  /frank limit <0-%d> - How many ranks below your highest may be the best rank (0: no limit)",
        MAX_DOWNRANK_LIMIT))
    print("  /frank minimap - Toggle the minimap button")
    print("  /frank buttons - Rescan action bars and report which buttons can show badges")
    print("  /frank debug - Describe the tooltip under your mouse, for bug reports")
end

local function PrintButtonReport()
    if InCombatLockdown() then
        print(PREFIX .. "Run /frank buttons out of combat.")
        return
    end
    DiscoverActionButtons()
    local counts, withSpell = {blizzard = 0, library = 0, frame = 0}, 0
    for _, button in ipairs(actionButtons) do
        local source = actionButtonSources[button]
        counts[source] = (counts[source] or 0) + 1
        local ok, spellID = pcall(GetButtonSpellID, button)
        if ok and spellID then withSpell = withSpell + 1 end
    end
    print(string.format("%sTracking %d action buttons: %d on Blizzard's main bars, %d from LibActionButton, "
        .. "%d from other bars. %d hold a spell or a macro that casts one.",
        PREFIX, #actionButtons, counts.blizzard, counts.library, counts.frame, withSpell))
    QueueBadgeUpdate()
end

local function Shown(value)
    if not IsReadable(value) then return "<hidden>" end
    return tostring(value):sub(1, 40)
end

-- Prints what ForeverRank can read about the tooltip under the mouse, for bug reports.
local function DescribeTooltip()
    if cacheDirty then ScanSpellbook() end
    local version = C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(addonName, "Version")
    local game, build = "?", "?"
    if GetBuildInfo then game, build = GetBuildInfo() end
    local measured, outside = 0, 0
    for _, result in pairs(spellResults) do
        measured = measured + 1
        if insideInstance and not result.measuredInside then outside = outside + 1 end
    end
    local limit = GetDownrankLimit()
    print(string.format("%sv%s, game %s (%s), %s. In combat: %s. Inside an instance: %s. "
        .. "Spells measured: %d, %d of them outside this instance. Downranking limit: %s.", PREFIX,
        Shown(version or "?"), Shown(game), Shown(build), Shown(GetLocale and GetLocale()),
        tostring(InCombatLockdown() and true or false), tostring(insideInstance), measured, outside,
        limit > 0 and NameDownrankLimit(limit) or "none"))

    local tooltip = GameTooltip
    local data = tooltip and tooltip:IsShown() and tooltip.GetPrimaryTooltipData and tooltip:GetPrimaryTooltipData()
    if type(data) ~= "table" then
        print("  No game tooltip is showing. Hover a spell or an action button, then type /frank debug again.")
        return
    end
    print(string.format("  Tooltip: type %s, id %s.", Shown(data.type), Shown(data.id)))
    local lines = type(data.lines) == "table" and data.lines or {}
    for index = 1, math.min(3, #lines) do
        local line = type(lines[index]) == "table" and lines[index] or {}
        print(string.format("  Line %d: type %s, nested %s / %s, text \"%s\" | \"%s\".", index, Shown(line.type),
            Shown(line.tooltipType), Shown(line.tooltipID), Shown(line.leftText), Shown(line.rightText)))
    end
    local owner = tooltip:GetOwner()
    if type(owner) == "table" then
        local actionType, id, subType = ResolveButtonAction(owner)
        print(string.format("  Owner: %s. Action: %s / %s / %s.", Shown(owner.GetName and owner:GetName()),
            Shown(actionType), Shown(id), Shown(subType)))
    end

    local types, kind = Enum and Enum.TooltipDataType or {}, IsReadable(data.type) and data.type
    local spellID
    if kind and kind == types.Spell then
        spellID = IsReadable(data.id) and data.id
    elseif kind and kind == types.Macro then
        spellID = GetMacroTooltipSpellID(tooltip, data)
    end
    if type(spellID) ~= "number" then
        print("  ForeverRank found no spell for this tooltip.")
        return
    end
    local name, _, rank = GetSpellMeta(spellID)
    local description = GetHeadlessSpellDescription(spellID) or GetDescriptionFromLines(lines, spellID)
    local stored = spellResults[spellID]
    print(string.format("  Spell %d: %s %s. Mana cost: %s. Description understood: %s. Measured now: %s. Stored: %s.",
        spellID, Shown(name), Shown(rank), Shown(GetManaCost(spellID)),
        tostring(ParseSpellValues(description, spellID) ~= nil),
        tostring(EvaluateSpell(spellID, description, snapshotCrit) ~= nil),
        stored and (stored.measuredInside and "inside this instance" or "yes") or "no"))
    if localeShapes then
        -- In other languages a description is read by the marks of its numbers.
        local expected = {}
        for _, shape in ipairs(localeShapes[spellID] or {}) do expected[#expected + 1] = shape.marks end
        local _, marks = ReadNumbers(IsReadable(description) and type(description) == "string" and description or "")
        print(string.format("  Number marks in its description: \"%s\". Known for this spell: %s.",
            marks, #expected > 0 and ("\"" .. table.concat(expected, "\", \"") .. "\"") or "none"))
    end
end

local function PrintDebug()
    local ok, problem = pcall(DescribeTooltip)
    if not ok then print(PREFIX .. "Debug stopped: " .. tostring(problem)) end
end

-- Rank window -----------------------------------------------------------------

-- Lists every measured spell with its best rank. Clicking a spell shows or hides
-- all of its ranks, and that choice is kept with the character.
local ToggleRankWindow
do
    local WINDOW_NAME = "ForeverRankWindow"
    local WIDTH, HEIGHT, ROW_HEIGHT = 480, 430, 18
    local CONTENT_WIDTH = WIDTH - 46
    -- Right edges of the number columns, measured from the left of a row.
    local COLUMNS = {
        {title = "Mana", right = 190},
        {title = "Output", right = 255},
        {title = "Per mana", right = 320},
        {title = "Per cast sec", right = CONTENT_WIDTH - 4},
    }
    local BAR_LEFT, BAR_WIDTH = 328, 56
    -- Ranks below the downranking limit.
    local GREY = "808080"
    local window
    local rows = {}
    -- A drawing problem is reported once per session.
    local drawFailed = false

    -- One entry per spell name with its measured ranks, lowest rank first. Ranked
    -- spells follow the rank cache, like the badges and tooltips do.
    local function CollectSpells()
        local spells, byName = {}, {}
        for spellID, result in pairs(spellResults) do
            local name = result.spellName
            local entry = byName[name]
            if not entry then
                entry = {name = name, kind = result.kind, ranks = {}}
                byName[name] = entry
                spells[#spells + 1] = entry
                for _, data in pairs(rankCache[name] or {}) do
                    local ranked = spellResults[data.id]
                    if ranked then entry.ranks[#entry.ranks + 1] = ranked end
                end
                table.sort(entry.ranks, function(a, b) return (a.rankNum or 0) < (b.rankNum or 0) end)
            end
            if not rankCache[name] and (not entry.unrankedID or spellID < entry.unrankedID) then
                entry.ranks[1], entry.unrankedID = result, spellID
            end
        end
        for _, entry in ipairs(spells) do
            -- The best rank is the one the badges and tooltips name. A spell without
            -- ranks has a single line, which is its best.
            local best, _, _, _, _, lowest = GetSpellRankLeaders(entry.name)
            entry.lowest, entry.peak = lowest, 0
            for _, result in ipairs(entry.ranks) do
                if result.effPerMana > entry.peak then entry.peak = result.effPerMana end
                if not best or result.rankText == best then entry.top = result end
            end
        end
        table.sort(spells, function(a, b)
            if a.kind ~= b.kind then return a.kind == "HEAL" end
            return a.name < b.name
        end)
        return spells
    end

    -- The window's lines in order: a heading per kind, then each spell, then the
    -- ranks of the spells the player has opened.
    local function BuildItems()
        local items, lastKind = {}, nil
        local expanded = ForeverRankDB.window.expanded
        for _, entry in ipairs(CollectSpells()) do
            if entry.top then
                if entry.kind ~= lastKind then
                    lastKind = entry.kind
                    items[#items + 1] = {type = "section", text = entry.kind == "HEAL" and "Healing" or "Damage"}
                end
                local open = expanded[entry.name] == true
                items[#items + 1] = {type = "spell", entry = entry, expanded = open}
                if open then
                    for _, result in ipairs(entry.ranks) do
                        items[#items + 1] = {type = "rank", entry = entry, result = result}
                    end
                end
            end
        end
        return items
    end

    local function ShowItem(row, item)
        row.item = item
        row:EnableMouse(item.type == "spell")
        row.marker:SetText("")
        row.title:SetText("")
        row.name:SetText("")
        row.label:SetText("")
        row.summary:SetText("")
        for _, cell in ipairs(row.cells) do cell:SetText("") end
        row.bar:Hide()
        if item.type == "section" then
            row.title:SetText(item.text)
        elseif item.type == "spell" then
            local entry, top = item.entry, item.entry.top
            local metric = entry.kind == "HEAL" and "HPM" or "DPM"
            local tag = top.mode == "HYBRID" and " |cff88ccff[Direct+Periodic]|r"
                or (top.mode == "ABSORB" and " |cff88ccff[Shield]|r" or "")
            if top.isAoE then tag = tag .. " |cffaaaaaa(per target)|r" end
            row.marker:SetText(item.expanded and "-" or "+")
            row.name:SetText(entry.name .. tag)
            if #entry.ranks > 1 then
                row.summary:SetText(string.format("Best: |cff00ff00%s|r (%.2f %s)", top.rankText, top.effPerMana, metric))
            else
                row.summary:SetText(string.format("%.2f %s", top.effPerMana, metric))
            end
        else
            local entry, result = item.entry, item.result
            local isBest = result == entry.top
            -- A rank below the downranking limit stays listed, greyed out.
            local outside = (result.rankNum or 0) < entry.lowest
            -- Otherwise the same colors as the action bar badges.
            local color = isBest and "00ff00" or (result == entry.ranks[#entry.ranks] and "ffd100" or "ffffff")
            if outside then color = GREY end
            local numbers = outside and ("|cff" .. GREY .. "%s|r") or "%s"
            row.label:SetText(string.format("|cff%s%s|r", color, result.rankText ~= "" and result.rankText or "(no rank)"))
            row.cells[1]:SetText(numbers:format(string.format("%.0f", result.manaCost)))
            row.cells[2]:SetText(numbers:format(string.format("%.0f", result.effectiveSingle)))
            row.cells[3]:SetText(numbers:format(string.format("%.2f", result.effPerMana)))
            row.cells[4]:SetText(numbers:format(string.format("%.1f", result.perCastSec)))
            -- How this rank's mana efficiency compares with the spell's most efficient rank.
            local share = entry.peak > 0 and result.effPerMana / entry.peak or 0
            row.bar:SetWidth(math.max(1, BAR_WIDTH * math.min(1, share)))
            if isBest then
                row.bar:SetColorTexture(0.1, 0.8, 0.2, 0.8)
            elseif outside then
                row.bar:SetColorTexture(0.5, 0.5, 0.5, 0.35)
            else
                row.bar:SetColorTexture(0.45, 0.55, 0.7, 0.6)
            end
            row.bar:Show()
        end
    end

    local function GetFooterText(lineCount)
        if lineCount == 0 then
            if not IsSupportedClient() then return GetLanguageNotice() end
            if InCombatLockdown() then return "Spells are measured out of combat. This list fills in after the fight." end
            return "No supported healing or damage spells found yet."
        end
        if InCombatLockdown() then return "In combat: showing your last measurement. It updates after combat." end
        if insideInstance then return "Using values measured outside this instance." end
        local legend = "Green: best per mana. Gold: highest rank."
        -- One line fits here, and the limit changes what the colors mean.
        if GetDownrankLimit() > 0 then return legend .. " Grey: below your limit." end
        if ForeverRankDB.includeCrit then legend = legend .. " Output includes estimated crits." end
        return legend
    end

    local function OnRowClick(row)
        local item = row.item
        if not item or item.type ~= "spell" then return end
        InitDB()
        local expanded = ForeverRankDB.window.expanded
        expanded[item.entry.name] = not expanded[item.entry.name] or nil
        RefreshRankWindow()
    end

    local function CreateRow(index)
        local row = CreateFrame("Button", nil, window.content)
        row:SetSize(CONTENT_WIDTH, ROW_HEIGHT)
        local hover = row:CreateTexture(nil, "HIGHLIGHT")
        hover:SetAllPoints()
        hover:SetColorTexture(1, 1, 1, 0.08)
        row.title = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        row.title:SetPoint("LEFT", row, "LEFT", 4, 0)
        -- "+" and "-" differ in width, so they are centered in a slot of their own.
        row.marker = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        row.marker:SetPoint("CENTER", row, "LEFT", 10, 0)
        row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        row.name:SetPoint("LEFT", row, "LEFT", 20, 0)
        row.label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.label:SetPoint("LEFT", row, "LEFT", 30, 0)
        row.summary = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.summary:SetPoint("RIGHT", row, "LEFT", CONTENT_WIDTH - 4, 0)
        row.cells = {}
        for column, info in ipairs(COLUMNS) do
            local cell = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            cell:SetPoint("RIGHT", row, "LEFT", info.right, 0)
            row.cells[column] = cell
        end
        row.bar = row:CreateTexture(nil, "ARTWORK")
        row.bar:SetPoint("LEFT", row, "LEFT", BAR_LEFT, 0)
        row.bar:SetHeight(8)
        row:SetScript("OnClick", OnRowClick)
        rows[index] = row
        return row
    end

    local function Redraw()
        InitDB()
        local items = BuildItems()
        for index, item in ipairs(items) do
            local row = rows[index] or CreateRow(index)
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", window.content, "TOPLEFT", 0, -(index - 1) * ROW_HEIGHT)
            ShowItem(row, item)
            row:Show()
        end
        for index = #items + 1, #rows do rows[index]:Hide() end
        local height = #items * ROW_HEIGHT
        window.content:SetHeight(math.max(1, height))
        -- Closing a spell can leave the list scrolled past its new end.
        local overflow = math.max(0, height - (window.scroll:GetHeight() or 0))
        if (window.scroll:GetVerticalScroll() or 0) > overflow then window.scroll:SetVerticalScroll(overflow) end
        window.footer:SetText(GetFooterText(#items))
        local limit = GetDownrankLimit()
        window.limit:SetText(limit > 0 and ("Downranking limit: " .. NameDownrankLimit(limit)) or "")
    end

    -- Scans call this, so a window that cannot be drawn must not stop them.
    RefreshRankWindow = function()
        if not window or not window:IsShown() then return end
        local ok, problem = pcall(Redraw)
        if not ok and not drawFailed then
            drawFailed = true
            print(PREFIX .. "The rank window could not be drawn: " .. tostring(problem))
        end
    end

    local function SavePosition(frame)
        local point, _, relativePoint, x, y = frame:GetPoint(1)
        if type(point) == "string" and type(x) == "number" and type(y) == "number" then
            InitDB()
            ForeverRankDB.window.point = {point, type(relativePoint) == "string" and relativePoint or point, x, y}
        end
    end

    local function RestorePosition(frame)
        local saved = ForeverRankDB.window.point
        frame:ClearAllPoints()
        if type(saved) == "table" and type(saved[1]) == "string" and type(saved[2]) == "string"
                and type(saved[3]) == "number" and type(saved[4]) == "number"
                and pcall(frame.SetPoint, frame, saved[1], UIParent, saved[2], saved[3], saved[4]) then
            return
        end
        frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    end

    local function CreateWindow()
        -- Blizzard's panel template gives the window the game's own border and title bar.
        local ok, frame = pcall(CreateFrame, "Frame", WINDOW_NAME, UIParent, "DefaultPanelTemplate")
        if not ok or type(frame) ~= "table" then
            frame = CreateFrame("Frame", WINDOW_NAME, UIParent)
            local background = frame:CreateTexture(nil, "BACKGROUND")
            background:SetAllPoints()
            background:SetColorTexture(0.06, 0.06, 0.06, 0.94)
        end
        frame:SetSize(WIDTH, HEIGHT)
        frame:SetFrameStrata("HIGH")
        frame:SetToplevel(true)
        frame:SetClampedToScreen(true)
        frame:EnableMouse(true)
        frame:SetMovable(true)
        frame:RegisterForDrag("LeftButton")
        frame:SetScript("OnDragStart", frame.StartMoving)
        frame:SetScript("OnDragStop", function(self)
            self:StopMovingOrSizing()
            SavePosition(self)
        end)
        RestorePosition(frame)
        if type(frame.SetTitle) == "function" then
            frame:SetTitle("ForeverRank")
        else
            local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            title:SetPoint("TOP", frame, "TOP", 0, -6)
            title:SetText("ForeverRank")
        end

        local closeOK, close = pcall(CreateFrame, "Button", nil, frame, "UIPanelCloseButtonDefaultAnchors")
        if not closeOK or type(close) ~= "table" then
            close = CreateFrame("Button", nil, frame)
            close:SetSize(22, 22)
            close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -4, -2)
            local label = close:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            label:SetPoint("CENTER", close, "CENTER", 0, 0)
            label:SetText("x")
        end
        -- Blizzard's own close handler does nothing for addon windows in combat.
        close:SetScript("OnClick", function() frame:Hide() end)

        local hint = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        hint:SetPoint("TOPLEFT", frame, "TOPLEFT", 14, -30)
        hint:SetText("Click a spell to show or hide its ranks.")
        -- Names the downranking limit while one is set, above the last column.
        frame.limit = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        frame.limit:SetPoint("TOPRIGHT", frame, "TOPLEFT", 12 + CONTENT_WIDTH - 4, -30)

        local scrollOK, scroll = pcall(CreateFrame, "ScrollFrame", nil, frame, "ScrollFrameTemplate")
        if not scrollOK or type(scroll) ~= "table" then
            -- No scroll bar without the template, but the mouse wheel still scrolls.
            scroll = CreateFrame("ScrollFrame", nil, frame)
            scroll:EnableMouseWheel(true)
            scroll:SetScript("OnMouseWheel", function(self, delta)
                local target = (self:GetVerticalScroll() or 0) - delta * ROW_HEIGHT * 3
                self:SetVerticalScroll(math.max(0, math.min(self:GetVerticalScrollRange() or 0, target)))
            end)
        end
        -- Blizzard's scroll bar can hide itself while everything fits.
        local bar = scroll.ScrollBar
        if type(bar) == "table" and type(bar.SetHideIfUnscrollable) == "function" then
            pcall(bar.SetHideIfUnscrollable, bar, true)
        end
        scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, -66)
        scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -34, 36)
        local content = CreateFrame("Frame", nil, scroll)
        content:SetSize(CONTENT_WIDTH, 1)
        scroll:SetScrollChild(content)
        frame.scroll, frame.content = scroll, content

        local rankTitle = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        rankTitle:SetPoint("BOTTOMLEFT", scroll, "TOPLEFT", 30, 4)
        rankTitle:SetText("Rank")
        for _, info in ipairs(COLUMNS) do
            local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
            title:SetPoint("BOTTOMRIGHT", scroll, "TOPLEFT", info.right, 4)
            title:SetText(info.title)
        end
        local divider = frame:CreateTexture(nil, "ARTWORK")
        divider:SetPoint("TOPLEFT", scroll, "TOPLEFT", 0, 2)
        divider:SetPoint("TOPRIGHT", scroll, "TOPRIGHT", 0, 2)
        divider:SetHeight(1)
        divider:SetColorTexture(1, 1, 1, 0.15)

        frame.footer = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        frame.footer:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 14, 10)
        frame.footer:SetWidth(WIDTH - 28)
        frame.footer:SetJustifyH("LEFT")

        -- Escape closes the frames named in this list.
        if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, WINDOW_NAME) end
        return frame
    end

    ToggleRankWindow = function()
        InitDB()
        if window then
            if window:IsShown() then
                window:Hide()
                return
            end
            window:Show()
        else
            local ok, created = pcall(CreateWindow)
            if not ok then
                local partial = _G[WINDOW_NAME]
                if type(partial) == "table" and partial.Hide then pcall(partial.Hide, partial) end
                print(PREFIX .. "The rank window could not be opened: " .. tostring(created))
                return
            end
            window = created
            window:Show()
        end
        if cacheDirty then ScanSpellbook() end
        RefreshRankWindow()
    end
end

-- Options ---------------------------------------------------------------------

local OPTIONS = {
    {key = "showBadges", label = "Show rank badges on action buttons",
        tooltip = "Adds an R# badge to ranked spells, and to macros that cast one, on Blizzard's bars and on "
            .. "bar addons such as Bartender4 and PrimeBars. Green: most mana-efficient rank. Gold: highest "
            .. "rank. Grey: other ranks."},
    {key = "includeCrit", label = "Include estimated critical strikes",
        tooltip = "Scales eligible spells by your spell crit chance, assuming crits deal 150% of normal output."},
    -- An option with choices is a dropdown; the others are checkboxes.
    {key = "downrankLimit", label = "Downranking limit",
        tooltip = "How far below your highest rank a spell's best rank may be. Low ranks often give the most "
            .. "output per mana, but too little output to be worth casting. With a limit of 2 ranks, the best "
            .. "rank is picked from your highest rank and the two below it. The rank window still lists every rank.",
        choices = function()
            local container = Settings.CreateControlTextContainer()
            for limit = 0, MAX_DOWNRANK_LIMIT do container:Add(limit, NameDownrankLimit(limit)) end
            return container:GetData()
        end},
    {key = "showMinimapButton", label = "Show minimap button",
        tooltip = "Left-click opens the rank window, right-click opens these options. "
            .. "The AddOn Compartment on the minimap also lists ForeverRank."},
}

local settingsCategory
local optionSettings = {}
local minimapButton

local function OpenOptions()
    if InCombatLockdown() then
        print(PREFIX .. "Options open out of combat.")
        return
    end
    if settingsCategory and Settings and Settings.OpenToCategory then
        local id = settingsCategory.GetID and settingsCategory:GetID() or settingsCategory.ID
        if pcall(Settings.OpenToCategory, id) then return end
    end
    PrintHelp()
end

local function OnLauncherClick(mouseButton)
    if mouseButton == "RightButton" then OpenOptions() else ToggleRankWindow() end
end

local function ShowLauncherTooltip(owner)
    if not GameTooltip or type(owner) ~= "table" then return end
    GameTooltip:SetOwner(owner, "ANCHOR_LEFT")
    GameTooltip:AddLine("ForeverRank")
    GameTooltip:AddLine("Left-click: Rank window", 1, 1, 1)
    GameTooltip:AddLine("Right-click: Options", 1, 1, 1)
    if owner == minimapButton then GameTooltip:AddLine("Drag: Move this button", 0.7, 0.7, 0.7) end
    GameTooltip:Show()
end

local function HideLauncherTooltip()
    if GameTooltip then GameTooltip:Hide() end
end

-- Minimap shapes name their rounded parts; SQUARE has none.
local function IsRoundQuadrant(shape, top, left)
    if type(shape) ~= "string" or shape == "ROUND" then return true end
    if shape == "SQUARE" then return false end
    local kind, part = shape:match("^(%u+)%-(%u+)$")
    if not part then return true end
    local partTop, partLeft = part:find("^TOP") ~= nil, part:find("LEFT$") ~= nil
    if kind == "CORNER" then return top == partTop and left == partLeft end
    if kind == "TRICORNER" then return top == partTop or left == partLeft end
    if kind == "SIDE" then
        if part == "TOP" or part == "BOTTOM" then return top == partTop end
        return left == partLeft
    end
    return true
end

local function GetMinimapButtonOffset(angleDegrees, width, height, shape)
    local angle = math.rad(angleDegrees)
    local x, y = math.cos(angle), math.sin(angle)
    local radiusX, radiusY = width / 2 + 5, height / 2 + 5
    if IsRoundQuadrant(shape, y > 0, x < 0) then return x * radiusX, y * radiusY end
    -- Square corners: follow the angle out to the minimap's edge.
    return math.max(-radiusX, math.min(x * radiusX * 1.42, radiusX)),
        math.max(-radiusY, math.min(y * radiusY * 1.42, radiusY))
end

local function PositionMinimapButton()
    if not minimapButton or not Minimap then return end
    local shape = GetMinimapShape and GetMinimapShape() or "ROUND"
    local x, y = GetMinimapButtonOffset(ForeverRankDB.minimapAngle, Minimap:GetWidth(), Minimap:GetHeight(), shape)
    minimapButton:ClearAllPoints()
    minimapButton:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

local function DragMinimapButton()
    local centerX, centerY = Minimap:GetCenter()
    local cursorX, cursorY = GetCursorPosition()
    local scale = Minimap:GetEffectiveScale()
    ForeverRankDB.minimapAngle = math.deg(math.atan2(cursorY / scale - centerY, cursorX / scale - centerX)) % 360
    PositionMinimapButton()
end

local function CreateMinimapButton()
    if minimapButton or not Minimap or not CreateFrame then return minimapButton end
    local button = CreateFrame("Button", "ForeverRankMinimapButton", Minimap)
    button:SetSize(31, 31)
    button:SetFrameStrata("MEDIUM")
    button:SetFrameLevel(8)
    button:RegisterForClicks("AnyUp")
    button:RegisterForDrag("LeftButton")
    button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    local background = button:CreateTexture(nil, "BACKGROUND")
    background:SetSize(20, 20)
    background:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    background:SetPoint("TOPLEFT", 7, -5)
    local icon = button:CreateTexture(nil, "ARTWORK")
    icon:SetSize(17, 17)
    icon:SetTexture(ICON)
    icon:SetTexCoord(0.05, 0.95, 0.05, 0.95)
    icon:SetPoint("TOPLEFT", 7, -6)
    local border = button:CreateTexture(nil, "OVERLAY")
    border:SetSize(53, 53)
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    border:SetPoint("TOPLEFT")
    button:SetScript("OnClick", function(_, mouseButton) OnLauncherClick(mouseButton) end)
    button:SetScript("OnEnter", ShowLauncherTooltip)
    button:SetScript("OnLeave", HideLauncherTooltip)
    button:SetScript("OnDragStart", function(self)
        HideLauncherTooltip()
        self:SetScript("OnUpdate", DragMinimapButton)
    end)
    button:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
    minimapButton = button
    PositionMinimapButton()
    return button
end

local function UpdateMinimapButton()
    InitDB()
    if ForeverRankDB.showMinimapButton then
        local button = CreateMinimapButton()
        if button then button:Show() end
    elseif minimapButton then
        minimapButton:Hide()
    end
end

local function ApplyOption(key)
    if key == "showBadges" then
        QueueBadgeUpdate()
    elseif key == "downrankLimit" then
        -- The measurements stand. Only which rank counts as the best changes.
        QueueBadgeUpdate()
        RefreshRankWindow()
    elseif key == "includeCrit" then
        QueueSpellbookScan()
    elseif key == "showMinimapButton" then
        UpdateMinimapButton()
    end
end

local function SetOption(key, value)
    InitDB()
    ForeverRankDB[key] = value
    ApplyOption(key)
    -- Keep an open options panel in step with slash commands.
    local setting = optionSettings[key]
    if setting and setting.NotifyUpdate then pcall(setting.NotifyUpdate, setting) end
end

local function RegisterOptions()
    if settingsCategory or not (Settings and Settings.RegisterVerticalLayoutCategory and Settings.RegisterAddOnSetting
            and Settings.CreateCheckbox and Settings.RegisterAddOnCategory) then return end
    InitDB()
    pcall(function()
        local category = Settings.RegisterVerticalLayoutCategory("ForeverRank")
        local varTypes = Settings.VarType or {}
        local function addOption(option)
            local default = OPTION_DEFAULTS[option.key]
            local varType = type(default) == "number" and (varTypes.Number or "number")
                or (varTypes.Boolean or "boolean")
            local setting = Settings.RegisterAddOnSetting(category, "FOREVERRANK_" .. option.key:upper(), option.key,
                ForeverRankDB, varType, option.label, default)
            if setting.SetValueChangedCallback then
                setting:SetValueChangedCallback(function() ApplyOption(option.key) end)
            end
            if option.choices then
                Settings.CreateDropdown(category, setting, option.choices, option.tooltip)
            else
                Settings.CreateCheckbox(category, setting, option.tooltip)
            end
            optionSettings[option.key] = setting
        end
        for _, option in ipairs(OPTIONS) do
            if not option.choices then
                addOption(option)
            elseif Settings.CreateDropdown and Settings.CreateControlTextContainer then
                -- A client without dropdowns keeps the checkboxes and /frank limit.
                pcall(addOption, option)
            end
        end
        Settings.RegisterAddOnCategory(category)
        settingsCategory = category
    end)
end

-- Named in ForeverRank.toc for Blizzard's AddOn Compartment on the minimap.
function ForeverRank_OnAddonCompartmentClick(_, mouseButton)
    OnLauncherClick(mouseButton)
end

function ForeverRank_OnAddonCompartmentEnter(_, menuButton)
    ShowLauncherTooltip(menuButton)
end

function ForeverRank_OnAddonCompartmentLeave()
    HideLauncherTooltip()
end

local function ShowLanguageNotice()
    InitDB()
    if IsSupportedClient() or ForeverRankDB.languageNotice == GetLocale() then return end
    ForeverRankDB.languageNotice = GetLocale()
    print(PREFIX .. GetLanguageNotice())
end

-- Events and commands ---------------------------------------------------------

local eventFrame = CreateFrame("Frame")
for _, event in ipairs({"ADDON_LOADED", "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "PLAYER_LEAVING_WORLD",
        "LOADING_SCREEN_DISABLED", "SPELLS_CHANGED",
        "PLAYER_EQUIPMENT_CHANGED", "SPELL_TEXT_UPDATE", "SPELL_DATA_LOAD_RESULT",
        "TRAIT_CONFIG_UPDATED", "ACTIONBAR_SLOT_CHANGED", "ACTIONBAR_PAGE_CHANGED",
        "UPDATE_BONUS_ACTIONBAR", "UPDATE_MACROS", "UPDATE_SHAPESHIFT_FORM", "PLAYER_REGEN_ENABLED"}) do
    eventFrame:RegisterEvent(event)
end
eventFrame:RegisterUnitEvent("UNIT_AURA", "player")
eventFrame:RegisterUnitEvent("UNIT_STATS", "player")
eventFrame:RegisterUnitEvent("UNIT_SPELL_HASTE", "player")
-- Registering an event a game build does not know raises an error.
pcall(eventFrame.RegisterEvent, eventFrame, "ADDON_RESTRICTION_STATE_CHANGED")
eventFrame:SetScript("OnEvent", function(self, event, arg1, arg2)
    if event == "ADDON_LOADED" then
        if arg1 == addonName then
            InitDB()
            RegisterOptions()
        end
    elseif event == "PLAYER_LOGIN" then
        -- Every non-demand-loaded addon has loaded by now, including bar libraries.
        HookActionButtonLibraries()
        UpdateMinimapButton()
        ShowLanguageNotice()
    elseif event == "PLAYER_LEAVING_WORLD" then
        -- Whether this is an instance is unsettled until the next map has loaded.
        zoning = true
    elseif event == "LOADING_SCREEN_DISABLED" then
        if zoning then
            zoning = false
            QueueSpellbookScan()
        end
    elseif event == "PLAYER_ENTERING_WORLD" then
        zoning = false
        QueueSpellbookScan()
        -- Bar addons may build their buttons late in the loading screen.
        QueueButtonDiscovery(1)
    elseif event == "ADDON_RESTRICTION_STATE_CHANGED" then
        -- Spell tooltips may only switch between their instance and open-world
        -- numbers when the map's restriction does, after the arrival above.
        local map = Enum and Enum.AddOnRestrictionType and Enum.AddOnRestrictionType.Map
        if map ~= nil and arg1 == map then QueueSpellbookScan() end
    elseif event == "ACTIONBAR_SLOT_CHANGED" or event == "ACTIONBAR_PAGE_CHANGED"
            or event == "UPDATE_BONUS_ACTIONBAR" or event == "UPDATE_MACROS" then
        -- A slot also changes when its macro's conditions pick another spell.
        QueueBadgeUpdate()
    elseif event == "PLAYER_REGEN_ENABLED" then
        if discoveryPending then DiscoverActionButtons() end
        -- Combat auras, crit and temporary mana costs may have changed without a
        -- readable intermediate snapshot. Always rebuild after combat.
        QueueSpellbookScan()
    elseif event == "UNIT_AURA" or event == "UNIT_STATS" or event == "UNIT_SPELL_HASTE" then
        if arg1 == "player" then QueueSpellbookScan() end
    elseif event == "SPELL_DATA_LOAD_RESULT" then
        if requestedSpellData[arg1] == "pending" then
            -- Request each spell once per session: a successful load may still
            -- have no description. SPELL_TEXT_UPDATE will refresh it later.
            requestedSpellData[arg1] = "complete"
            if arg2 then QueueSpellbookScan() end
        end
    else
        QueueSpellbookScan()
    end
end)

SLASH_FOREVERRANK1, SLASH_FOREVERRANK2 = "/frank", "/foreverrank"
SlashCmdList["FOREVERRANK"] = function(msg)
    InitDB()
    local cmd, argument = (msg or ""):lower():match("^%s*(%S+)%s*(%S*)")
    cmd, argument = cmd or "", argument or ""
    if cmd == "badges" or cmd == "bars" then
        SetOption("showBadges", not ForeverRankDB.showBadges)
        print(PREFIX .. "Action Bar Rank Badges: " .. (ForeverRankDB.showBadges and "ON" or "OFF"))
    elseif cmd == "crit" then
        SetOption("includeCrit", not ForeverRankDB.includeCrit)
        print(PREFIX .. "Estimated Crit Scaling: " .. (ForeverRankDB.includeCrit and "ON" or "OFF"))
    elseif cmd == "minimap" then
        SetOption("showMinimapButton", not ForeverRankDB.showMinimapButton)
        print(PREFIX .. "Minimap Button: " .. (ForeverRankDB.showMinimapButton and "ON" or "OFF"))
    elseif cmd == "limit" or cmd == "downrank" then
        local limit = (argument == "off" or argument == "none") and 0 or ReadDownrankLimit(tonumber(argument))
        if limit then
            SetOption("downrankLimit", limit)
        elseif argument ~= "" then
            print(string.format("%sThe downranking limit is a number of ranks from 1 to %d, or 0 for no limit. "
                .. "For example: /frank limit 2", PREFIX, MAX_DOWNRANK_LIMIT))
            return
        end
        print(PREFIX .. DescribeDownrankLimit(GetDownrankLimit()))
        if argument == "" then
            print(string.format("  Change it with /frank limit <0-%d>, or in the options.", MAX_DOWNRANK_LIMIT))
        end
    elseif cmd == "window" or cmd == "ranks" or cmd == "show" or cmd == "ui" then
        ToggleRankWindow()
    elseif cmd == "options" or cmd == "config" or cmd == "settings" then
        OpenOptions()
    elseif cmd == "buttons" then
        PrintButtonReport()
    elseif cmd == "debug" then
        PrintDebug()
    elseif cmd == "help" then
        PrintHelp()
    else
        PrintSummary()
    end
end
