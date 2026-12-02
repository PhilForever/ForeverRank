local addonName = ...

-- Only spellbook scans populate these learned-rank caches. Tooltip evaluation is pure.
local rankCache, spellIDMap = {}, {}
local cacheDirty, scanPending = true, false
local badgePending = false
local requestedSpellData, familyNames, channelSpells = {}, {}, {}
local snapshotCrit = 0

local PREFIX = "|cff00ccff[ForeverRank]|r "
local ICON = "Interface\\Icons\\INV_Misc_Book_09"
local OPTION_DEFAULTS = {showBadges = true, includeCrit = true, showMinimapButton = true}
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

local function IsReadable(value)
    return not (issecretvalue and issecretvalue(value))
end

local function InitDB()
    if type(ForeverRankDB) ~= "table" then ForeverRankDB = {} end
    for key, default in pairs(OPTION_DEFAULTS) do
        if type(ForeverRankDB[key]) ~= type(default) then ForeverRankDB[key] = default end
    end
    if type(ForeverRankDB.minimapAngle) ~= "number" then ForeverRankDB.minimapAngle = DEFAULT_MINIMAP_ANGLE end
end

local function IsEnglishClient()
    local locale = GetLocale and GetLocale()
    return not locale or locale == "enUS" or locale == "enGB"
end

local function GetLanguageNotice()
    return string.format("Spell numbers are read from English game text. Your game language (%s) "
        .. "is not supported yet, so ForeverRank tooltips and badges stay empty.", tostring(GetLocale()))
end

local function GetCritChance()
    -- Forever 70374 has a unified, argument-free spell-crit API.
    local chance = GetSpellCritChance and GetSpellCritChance()
    if not IsReadable(chance) or type(chance) ~= "number" then return 0 end
    return math.max(0, math.min(1, chance / 100))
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
local function ParseAmount(text)
    -- Percent-of-weapon/power values are not flat output. Keep slow percentages
    -- from interfering with otherwise readable damage amounts.
    text = text:gsub("%d+%.?%d*%%", "PERCENT")
    local first, last = text:match(NUMBER .. " to " .. NUMBER)
    if first then return (tonumber(first) + tonumber(last)) / 2 end
    -- Remove timing clauses before looking for a flat amount introduced by 'for'.
    local amountText = text:gsub("for %d+%.?%d* sec", ""):gsub("for %d+%.?%d* min", "")
    local amount = amountText:match("for " .. NUMBER)
        or amountText:match("causing " .. NUMBER)
        or amountText:match("causes? " .. NUMBER)
        or amountText:match("dealing " .. NUMBER)
        or amountText:match("deals? " .. NUMBER)
        or amountText:match("restores? " .. NUMBER)
        or amountText:match("regenerates? " .. NUMBER)
        or amountText:match("^%s*" .. NUMBER)
        or amountText:match(NUMBER .. "%s+[%a%s]-damage")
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
    if start then
        local tick = ParseAmount(text:sub(1, start - 1))
        interval, duration = tonumber(interval), tonumber(duration)
        if tick and interval and interval > 0 and duration and duration > 0 then
            return tick * math.floor(duration / interval + 0.00001), duration, true
        end
    end
end

local function ParseSpellValues(text)
    if not IsReadable(text) or type(text) ~= "string" or text == "" then return nil end
    local clean = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    repeat
        local changed
        clean, changed = clean:gsub("(%d),(%d)", "%1%2")
        if changed == 0 then break end
    until false
    local lower = clean:lower()
    local healAt = lower:find("heal") or lower:find("restor") or lower:find("regenerat")
    local damageAt = lower:find("damage")
    if not healAt and not damageAt then return nil end
    if lower:find("mana") and not lower:find("health") and not damageAt then return nil end
    if lower:find("restores? %d+%.?%d* mana") then return nil end
    -- Multi-mode Penance and self/enemy Hellfire need dedicated effect handling.
    if lower:find("instantly") and lower:find("every") then return nil end
    if lower:find("damage to himself", 1, true) or lower:find("damage to herself", 1, true)
            or lower:find("damage to the caster", 1, true) then return nil end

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
    if lower:find("every %d") or lower:find("each second") or lower:find("over %d") then return nil end
    local direct = ParseAmount(lower)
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

local function EvaluateSpell(spellID, descText, critChance, tooltipLines)
    if not IsReadable(spellID) then return nil end
    local manaCost = GetManaCost(spellID)
    if not manaCost then return nil end
    local spellName, castTime, rankText, rankNum = GetSpellMeta(spellID)
    if not spellName then return nil end
    local parsed = ParseSpellValues(descText)
    if not parsed then return nil end
    if parsed.duration > 0 and not parsed.isChanneled then
        parsed.isChanneled = IsChanneledSpell(spellID, spellName, tooltipLines)
    end

    -- Live Forever descriptions already include gear, talents and rank scaling.
    local liveTotal = parsed.directAvg + parsed.dotAvg
    local critMult = 1
    if parsed.mode ~= "ABSORB" and ForeverRankDB and ForeverRankDB.includeCrit then
        critMult = 1 + (critChance or GetCritChance()) * 0.5
    end
    local periodicMult = MatchesFamily(spellID, spellName, PERIODIC_CRIT_FAMILIES) and critMult or 1
    local effectiveSingle = parsed.directAvg * critMult + parsed.dotAvg * periodicMult
    local execTime = parsed.isChanneled and math.max(1.5, parsed.duration) or math.max(1.5, castTime)
    local perCastSec = effectiveSingle / execTime
    return {spellName=spellName, rankText=rankText, rankNum=rankNum, kind=parsed.kind, mode=parsed.mode,
        manaCost=manaCost, baseTotal=liveTotal, effectiveSingle=effectiveSingle,
        basePerMana=liveTotal/manaCost, effPerMana=effectiveSingle/manaCost,
        perCastSec=perCastSec,
        perTickSec=parsed.duration > 0 and effectiveSingle/parsed.duration or perCastSec,
        isAoE=parsed.isAoE, aoeTargets=1, isChanneled=parsed.isChanneled}
end

local function GetSpellRankLeaders(spellName)
    local ranks = rankCache[spellName]
    if not ranks then return nil, 0, nil, 0, 0 end
    local bestRank, bestEff, bestRankNum, maxRank, maxRankNum, count = nil, 0, 0, nil, 0, 0
    for name, data in pairs(ranks) do
        count = count + 1
        if data.eff > bestEff or (data.eff == bestEff and data.rankNum > bestRankNum) then
            bestRank, bestEff, bestRankNum = name, data.eff, data.rankNum
        end
        if data.rankNum > maxRankNum then maxRank, maxRankNum = name, data.rankNum end
    end
    return bestRank, bestEff, maxRank, maxRankNum, count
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

-- Returns the action a button currently shows, as GetActionInfo would: actionType, id.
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
    local actionType, id = GetActionInfo(slot)
    if IsReadable(actionType) and IsReadable(id) then return actionType, id end
end

local function GetBadgeText(button)
    local actionType, id = ResolveButtonAction(button)
    local meta = actionType == "spell" and spellIDMap[id]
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

local function GetDescriptionFromLines(lines)
    for _, line in ipairs(lines or {}) do
        if ParseSpellValues(line.leftText) then return line.leftText end
    end
end

local function GetHeadlessSpellDescription(spellID)
    if C_Spell and C_Spell.GetSpellDescription then
        local description = C_Spell.GetSpellDescription(spellID)
        if IsReadable(description) and type(description) == "string" and description ~= "" then return description end
    end
    if C_TooltipInfo and C_TooltipInfo.GetSpellByID then
        local data = C_TooltipInfo.GetSpellByID(spellID)
        if data then return GetDescriptionFromLines(data.lines) end
    end
end

local function CacheLearnedSpell(spellID)
    if not IsReadable(spellID) or type(spellID) ~= "number" then return end
    local name = GetSpellMeta(spellID)
    local description = GetHeadlessSpellDescription(spellID)
    local result = description and EvaluateSpell(spellID, description, snapshotCrit)
    if result and result.rankText ~= "" and result.rankNum then
        rankCache[result.spellName] = rankCache[result.spellName] or {}
        rankCache[result.spellName][result.rankText] = {
            eff=result.effPerMana, avg=result.effectiveSingle, cost=result.manaCost,
            id=spellID, rankNum=result.rankNum, kind=result.kind,
        }
        spellIDMap[spellID] = {spellName=result.spellName, rankText=result.rankText, rankNum=result.rankNum}
    elseif (not description or description == "" or not name)
            and C_Spell and C_Spell.RequestLoadSpellData and not requestedSpellData[spellID] then
        requestedSpellData[spellID] = "pending"
        C_Spell.RequestLoadSpellData(spellID)
    end
end

local function ScanSpellbook()
    if InCombatLockdown() then
        cacheDirty = true
        return
    end
    InitDB()
    table.wipe(rankCache)
    table.wipe(spellIDMap)
    snapshotCrit = GetCritChance()
    cacheDirty = false
    if C_SpellBook and C_SpellBook.GetNumSpellBookSkillLines and Enum and Enum.SpellBookSpellBank then
        for i = 1, C_SpellBook.GetNumSpellBookSkillLines() do
            local skill = C_SpellBook.GetSpellBookSkillLineInfo(i)
            if skill and skill.itemIndexOffset and skill.numSpellBookItems then
                for slot = skill.itemIndexOffset + 1, skill.itemIndexOffset + skill.numSpellBookItems do
                    local item = C_SpellBook.GetSpellBookItemInfo(slot, Enum.SpellBookSpellBank.Player)
                    if item and item.itemType == Enum.SpellBookItemType.Spell
                            and not item.isPassive and not item.isOffSpec then
                        CacheLearnedSpell(item.spellID)
                    end
                end
            end
        end
    elseif GetNumSpellTabs and GetSpellTabInfo and GetSpellBookItemInfo then
        for tab = 1, GetNumSpellTabs() do
            local _, _, offset, slots = GetSpellTabInfo(tab)
            for slot = offset + 1, offset + slots do
                local kind, id = GetSpellBookItemInfo(slot, "spell")
                if kind == "SPELL" then CacheLearnedSpell(id) end
            end
        end
    end
    UpdateActionBarBadges()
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

-- descriptionLines may come from a macro tooltip. castLines must be the spell's
-- own tooltip lines (or nil), because they decide whether the spell is channelled.
local function AnnotateSpellTooltip(tooltip, spellID, descriptionLines, castLines)
    if cacheDirty then ScanSpellbook() end
    local description = GetHeadlessSpellDescription(spellID) or GetDescriptionFromLines(descriptionLines)
    local result = EvaluateSpell(spellID, description, snapshotCrit, castLines)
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
    local best, bestEff, _, _, count = GetSpellRankLeaders(result.spellName)
    if known and best and count > 1 then
        if best == result.rankText then
            tooltip:AddDoubleLine("Downrank Status:", "|cff00ff00Peak Mana Efficiency|r")
        else
            tooltip:AddDoubleLine("Best Rank Known:", string.format("|cffffd100%s|r (%.2f %s)", best, bestEff, metric))
        end
    end
    tooltip:Show()
end

local function OnSpellTooltip(tooltip, data)
    if InCombatLockdown() or not data or not IsReadable(data.id) or not data.id then return end
    AnnotateSpellTooltip(tooltip, data.id, data.lines, data.lines)
end

local function FirstPositiveNumber(...)
    for i = 1, select("#", ...) do
        local value = select(i, ...)
        if IsReadable(value) and type(value) == "number" and value > 0 then return value end
    end
end

local function GetMacroTooltipSpellID(tooltip, data)
    -- A macro showing a spell nests that spell's tooltip block and names it.
    local spellType = Enum and Enum.TooltipDataType and Enum.TooltipDataType.Spell
    for _, line in ipairs(type(data.lines) == "table" and data.lines or {}) do
        local kind, id = type(line) == "table" and line.tooltipType, type(line) == "table" and line.tooltipID
        if spellType and IsReadable(kind) and IsReadable(id) and kind == spellType
                and type(id) == "number" and id > 0 then
            return id
        end
    end
    -- Otherwise ask the hovered action button which spell its macro casts now.
    local owner = tooltip.GetOwner and tooltip:GetOwner()
    if type(owner) ~= "table" or not GetMacroSpell then return nil end
    if type(owner.IsForbidden) == "function" and owner:IsForbidden() then return nil end
    local ok, actionType, macroID = pcall(ResolveButtonAction, owner)
    if ok and actionType == "macro" and macroID then
        return FirstPositiveNumber(GetMacroSpell(macroID))
    end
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
        if not IsEnglishClient() then print("  " .. GetLanguageNotice()) end
    end
end

local function PrintHelp()
    print(PREFIX .. "Commands:")
    print("  /frank - Best rank of each supported spell")
    print("  /frank options - Open the options")
    print("  /frank badges - Toggle action bar rank badges")
    print("  /frank crit - Toggle estimated critical strikes")
    print("  /frank minimap - Toggle the minimap button")
    print("  /frank buttons - Rescan action bars and report which buttons can show badges")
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
        local ok, actionType = pcall(ResolveButtonAction, button)
        if ok and actionType == "spell" then withSpell = withSpell + 1 end
    end
    print(string.format("%sTracking %d action buttons: %d on Blizzard's main bars, %d from LibActionButton, "
        .. "%d from other bars. %d currently hold a spell.",
        PREFIX, #actionButtons, counts.blizzard, counts.library, counts.frame, withSpell))
    QueueBadgeUpdate()
end

-- Options ---------------------------------------------------------------------

local OPTIONS = {
    {key = "showBadges", label = "Show rank badges on action buttons",
        tooltip = "Adds an R# badge to ranked spells on Blizzard's bars and on bar addons such as "
            .. "Bartender4 and PrimeBars. Green: most mana-efficient rank. Gold: highest rank. Grey: other ranks."},
    {key = "includeCrit", label = "Include estimated critical strikes",
        tooltip = "Scales eligible spells by your spell crit chance, assuming crits deal 150% of normal output."},
    {key = "showMinimapButton", label = "Show minimap button",
        tooltip = "Left-click opens these options, right-click prints the best-rank summary. "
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
    if mouseButton == "RightButton" then PrintSummary() else OpenOptions() end
end

local function ShowLauncherTooltip(owner)
    if not GameTooltip or type(owner) ~= "table" then return end
    GameTooltip:SetOwner(owner, "ANCHOR_LEFT")
    GameTooltip:AddLine("ForeverRank")
    GameTooltip:AddLine("Left-click: Options", 1, 1, 1)
    GameTooltip:AddLine("Right-click: Best rank summary", 1, 1, 1)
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
        local booleanType = Settings.VarType and Settings.VarType.Boolean or "boolean"
        for _, option in ipairs(OPTIONS) do
            local setting = Settings.RegisterAddOnSetting(category, "FOREVERRANK_" .. option.key:upper(), option.key,
                ForeverRankDB, booleanType, option.label, OPTION_DEFAULTS[option.key])
            if setting.SetValueChangedCallback then
                setting:SetValueChangedCallback(function() ApplyOption(option.key) end)
            end
            Settings.CreateCheckbox(category, setting, option.tooltip)
            optionSettings[option.key] = setting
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
    if IsEnglishClient() or ForeverRankDB.languageNotice == GetLocale() then return end
    ForeverRankDB.languageNotice = GetLocale()
    print(PREFIX .. GetLanguageNotice())
end

-- Events and commands ---------------------------------------------------------

local eventFrame = CreateFrame("Frame")
for _, event in ipairs({"ADDON_LOADED", "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "SPELLS_CHANGED",
        "PLAYER_EQUIPMENT_CHANGED", "SPELL_TEXT_UPDATE", "SPELL_DATA_LOAD_RESULT",
        "TRAIT_CONFIG_UPDATED", "ACTIONBAR_SLOT_CHANGED", "ACTIONBAR_PAGE_CHANGED",
        "UPDATE_BONUS_ACTIONBAR", "UPDATE_SHAPESHIFT_FORM", "PLAYER_REGEN_ENABLED"}) do
    eventFrame:RegisterEvent(event)
end
eventFrame:RegisterUnitEvent("UNIT_AURA", "player")
eventFrame:RegisterUnitEvent("UNIT_STATS", "player")
eventFrame:RegisterUnitEvent("UNIT_SPELL_HASTE", "player")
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
    elseif event == "PLAYER_ENTERING_WORLD" then
        QueueSpellbookScan()
        -- Bar addons may build their buttons late in the loading screen.
        QueueButtonDiscovery(1)
    elseif event == "ACTIONBAR_SLOT_CHANGED" or event == "ACTIONBAR_PAGE_CHANGED" or event == "UPDATE_BONUS_ACTIONBAR" then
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
    local cmd = (msg or ""):lower():match("^%s*(%S+)") or ""
    if cmd == "badges" or cmd == "bars" then
        SetOption("showBadges", not ForeverRankDB.showBadges)
        print(PREFIX .. "Action Bar Rank Badges: " .. (ForeverRankDB.showBadges and "ON" or "OFF"))
    elseif cmd == "crit" then
        SetOption("includeCrit", not ForeverRankDB.includeCrit)
        print(PREFIX .. "Estimated Crit Scaling: " .. (ForeverRankDB.includeCrit and "ON" or "OFF"))
    elseif cmd == "minimap" then
        SetOption("showMinimapButton", not ForeverRankDB.showMinimapButton)
        print(PREFIX .. "Minimap Button: " .. (ForeverRankDB.showMinimapButton and "ON" or "OFF"))
    elseif cmd == "options" or cmd == "config" or cmd == "settings" then
        OpenOptions()
    elseif cmd == "buttons" then
        PrintButtonReport()
    elseif cmd == "help" then
        PrintHelp()
    else
        PrintSummary()
    end
end
