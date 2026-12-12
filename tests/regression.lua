-- Run from the addon directory with: lua5.1 tests/regression.lua
-- Alternatively: python tests/run.py (requires Lupa's Lua 5.1 module).
-- These fixtures model readable out-of-combat APIs, not WoW's secret-value VM.
-- Production source is loaded unchanged. Private helpers are reached through
-- registered callbacks' debug upvalues, without adding test exports to the addon.

assert(_VERSION == "Lua 5.1", "Use Lua 5.1 to match the addon runtime")
local source = FOREVERRANK_TEST_SOURCE
if not source then
    local file = assert(io.open((arg and arg[1]) or "ForeverRank.lua", "rb"))
    source = file:read("*a")
    file:close()
    source = source:gsub("^\239\187\191", "")
end
assert(loadstring(source, "@ForeverRank.lua"))

local function equal(actual, expected, label)
    assert(actual == expected, string.format("%s: expected %s, got %s",
        label or "value", tostring(expected), tostring(actual)))
end

local function near(actual, expected, label)
    assert(type(actual) == "number" and math.abs(actual - expected) < 0.00001,
        string.format("%s: expected %.5f, got %s", label or "value", expected, tostring(actual)))
end

local function noop() end

-- Widget mocks absorb layout calls the tests do not inspect.
local function mockWidget(fields)
    return setmetatable(fields or {}, {__index = function() return noop end})
end

-- Strict widgets ----------------------------------------------------------------
-- The mocks above accept any call. These only have the methods that the client's
-- widget of the same type has (tests/widgets.lua), and they check the constants
-- passed to the calls the addon relies on. A method, template or font that does
-- not exist in the game then fails a test instead of passing unnoticed.
local WIDGET_METHODS = (function()
    local text = FOREVERRANK_WIDGET_API
    if not text then
        local file = assert(io.open("tests/widgets.lua", "rb"))
        text = file:read("*a")
        file:close()
    end
    local groups = assert(loadstring(text, "@tests/widgets.lua"))()
    local function methods(...)
        local names = {}
        for _, group in ipairs({...}) do
            for name in groups[group]:gmatch("%S+") do names[name] = true end
        end
        return names
    end
    return {
        Frame = methods("Object", "ScriptRegion", "Frame"),
        Button = methods("Object", "ScriptRegion", "Frame", "Button"),
        CheckButton = methods("Object", "ScriptRegion", "Frame", "Button", "CheckButton"),
        ScrollFrame = methods("Object", "ScriptRegion", "Frame", "ScrollFrame"),
        FontString = methods("Object", "ScriptRegion", "Region", "FontString"),
        Texture = methods("Object", "ScriptRegion", "Region", "Texture"),
    }
end)()

local ANCHORS = {TOPLEFT = true, TOP = true, TOPRIGHT = true, LEFT = true, CENTER = true, RIGHT = true,
    BOTTOMLEFT = true, BOTTOM = true, BOTTOMRIGHT = true}
local DRAW_LAYERS = {BACKGROUND = true, BORDER = true, ARTWORK = true, OVERLAY = true, HIGHLIGHT = true}
local STRATA = {BACKGROUND = true, LOW = true, MEDIUM = true, HIGH = true, DIALOG = true,
    FULLSCREEN = true, FULLSCREEN_DIALOG = true, TOOLTIP = true}
local MOUSE_BUTTONS = {LeftButton = true, RightButton = true, MiddleButton = true, Button4 = true, Button5 = true}
-- Font objects the client's own XML inherits from.
local FONTS = {GameFontNormal = true, GameFontNormalSmall = true, GameFontHighlight = true,
    GameFontHighlightSmall = true, GameFontDisableSmall = true}

-- Replaces a world's CreateFrame. Call it from newWorld's setup, before the addon loads.
local function strictWidgets(world)
    local state, env = world.state, world.env
    -- kit.missing[template] makes a template unknown; kit.refuse(frameType, template) can refuse a frame.
    local kit = {missing = {}}
    local methods = {}

    local function new(kind, name, parent, template)
        local widget = setmetatable({kind = kind, name = name, parent = parent, template = template, shown = true,
            scripts = {}, events = {}, points = {}, children = {}, regions = {}}, {__index = function(self, key)
                -- As in the client, a method this widget type lacks is simply nil.
                if not WIDGET_METHODS[self.kind][key] then return nil end
                return methods[key] or noop
            end})
        local siblings = type(parent) == "table" and rawget(parent, (kind == "FontString" or kind == "Texture")
            and "regions" or "children")
        if siblings then siblings[#siblings + 1] = widget end
        return widget
    end

    local function size(value, what)
        assert(type(value) == "number" and value >= 0, what .. " must be a number")
        return value
    end

    function methods:GetObjectType() return self.kind end
    function methods:IsObjectType(kind)
        return kind == self.kind or (kind == "Button" and self.kind == "CheckButton")
            or (kind == "Frame" and self.kind ~= "FontString" and self.kind ~= "Texture")
    end
    function methods:IsForbidden() return false end
    function methods:GetName() return self.name end
    function methods:GetParent() return self.parent end
    function methods:Show() self.shown = true end
    function methods:Hide() self.shown = false end
    function methods:SetShown(shown) self.shown = shown and true or false end
    function methods:IsShown() return self.shown end
    function methods:SetScript(name, handler)
        assert(type(name) == "string" and name:find("^On%u"), "SetScript: script name")
        assert(handler == nil or type(handler) == "function", name .. " needs a function")
        self.scripts[name] = handler
    end
    function methods:GetScript(name) return self.scripts[name] end
    function methods:RegisterEvent(event) self.events[event] = true end
    function methods:RegisterUnitEvent(event) self.events[event] = true end
    -- SetPoint(point [, relativeTo [, relativePoint]] [, x, y]), stored the way GetPoint reports it.
    function methods:SetPoint(point, a, b, c, d)
        assert(ANCHORS[point], "SetPoint: unknown point " .. tostring(point))
        local relativeTo, relativePoint, x, y = self.parent, point, 0, 0
        if type(a) == "number" then
            x, y = a, b
        elseif a ~= nil or b ~= nil then
            relativeTo = a
            if type(b) == "number" then x, y = b, c else relativePoint, x, y = b or point, c or 0, d or 0 end
        end
        assert(relativeTo == nil or type(relativeTo) == "table", "SetPoint: relative frame")
        assert(ANCHORS[relativePoint], "SetPoint: unknown relative point " .. tostring(relativePoint))
        assert(type(x) == "number" and type(y) == "number", "SetPoint: offsets")
        for index, existing in ipairs(self.points) do
            if existing[1] == point then
                table.remove(self.points, index)
                break
            end
        end
        self.points[#self.points + 1] = {point, relativeTo, relativePoint, x, y}
    end
    function methods:ClearAllPoints() self.points = {} end
    function methods:GetNumPoints() return #self.points end
    function methods:GetPoint(index)
        local anchor = self.points[index or 1]
        if anchor then return anchor[1], anchor[2], anchor[3], anchor[4], anchor[5] end
    end
    function methods:SetAllPoints(target)
        target = target or self.parent
        self.points = {{"TOPLEFT", target, "TOPLEFT", 0, 0}, {"BOTTOMRIGHT", target, "BOTTOMRIGHT", 0, 0}}
    end
    function methods:SetSize(width, height) self.width, self.height = size(width, "width"), size(height, "height") end
    function methods:SetWidth(width) self.width = size(width, "width") end
    function methods:SetHeight(height) self.height = size(height, "height") end
    function methods:GetWidth() return self.width or 0 end
    function methods:GetHeight() return self.height or 0 end
    function methods:SetText(text)
        assert(type(text) == "string" or type(text) == "number", "SetText needs text")
        self.text = tostring(text)
    end
    function methods:GetText() return self.text end
    function methods:SetColorTexture(r, g, b, a)
        for _, value in ipairs({r or false, g or false, b or false, a or 1}) do
            assert(type(value) == "number" and value >= 0 and value <= 1, "SetColorTexture: color component")
        end
        self.color = {r, g, b, a or 1}
    end
    function methods:SetFrameStrata(strata)
        assert(STRATA[strata], "SetFrameStrata: unknown strata " .. tostring(strata))
        self.strata = strata
    end
    function methods:SetJustifyH(justify)
        assert(justify == "LEFT" or justify == "CENTER" or justify == "RIGHT", "SetJustifyH: " .. tostring(justify))
        self.justifyH = justify
    end
    function methods:RegisterForDrag(...)
        for _, button in ipairs({...}) do assert(MOUSE_BUTTONS[button], "RegisterForDrag: " .. tostring(button)) end
        self.dragButtons = {...}
    end
    function methods:RegisterForClicks(...)
        for _, click in ipairs({...}) do
            local button = tostring(click):gsub("Up$", ""):gsub("Down$", "")
            assert(button ~= click and (button == "Any" or MOUSE_BUTTONS[button]), "RegisterForClicks: " .. tostring(click))
        end
    end
    function methods:EnableMouse(enabled) self.mouse = enabled and true or false end
    function methods:EnableMouseWheel(enabled) self.mouseWheel = enabled and true or false end
    function methods:SetMovable(movable) self.movable = movable and true or false end
    function methods:StartMoving() assert(self.movable, "StartMoving on a frame that is not movable") end
    function methods:SetScrollChild(child)
        assert(type(child) == "table" and child.kind == "Frame", "SetScrollChild needs a frame")
        self.scrollChild = child
    end
    function methods:SetVerticalScroll(offset)
        assert(type(offset) == "number", "SetVerticalScroll needs a number")
        self.verticalScroll = offset
    end
    function methods:GetVerticalScroll() return self.verticalScroll or 0 end
    function methods:GetVerticalScrollRange()
        return math.max(0, (self.scrollChild and self.scrollChild.height or 0) - (self.height or 0))
    end
    function methods:CreateFontString(name, layer, template)
        assert(layer == nil or DRAW_LAYERS[layer], "CreateFontString: unknown layer " .. tostring(layer))
        if template ~= nil and not FONTS[template] then
            error("CreateFontString: Couldn't find inherited node: " .. tostring(template))
        end
        return new("FontString", name, self, template)
    end
    function methods:CreateTexture(name, layer)
        assert(layer == nil or DRAW_LAYERS[layer], "CreateTexture: unknown layer " .. tostring(layer))
        return new("Texture", name, self)
    end

    -- The parts of Blizzard's templates the addon touches (Blizzard_SharedXML, build 71346).
    local templates = {
        DefaultPanelTemplate = {kind = "Frame", build = function(frame)
            -- TitledPanelMixin comes with the template.
            frame.SetTitle = function(self, title) self.panelTitle = title end
            frame.width, frame.height = 338, 424
        end},
        UIPanelCloseButtonDefaultAnchors = {kind = "Button", build = function(button)
            -- UIPanelCloseButton_OnClick ends in HideUIPanel, which does nothing for addons in combat.
            button.scripts.OnClick = function(self)
                if not state.combat then self.parent:Hide() end
            end
        end},
        ScrollFrameTemplate = {kind = "ScrollFrame", build = function(scroll)
            -- ScrollFrame_OnLoad adds a scroll bar with ScrollBarMixin and takes over the mouse wheel.
            scroll.ScrollBar = new("Frame", nil, scroll)
            scroll.ScrollBar.SetHideIfUnscrollable = function(self, hide) self.hideIfUnscrollable = hide end
            scroll.scripts.OnMouseWheel = noop
        end},
    }

    env.CreateFrame = function(frameType, name, parent, template)
        assert(WIDGET_METHODS[frameType] and frameType ~= "FontString" and frameType ~= "Texture",
            "CreateFrame: unknown frame type " .. tostring(frameType))
        assert(name == nil or type(name) == "string", "CreateFrame: name")
        assert(parent == nil or type(parent) == "table", "CreateFrame: parent")
        if kit.refuse and kit.refuse(frameType, template) then error("CreateFrame: refused by the test") end
        local known = template ~= nil and templates[template]
        if template ~= nil and (not known or kit.missing[template]) then
            error("CreateFrame: Couldn't find inherited node: " .. tostring(template))
        end
        assert(not known or known.kind == frameType, tostring(template) .. " is not a " .. frameType .. " template")
        local frame = new(frameType, name, parent, template)
        if known then known.build(frame) end
        state.frames[#state.frames + 1] = frame
        if name then env[name] = frame end
        return frame
    end
    env.UIParent = new("Frame", "UIParent")
    env.UISpecialFrames = {}
    kit.new = new
    return kit
end

local function newWorld(initialSpells, setup)
    local state = {
        spells = initialSpells or {}, book = {}, frames = {}, timers = {}, combat = false,
        healing = 0, damage = {}, critChance = 0, critReads = 0,
        actions = {}, prints = {}, bonusReads = 0,
        descReads = {}, hooks = {}, known = {}, secret = {}, tooltipLines = {}, loadRequests = {},
        tooltipHooks = {}, instance = false,
    }
    local env = setmetatable({}, {__index = _G})
    env._G = env
    env.SlashCmdList = {}
    env.Enum = {
        TooltipDataType = {Item = 0, Spell = 1, Macro = 25}, SpellBookSpellBank = {Player = 0},
        TooltipDataLineType = {None = 0, SpellName = 13, NestedBlock = 19, SpellDescription = 34},
        SpellBookItemType = {Spell = 1, FutureSpell = 2, Flyout = 3},
    }
    env.IsInInstance = function()
        return state.instance == true, state.instance and "party" or "none"
    end
    env.STANDARD_TEXT_FONT = "mock-font"
    env.table = setmetatable({wipe = function(t)
        for key in pairs(t) do t[key] = nil end
    end}, {__index = table})
    env.wipe = env.table.wipe
    env.InCombatLockdown = function() return state.combat end
    env.issecretvalue = function(value) return state.secret[value] == true end
    env.GetSpellBonusHealing = function()
        state.bonusReads = state.bonusReads + 1
        return state.healing
    end
    env.GetSpellBonusDamage = function(school)
        state.bonusReads = state.bonusReads + 1
        return state.damage[school] or 0
    end
    -- Forever build 70374 exposes unified spell crit with no school argument.
    env.GetSpellCritChance = function()
        state.critReads = state.critReads + 1
        if state.critValues then
            return state.critValues[state.critReads] or state.critChance
        end
        return state.critChance
    end
    env.UnitExists = function(unit) return unit == "player" end
    env.GetTime = function() return 1 end
    env.print = function(...) state.prints[#state.prints + 1] = {...} end
    env.C_Timer = {After = function(delay, fn)
        state.timers[#state.timers + 1] = {delay = delay, fn = fn}
    end}
    env.C_Spell = {
        GetSpellInfo = function(id)
            local spell = state.spells[id]
            return spell and {name = spell.name, castTime = spell.castMS or 1500, spellID = id}
        end,
        GetSpellSubtext = function(id) return state.spells[id] and state.spells[id].rank end,
        GetSpellLevelLearned = function(id) return state.spells[id].level or 30 end,
        GetSpellPowerCost = function(id)
            local spell = state.spells[id]
            if not spell then return nil end
            return spell.costs or {{type = 0, name = "MANA", cost = spell.cost,
                minCost = spell.cost, costPercent = 0, costPerSec = spell.costPerSec or 0,
                requiredAuraID = spell.requiredAuraID or 0, hasRequiredAura = spell.hasRequiredAura == true}}
        end,
        GetSpellDescription = function(id)
            state.descReads[id] = (state.descReads[id] or 0) + 1
            local spell = state.spells[id]
            if not spell then return nil end
            return type(spell.desc) == "function" and spell.desc(state) or spell.desc
        end,
        RequestLoadSpellData = function(id)
            state.loadRequests[id] = (state.loadRequests[id] or 0) + 1
        end,
    }
    local function isKnown(id)
        if state.known[id] ~= nil then return state.known[id] end
        for _, item in ipairs(state.book) do
            if item.spellID == id and item.itemType == env.Enum.SpellBookItemType.Spell
                and not item.isOffSpec then return true end
        end
        return false
    end
    env.IsSpellKnown = isKnown
    env.IsPlayerSpell = isKnown
    env.C_SpellBook = {
        GetNumSpellBookSkillLines = function() return 1 end,
        GetSpellBookSkillLineInfo = function()
            return {itemIndexOffset = 0, numSpellBookItems = #state.book}
        end,
        GetSpellBookItemInfo = function(slot) return state.book[slot] end,
        IsSpellKnown = isKnown,
        IsSpellInSpellBook = isKnown,
    }
    env.C_TooltipInfo = {GetSpellByID = function(id)
        state.descReads[id] = (state.descReads[id] or 0) + 1
        local spell = state.spells[id]
        if not spell then return nil end
        local description = type(spell.desc) == "function" and spell.desc(state) or spell.desc
        return {id = id, lines = state.tooltipLines[id] or {{leftText = description}}}
    end}
    env.TooltipDataProcessor = {AddTooltipPostCall = function(kind, fn)
        state.tooltipHooks[kind] = fn
        if kind == env.Enum.TooltipDataType.Spell then state.tooltipHook = fn end
    end}
    env.CreateFrame = function(frameType, name, parent)
        local frame = mockWidget({events = {}, scripts = {}, shown = true, frameType = frameType,
            name = name, parent = parent})
        function frame:RegisterEvent(event) self.events[event] = true end
        function frame:RegisterUnitEvent(event) self.events[event] = true end
        function frame:SetScript(scriptName, fn) self.scripts[scriptName] = fn end
        function frame:Show() self.shown = true end
        function frame:Hide() self.shown = false end
        function frame:SetPoint(...) self.point = {...} end
        function frame:CreateTexture() return mockWidget() end
        state.frames[#state.frames + 1] = frame
        if name then env[name] = frame end
        return frame
    end
    env.HasAction = function(slot) return state.actions[slot] ~= nil end
    env.GetActionInfo = function(slot)
        local action = state.actions[slot]
        if type(action) == "table" then return action.type, action.id, action.subType end
        return "spell", action
    end
    env.hooksecurefunc = function(target, name, fn)
        if fn then
            state.hooks[#state.hooks + 1] = {target = target, name = name, fn = fn}
        else
            state.hooks[#state.hooks + 1] = {name = target, fn = name}
        end
    end
    env.ActionButton_UpdateAction = function() end

    local world = {state = state, env = env}
    function world:event(event, ...)
        for _, frame in ipairs(state.frames) do
            if frame.events[event] and frame.scripts.OnEvent then
                frame.scripts.OnEvent(frame, event, ...)
            end
        end
    end
    function world:registered(event)
        for _, frame in ipairs(state.frames) do
            if frame.events[event] then return true end
        end
        return false
    end
    function world:drainTimers()
        local count = 0
        while #state.timers > 0 do
            count = count + 1
            assert(count < 100, "timer loop did not settle")
            local timer = table.remove(state.timers, 1)
            timer.fn()
        end
    end
    local private = {}
    local visited = {}
    local function collect(fn)
        if visited[fn] then return end
        visited[fn] = true
        local index = 1
        while true do
            local name, value = debug.getupvalue(fn, index)
            if not name then break end
            private[name] = value
            if type(value) == "function" then collect(value) end
            index = index + 1
        end
    end
    function world:private(name)
        -- Re-read upvalues so atomic cache replacement remains testable.
        private, visited = {}, {}
        for _, hook in pairs(state.tooltipHooks) do collect(hook) end
        for _, frame in ipairs(state.frames) do
            for _, fn in pairs(frame.scripts) do collect(fn) end
        end
        for _, fn in pairs(env.SlashCmdList) do collect(fn) end
        return assert(private[name], "unreachable private helper: " .. name)
    end
    function world:addSpell(id, name, rank, description, cost, options)
        local spell = options or {}
        spell.name, spell.rank, spell.desc, spell.cost = name, "Rank " .. rank, description, cost or 100
        state.spells[id] = spell
    end
    function world:learn(id, options)
        local item = options or {}
        item.spellID = id
        if not item.itemType then item.itemType = env.Enum.SpellBookItemType.Spell end
        state.book[#state.book + 1] = item
    end
    function world:scan()
        self:private("ScanSpellbook")()
        self:drainTimers()
    end
    function world:evaluate(id, description)
        if not description then
            local spell = state.spells[id]
            description = type(spell.desc) == "function" and spell.desc(state) or spell.desc
        end
        return assert(self:private("EvaluateSpell")(id, description), "spell was not evaluated")
    end
    function world:tooltip(id, description, lines)
        local tooltip = {lines = {}, shown = false}
        function tooltip:AddLine(text) self.lines[#self.lines + 1] = {text} end
        function tooltip:AddDoubleLine(a, b) self.lines[#self.lines + 1] = {a, b} end
        function tooltip:Show() self.shown = true end
        if not description then
            local spell = state.spells[id]
            description = type(spell.desc) == "function" and spell.desc(state) or spell.desc
        end
        state.tooltipHook(tooltip, {id = id, lines = lines or {{leftText = description}}})
        return tooltip
    end
    -- options.frame makes the button answer like a widget, so frame scans can find it.
    function world:button(name, slot, options)
        options = options or {}
        local button = {action = slot, GetAction = options.getAction}
        function button:CreateFontString()
            if options.brokenFont then error("this button cannot hold font strings") end
            local font = {shown = false, text = ""}
            function font:SetFont() end
            function font:SetPoint() end
            function font:SetJustifyH() end
            function font:SetText(text) self.text = text end
            function font:Show() self.shown = true end
            function font:Hide() self.shown = false end
            return font
        end
        if options.frame then
            local function guard()
                if options.forbidden then error("attempt to access a forbidden frame") end
            end
            function button:IsForbidden() return options.forbidden == true end
            function button:GetName() guard() return name end
            function button:IsObjectType(kind) guard() return kind == (options.objectType or "CheckButton") end
        end
        if name then env[name] = button end
        return button
    end
    -- Mimics EnumerateFrames over the given widgets.
    function world:enumerate(frames)
        env.EnumerateFrames = function(current)
            if current == nil then return frames[1] end
            for index, frame in ipairs(frames) do
                if frame == current then return frames[index + 1] end
            end
        end
    end
    function world:actionButtonLibrary(major)
        local lib = {buttons = {}, callbacks = {}}
        function lib:GetAllButtons()
            local copy = {}
            for button in pairs(self.buttons) do copy[button] = true end
            return copy
        end
        -- CallbackHandler-1.0 accepts a string owner with a function handler.
        lib.RegisterCallback = function(owner, event, handler)
            assert(type(owner) == "string" and type(handler) == "function", "CallbackHandler usage")
            lib.callbacks[event] = lib.callbacks[event] or {}
            lib.callbacks[event][owner] = handler
        end
        function lib:Fire(event, ...)
            for _, handler in pairs(self.callbacks[event] or {}) do handler(event, ...) end
        end
        env.LibStub = env.LibStub or {libraries = {}, GetLibrary = function(self, name)
            return self.libraries[name]
        end}
        env.LibStub.libraries[major or "LibActionButton-1.0"] = lib
        return lib
    end
    function world:settingsAPI()
        local settings = {checkboxes = {}, values = {}}
        env.Settings = {
            VarType = {Boolean = "boolean"},
            RegisterVerticalLayoutCategory = function(name)
                settings.category = {name = name, ID = 77, GetID = function(self) return self.ID end}
                return settings.category
            end,
            RegisterAddOnSetting = function(category, variable, key, tbl, varType, label, default)
                assert(category == settings.category, "setting category")
                assert(type(tbl) == "table" and tbl == env.ForeverRankDB, "saved variable table")
                if tbl[key] == nil then tbl[key] = default end
                local setting = {variable = variable, key = key, tbl = tbl, varType = varType,
                    label = label, default = default, notified = 0}
                function setting:SetValueChangedCallback(fn) self.callback = fn end
                function setting:SetValue(value)
                    self.tbl[self.key] = value
                    if self.callback then self.callback(self, value) end
                end
                function setting:NotifyUpdate() self.notified = self.notified + 1 end
                settings.values[key] = setting
                return setting
            end,
            CreateCheckbox = function(category, setting, tooltip)
                settings.checkboxes[#settings.checkboxes + 1] = {key = setting.key, tooltip = tooltip}
            end,
            RegisterAddOnCategory = function(category) settings.registered = category end,
            OpenToCategory = function(id) settings.opened = id end,
        }
        return settings
    end
    function world:withMinimap(width, height)
        env.Minimap = mockWidget({
            GetWidth = function() return width or 140 end,
            GetHeight = function() return height or 140 end,
            GetCenter = function() return 500, 400 end,
            GetEffectiveScale = function() return 1 end,
        })
        return env.Minimap
    end
    function world:gameTooltip()
        local tooltip = {lines = {}, shown = false}
        function tooltip:SetOwner(owner) self.owner = owner end
        function tooltip:GetOwner() return self.owner end
        function tooltip:AddLine(text) self.lines[#self.lines + 1] = {text} end
        function tooltip:Show() self.shown = true end
        function tooltip:Hide() self.shown = false end
        function tooltip:IsShown() return self.shown end
        -- Tests set tooltip.data to what the game would be showing.
        function tooltip:GetPrimaryTooltipData() return self.data end
        env.GameTooltip = tooltip
        return tooltip
    end
    -- Zoning fires the same event pair the client does around a loading screen.
    -- state.inflated is for spell descriptions that read differently inside an instance.
    function world:enterInstance()
        self:event("PLAYER_LEAVING_WORLD")
        state.instance, state.inflated = true, true
        self:event("PLAYER_ENTERING_WORLD", false, false)
        self:drainTimers()
    end
    function world:leaveInstance()
        self:event("PLAYER_LEAVING_WORLD")
        state.instance, state.inflated = false, false
        self:event("PLAYER_ENTERING_WORLD", false, false)
        self:drainTimers()
    end
    function world:slash(message)
        env.SlashCmdList.FOREVERRANK(message or "")
    end
    function world:printed(pattern)
        local count = 0
        for _, line in ipairs(state.prints) do
            if tostring(line[1]):find(pattern, 1, true) then count = count + 1 end
        end
        return count
    end
    function world:macroTooltip(data, owner)
        local tooltip = {lines = {}, shown = false}
        function tooltip:AddLine(text) self.lines[#self.lines + 1] = {text} end
        function tooltip:AddDoubleLine(a, b) self.lines[#self.lines + 1] = {a, b} end
        function tooltip:Show() self.shown = true end
        function tooltip:GetOwner() return owner end
        state.tooltipHooks[env.Enum.TooltipDataType.Macro](tooltip, data)
        return tooltip
    end

    if setup then setup(world) end
    world.preloadGlobals = {}
    for key in pairs(env) do world.preloadGlobals[key] = true end
    local chunk = assert(loadstring(source, "@ForeverRank.lua"))
    setfenv(chunk, env)
    chunk("ForeverRank", {})
    world:event("ADDON_LOADED", "ForeverRank")
    return world
end

-- A world whose frames, font strings and textures are strict widgets.
local function strictWorld(setup)
    return newWorld(nil, function(w)
        w.kit = strictWidgets(w)
        if setup then setup(w) end
    end)
end

local function tooltipText(tooltip)
    local parts = {}
    for _, line in ipairs(tooltip.lines) do
        for _, text in ipairs(line) do parts[#parts + 1] = tostring(text) end
    end
    return table.concat(parts, "\n")
end

local tests = {}
local function test(name, fn) tests[#tests + 1] = {name = name, fn = fn} end
local function parse(world, text, mode, direct, periodic, duration)
    local value = assert(world:private("ParseSpellValues")(text), "description was not parsed: " .. text)
    equal(value.mode, mode, "parsed mode")
    near(value.directAvg, direct, "direct output")
    near(value.dotAvg, periodic, "periodic output")
    near(value.duration, duration or 0, "duration")
    return value
end

test("live heal, damage, and shield totals do not add spell power again", function()
    local world = newWorld()
    world.state.healing = 1000
    world.state.damage[3] = 1000
    world:addSpell(1, "Heal", 1, "Heals the target for 200.", 100, {castMS = 3500, level = 1})
    world:addSpell(2, "Fire Blast", 1, "Blasts the enemy for 200 Fire damage.")
    world:addSpell(17, "Power Word: Shield", 1, "Absorbs 200 damage for 30 sec.")
    for _, id in ipairs({1, 2, 17}) do
        local result = world:evaluate(id)
        near(result.effectiveSingle, 200, "live output")
        near(result.effPerMana, 2, "output per mana")
    end
end)

test("causing and causes damage ranges parse without selecting slow durations", function()
    local world = newWorld()
    parse(world, "Sends a shadowy bolt at the enemy, causing 11 to 15 Shadow damage.", "DIRECT", 13, 0)
    parse(world, "Launches a bolt of frost, causing 20 to 22 Frost damage and slowing movement speed by 40% for 5 sec.", "DIRECT", 21, 0)
    parse(world, "Hurls a bolt that causes 100 to 120 Fire damage.", "DIRECT", 110, 0)
end)

test("flat damage sentences parse output rather than duration or debuff percentage", function()
    local world = newWorld()
    parse(world, "Blasts the target, causing 50 Fire damage and stunning it for 3 sec.", "DIRECT", 50, 0)
    parse(world, "Causes 50 Shadow damage to the target.", "DIRECT", 50, 0)
    parse(world, "Deals 50 Nature damage to the enemy.", "DIRECT", 50, 0)
end)

test("each-second channel output uses complete duration", function()
    local world = newWorld()
    local description = "Launches Arcane Missiles at the enemy, causing 20 Arcane damage each second for 5 sec."
    parse(world, description, "PERIODIC", 0, 100, 5)
    world:addSpell(5143, "Arcane Missiles", 1, description, 100, {castMS = 0})
    local result = world:evaluate(5143)
    near(result.perCastSec, 20, "channel throughput")
    near(result.perTickSec, 20, "periodic throughput")
end)

test("every-N-second channel output uses tick count", function()
    local world = newWorld()
    local description = "Drains the target, causing 30 Shadow damage every 2 sec for 6 sec."
    parse(world, description, "PERIODIC", 0, 90, 6)
    world:addSpell(689, "Drain Life", 1, description, 100, {castMS = 0})
    near(world:evaluate(689).perCastSec, 15, "drain channel throughput")
end)

test("channels with continuing mana costs are rejected until total cost is modeled", function()
    local world = newWorld()
    local description = "Causes 20 Arcane damage each second for 5 sec."
    world:addSpell(5143, "Arcane Missiles", 1, description, 100, {costPerSec = 20})
    equal(world:private("EvaluateSpell")(5143, description), nil, "continuing mana cost")
end)

test("ordinary mana cost applies with requiredAuraID zero and hasRequiredAura false", function()
    local world = newWorld()
    world:addSpell(1, "Cost Heal", 1, "Heals the target for 200.", 100,
        {requiredAuraID = 0, hasRequiredAura = false})
    near(world:evaluate(1).manaCost, 100, "unconditional mana cost")
end)

test("inactive conditional cost is skipped before the applicable ordinary cost", function()
    local world = newWorld()
    world:addSpell(1, "Cost Heal", 1, "Heals the target for 200.", 100, {costs = {
        {type = 0, name = "MANA", cost = 10, costPerSec = 0, requiredAuraID = 123, hasRequiredAura = false},
        {type = 0, name = "MANA", cost = 100, costPerSec = 0, requiredAuraID = 0, hasRequiredAura = false},
    }})
    near(world:evaluate(1).manaCost, 100, "applicable mana cost")
end)

test("an active conditional aura cost is eligible", function()
    local world = newWorld()
    world:addSpell(1, "Cost Heal", 1, "Heals the target for 200.", 10,
        {requiredAuraID = 123, hasRequiredAura = true})
    near(world:evaluate(1).manaCost, 10, "active aura mana cost")
end)

test("unreadable mana costs are rejected before arithmetic", function()
    local world = newWorld()
    world:addSpell(1, "Cost Heal", 1, "Heals the target for 200.")
    world.state.secret[100] = true
    equal(world:private("EvaluateSpell")(1, world.state.spells[1].desc), nil, "secret mana cost")
end)

test("ranged hybrid damage preserves the additional periodic component", function()
    local world = newWorld()
    parse(world, "Hurls a fiery ball that causes 100 to 120 Fire damage and an additional 20 Fire damage over 8 sec.", "HYBRID", 110, 20, 8)
end)

test("flat hybrid damage and healing preserve both components", function()
    local world = newWorld()
    parse(world, "Causes 100 Fire damage and an additional 40 Fire damage over 12 sec.", "HYBRID", 100, 40, 12)
    parse(world, "Heals the target for 100 and another 50 over 15 sec.", "HYBRID", 100, 50, 15)
end)

test("periodic-only ranges and totals are not treated as direct damage", function()
    local world = newWorld()
    parse(world, "Causes 80 Shadow damage over 8 sec.", "PERIODIC", 0, 80, 8)
    parse(world, "Heals the target for 100 over 15 sec.", "PERIODIC", 0, 100, 15)
    parse(world, "Causes 80 to 100 Shadow damage over 8 sec.", "PERIODIC", 0, 90, 8)
end)

test("thousands separators do not truncate live output", function()
    local world = newWorld()
    parse(world, "Heals the target for 1,000 to 1,200.", "DIRECT", 1100, 0)
    parse(world, "Absorbs 1,000 damage for 30 sec.", "ABSORB", 1000, 0)
end)

test("mana restoration, costs, and slow-only descriptions are rejected", function()
    local world = newWorld()
    for _, description in ipairs({
        "Restores 100 mana over 5 sec.",
        "Costs 100 mana. Slows the target for 5 sec.",
        "Increases healing done by 20% for 15 sec.",
    }) do
        equal(world:private("ParseSpellValues")(description), nil, "non-output description")
    end
end)

test("mana-restoring totems do not confuse their health with spell output", function()
    local world = newWorld()
    local description = "Summons a Mana Spring Totem with 5 health at the feet of the caster for 2 min that restores 4 mana every 2 sec to group members within 20 yards."
    equal(world:private("ParseSpellValues")(description), nil, "Mana Spring mana restoration")
end)

test("mana-consuming shields are rejected rather than assuming an upfront-only cost", function()
    local world = newWorld()
    local description = "Absorbs 120 physical damage, draining mana instead. Lasts 1 min."
    world:addSpell(1463, "Mana Shield", 1, description)
    equal(world:private("EvaluateSpell")(1463, description), nil, "Mana Shield continuing cost")
end)

test("unsupported periodic schedules do not fall through to flat direct output", function()
    local world = newWorld()
    for _, description in ipairs({
        "Summons a Healing Stream Totem with 5 health for 5 min that heals nearby party members for 5 every 2 sec.",
        "Causes 10 Shadow damage every 2 sec.",
        "Heals the target for 100 over 1 min.",
    }) do
        equal(world:private("ParseSpellValues")(description), nil, "unsupported schedule: " .. description)
    end
end)

test("ordinary caster-centered AoE damage is not confused with Hellfire self damage", function()
    local world = newWorld()
    local nova = "Blasts enemies near the caster for 19 to 21 Frost damage and freezes them in place for 8 sec."
    local blast = "A wave of flame radiates outward from the caster, damaging all enemies caught within the blast for 154 to 186 Fire damage, and dazing them for 6 sec."
    parse(world, nova, "DIRECT", 20, 0)
    parse(world, blast, "DIRECT", 170, 0)
    world:addSpell(122, "Frost Nova", 1, nova)
    world:addSpell(11113, "Blast Wave", 1, blast)
    near(world:evaluate(122).effectiveSingle, 20, "Frost Nova output")
    near(world:evaluate(11113).effectiveSingle, 170, "Blast Wave output")
end)

test("percentage effects do not become flat output amounts", function()
    local world = newWorld()
    for _, description in ipairs({
        "Causes 20% of the target's health as Shadow damage.",
        "Heals the target for 20% of its maximum health.",
        "Absorbs 20% of incoming damage for 5 sec.",
        "Increases damage by 20% for 10 sec.",
    }) do
        equal(world:private("ParseSpellValues")(description), nil, "percentage output: " .. description)
    end
end)

test("tooltip descriptions are found before an unrelated footer", function()
    local world = newWorld()
    world:addSpell(1, "Footer Heal", 1, "")
    world.state.tooltipLines[1] = {
        {leftText = "Footer Heal"}, {leftText = "100 Mana"},
        {leftText = "Heals the target for 200."},
        {leftText = "Requires Level 30"},
    }
    world:learn(1)
    world:scan()
    local best, efficiency = world:private("GetSpellRankLeaders")("Footer Heal")
    equal(best, "Rank 1", "leader with tooltip footer")
    near(efficiency, 2, "efficiency from description line")
    equal(world:tooltip(1).shown, true, "tooltip metrics with footer")
end)

test("visible tooltip lines can supply a description when headless data is unavailable", function()
    local world = newWorld()
    world:addSpell(1, "Visible Heal", 1, "")
    local tooltip = world:tooltip(1, nil, {
        {leftText = "Visible Heal"}, {leftText = "Heals the target for 200."},
        {leftText = "Required Level 30"},
    })
    equal(tooltip.shown, true, "visible tooltip fallback")
    equal(world:private("GetSpellRankLeaders")("Visible Heal"), nil, "unlearned visible tooltip cache")
end)

test("missing descriptions load asynchronously without duplicate requests", function()
    local world = newWorld()
    world:addSpell(1, "Loading Heal", 1, "Heals the target for 100.")
    world:addSpell(2, "Loading Heal", 2, "")
    world:learn(1)
    world:learn(2)
    world:scan()
    world:scan()
    equal(world.state.loadRequests[2], 1, "one pending description load request")
    local _, _, maximum, _, count = world:private("GetSpellRankLeaders")("Loading Heal")
    equal(maximum, "Rank 1", "maximum while higher rank is unavailable")
    equal(count, 1, "loaded candidate count")
    world.state.spells[2].desc = "Heals the target for 500."
    world:event("SPELL_DATA_LOAD_RESULT", 2, true)
    world:drainTimers()
    local best, efficiency, loadedMaximum, _, loadedCount = world:private("GetSpellRankLeaders")("Loading Heal")
    equal(best, "Rank 2", "leader after data load")
    near(efficiency, 5, "loaded rank efficiency")
    equal(loadedMaximum, "Rank 2", "maximum after data load")
    equal(loadedCount, 2, "candidate count after data load")
end)

test("a completed spell-data load with an empty description does not request forever", function()
    local world = newWorld()
    world:addSpell(1, "Empty Spell", 1, "")
    world:learn(1)
    world:scan()
    equal(world.state.loadRequests[1], 1, "initial missing-description request")
    world:event("SPELL_DATA_LOAD_RESULT", 1, true)
    world:drainTimers()
    world:event("SPELLS_CHANGED")
    world:drainTimers()
    world:scan()
    equal(world.state.loadRequests[1], 1, "bounded completed data request")
end)

test("a supported unranked spell can show output without requesting nonexistent rank data", function()
    local world = newWorld()
    world:addSpell(1, "Unranked Heal", 1, "Heals the target for 200.")
    world.state.spells[1].rank = ""
    world:learn(1)
    world:scan()
    equal(world.state.loadRequests[1], nil, "unranked metadata request")
    equal(world:tooltip(1).shown, true, "unranked output tooltip")
    equal(world:private("GetSpellRankLeaders")("Unranked Heal"), nil, "unranked leaders")
end)

test("future, off-spec, passive, and non-spell entries do not become rank leaders", function()
    local world = newWorld()
    for id = 1, 5 do world:addSpell(id, "Known Heal", id, "Heals the target for " .. id * 100 .. ".") end
    world:learn(1)
    world:learn(2, {itemType = world.env.Enum.SpellBookItemType.FutureSpell})
    world:learn(3, {isOffSpec = true})
    world:learn(4, {isPassive = true})
    world:learn(5, {itemType = world.env.Enum.SpellBookItemType.Flyout})
    world:scan()
    local best, _, maximum, _, count = world:private("GetSpellRankLeaders")("Known Heal")
    equal(best, "Rank 1", "best learned rank")
    equal(maximum, "Rank 1", "maximum learned rank")
    equal(count, 1, "learned rank count")
    equal(world.state.descReads[2], nil, "future rank should not be evaluated")
    equal(world.state.descReads[3], nil, "off-spec rank should not be evaluated")
end)

test("hovering an unlearned rank cannot insert it into learned-rank leaders", function()
    local world = newWorld()
    world:addSpell(1, "Known Heal", 1, "Heals the target for 100.")
    world:addSpell(2, "Known Heal", 2, "Heals the target for 500.")
    world:learn(1)
    world:scan()
    world:tooltip(2)
    world:drainTimers()
    local best, _, maximum, _, count = world:private("GetSpellRankLeaders")("Known Heal")
    equal(best, "Rank 1", "best learned rank after hover")
    equal(maximum, "Rank 1", "maximum learned rank after hover")
    equal(count, 1, "learned rank count after hover")
end)

test("standalone spell evaluation does not mutate the learned rank cache", function()
    local world = newWorld()
    world:addSpell(1, "Known Heal", 1, "Heals the target for 100.")
    world:addSpell(2, "Known Heal", 2, "Heals the target for 500.")
    world:learn(1)
    world:scan()
    world:evaluate(2)
    local best, _, _, _, count = world:private("GetSpellRankLeaders")("Known Heal")
    equal(best, "Rank 1", "leader after independent evaluation")
    equal(count, 1, "cache size after independent evaluation")
end)

test("removing a learned spell clears its rank and action badge", function()
    local world = newWorld()
    world:addSpell(1, "Known Heal", 1, "Heals the target for 100.")
    world:addSpell(2, "Known Heal", 2, "Heals the target for 150.")
    world:learn(1)
    world:learn(2)
    world.state.actions[1] = 2
    local button = world:button("ActionButton1", 1)
    world:scan()
    equal(button.foreverRankBadge.shown, true, "initial badge")
    table.remove(world.state.book, 2)
    world:event("SPELLS_CHANGED")
    world:drainTimers()
    local _, _, maximum, _, count = world:private("GetSpellRankLeaders")("Known Heal")
    equal(maximum, "Rank 1", "maximum rank after removal")
    equal(count, 1, "rank count after removal")
    equal(button.foreverRankBadge.shown, false, "removed rank badge")
end)

test("Renew and Rejuvenation periodic healing includes eligible critical strikes", function()
    local world = newWorld()
    world.state.critChance = 100
    for _, spell in ipairs({{139, "Renew"}, {774, "Rejuvenation"}}) do
        world:addSpell(spell[1], spell[2], 1, "Heals the target for 100 over 15 sec.")
        local result = world:evaluate(spell[1])
        near(result.effectiveSingle, 150, spell[2] .. " critical output")
    end
    world.env.ForeverRankDB.includeCrit = false
    near(world:evaluate(139).effectiveSingle, 100, "crit toggle disabled")
end)

test("Tranquility channel healing uses duration and periodic critical chance", function()
    local world = newWorld()
    world.state.critChance = 100
    world:addSpell(740, "Tranquility", 1,
        "Heals nearby party members for 30 every 2 sec for 6 sec.", 100, {castMS = 0})
    local result = world:evaluate(740)
    near(result.effectiveSingle, 135, "Tranquility output")
    near(result.perCastSec, 22.5, "Tranquility channel throughput")
end)

test("known periodic crit families match higher ranks through localized base names", function()
    local world = newWorld({
        [139] = {name = "Renouveau", rank = "Rank 1", desc = "Heals the target for 100 over 15 sec.", cost = 100},
    })
    world.state.critChance = 100
    world:addSpell(6074, "Renouveau", 2, "Heals the target for 200 over 15 sec.")
    near(world:evaluate(6074).effectiveSingle, 300, "higher localized periodic rank")
end)

test("shields and ordinary damage-over-time effects do not gain periodic crit", function()
    local world = newWorld()
    world.state.critChance = 100
    world:addSpell(17, "Power Word: Shield", 1, "Absorbs 100 damage for 30 sec.")
    world:addSpell(172, "Corruption", 1, "Causes 100 Shadow damage over 18 sec.")
    near(world:evaluate(17).effectiveSingle, 100, "shield output")
    near(world:evaluate(172).effectiveSingle, 100, "non-critting periodic damage")
end)

test("school-specific zero power does not borrow another school's power", function()
    local world = newWorld()
    world.state.damage[3], world.state.damage[6] = 0, 200
    world:addSpell(1, "Fire Blast", 1, "Blasts the enemy for 100 Fire damage.")
    near(world:evaluate(1).effectiveSingle, 100, "Fire output with Shadow-only power")
    equal(world.state.bonusReads, 0, "spell-power lookups for already-scaled live total")
end)

local function changingRanks(world)
    world:addSpell(1, "Changing Heal", 1, function(state)
        return "Heals the target for " .. (100 + state.healing) .. "."
    end, 50)
    world:addSpell(2, "Changing Heal", 2, function(state)
        return "Heals the target for " .. (300 + state.healing) .. "."
    end, 200)
    world:learn(1)
    world:learn(2)
    world:scan()
    equal(world:private("GetSpellRankLeaders")("Changing Heal"), "Rank 1", "initial leader")
end

test("all ranks in one scan use the same critical-chance snapshot", function()
    local world = newWorld()
    world:addSpell(1, "Snapshot Heal", 1, "Heals the target for 100.")
    world:addSpell(2, "Snapshot Heal", 2, "Heals the target for 100.")
    world:learn(1)
    world:learn(2)
    world.state.critValues = {100, 0}
    world:scan()
    local ranks = world:private("rankCache")["Snapshot Heal"]
    near(ranks["Rank 1"].eff, 1.5, "Rank 1 snapshot")
    near(ranks["Rank 2"].eff, 1.5, "Rank 2 snapshot")
end)

test("a stat-change event refreshes every learned rank before comparison", function()
    local world = newWorld()
    changingRanks(world)
    world.state.healing = 500
    equal(world:registered("UNIT_STATS"), true, "stat event registration")
    world:event("UNIT_STATS", "player")
    world:drainTimers()
    local best, efficiency = world:private("GetSpellRankLeaders")("Changing Heal")
    equal(best, "Rank 1", "same-snapshot best rank")
    near(efficiency, 12, "same-snapshot leader efficiency")
end)

test("hovering during a queued refresh never updates only one cached rank", function()
    local world = newWorld()
    changingRanks(world)
    world.state.healing = 500
    world:event("UNIT_AURA", "player", {})
    world:tooltip(2)
    -- The visible comparison must either use the old complete snapshot or a new
    -- complete snapshot. Updating only Rank 2 would falsely make it the leader.
    equal(world:private("GetSpellRankLeaders")("Changing Heal"), "Rank 1", "leader during pending refresh")
    world:drainTimers()
    local best, efficiency = world:private("GetSpellRankLeaders")("Changing Heal")
    equal(best, "Rank 1", "leader after aura refresh")
    near(efficiency, 12, "updated leader efficiency")
end)

test("tooltip-only evaluation does not overwrite one rank with a different snapshot", function()
    local world = newWorld()
    changingRanks(world)
    world.state.healing = 500
    world:tooltip(2)
    equal(world:private("GetSpellRankLeaders")("Changing Heal"), "Rank 1", "leader after unannounced live tooltip change")
end)

test("other units' aura/stat events do not rescan the player's spellbook", function()
    local world = newWorld()
    changingRanks(world)
    local reads = world.state.descReads[1]
    world:event("UNIT_AURA", "target", {})
    world:event("UNIT_STATS", "target")
    world:drainTimers()
    equal(world.state.descReads[1], reads, "player description reads for target events")
end)

test("stat changes during combat refresh all ranks after combat ends", function()
    local world = newWorld()
    changingRanks(world)
    local reads = world.state.descReads[1]
    world.state.combat = true
    world.state.healing = 500
    world:event("UNIT_AURA", "player", {})
    world:drainTimers()
    equal(world.state.descReads[1], reads, "description reads in combat")
    world.state.combat = false
    world:event("PLAYER_REGEN_ENABLED")
    world:drainTimers()
    local best, efficiency = world:private("GetSpellRankLeaders")("Changing Heal")
    equal(best, "Rank 1", "leader after combat refresh")
    near(efficiency, 12, "leader efficiency after combat refresh")
end)

local function badgeRanks(world)
    world:addSpell(1, "Badge Heal", 1, "Heals the target for 100.", 50)
    world:addSpell(2, "Badge Heal", 2, "Heals the target for 150.", 200)
    world:learn(1)
    world:learn(2)
    world.state.actions[1], world.state.actions[13] = 1, 2
    local button = world:button("ActionButton1", 1)
    world:scan()
    assert(button.foreverRankBadge.text:find("R1", 1, true), "initial badge must show Rank 1")
    return button
end

test("action page changes replace badges on reused action buttons", function()
    local world = newWorld()
    local button = badgeRanks(world)
    equal(world:registered("ACTIONBAR_PAGE_CHANGED"), true, "page event registration")
    world:event("ACTIONBAR_PAGE_CHANGED")
    -- Native action-button handlers may reassign the action after this addon
    -- receives the event. A deferred refresh must see the final slot.
    button.action = 13
    world:drainTimers()
    assert(button.foreverRankBadge.text:find("R2", 1, true), "new page must show Rank 2")
    equal(button.foreverRankBadge.shown, true, "paged badge visibility")
end)

test("action changes to macros or empty slots hide previous spell badges", function()
    local world = newWorld()
    local button = badgeRanks(world)
    world.state.actions[1] = {type = "macro", id = 1}
    world:event("ACTIONBAR_SLOT_CHANGED", 1)
    world:drainTimers()
    equal(button.foreverRankBadge.shown, false, "macro badge")
    world.state.actions[1] = nil
    world:event("ACTIONBAR_SLOT_CHANGED", 1)
    world:drainTimers()
    equal(button.foreverRankBadge.shown, false, "empty action badge")
end)

test("combat page changes defer badge work until combat ends", function()
    local world = newWorld()
    local button = badgeRanks(world)
    world.state.combat = true
    button.action = 13
    world:event("ACTIONBAR_PAGE_CHANGED")
    world:drainTimers()
    assert(button.foreverRankBadge.text:find("R1", 1, true), "badge should not mutate in combat")
    world.state.combat = false
    world:event("PLAYER_REGEN_ENABLED")
    world:drainTimers()
    assert(button.foreverRankBadge.text:find("R2", 1, true), "post-combat badge must use current action")
end)


-- Bar addons ------------------------------------------------------------------

local function twoRanks(world)
    world:addSpell(1, "Badge Heal", 1, "Heals the target for 100.", 50)
    world:addSpell(2, "Badge Heal", 2, "Heals the target for 150.", 200)
    world:learn(1)
    world:learn(2)
end

test("LibActionButton bar buttons read their slot through GetAction", function()
    local world = newWorld(nil, function(w) w.lib = w:actionButtonLibrary() end)
    twoRanks(world)
    world.state.actions[13] = 2
    -- LibActionButton leaves button.action at 0 until the button's contents change.
    local button = world:button("PrimeBarsBar1Button1", 0, {getAction = function() return "action", 13 end})
    world.lib.buttons[button] = true
    world:event("PLAYER_LOGIN")
    world:scan()
    equal(button.foreverRankBadge and button.foreverRankBadge.shown, true, "PrimeBars badge")
    assert(button.foreverRankBadge.text:find("R2", 1, true), "PrimeBars badge must show Rank 2")
end)

test("buttons created or repaged after login report through LibActionButton callbacks", function()
    local world = newWorld(nil, function(w) w.lib = w:actionButtonLibrary() end)
    twoRanks(world)
    world.state.actions[1], world.state.actions[13] = 1, 2
    world:event("PLAYER_LOGIN")
    world:scan()
    local slot = 1
    local button = world:button(nil, 0, {getAction = function() return "action", slot end})
    world.lib:Fire("OnButtonCreated", button)
    world:drainTimers()
    assert(button.foreverRankBadge.text:find("R1", 1, true), "new unnamed button must show Rank 1")
    slot = 13
    world.lib:Fire("OnButtonUpdate", button)
    world:drainTimers()
    assert(button.foreverRankBadge.text:find("R2", 1, true), "repaged button must show Rank 2")
    slot = 14
    world.lib:Fire("OnButtonContentsChanged", button, "0", "action", 14)
    world:drainTimers()
    equal(button.foreverRankBadge.shown, false, "empty slot hides the badge")
end)

test("ElvUI's own LibActionButton copy is hooked too", function()
    local world = newWorld(nil, function(w) w.lib = w:actionButtonLibrary("LibActionButton-1.0-ElvUI") end)
    twoRanks(world)
    world.state.actions[25] = 1
    local button = world:button("ElvUI_Bar3Button1", 0, {getAction = function() return "action", 25 end})
    world.lib.buttons[button] = true
    world:event("PLAYER_LOGIN")
    world:scan()
    equal(button.foreverRankBadge and button.foreverRankBadge.shown, true, "ElvUI badge")
end)

test("spell-type library buttons badge their spell without an action slot", function()
    local world = newWorld(nil, function(w) w.lib = w:actionButtonLibrary() end)
    twoRanks(world)
    local button = world:button("BT4Button40", 0, {getAction = function() return "spell", 2 end})
    world.lib.buttons[button] = true
    world:event("PLAYER_LOGIN")
    world:scan()
    assert(button.foreverRankBadge.text:find("R2", 1, true), "spell button must show Rank 2")
end)

test("frame scans find bar addon buttons but skip pet, plain and forbidden frames", function()
    local world = newWorld()
    twoRanks(world)
    world.state.actions[1] = 1
    local bar = world:button("BT4Button1", 1, {frame = true})
    local pet = world:button("PetActionButton1", nil, {frame = true})
    local plain = world:button("SomeAddonButton1", 1, {frame = true, objectType = "Button"})
    local forbidden = world:button("ForbiddenButton1", 1, {frame = true, forbidden = true})
    local unnumbered = world:button("SomeAddonButton", 1, {frame = true})
    world:enumerate({forbidden, pet, plain, unnumbered, bar})
    world:event("PLAYER_ENTERING_WORLD")
    world:drainTimers()
    equal(bar.foreverRankBadge and bar.foreverRankBadge.shown, true, "frame-scanned bar badge")
    for label, button in pairs({pet = pet, plain = plain, forbidden = forbidden, unnumbered = unnumbered}) do
        equal(button.foreverRankBadge, nil, label .. " button badge")
    end
    world:slash("buttons")
    equal(world:printed("Tracking 1 action buttons: 0 on Blizzard's main bars, 0 from LibActionButton, "
        .. "1 from other bars. 1 hold a spell or a macro that casts one."), 1, "button report")
end)

test("button discovery during combat waits until combat ends", function()
    local world = newWorld()
    twoRanks(world)
    world:scan()
    world.state.actions[1] = 1
    local bar = world:button("PrimeBarsBar2Button1", 1, {frame = true})
    world:enumerate({bar})
    local enumerate, scans = world.env.EnumerateFrames, 0
    world.env.EnumerateFrames = function(current)
        if current == nil then scans = scans + 1 end
        return enumerate(current)
    end
    world.state.combat = true
    world:event("PLAYER_ENTERING_WORLD")
    world:drainTimers()
    equal(scans, 0, "no frame scan in combat")
    equal(bar.foreverRankBadge, nil, "no badge work in combat")
    world.state.combat = false
    world:event("PLAYER_REGEN_ENABLED")
    world:drainTimers()
    equal(bar.foreverRankBadge and bar.foreverRankBadge.shown, true, "badge after combat")
end)

test("one broken third-party button does not stop the other badges", function()
    local world = newWorld()
    twoRanks(world)
    world.state.actions[1] = 1
    local broken = world:button("BrokenBarButton1", 1, {frame = true, brokenFont = true})
    local bar = world:button("PrimeBarsBar1Button1", 1, {frame = true})
    world:enumerate({broken, bar})
    world:event("PLAYER_ENTERING_WORLD")
    world:drainTimers()
    equal(bar.foreverRankBadge and bar.foreverRankBadge.shown, true, "badge after a failing button")
end)

-- Macros ----------------------------------------------------------------------

test("macro tooltips with a nested spell block show rank metrics", function()
    local world = newWorld()
    twoRanks(world)
    world:scan()
    local tooltip = world:macroTooltip({type = 25, id = 4, lines = {
        {type = 19, tooltipType = 1, tooltipID = 1, leftText = "Badge Heal"},
    }})
    equal(tooltip.shown, true, "macro tooltip annotated")
    local text = tooltipText(tooltip)
    assert(text:find("ForeverRank", 1, true) and text:find("HPM", 1, true), "macro HPM line")
    assert(text:find("Peak Mana Efficiency", 1, true), "macro rank status")
end)

test("other macros use the spell the hovered button's macro casts", function()
    local world = newWorld()
    twoRanks(world)
    world:scan()
    world.env.GetMacroSpell = function(index) if index == 4 then return 2 end end
    world.state.actions[7] = {type = "macro", id = 4}
    local owner = world:button("ActionButton7", 7)
    local tooltip = world:macroTooltip({type = 25, id = 4, lines = {{leftText = "Heal Macro"}}}, owner)
    local text = tooltipText(tooltip)
    assert(text:find("Best Rank Known", 1, true) and text:find("Rank 1", 1, true), "macro best rank")
end)

test("non-spell macros and macros hovered in combat add nothing", function()
    local world = newWorld()
    twoRanks(world)
    world:scan()
    world.env.GetMacroSpell = function() return nil end
    world.state.actions[7] = {type = "macro", id = 5}
    local owner = world:button("ActionButton7", 7)
    equal(#world:macroTooltip({type = 25, id = 5, lines = {{leftText = "/dance"}}}, owner).lines, 0,
        "non-spell macro lines")
    world.state.combat = true
    equal(#world:macroTooltip({type = 25, id = 4, lines = {
        {type = 19, tooltipType = 1, tooltipID = 1},
    }}).lines, 0, "combat macro lines")
end)

-- Channels --------------------------------------------------------------------

test("channels outside the known families are read from the Channeled tooltip line", function()
    local world = newWorld()
    local description = "Ice shards pelt the target area doing 192 Frost damage over 8 sec."
    world:addSpell(500, "Frost Storm", 1, description, 100, {castMS = 0})
    world.state.tooltipLines[500] = {
        {leftText = "Frost Storm", rightText = "Rank 1"}, {leftText = "100 Mana", rightText = "30 yd range"},
        {leftText = "Channeled"}, {leftText = description},
    }
    local result = world:evaluate(500)
    near(result.perCastSec, 24, "channel throughput uses the channel duration")
    equal(result.isAoE, true, "target-area output is per target")
    local hover = tooltipText(world:tooltip(500, description, world.state.tooltipLines[500]))
    assert(hover:find("24.0/cast sec", 1, true), "hovered channel throughput")
    assert(hover:find("Output shown per target", 1, true), "hovered AoE note")
    -- The hovered tooltip alone is enough when headless tooltip data is unavailable.
    local stream = "Causes 90 Shadow damage over 3 sec."
    world:addSpell(503, "Mind Stream", 1, stream, 100, {castMS = 0})
    local tooltipInfo = world.env.C_TooltipInfo
    world.env.C_TooltipInfo = nil
    local streamHover = tooltipText(world:tooltip(503, stream, {
        {leftText = "Mind Stream"}, {leftText = "100 Mana"}, {leftText = "Channeled"}, {leftText = stream},
    }))
    assert(streamHover:find("30.0/cast sec", 1, true), "channel read from the hovered tooltip")
    world.env.C_TooltipInfo = tooltipInfo
    local rot = "Causes 192 Frost damage over 8 sec."
    world:addSpell(501, "Frost Rot", 1, rot, 100, {castMS = 0})
    world.state.tooltipLines[501] = {{leftText = "Frost Rot"}, {leftText = "100 Mana"}, {leftText = "Instant"}, {leftText = rot}}
    near(world:evaluate(501).perCastSec, 128, "an instant periodic spell costs a global cooldown")
end)

test("the client's localized Channeled label is honoured", function()
    local world = newWorld(nil, function(w) w.env.SPELL_CAST_CHANNELED = "Canalizado" end)
    local description = "Causes 100 Shadow damage over 5 sec."
    world:addSpell(502, "Shadow Stream", 1, description, 100, {castMS = 0})
    world.state.tooltipLines[502] = {{leftText = "Shadow Stream"}, {leftText = "100 Mana"},
        {leftText = "|cffffffffCanalizado|r"}, {leftText = description}}
    near(world:evaluate(502).perCastSec, 20, "localized channel label")
end)

test("Blizzard and Volley ranks are channels through their family IDs", function()
    local world = newWorld()
    world:addSpell(10, "Blizzard", 1, "Ice shards pelt the target area doing 192 Frost damage over 8 sec.", 320, {castMS = 0})
    world:addSpell(6141, "Blizzard", 2, "Ice shards pelt the target area doing 280 Frost damage over 8 sec.", 520, {castMS = 0})
    near(world:evaluate(6141).perCastSec, 35, "Blizzard rank 2 throughput")
    world:addSpell(1510, "Volley", 1,
        "Continuously fires a volley of ammo at the target area, causing 50 Arcane damage to enemy targets within 8 yards every 1.00 second for 6 sec.",
        200, {castMS = 0})
    local volley = world:evaluate(1510)
    near(volley.effectiveSingle, 300, "Volley output")
    near(volley.perCastSec, 50, "Volley throughput")
end)

-- Options, launchers and language ---------------------------------------------

test("options register as Blizzard settings and stay in step with slash commands", function()
    local world = newWorld(nil, function(w) w.settings = w:settingsAPI() end)
    local settings = world.settings
    equal(settings.registered and settings.registered.name, "ForeverRank", "registered settings category")
    equal(#settings.checkboxes, 3, "option checkbox count")
    equal(settings.checkboxes[1].key, "showBadges", "first option")
    equal(settings.checkboxes[2].key, "includeCrit", "second option")
    equal(settings.checkboxes[3].key, "showMinimapButton", "third option")
    equal(settings.values.showBadges.variable, "FOREVERRANK_SHOWBADGES", "setting variable")
    twoRanks(world)
    world.state.actions[1] = 1
    local button = world:button("ActionButton1", 1)
    world:scan()
    equal(button.foreverRankBadge.shown, true, "initial badge")
    settings.values.showBadges:SetValue(false)
    world:drainTimers()
    equal(button.foreverRankBadge.shown, false, "badge hidden from the options panel")
    world:slash("badges")
    world:drainTimers()
    equal(world.env.ForeverRankDB.showBadges, true, "slash command value")
    equal(settings.values.showBadges.notified, 1, "options panel notified")
    equal(button.foreverRankBadge.shown, true, "badge shown again")
    world:slash("options")
    equal(settings.opened, 77, "slash command opens the options")
end)

test("the options panel cannot open in combat", function()
    local world = newWorld(nil, function(w) w.settings = w:settingsAPI() end)
    world.state.combat = true
    world:slash("options")
    equal(world.settings.opened, nil, "options in combat")
    equal(world:printed("Options open out of combat."), 1, "combat explanation")
end)

test("the TOC's compartment hooks name real functions", function()
    if not io or not io.open then return end
    local file = io.open("ForeverRank.toc", "rb")
    if not file then return end
    local toc = file:read("*a")
    file:close()
    local world = newWorld()
    local found = 0
    for field, name in toc:gmatch("## (AddonCompartmentFunc%a*): (%S+)") do
        found = found + 1
        equal(type(world.env[name]), "function", field)
    end
    equal(found, 3, "compartment fields in the TOC")
    assert(toc:find("## IconTexture: ", 1, true), "compartment icon")
end)

test("the minimap button follows its option and the minimap's shape", function()
    local world = newWorld(nil, function(w) w:withMinimap(140, 140) end)
    world:event("PLAYER_LOGIN")
    local button = world.env.ForeverRankMinimapButton
    equal(button and button.shown, true, "minimap button shown by default")
    world:slash("minimap")
    equal(button.shown, false, "minimap button hidden")
    world:slash("minimap")
    equal(button.shown, true, "minimap button shown again")
    local offset = world:private("GetMinimapButtonOffset")
    local x, y = offset(0, 140, 140, "ROUND")
    near(x, 75, "round x")
    near(y, 0, "round y")
    x, y = offset(45, 140, 140, "SQUARE")
    near(x, 75, "square corner x")
    near(y, 75, "square corner y")
    x, y = offset(45, 140, 140, "CORNER-TOPRIGHT")
    near(x, 75 * math.cos(math.rad(45)), "rounded corner x")
    x, y = offset(135, 140, 140, "CORNER-TOPRIGHT")
    near(x, -75, "square corner beside a rounded one")
    near(y, 75, "square corner y beside a rounded one")
    x, y = offset(225, 140, 140, "SIDE-LEFT")
    near(x, 75 * math.cos(math.rad(225)), "rounded left side")
    x, y = offset(315, 140, 140, "TRICORNER-TOPLEFT")
    near(x, 75, "the one square corner of a tricorner")
    near(y, -75, "the one square corner of a tricorner y")
end)

test("no minimap button is made when the option is off or there is no minimap", function()
    local noMap = newWorld()
    noMap:event("PLAYER_LOGIN")
    equal(noMap.env.ForeverRankMinimapButton, nil, "no minimap")
    local world = newWorld(nil, function(w)
        w:withMinimap()
        w.env.ForeverRankDB = {showMinimapButton = false}
    end)
    world:event("PLAYER_LOGIN")
    equal(world.env.ForeverRankMinimapButton, nil, "minimap button option off")
end)

test("non-English clients get a one-time language notice", function()
    local world = newWorld(nil, function(w) w.env.GetLocale = function() return "esES" end end)
    world:event("PLAYER_LOGIN")
    equal(world:printed("(esES) is not supported yet"), 1, "login notice")
    world:event("PLAYER_LOGIN")
    equal(world:printed("(esES) is not supported yet"), 1, "notice is not repeated")
    world:slash("")
    equal(world:printed("No supported multi-rank"), 1, "empty summary")
    local english = newWorld(nil, function(w) w.env.GetLocale = function() return "enUS" end end)
    english:event("PLAYER_LOGIN")
    equal(english:printed("not supported yet"), 0, "no notice on English clients")
end)

test("saved settings from 0.3.x keep their values", function()
    local world = newWorld(nil, function(w) w.env.ForeverRankDB = {showBadges = false, includeCrit = false} end)
    local db = world.env.ForeverRankDB
    equal(db.showBadges, false, "badges stay off")
    equal(db.includeCrit, false, "crit stays off")
    equal(db.showMinimapButton, true, "new option default")
    equal(db.minimapAngle, 200, "default minimap angle")
end)

test("the addon only creates its documented globals", function()
    local world = strictWorld(function(w) w:withMinimap() end)
    world:event("PLAYER_LOGIN")
    world:slash("window")
    local allowed = {
        ForeverRankDB = true, SLASH_FOREVERRANK1 = true, SLASH_FOREVERRANK2 = true,
        ForeverRank_OnAddonCompartmentClick = true, ForeverRank_OnAddonCompartmentEnter = true,
        ForeverRank_OnAddonCompartmentLeave = true, ForeverRankMinimapButton = true,
        ForeverRankWindow = true,
    }
    for key in pairs(world.env) do
        if not world.preloadGlobals[key] then assert(allowed[key], "unexpected global: " .. tostring(key)) end
    end
end)


-- Instances -------------------------------------------------------------------

-- Outside, the game's tooltip cuts a low rank's spell power. Inside an instance it
-- leaves that cut out (state.inflated), so the low rank reads as the most efficient.
local function penalisedRanks(world)
    world:addSpell(1, "Touch", 1, function(state)
        return "Heals a friendly target for " .. (state.inflated and 260 or 60) .. "."
    end, 25)
    world:addSpell(4, "Touch", 4, "Heals a friendly target for 500.", 185)
    world:learn(1)
    world:learn(4)
end

local function touchLeaders(world)
    return world:private("GetSpellRankLeaders")("Touch")
end

-- Saved variables hold plain data only. Copying them is what a reload does.
local function reloaded(value)
    local kind = type(value)
    if kind == "table" then
        local copy = {}
        for key, item in pairs(value) do copy[reloaded(key)] = reloaded(item) end
        return copy
    end
    assert(kind == "number" or kind == "string" or kind == "boolean", "saved variables cannot hold a " .. kind)
    return value
end

local function startInside(saved)
    return function(world)
        world.env.ForeverRankDB = saved
        world.state.instance, world.state.inflated = true, true
    end
end

test("the best rank stays the same inside an instance", function()
    local world = newWorld()
    penalisedRanks(world)
    world.state.actions[1], world.state.actions[2] = 1, 4
    local low, high = world:button("ActionButton1", 1), world:button("ActionButton2", 2)
    world:scan()
    equal(touchLeaders(world), "Rank 4", "best rank outside")
    world:enterInstance()
    local best, efficiency = touchLeaders(world)
    equal(best, "Rank 4", "best rank inside the instance")
    near(efficiency, 500 / 185, "efficiency inside the instance")
    assert(low.foreverRankBadge.text:find("aaaaaa", 1, true), "the low rank keeps its grey badge")
    assert(high.foreverRankBadge.text:find("00ff00", 1, true), "the best rank keeps its green badge")
    local lowText = tooltipText(world:tooltip(1))
    assert(lowText:find("2.40", 1, true) and not lowText:find("10.40", 1, true), "low rank efficiency from outside")
    assert(lowText:find("Best Rank Known", 1, true) and lowText:find("Rank 4", 1, true), "low rank comparison")
    assert(lowText:find("Using values measured outside this instance.", 1, true), "note on the differing tooltip")
    local highText = tooltipText(world:tooltip(4))
    assert(highText:find("Peak Mana Efficiency", 1, true), "best rank status")
    assert(not highText:find("this instance", 1, true), "no note where the tooltip agrees")
    world:slash("")
    equal(world:printed("these are your values from outside it"), 1, "summary inside the instance")
    world:leaveInstance()
    equal(touchLeaders(world), "Rank 4", "best rank after leaving")
    assert(not tooltipText(world:tooltip(1)):find("this instance", 1, true), "no note outside")
    world:slash("")
    equal(world:printed("these are your values from outside it"), 1, "no instance line in the summary outside")
end)

test("the outside measurement survives a reload inside an instance", function()
    local first = newWorld()
    penalisedRanks(first)
    first:scan()
    local second = newWorld(nil, startInside(reloaded(first.env.ForeverRankDB)))
    penalisedRanks(second)
    second:event("PLAYER_ENTERING_WORLD", false, true)
    second:drainTimers()
    local best, efficiency, _, _, count = touchLeaders(second)
    equal(best, "Rank 4", "best rank after the reload")
    near(efficiency, 500 / 185, "efficiency after the reload")
    equal(count, 2, "ranks after the reload")
end)

test("without an outside measurement, instance readings are used and marked", function()
    local world = newWorld(nil, startInside(nil))
    penalisedRanks(world)
    world:scan()
    equal(touchLeaders(world), "Rank 1", "only instance readings exist")
    assert(tooltipText(world:tooltip(1)):find("Measured inside this instance.", 1, true), "marked reading")
    equal(world.env.ForeverRankDB.snapshot, nil, "instance readings are never saved")
    world:leaveInstance()
    equal(touchLeaders(world), "Rank 4", "best rank once measured outside")
    assert(not tooltipText(world:tooltip(1)):find("this instance", 1, true), "no note outside")
    world:enterInstance()
    equal(touchLeaders(world), "Rank 4", "the next instance uses the outside measurement")
end)

test("a spell that cannot be read outside keeps its last measurement for the next instance", function()
    local world = newWorld()
    penalisedRanks(world)
    world:scan()
    world.state.spells[4].cost = 0 -- a buff makes the next cast free
    world:event("UNIT_AURA", "player", {})
    world:drainTimers()
    local _, _, _, _, live = touchLeaders(world)
    equal(live, 1, "the unreadable rank leaves the live comparison")
    world:enterInstance()
    local best, _, _, _, kept = touchLeaders(world)
    equal(best, "Rank 4", "best rank from the last measurement")
    equal(kept, 2, "ranks kept for the instance")
end)

test("the crit option still applies to measurements kept from outside", function()
    local world = newWorld()
    penalisedRanks(world)
    world.state.critChance = 100
    world:scan()
    world.state.critChance, world.state.secret[55] = 55, true -- stats are hidden inside instances
    world:enterInstance()
    local _, withCrit = touchLeaders(world)
    near(withCrit, 750 / 185, "crit chance from outside")
    world:slash("crit")
    world:drainTimers()
    local _, withoutCrit = touchLeaders(world)
    near(withoutCrit, 500 / 185, "crit option off inside the instance")
    world:slash("crit")
    world:drainTimers()
    local _, again = touchLeaders(world)
    near(again, 750 / 185, "crit option back on")
end)

test("a saved snapshot from another format or language is ignored", function()
    local source = newWorld()
    penalisedRanks(source)
    source:scan()
    local spoilers = {
        ["another format"] = function(db) db.snapshot.format = 0 end,
        ["another language"] = function(db) db.snapshot.locale = "deDE" end,
        ["no spells"] = function(db) db.snapshot.spells = "none" end,
    }
    for label, spoil in pairs(spoilers) do
        local saved = reloaded(source.env.ForeverRankDB)
        spoil(saved)
        local world = newWorld(nil, startInside(saved))
        penalisedRanks(world)
        world:scan()
        equal(touchLeaders(world), "Rank 1", label)
    end
end)

test("a damaged saved measurement is read again and marked", function()
    local source = newWorld()
    penalisedRanks(source)
    source:scan()
    local spoilers = {
        ["a missing number"] = function(spells) spells[4].manaCost = nil end,
        ["a free spell"] = function(spells) spells[4].manaCost = 0 end,
        ["a negative amount"] = function(spells) spells[4].directAvg = -1 end,
        ["text for a rank number"] = function(spells) spells[4].rankNum = "four" end,
        ["no measurement"] = function(spells) spells[4] = "Rank 4" end,
    }
    for label, spoil in pairs(spoilers) do
        local saved = reloaded(source.env.ForeverRankDB)
        spoil(saved.snapshot.spells)
        local world = newWorld(nil, startInside(saved))
        penalisedRanks(world)
        world:scan()
        local _, _, _, _, count = touchLeaders(world)
        equal(count, 2, label .. ": ranks")
        assert(tooltipText(world:tooltip(4)):find("Measured inside this instance.", 1, true), label .. ": marked")
        assert(tooltipText(world:tooltip(1)):find("Using values measured outside", 1, true), label .. ": kept rank")
    end
end)

test("spells unlearned since the last measurement stay out of an instance's comparison", function()
    local world = newWorld()
    penalisedRanks(world)
    world:scan()
    table.remove(world.state.book, 2)
    world:enterInstance()
    local best, _, _, _, count = touchLeaders(world)
    equal(best, "Rank 1", "remaining rank")
    equal(count, 1, "ranks inside the instance")
end)

test("a map with addon restrictions counts as an instance", function()
    local world = newWorld(nil, function(w)
        w.env.Enum.AddOnRestrictionType = {Combat = 0, Map = 4}
        w.env.C_RestrictedActions = {IsAddOnRestrictionActive = function(kind)
            return kind == 4 and w.state.restrictedMap == true
        end}
    end)
    penalisedRanks(world)
    world:scan()
    world.state.restrictedMap, world.state.inflated = true, true
    world:event("UNIT_AURA", "player", {})
    world:drainTimers()
    equal(touchLeaders(world), "Rank 4", "best rank on the restricted map")
end)

test("spells are measured again when the map's addon restriction changes", function()
    local world = newWorld(nil, function(w)
        w.env.Enum.AddOnRestrictionType = {Combat = 0, Map = 4}
    end)
    penalisedRanks(world)
    world:scan()
    equal(world:registered("ADDON_RESTRICTION_STATE_CHANGED"), true, "restriction event registration")
    -- Tooltips that still read as they did inside the instance just after leaving it.
    world.state.inflated = true
    world:event("UNIT_AURA", "player", {})
    world:drainTimers()
    equal(touchLeaders(world), "Rank 1", "best rank read from the instance's numbers")
    world.state.inflated = false
    world:event("ADDON_RESTRICTION_STATE_CHANGED", 0, 0)
    world:drainTimers()
    equal(touchLeaders(world), "Rank 1", "a combat restriction measures nothing")
    world:event("ADDON_RESTRICTION_STATE_CHANGED", 4, 0)
    world:drainTimers()
    equal(touchLeaders(world), "Rank 4", "best rank once the map's restriction ended")
    near(world.env.ForeverRankDB.snapshot.spells[1].directAvg, 60, "saved measurement")
end)

test("a game build without the restriction event still loads", function()
    local world = newWorld(nil, function(w)
        local createFrame = w.env.CreateFrame
        w.env.CreateFrame = function(...)
            local frame = createFrame(...)
            local register = frame.RegisterEvent
            function frame:RegisterEvent(event)
                if event == "ADDON_RESTRICTION_STATE_CHANGED" then error("unknown event") end
                return register(self, event)
            end
            return frame
        end
    end)
    penalisedRanks(world)
    world:scan()
    equal(world:registered("ADDON_RESTRICTION_STATE_CHANGED"), false, "restriction event registration")
    equal(touchLeaders(world), "Rank 4", "best rank")
end)

test("nothing is measured between leaving one map and arriving on the next", function()
    local world = newWorld()
    penalisedRanks(world)
    world:scan()
    world:event("PLAYER_LEAVING_WORLD")
    world.state.inflated = true -- tooltips change before the client reports the instance
    world:event("UNIT_AURA", "player", {})
    world:drainTimers()
    near(world.env.ForeverRankDB.snapshot.spells[1].directAvg, 60, "saved measurement while zoning")
    world.state.instance = true
    world:event("PLAYER_ENTERING_WORLD", false, false)
    world:drainTimers()
    equal(touchLeaders(world), "Rank 4", "best rank after arriving")
end)

test("measuring resumes after a loading screen without an arrival event", function()
    local world = newWorld()
    penalisedRanks(world)
    world:scan()
    world:event("PLAYER_LEAVING_WORLD")
    world.state.spells[4].desc = "Heals a friendly target for 800."
    world:event("LOADING_SCREEN_DISABLED")
    world:drainTimers()
    local _, efficiency = touchLeaders(world)
    near(efficiency, 800 / 185, "efficiency measured after the loading screen")
end)

-- Macros, as this client reports them --------------------------------------------

-- The tooltip data of a #showtooltip macro: a nested block naming what it shows,
-- then that spell's own lines.
local function showTooltipMacro(spellID, name, rank, description)
    return {type = 25, id = 4, hasDynamicData = true, lines = {
        {type = 19, tooltipType = 1, tooltipID = spellID, leftText = "", lineIndex = 0},
        {type = 13, leftText = name, rightText = rank, lineIndex = 1},
        {type = 0, leftText = "50 Mana", rightText = "40 yd range", lineIndex = 2},
        {type = 0, leftText = "1.5 sec cast", rightText = "", lineIndex = 3},
        {type = 34, leftText = description, lineIndex = 4, wrapText = true},
    }}
end

test("macro buttons show the rank of the spell their macro casts", function()
    local world = newWorld()
    twoRanks(world)
    world.env.GetMacroSpell = function(macro) return (macro == 7 or macro == 1) and 1 or nil end
    world.state.actions[1] = {type = "macro", id = 2, subType = "spell"} -- this client names the spell
    world.state.actions[2] = {type = "macro", id = 7}                    -- clients without a subType name the macro
    world.state.actions[3] = {type = "macro", id = 1, subType = "item"}  -- an item's ID is not a spell's
    world.state.actions[4] = {type = "macro", id = 1, subType = "MACRO"}
    local buttons = {}
    for slot = 1, 4 do buttons[slot] = world:button("ActionButton" .. slot, slot) end
    world:scan()
    assert(buttons[1].foreverRankBadge.text:find("R2", 1, true), "named spell badge")
    assert(buttons[2].foreverRankBadge.text:find("R1", 1, true), "named macro badge")
    equal(buttons[3].foreverRankBadge, nil, "item macro badge")
    equal(buttons[4].foreverRankBadge, nil, "other macro badge")
    world:slash("buttons")
    equal(world:printed("2 hold a spell or a macro that casts one."), 1, "button report counts macros")
end)

test("a #showtooltip macro is read from its nested spell block", function()
    local world = newWorld()
    twoRanks(world)
    world:scan()
    local text = tooltipText(world:macroTooltip(
        showTooltipMacro(2, "Badge Heal", "Rank 2", "Heals the target for 150.")))
    assert(text:find("ForeverRank", 1, true) and text:find("0.75", 1, true), "macro efficiency")
    assert(text:find("Best Rank Known", 1, true) and text:find("Rank 1", 1, true), "macro comparison")
end)

test("a macro that shows an item is left alone", function()
    local world = newWorld()
    twoRanks(world)
    world:scan()
    world.state.actions[7] = {type = "macro", id = 1, subType = "spell"}
    local owner = world:button("ActionButton7", 7)
    local data = showTooltipMacro(1, "Hearthstone", nil, "Use: Returns you home.")
    data.lines[1].tooltipType = 0 -- an item whose ID is also a spell's
    equal(#world:macroTooltip(data, owner).lines, 0, "item macro lines")
end)

test("the hovered button names its macro's spell when the tooltip does not", function()
    local world = newWorld()
    twoRanks(world)
    world:scan()
    world.state.actions[7] = {type = "macro", id = 2, subType = "spell"}
    local owner = world:button("ActionButton7", 7)
    local text = tooltipText(world:macroTooltip(
        {type = 25, id = 9, lines = {{type = 0, leftText = "Heal Macro", lineIndex = 1}}}, owner))
    assert(text:find("0.75", 1, true), "efficiency of the macro's spell")
    assert(text:find("Best Rank Known", 1, true) and text:find("Rank 1", 1, true), "comparison for the macro's spell")
end)

test("a macro tooltip with hidden details is matched by its own text", function()
    local world = newWorld()
    twoRanks(world)
    world:scan()
    local hidden = {}
    world.state.secret[hidden] = true
    local data = showTooltipMacro(hidden, "Badge Heal", "Rank 2", "Heals the target for 150.")
    data.lines[1].tooltipType = hidden
    assert(tooltipText(world:macroTooltip(data)):find("0.75", 1, true), "spell matched by name and rank")
    data.lines[2].rightText = "Rank 1"
    assert(tooltipText(world:macroTooltip(data)):find("Peak Mana Efficiency", 1, true), "the named rank, not the highest")
    data.lines[2].rightText = nil
    assert(tooltipText(world:macroTooltip(data)):find("0.75", 1, true), "without a rank, the highest one")
    local unreadable = setmetatable({}, {__index = function() error("this frame cannot be read") end})
    assert(tooltipText(world:macroTooltip(data, unreadable)):find("0.75", 1, true), "an owner that cannot be read")
    data.lines[2].leftText = "Unknown Spell"
    equal(#world:macroTooltip(data).lines, 0, "a spell that is not learned")
    world.env.GetMacroSpell = function(macro) return macro == "MyHeal" and 1 or nil end
    local plain = {type = 25, id = 3, lines = {{type = 0, leftText = "MyHeal", lineIndex = 1}}}
    assert(tooltipText(world:macroTooltip(plain)):find("Peak Mana Efficiency", 1, true), "macro matched by its name")
end)

test("/frank debug describes the tooltip under the mouse", function()
    local world = newWorld(nil, function(w) w.tip = w:gameTooltip() end)
    twoRanks(world)
    world:scan()
    world:slash("debug")
    equal(world:printed("In combat: false. Inside an instance: false. Spells measured: 2, 0 of them outside"), 1, "state")
    equal(world:printed("No game tooltip is showing."), 1, "no tooltip")
    world.state.actions[7] = {type = "macro", id = 2, subType = "spell"}
    world.tip.owner = world:button("ActionButton7", 7, {frame = true})
    world.tip.data = showTooltipMacro(2, "Badge Heal", "Rank 2", "Heals the target for 150.")
    world.tip.shown = true
    world:slash("debug")
    equal(world:printed("Tooltip: type 25, id 4."), 1, "tooltip facts")
    equal(world:printed("Line 1: type 19, nested 1 / 2, text \"\" | \"nil\"."), 1, "nested block")
    equal(world:printed("Line 2: type 13, nested nil / nil, text \"Badge Heal\" | \"Rank 2\"."), 1, "name line")
    equal(world:printed("Owner: ActionButton7. Action: macro / 2 / spell."), 1, "owner action")
    equal(world:printed("Spell 2: Badge Heal Rank 2. Mana cost: 200. Description understood: true. "
        .. "Measured now: true. Stored: yes."), 1, "spell facts")
    local hidden = {}
    world.state.secret[hidden] = true
    world.tip.data.id, world.tip.data.lines[1].tooltipID = hidden, hidden
    world:slash("debug")
    equal(world:printed("Tooltip: type 25, id <hidden>."), 1, "hidden id")
    equal(world:printed("nested 1 / <hidden>"), 1, "hidden nested id")
    equal(world:printed("Spell 2: Badge Heal Rank 2."), 2, "spell still found through the button")
    equal(world:printed("Debug stopped"), 0, "hidden values raise no error")
    world.tip.GetOwner = function() error("forbidden frame") end
    world:slash("debug")
    equal(world:printed("Debug stopped"), 1, "errors are reported instead of raised")
end)

test("resurrections, fears and buffs are not compared as heals or damage", function()
    local world = newWorld()
    local values = world:private("ParseSpellValues")
    equal(values("Brings a dead player back to life with 1100 health and 1150 mana. Cannot be cast when in combat."),
        nil, "Resurrection")
    equal(values("Returns the spirit to the body, restoring a dead target to life with 400 health and 700 mana."),
        nil, "Ancestral Spirit")
    equal(values("The caster lets out a psychic scream, causing 5 enemies within 8 yards to flee for 8 sec. "
        .. "Damage caused may interrupt the effect."), nil, "Psychic Scream")
    equal(values("Howl, causing 5 enemies within 10 yds to flee in terror for 6 sec. Damage caused may interrupt the effect."),
        nil, "Howl of Terror")
    -- Counts and distances beside a real amount change nothing.
    parse(world, "Deals 100 Fire damage to up to 3 targets within 10 yards.", "DIRECT", 100, 0)
    parse(world, "Heals up to 5 party members within 30 yards for 100 to 120.", "DIRECT", 110, 0)
    parse(world, "Strikes 3 enemies, causing 80 Nature damage.", "DIRECT", 80, 0)
    -- Named spells are left out whatever their text says, on every rank.
    world:addSpell(588, "Inner Fire", 1, "Deals 100 Fire damage.", 20)
    world:addSpell(7128, "Inner Fire", 2, "Deals 200 Fire damage.", 30)
    world:addSpell(133, "Fireball", 1, "Deals 100 Fire damage.", 20)
    world:learn(588)
    world:learn(7128)
    world:learn(133)
    world:scan()
    equal(#world:tooltip(588).lines, 0, "no tooltip lines on Inner Fire")
    equal(#world:tooltip(7128).lines, 0, "nor on its other ranks")
    equal(world:private("GetSpellRankLeaders")("Inner Fire"), nil, "Inner Fire is not ranked")
    assert(#world:tooltip(133).lines > 0, "a damage spell with the same text is still measured")
end)

test("Mana Burn counts the damage it deals, not the mana it destroys", function()
    local world = newWorld()
    parse(world, "Destroy 191 to 205 mana from a target. For each mana destroyed in this way, "
        .. "the target takes 0.5 Shadow damage.", "DIRECT", 99, 0)
end)

-- Rank window -------------------------------------------------------------------

local function plain(text)
    return (tostring(text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

local function windowRows(world)
    local window = assert(world.env.ForeverRankWindow, "the rank window does not exist")
    local visible = {}
    for _, row in ipairs(window.content.children) do
        if row.shown then visible[#visible + 1] = row end
    end
    return visible
end

local function rowText(row)
    local parts = {}
    local name = plain(row.name.text)
    if name ~= "" then parts[1] = plain(row.marker.text) .. " " .. name end
    for _, region in ipairs({row.title, row.label, row.cells[1], row.cells[2], row.cells[3], row.cells[4], row.summary}) do
        local text = plain(region.text)
        if text ~= "" then parts[#parts + 1] = text end
    end
    return table.concat(parts, " | ")
end

-- What the rank window shows, one string per visible line.
local function windowLines(world)
    local lines = {}
    for _, row in ipairs(windowRows(world)) do lines[#lines + 1] = rowText(row) end
    return lines
end

local function clickSpell(world, name)
    for _, row in ipairs(windowRows(world)) do
        if plain(row.name.text):sub(1, #name) == name then
            assert(row.mouse, name .. " does not take clicks")
            row.scripts.OnClick(row, "LeftButton")
            return
        end
    end
    error("the rank window has no line for " .. name)
end

local function windowChild(world, template, kind)
    for _, child in ipairs(world.env.ForeverRankWindow.children) do
        if child.template == template and (not kind or child.kind == kind) then return child end
    end
end

-- Touch: Rank 1 (60 for 25 mana) and Rank 4 (500 for 185). Bolt: two damage ranks.
-- Gift: a heal without ranks.
local function windowSpells(world)
    penalisedRanks(world)
    world:addSpell(7, "Bolt", 1, "Deals 100 Fire damage.", 50)
    world:addSpell(8, "Bolt", 2, "Deals 300 Fire damage.", 100)
    world:addSpell(9, "Gift", 1, "Heals the target for 90.", 30)
    world.state.spells[9].rank = ""
    world:learn(7)
    world:learn(8)
    world:learn(9)
end

test("the rank window lists every measured spell with its best rank", function()
    local world = strictWorld()
    windowSpells(world)
    world:slash("window")
    local window = world.env.ForeverRankWindow
    equal(window and window.shown, true, "window shown")
    equal(window.panelTitle, "ForeverRank", "window title")
    equal(window.strata, "HIGH", "window strata")
    equal(table.concat(windowLines(world), "\n"), table.concat({
        "Healing",
        "+ Gift | 3.00 HPM",
        "+ Touch | Best: Rank 4 (2.70 HPM)",
        "Damage",
        "+ Bolt | Best: Rank 2 (3.00 DPM)",
    }, "\n"), "window lines")
    equal(window.footer.text, "Green: best per mana. Gold: highest rank. Output includes estimated crits.", "footer")
    world:slash("crit")
    world:drainTimers()
    equal(window.footer.text, "Green: best per mana. Gold: highest rank.", "footer without crits")
    world:slash("crit")
    world:drainTimers()
    equal(window.content.height, 5 * 18, "content height")
    equal(window.scroll.scrollChild, window.content, "scroll child")
    equal(window.scroll.ScrollBar.hideIfUnscrollable, true, "the scroll bar hides while everything fits")
    world:slash("window")
    equal(window.shown, false, "the command closes the window again")
    world:slash("ranks")
    equal(window.shown, true, "and opens it again")
    equal(world.env.ForeverRankWindow, window, "one window")
    equal(world:printed("/frank window - Open or close the rank window"), 0, "help not printed")
    world:slash("help")
    equal(world:printed("/frank window - Open or close the rank window"), 1, "help names the command")
end)

test("clicking a spell shows its ranks, and the choice is kept with the character", function()
    local world = strictWorld()
    windowSpells(world)
    world:slash("window")
    clickSpell(world, "Touch")
    local lines = windowLines(world)
    equal(lines[3], "- Touch | Best: Rank 4 (2.70 HPM)", "opened spell")
    equal(lines[4], "Rank 1 | 25 | 60 | 2.40 | 40.0", "low rank")
    equal(lines[5], "Rank 4 | 185 | 500 | 2.70 | 333.3", "high rank")
    equal(lines[6], "Damage", "the next heading follows")
    local rows = windowRows(world)
    near(rows[5].bar.width, 56, "the best rank's bar")
    near(rows[4].bar.width, 56 * 2.4 / (500 / 185), "a weaker rank's bar")
    equal(rows[5].bar.shown, true, "rank lines show a bar")
    equal(rows[3].bar.shown, false, "spell lines show none")
    equal(rows[3].marker.text, "-", "an opened spell's marker")
    equal(rows[2].marker.text, "+", "a closed spell's marker")
    equal(rows[4].marker.text, "", "rank lines have no marker")
    equal(rows[5].marker.text, "", "nor does a line that showed a spell before")
    equal(rows[4].mouse, false, "rank lines take no clicks")
    equal(world.env.ForeverRankDB.window.expanded.Touch, true, "saved choice")
    clickSpell(world, "Gift")
    equal(windowLines(world)[3], "(no rank) | 30 | 90 | 3.00 | 60.0", "a spell without ranks has one line")

    -- A reload hands the saved variables back as plain data.
    local saved = reloaded(world.env.ForeverRankDB)
    local again = strictWorld(function(w) w.env.ForeverRankDB = saved end)
    windowSpells(again)
    again:slash("window")
    equal(windowLines(again)[3], "(no rank) | 30 | 90 | 3.00 | 60.0", "still open after a reload")
    equal(windowLines(again)[5], "Rank 1 | 25 | 60 | 2.40 | 40.0", "both spells still open")
    clickSpell(again, "Touch")
    clickSpell(again, "Gift")
    equal(#windowLines(again), 5, "closed again")
    equal(next(again.env.ForeverRankDB.window.expanded), nil, "no choices left")
end)

test("an opened spell lists its ranks lowest first", function()
    local world = strictWorld()
    for _, rank in ipairs({5, 2, 8, 1, 7, 3, 6, 4}) do
        world:addSpell(rank, "Ladder", rank, "Heals the target for " .. rank * 100 .. ".", rank * 40)
        world:learn(rank)
    end
    world:slash("window")
    clickSpell(world, "Ladder")
    local lines = windowLines(world)
    -- Equally efficient ranks: the higher one is the best, as on the badges.
    equal(lines[2], "- Ladder | Best: Rank 8 (2.50 HPM)", "spell line")
    for rank = 1, 8 do
        equal(lines[2 + rank]:match("^Rank (%d+) |"), tostring(rank), "line " .. rank)
    end
    equal(world:private("GetSpellRankLeaders")("Ladder"), "Rank 8", "the badges agree")
end)

test("rank lines use the badge colors", function()
    local world = strictWorld()
    twoRanks(world)
    world:slash("window")
    clickSpell(world, "Badge Heal")
    local rows = windowRows(world)
    equal(rows[3].label.text, "|cff00ff00Rank 1|r", "the most efficient rank is green")
    equal(rows[4].label.text, "|cffffd100Rank 2|r", "the highest rank is gold")
    near(rows[3].bar.color[2], 0.8, "the best rank's bar is green")
    near(rows[4].bar.width, 56 * 0.75 / 2, "the highest rank's bar")
    equal(rowText(rows[2]), "- Badge Heal | Best: Rank 1 (2.00 HPM)", "spell line")
end)

test("the rank window marks shields, combined effects and per-target output", function()
    local world = strictWorld()
    world:addSpell(17, "Power Word: Shield", 1, "Absorbs 200 damage for 30 sec.")
    world:addSpell(18, "Fireball", 1, "Causes 100 Fire damage and an additional 40 Fire damage over 12 sec.")
    world:addSpell(19, "Prayer", 1, "Heals nearby party members for 120.")
    world:learn(17)
    world:learn(18)
    world:learn(19)
    world:slash("window")
    equal(table.concat(windowLines(world), "\n"), table.concat({
        "Healing",
        "+ Power Word: Shield [Shield] | 2.00 HPM",
        "+ Prayer (per target) | 1.20 HPM",
        "Damage",
        "+ Fireball [Direct+Periodic] | 1.40 DPM",
    }, "\n"), "window lines")
end)

test("the rank window follows new measurements while it is open", function()
    local world = strictWorld()
    windowSpells(world)
    world:slash("window")
    clickSpell(world, "Touch")
    world.state.spells[4].desc = "Heals a friendly target for 800."
    world:event("UNIT_AURA", "player", {})
    world:drainTimers()
    equal(windowLines(world)[5], "Rank 4 | 185 | 800 | 4.32 | 533.3", "updated rank")
    world:slash("window")
    world.state.spells[4].desc = "Heals a friendly target for 500."
    world:event("UNIT_AURA", "player", {})
    world:drainTimers()
    equal(rowText(world.env.ForeverRankWindow.content.children[5]), "Rank 4 | 185 | 800 | 4.32 | 533.3",
        "a closed window is left alone")
    world:slash("window")
    equal(windowLines(world)[5], "Rank 4 | 185 | 500 | 2.70 | 333.3", "drawn again when it opens")
end)

test("the rank window opens in combat with the last measurement", function()
    local world = strictWorld()
    windowSpells(world)
    world:scan()
    world.state.combat = true
    world.state.spells[4].desc = "Heals a friendly target for 800."
    world:slash("window")
    local window = world.env.ForeverRankWindow
    equal(windowLines(world)[3], "+ Touch | Best: Rank 4 (2.70 HPM)", "values from before combat")
    equal(window.footer.text, "In combat: showing your last measurement. It updates after combat.", "combat footer")
    local close = assert(windowChild(world, "UIPanelCloseButtonDefaultAnchors"), "close button")
    close.scripts.OnClick(close, "LeftButton")
    equal(window.shown, false, "the close button works in combat")
    world.state.combat = false
    world:event("PLAYER_REGEN_ENABLED")
    world:drainTimers()
    world:slash("window")
    equal(windowLines(world)[3], "+ Touch | Best: Rank 4 (4.32 HPM)", "measured again after combat")
    assert(window.footer.text:find("Green: best per mana.", 1, true), "footer after combat")
end)

test("inside an instance the rank window shows the values from outside and says so", function()
    local world = strictWorld()
    penalisedRanks(world)
    world:scan()
    world:enterInstance()
    world:slash("window")
    equal(windowLines(world)[2], "+ Touch | Best: Rank 4 (2.70 HPM)", "best rank from outside")
    equal(world.env.ForeverRankWindow.footer.text, "Using values measured outside this instance.", "instance footer")
end)

test("the rank window explains an empty list", function()
    local world = strictWorld()
    world:slash("window")
    equal(#windowLines(world), 0, "no lines")
    equal(world.env.ForeverRankWindow.footer.text, "No supported healing or damage spells found yet.", "empty footer")
    local spanish = strictWorld(function(w) w.env.GetLocale = function() return "esES" end end)
    spanish:slash("window")
    assert(spanish.env.ForeverRankWindow.footer.text:find("(esES) is not supported yet", 1, true), "language footer")
    local fighting = strictWorld()
    penalisedRanks(fighting)
    fighting.state.combat = true
    fighting:slash("window")
    equal(fighting.env.ForeverRankWindow.footer.text,
        "Spells are measured out of combat. This list fills in after the fight.", "nothing measured before combat")
end)

test("the rank window stays where the player dragged it", function()
    local world = strictWorld()
    world:slash("window")
    local window = world.env.ForeverRankWindow
    local point, relativeTo = window:GetPoint(1)
    equal(point, "CENTER", "default point")
    equal(relativeTo, world.env.UIParent, "default anchor")
    window.scripts.OnDragStart(window, "LeftButton")
    -- Where the client leaves a frame the player has dragged.
    window.points = {{"TOPLEFT", nil, "TOPLEFT", 120, -80}}
    window.scripts.OnDragStop(window)
    equal(table.concat(world.env.ForeverRankDB.window.point, " "), "TOPLEFT TOPLEFT 120 -80", "saved position")

    local again = strictWorld(function(w) w.env.ForeverRankDB = reloaded(world.env.ForeverRankDB) end)
    again:slash("window")
    local x, y, relativePoint
    point, relativeTo, relativePoint, x, y = again.env.ForeverRankWindow:GetPoint(1)
    equal(table.concat({point, relativePoint, x, y}, " "), "TOPLEFT TOPLEFT 120 -80", "restored position")
    equal(relativeTo, again.env.UIParent, "restored anchor")
    equal(again.env.ForeverRankWindow:GetNumPoints(), 1, "one anchor")

    local damaged = strictWorld(function(w)
        w.env.ForeverRankDB = {window = {point = {"NOWHERE", "TOPLEFT", 1, 2}, expanded = "yes"}}
    end)
    damaged:slash("window")
    equal((damaged.env.ForeverRankWindow:GetPoint(1)), "CENTER", "an unusable saved position is ignored")
    equal(damaged.env.ForeverRankWindow:GetNumPoints(), 1, "one anchor after the fallback")
    equal(type(damaged.env.ForeverRankDB.window.expanded), "table", "unusable saved choices are reset")
    equal(damaged:printed("could not be opened"), 0, "the window still opens")
end)

test("closing a spell keeps the list inside its scroll range", function()
    local world = strictWorld()
    windowSpells(world)
    world:slash("window")
    local scroll = world.env.ForeverRankWindow.scroll
    scroll.height = 54
    clickSpell(world, "Touch")
    equal(world.env.ForeverRankWindow.content.height, 7 * 18, "seven lines")
    scroll:SetVerticalScroll(72)
    clickSpell(world, "Touch")
    equal(scroll.verticalScroll, 36, "scrolled back to the new end")
    scroll:SetVerticalScroll(10)
    clickSpell(world, "Bolt")
    equal(scroll.verticalScroll, 10, "opening a spell does not move the list")
end)

test("the rank window still works on a build without Blizzard's templates", function()
    local world = strictWorld(function(w)
        w.kit.missing.DefaultPanelTemplate = true
        w.kit.missing.UIPanelCloseButtonDefaultAnchors = true
        w.kit.missing.ScrollFrameTemplate = true
    end)
    windowSpells(world)
    world:slash("window")
    local window = world.env.ForeverRankWindow
    equal(world:printed("could not be opened"), 0, "no failure message")
    equal(#windowLines(world), 5, "lines")
    local title, background = false, false
    for _, region in ipairs(window.regions) do
        if region.text == "ForeverRank" then title = true end
        if region.kind == "Texture" and region.color and region.color[4] > 0.9 then background = true end
    end
    equal(title, true, "its own title")
    equal(background, true, "its own background")
    local close = assert(windowChild(world, nil, "Button"), "its own close button")
    close.scripts.OnClick(close, "LeftButton")
    equal(window.shown, false, "the close button closes it")
    world:slash("window")
    local scroll = window.scroll
    equal(scroll.mouseWheel, true, "mouse wheel enabled")
    scroll.height = 54
    clickSpell(world, "Touch")
    scroll.scripts.OnMouseWheel(scroll, -1)
    equal(scroll.verticalScroll, 54, "one wheel step down")
    scroll.scripts.OnMouseWheel(scroll, -1)
    equal(scroll.verticalScroll, 72, "the wheel stops at the end")
    scroll.scripts.OnMouseWheel(scroll, 1)
    scroll.scripts.OnMouseWheel(scroll, 1)
    equal(scroll.verticalScroll, 0, "and at the top")
end)

test("a rank window that cannot be built says so instead of raising an error", function()
    local world = strictWorld(function(w)
        w.kit.refuse = function(frameType) return frameType == "ScrollFrame" end
    end)
    world:slash("window")
    equal(world:printed("The rank window could not be opened"), 1, "failure message")
    equal(world.env.ForeverRankWindow.shown, false, "the unfinished window is hidden")
    equal(#world.env.UISpecialFrames, 0, "not listed for Escape")
    world.kit.refuse = nil
    world:slash("window")
    equal(world.env.ForeverRankWindow.shown, true, "a later try works")
    equal(world:printed("The rank window could not be opened"), 1, "no second message")
end)

test("a rank window that cannot be drawn does not stop the measurements", function()
    local world = strictWorld()
    world:slash("window")
    penalisedRanks(world)
    world.kit.refuse = function(frameType) return frameType == "Button" end
    world:event("UNIT_AURA", "player", {})
    world:drainTimers()
    equal(world:printed("The rank window could not be drawn"), 1, "the problem is reported")
    equal(touchLeaders(world), "Rank 4", "the scan finished")
    world:event("UNIT_AURA", "player", {})
    world:drainTimers()
    equal(world:printed("The rank window could not be drawn"), 1, "reported once")
    world.kit.refuse = nil
    world:event("UNIT_AURA", "player", {})
    world:drainTimers()
    equal(windowLines(world)[2], "+ Touch | Best: Rank 4 (2.70 HPM)", "drawn once it can be")
end)

test("Escape closes the rank window through the game's list of special frames", function()
    local world = strictWorld()
    world:slash("window")
    world:slash("window")
    world:slash("window")
    equal(#world.env.UISpecialFrames, 1, "listed once")
    equal(world.env[world.env.UISpecialFrames[1]], world.env.ForeverRankWindow, "the listed name leads to the window")
end)

test("the launchers open the rank window and the options", function()
    local world = strictWorld(function(w)
        w.settings = w:settingsAPI()
        w.tip = w:gameTooltip()
    end)
    local env = world.env
    env.ForeverRank_OnAddonCompartmentClick("ForeverRank", "LeftButton")
    equal(env.ForeverRankWindow and env.ForeverRankWindow.shown, true, "left click opens the rank window")
    env.ForeverRank_OnAddonCompartmentClick("ForeverRank", "LeftButton")
    equal(env.ForeverRankWindow.shown, false, "left click closes it again")
    equal(world.settings.opened, nil, "options stay closed")
    env.ForeverRank_OnAddonCompartmentClick("ForeverRank", "RightButton")
    equal(world.settings.opened, 77, "right click opens options")
    equal(env.ForeverRankWindow.shown, false, "right click leaves the window alone")
    local menuButton = {}
    env.ForeverRank_OnAddonCompartmentEnter("ForeverRank", menuButton)
    equal(world.tip.owner, menuButton, "compartment tooltip owner")
    equal(world.tip.shown, true, "compartment tooltip")
    equal(world.tip.lines[2][1], "Left-click: Rank window", "left click hint")
    equal(world.tip.lines[3][1], "Right-click: Options", "right click hint")
    env.ForeverRank_OnAddonCompartmentLeave("ForeverRank", menuButton)
    equal(world.tip.shown, false, "compartment tooltip hidden")
end)

test("the minimap button and the badges only use what the client's widgets have", function()
    local world = strictWorld(function(w)
        w:withMinimap(140, 140)
        w.tip = w:gameTooltip()
    end)
    twoRanks(world)
    world.state.actions[1] = 1
    local button = world.kit.new("CheckButton", "ActionButton1")
    button.action = 1
    world.env.ActionButton1 = button
    world:event("PLAYER_LOGIN")
    world:scan()
    local minimapButton = world.env.ForeverRankMinimapButton
    equal(minimapButton and minimapButton.shown, true, "minimap button")
    equal(minimapButton.strata, "MEDIUM", "minimap button strata")
    equal(#minimapButton.regions, 3, "minimap button textures")
    equal(button.foreverRankBadge and button.foreverRankBadge.text, "|cff00ff00R1|r", "badge on a strict button")
    minimapButton.scripts.OnEnter(minimapButton)
    equal(world.tip.lines[4][1], "Drag: Move this button", "minimap tooltip")
    minimapButton.scripts.OnClick(minimapButton, "LeftButton")
    equal(world.env.ForeverRankWindow and world.env.ForeverRankWindow.shown, true, "a click opens the rank window")
end)

local failures = 0
for _, entry in ipairs(tests) do
    local ok, err = pcall(entry.fn)
    if ok then
        print("PASS " .. entry.name)
    else
        failures = failures + 1
        print("FAIL " .. entry.name .. "\n  " .. tostring(err))
    end
end
print(string.format("Lua 5.1 regression checks: %d/%d passed.", #tests - failures, #tests))
print("Limits: mocked APIs cannot validate native tooltip values, event ordering, secrecy, taint, or gameplay.")
assert(failures == 0, tostring(failures) .. " regression check(s) failed")
return #tests
