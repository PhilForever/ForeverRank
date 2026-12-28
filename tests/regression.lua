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
-- ForeverRank_Shapes.lua, the file the client loads before ForeverRank.lua.
local shapesSource = FOREVERRANK_SHAPES_SOURCE
if not shapesSource then
    local file = assert(io.open("ForeverRank_Shapes.lua", "rb"))
    shapesSource = file:read("*a")
    file:close()
end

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
    -- The client's settings panel, as far as addons reach it. It refuses what the
    -- client refuses (Blizzard_Settings_Shared). options.dropdowns = false is a client
    -- without dropdowns, options.containers = false one that cannot list a dropdown's
    -- choices, and options.brokenDropdown makes building a dropdown raise an error.
    function world:settingsAPI(options)
        options = options or {}
        local settings = {checkboxes = {}, dropdowns = {}, controls = {}, values = {}}
        env.Settings = {
            VarType = {Boolean = "boolean", Number = "number", String = "string"},
            ControlType = {Radio = 1, Checkbox = 2},
            RegisterVerticalLayoutCategory = function(name)
                settings.category = {name = name, ID = 77, GetID = function(self) return self.ID end}
                return settings.category
            end,
            RegisterAddOnSetting = function(category, variable, key, tbl, varType, label, default)
                assert(category == settings.category, "setting category")
                assert(type(tbl) == "table" and tbl == env.ForeverRankDB, "saved variable table")
                assert(type(label) == "string", "a setting's name must be a string")
                assert(type(variable) == "string", "a setting's variable must be a string")
                assert(type(varType) == "string", "a setting's variable type must be a string")
                assert(type(default) == varType, "a setting's default must have its variable type")
                if tbl[key] == nil then tbl[key] = default end
                local setting = {variable = variable, key = key, tbl = tbl, varType = varType,
                    label = label, default = default, notified = 0}
                function setting:SetValueChangedCallback(fn) self.callback = fn end
                function setting:SetValue(value)
                    if self.tbl[self.key] ~= value then
                        assert(type(value) == self.varType, "SetValue requires the setting's variable type")
                        self.tbl[self.key] = value
                    end
                    if self.callback then self.callback(self, value) end
                end
                -- Redraws the setting's control, and tells the setting's callback as well.
                function setting:NotifyUpdate()
                    self.notified = self.notified + 1
                    if self.callback then self.callback(self, self.tbl[self.key]) end
                end
                settings.values[key] = setting
                return setting
            end,
            CreateCheckbox = function(category, setting, tooltip)
                assert(category == settings.category, "checkbox category")
                assert(setting.varType == "boolean", "a checkbox needs a boolean setting")
                settings.checkboxes[#settings.checkboxes + 1] = {key = setting.key, tooltip = tooltip}
                settings.controls[#settings.controls + 1] = setting.key
            end,
            RegisterAddOnCategory = function(category) settings.registered = category end,
            OpenToCategory = function(id) settings.opened = id end,
        }
        if options.dropdowns ~= false then
            env.Settings.CreateControlTextContainer = options.containers ~= false and function()
                local container = {data = {}}
                function container:Add(value, label, tooltip)
                    local choice = {text = label, label = label, tooltip = tooltip, value = value,
                        controlType = env.Settings.ControlType.Radio}
                    table.insert(self.data, choice)
                    return choice
                end
                function container:GetData() return self.data end
                return container
            end
            env.Settings.CreateDropdown = function(category, setting, choices, tooltip)
                assert(category == settings.category, "dropdown category")
                assert(choices ~= nil, "a dropdown needs its choices")
                if options.brokenDropdown then error("this client cannot build the dropdown") end
                local dropdown = {key = setting.key, tooltip = tooltip, setting = setting}
                -- The client asks for the choices again each time it draws the dropdown.
                function dropdown:choices()
                    local list = choices()
                    assert(type(list) == "table" and #list > 0, "a dropdown's choices must be a list")
                    for _, choice in ipairs(list) do
                        assert(choice.controlType == env.Settings.ControlType.Radio, "a choice of a single value")
                        assert(type(choice.label) == "string" and choice.text == choice.label, "a choice's label")
                        assert(type(choice.value) == setting.varType, "a choice's value must fit the setting")
                    end
                    return list
                end
                function dropdown:labels()
                    local labels = {}
                    for _, choice in ipairs(self:choices()) do labels[#labels + 1] = choice.label end
                    return table.concat(labels, ", ")
                end
                -- What the closed dropdown shows. A value that is none of the choices reads "Custom".
                function dropdown:selected()
                    for _, choice in ipairs(self:choices()) do
                        if choice.value == setting.tbl[setting.key] then return choice.label end
                    end
                    return "Custom"
                end
                function dropdown:choose(label)
                    for _, choice in ipairs(self:choices()) do
                        if choice.label == label then return setting:SetValue(choice.value) end
                    end
                    error("the dropdown has no choice named " .. tostring(label))
                end
                settings.dropdowns[#settings.dropdowns + 1] = dropdown
                settings.controls[#settings.controls + 1] = setting.key
                return dropdown
            end
        end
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
    -- world.addon is the table the client hands to every file of the addon; false hands it nothing.
    if world.addon == nil then world.addon = {} end
    chunk("ForeverRank", world.addon or nil)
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

-- What ForeverRank_Shapes.lua hands the addon, loaded as the client loads it.
local function shippedShapes()
    local addon = {}
    local chunk = assert(loadstring(shapesSource, "@ForeverRank_Shapes.lua"))
    setfenv(chunk, {})
    chunk("ForeverRank", addon)
    return addon.shapes
end

-- The client's own formats for durations of a minute and longer (GlobalStrings of build 71346).
local LONG_DURATIONS = {
    deDE = {"%.1F Min.", "%.1f |4Stunde:Stunden;", "%.1f |4Tag:Tage;"},
    esES = {"%.1F min", "%.1f |4hora:horas;", "%.1f |4día:días;"},
    esMX = {"%.1f min", "%.1f |4hora:horas;", "%.1f |4día:días;"},
    frFR = {"%.1f min", "%.1f |4heure:heures;", "%.1f |4jour:jours;"},
    ptBR = {"%.1f min", "%.1f |4hora:horas;", "%.1f |4dia:dias;"},
    ruRU = {"%.1f мин", "%.1f ч", "%.1f д"},
    koKR = {"%.1f분", "%.1f시간", "%.1f일"},
    zhCN = {"%.1f分钟", "%.1f小时", "%.1f天"},
    zhTW = {"%.1f分鐘", "%.1f|4小時:小時;", "%.1f|4天:天;"},
}

-- A client in another language. shapes is {[locale] = packed shapes}; without it
-- the world gets the shapes the addon ships.
local function localWorld(locale, shapes, setup)
    return newWorld(nil, function(w)
        w.env.GetLocale = function() return locale end
        local formats = LONG_DURATIONS[locale] or {}
        w.env.SPELL_DURATION_MIN, w.env.SPELL_DURATION_HOURS, w.env.SPELL_DURATION_DAYS =
            formats[1], formats[2], formats[3]
        w.addon = {shapes = shapes or shippedShapes()}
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

test("clients in a language without shapes get a one-time notice", function()
    local world = newWorld(nil, function(w) w.env.GetLocale = function() return "esES" end end)
    world:event("PLAYER_LOGIN")
    equal(world:printed("does not know your game language (esES) yet"), 1, "login notice")
    world:event("PLAYER_LOGIN")
    equal(world:printed("does not know your game language (esES) yet"), 1, "notice is not repeated")
    world:slash("")
    equal(world:printed("No supported multi-rank"), 1, "empty summary")
    equal(world:printed("does not know your game language (esES) yet"), 2, "the summary says why it is empty")
    for _, locale in ipairs({"enUS", "enGB", "enCN"}) do
        local english = newWorld(nil, function(w) w.env.GetLocale = function() return locale end end)
        english:event("PLAYER_LOGIN")
        english:slash("")
        equal(english:printed("game language"), 0, "no notice on English clients: " .. locale)
    end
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

test("measurements saved by a version that read spells differently are dropped", function()
    local totem = "Summons a Stoneskin Totem with 5 health at the feet of the caster.  The totem protects party members "
        .. "within 30 yards, reducing Physical damage taken by 4.  Lasts 5 min."
    -- What 0.5.0 saved for a shaman: the totem as a heal of its own 5 health.
    local source = newWorld()
    source:addSpell(1, "Heal", 1, "Heals the target for 5.", 30)
    source:learn(1)
    source:scan()
    local old = reloaded(source.env.ForeverRankDB)
    equal(old.snapshot.format, 2, "the format this version saves")
    old.snapshot.format = 1
    old.snapshot.spells[8071] = reloaded(old.snapshot.spells[1])
    local function shaman(setup)
        local world = newWorld(nil, setup)
        world:addSpell(8071, "Stoneskin Totem", 1, totem, 30)
        world:learn(8071)
        world:scan()
        return world
    end
    -- Outside, the totem cannot be measured any more, and its old entry is not carried along.
    local outside = shaman(function(w) w.env.ForeverRankDB = reloaded(old) end)
    equal(outside.env.ForeverRankDB.snapshot.spells[8071], nil, "not kept for the next instance")
    equal(outside.env.ForeverRankDB.snapshot.format, 2, "saved again in the new format")
    equal(#outside:tooltip(8071).lines, 0, "no totem lines outside")
    -- Inside an instance nothing of the old measurements is shown either.
    local inside = shaman(startInside(reloaded(old)))
    equal(#inside:tooltip(8071).lines, 0, "no totem lines inside an instance")
    equal(inside:private("spellResults")[8071], nil, "the old measurement is not used")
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
    equal(values("Brings a dead ally back to life, restoring 400 health and 700 mana."), nil, "a resurrection worded differently")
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

-- What a description's numbers are not ------------------------------------------
-- The descriptions are the game's own, with the numbers of one of the spell's ranks.

test("a totem's or a revived player's own health is not healing", function()
    local world = newWorld()
    local values = world:private("ParseSpellValues")
    local silent = {
        ["Stoneclaw Totem"] = "Summons a Stoneclaw Totem with 50 health at the feet of the caster for 15 sec that taunts "
            .. "creatures within 8 yards to attack it.",
        ["Earthbind Totem"] = "Summons an Earthbind Totem with 5 health at the feet of the caster for 45 sec that slows "
            .. "the movement speed of enemies within 10 yards.",
        ["Stoneskin Totem"] = "Summons a Stoneskin Totem with 5 health at the feet of the caster.  The totem protects party "
            .. "members within 30 yards, reducing Physical damage taken by 4.  Lasts 5 min.",
        ["Windwall Totem"] = "Summons a Windwall Totem with 5 health at the feet of the caster.  The totem protects party "
            .. "members within 30 yards, reducing ranged damage taken by 32.  Lasts 5 min.",
        ["Strength of Earth Totem"] = "Summons a Strength of Earth Totem with 5 health at the feet of the caster.  The totem "
            .. "increases the strength of party or raid members within 30 yards by 7.  Lasts 5 min.",
        ["Frost Resistance Totem"] = "Summons a Frost Resistance Totem with 5 health at the feet of the caster for 5 min.  "
            .. "The totem increases party and raid members' frost resistance by 30, if within 30 yards.",
        ["Windfury Totem"] = "Summons a Windfury Totem with 5 health at the feet of the caster. The totem enhances the melee "
            .. "attacks of all party or raid members within 30 yards.  Each main hand hit has a 20% chance of granting the "
            .. "attacker 1 extra attack with 95 extra melee attack power. Lasts 5 min.",
        ["Tremor Totem"] = "Summons a Tremor Totem with 5 health at the feet of the caster that shakes the ground around it, "
            .. "removing Fear, Charm and Sleep effects from party members within 30 yards.  Lasts 5 min.",
        ["Sentry Totem"] = "Summons an immobile Sentry Totem with 100 health at your feet for 5 min that allows vision of "
            .. "nearby area and warns of enemies that attack it.",
        ["Decoy Totem"] = "Summons a Decoy Totem for 10 sec with 5 health at the feet of the target that will redirect the "
            .. "next melee or ranged attack made against the target to the totem instead. The totem also grants the target "
            .. "immunity to movement impairing effects for 10 sec.",
        -- How often a totem attacks, or how long it keeps ticking, is not something these say.
        ["Searing Totem"] = "Summons a Searing Totem with 5 health at your feet for 30 sec that repeatedly attacks an enemy "
            .. "within 20 yards for 9 to 11 Fire damage.",
        ["Healing Stream Totem"] = "Summons a Healing Stream Totem with 5 health at the feet of the caster for 5 min that "
            .. "heals group members within 30 yards for 5 every 2 seconds.",
        ["Magma Totem"] = "Summons a Magma Totem with 5 health at the feet of the caster for 20 sec that causes 20 Fire "
            .. "damage to creatures within 8 yards every 2 seconds.",
        ["Create Soulstone"] = "Creates a Minor Soulstone.  The Soulstone can be used to store one target's soul.  If the "
            .. "target dies while their soul is stored, they will be able to resurrect with 400 health and 700 mana.\n\n"
            .. "Conjured items disappear if logged out for more than 15 minutes.",
    }
    for name, description in pairs(silent) do
        equal(values(description), nil, name)
    end
    -- A totem that names an amount per hit is read like the weapon enchant it gives, and as damage.
    local flametongue = parse(world, "Summons a Flametongue Totem with 5 health at the feet of the caster. The totem enchants "
        .. "all party or raid members' main-hand weapons with fire if they are within 30 yards. Each hit causes 6 to 22 "
        .. "additional Fire damage, based on the speed of the weapon. Slower weapons cause more fire damage per swing. "
        .. "Lasts 5 min.", "DIRECT", 14, 0)
    equal(flametongue.kind, "DAMAGE", "Flametongue Totem deals damage")
    -- A healthstone restores health when used; that amount is what the spell is for.
    local stone = parse(world, "Creates a Healthstone that can be used to instantly restore 500 health.\n\n"
        .. "Conjured items disappear if logged out for more than 15 minutes.", "DIRECT", 500, 0)
    equal(stone.kind, "HEAL", "Create Healthstone")
    -- No totem line reaches a tooltip or the rank comparison.
    world:addSpell(8071, "Stoneskin Totem", 1, silent["Stoneskin Totem"], 30)
    world:addSpell(8154, "Stoneskin Totem", 2, silent["Stoneskin Totem"], 60)
    world:learn(8071)
    world:learn(8154)
    world:scan()
    equal(#world:tooltip(8071).lines, 0, "no tooltip lines on a totem")
    equal(world:private("GetSpellRankLeaders")("Stoneskin Totem"), nil, "totems are not ranked")
end)

test("rates, passed-on damage and other side numbers are not amounts", function()
    local world = newWorld()
    local values = world:private("ParseSpellValues")
    local silent = {
        ["Demon Skin"] = "Protects the caster, increasing armor by 40 and increases health regeneration by 3 health per "
            .. "5 sec. for 30 min.",
        ["Demon Armor"] = "Protects the caster, increasing armor by 210, Shadow resistance by 3 and increases health "
            .. "regeneration by 7 health per 5 sec. for 30 min.",
        ["Blessing of Sacrifice"] = "Places a Blessing on the party member, transfering 45 damage taken per hit to the "
            .. "caster.  Lasts 30 sec.  Players may only have one Blessing on them per Paladin at any one time.",
        ["Feedback"] = "The priest becomes surrounded with anti-magic energy.  Any successful spell cast against the priest "
            .. "will burn 18 of the attacker's Mana, causing 1 Shadow damage for each point of Mana burned.  Lasts 15 sec.",
        ["Curse of the Elements"] = "Curses the target for 5 min, reducing Magic resistances by 30 and increases Magic "
            .. "damage taken by 4%. Only one Curse per Warlock can be active on any one target.",
        ["Divine Storm"] = "An instant weapon attack that causes 110% of weapon damage to up to 4 enemies within 8 yards.  "
            .. "The Divine Storm heals up to 3 party or raid members totaling 25% of the damage caused.",
        ["Hammer of the Righteous"] = "Hammer the current target and up to 3 additional nearby targets, causing Holy damage "
            .. "to each equal to 3 times the damage per second of your main hand weapon. Cooldown shared with Crusader Strike.",
        ["Inner Fire"] = "A burst of Holy energy fills the caster, increasing armor by 315.  Each melee or ranged damage hit "
            .. "against the priest will remove one charge.  Lasts 10 min or until 20 charges are used.",
        ["a number that ends its sentence"] = "Reduces the target's armor by 100.  Damage caused may interrupt the effect.",
        -- A long duration, as the game writes it for addons and as it draws it.
        ["Oath of Light, as addons get it"] = "Swear an Oath to protect target ally for 1 |4hour:hrs;, increasing the "
            .. "healing of your Holy Light on them by up to 220, your Flash of Light by up to 60, and your Holy Shock by up "
            .. "to 120. Only one Oath of Light may be sworn by the Paladin at any one time.",
        ["Oath of Light, as drawn"] = "Swear an Oath to protect target ally for 1 hour, increasing the healing of your Holy "
            .. "Light on them by up to 220, your Flash of Light by up to 60, and your Holy Shock by up to 120.",
        ["hours, abbreviated"] = "Protects the target ally for 2 hrs, increasing healing received by up to 220.",
        ["days"] = "Protects the target ally for 3 |4day:days;, increasing healing received by up to 220.",
    }
    for name, description in pairs(silent) do
        equal(values(description), nil, name)
    end
    -- Earth Shield heals; that its target gets "damaged" does not make it a damage spell.
    local shield = parse(world, "Protects the target with an earthen shield, reducing casting or channeling time lost when "
        .. "damaged by 30%  and causing attacks to heal the shielded target for 150.  This effect can only occur once every "
        .. "few seconds.  9 charges. Lasts 10 min.  Earth Shield can only be placed on one target at a time.", "DIRECT", 150, 0)
    equal(shield.kind, "HEAL", "Earth Shield")
    -- Amounts of damage with at most a school between number and word are still read.
    equal(parse(world, "Inflicts 5 damage and reduces the enemy target's movement speed by 50% for 10 sec.", "DIRECT", 5, 0).kind,
        "DAMAGE", "Wing Clip")
    parse(world, "Each strike adds 23 additional Fire damage.", "DIRECT", 23, 0)
    parse(world, "Each strike adds 23 extra Fire damage.", "DIRECT", 23, 0)
    parse(world, "Ice shards pelt the target area doing 200 Frost damage over 8 sec.", "PERIODIC", 0, 200, 8)
    parse(world, "Heals the target of 45 damage over 15 sec.", "PERIODIC", 0, 45, 15)
    parse(world, "Burns the enemy for 11 Fire damage and then an additional 20 Fire damage over 15 sec.", "HYBRID", 11, 20, 15)
    parse(world, "Consecrates the land beneath the Paladin, doing 24 Holy damage over 8 sec to enemies who enter the area.",
        "PERIODIC", 0, 24, 8)
    parse(world, "Reduces the target's armor by 100.  Then deals 40 Shadow damage.", "DIRECT", 40, 0)
    -- A buff that lasts hours next to a real amount leaves the amount alone.
    parse(world, "Heals the target for 80 and protects it for 2 |4hour:hrs;.", "DIRECT", 80, 0)
end)

test("a tick with its duration in the next sentence is multiplied out", function()
    local world = newWorld()
    local values = world:private("ParseSpellValues")
    local pet = parse(world, "Heals your pet 25 health every second while you focus.  Lasts 5 sec.", "PERIODIC", 0, 125, 5)
    equal(pet.kind, "HEAL", "Mend Pet")
    local drain = parse(world, "Transfers 10 health every 1 second from the target to the caster. Lasts 5 sec.",
        "PERIODIC", 0, 50, 5)
    equal(drain.kind, "DAMAGE", "Drain Life is what it takes from its target")
    equal(parse(world, "Transfers 10 health every second from the target to the caster.  Lasts 15 sec.",
        "PERIODIC", 0, 150, 15).kind, "DAMAGE", "Drain Life, later ranks")
    equal(parse(world, "Transfers 11 health from the target to the caster every 3 sec.  Lasts 30 sec.",
        "PERIODIC", 0, 110, 30).kind, "DAMAGE", "Siphon Life")
    local flame = parse(world, "Summons a spellfire flame that moves toward the target, leaving a trail of spellfire. "
        .. "This trail deals 20 Spellfire damage every second to nearby enemies. Lasts 10 sec.", "PERIODIC", 0, 200, 10)
    equal(flame.isAoE, true, "Living Flame burns everyone nearby")
    parse(world, "Deals 7 Fire damage every 3 sec.  Lasts 10 sec.", "PERIODIC", 0, 21, 10)
    equal(parse(world, "The Voidwalker consumes nearby shadows to bolster its form, recovering 325 health over 10 sec.  "
        .. "Cannot be used while in combat.", "PERIODIC", 0, 325, 10).kind, "HEAL", "Consume Shadows")
    -- Without a duration in seconds after it, a tick stays a tick and is left out.
    local silent = {
        ["Healing Rain"] = "Selects the area 15 yards around target player, and heals all of target player's party members "
            .. "within that area for 40 every second.",
        ["Hurricane"] = "Creates a violent storm in the target area causing 69 Nature damage to enemies every 1 sec, and "
            .. "increasing the time between attacks of enemies by 20%. Lasts 10. Druid must channel to maintain the spell.",
        ["minutes"] = "Heals your pet 25 health every second.  Lasts 2 min.",
        ["the duration first"] = "Lasts 8 sec.  Deals 5 Fire damage every second.",
        ["Hellfire"] = "Ignites the area surrounding the caster, causing 86 Fire damage to himself and 86 Fire damage to all "
            .. "nearby enemies every 1 sec.  Lasts 15 sec.",
        ["Drain Mana"] = "Transfers 44 Mana every 1 sec from the target to the caster. Lasts 5 sec.",
    }
    for name, description in pairs(silent) do
        equal(values(description), nil, name)
    end
    -- "Every few seconds" is not a schedule: Lightning Shield keeps its amount per charge.
    parse(world, "The caster is surrounded by 3 balls of lightning.  When a spell, melee or ranged attack hits the caster, "
        .. "the attacker will be struck for 13 Nature damage.  This expends one lightning ball.  Only one ball will fire "
        .. "every few seconds.  Lasts 10 min.", "DIRECT", 13, 0)
    -- Drain Life is a channel: its output per cast second is spread over its duration.
    world:addSpell(689, "Drain Life", 1, "Transfers 10 health every 1 second from the target to the caster. Lasts 5 sec.",
        55, {castMS = 0})
    local result = world:evaluate(689)
    equal(result.kind, "DAMAGE", "Drain Life is listed with the damage spells")
    equal(result.isChanneled, true, "Drain Life is channelled")
    near(result.perCastSec, 10, "50 damage over 5 seconds of channelling")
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
    assert(spanish.env.ForeverRankWindow.footer.text:find("does not know your game language (esES) yet", 1, true),
        "language footer")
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

-- Downranking limit ---------------------------------------------------------------

-- Wrath as a level 43 druid has it: the lower the rank, the more damage per mana.
-- Rank 1 1.60, Rank 2 1.13, Rank 3 0.84, Rank 4 0.81, Rank 5 0.70, Rank 6 0.74.
local WRATH = {{"15 to 17", 10}, {"21 to 24", 20}, {"31 to 36", 40}, {"38 to 43", 50}, {"46 to 52", 70}, {"56 to 63", 80}}
local function wrathRanks(world, known)
    for rank, values in ipairs(WRATH) do
        if not known or known[rank] then
            world:addSpell(rank, "Wrath", rank, "Causes " .. values[1] .. " Nature damage to the target.", values[2])
            world:learn(rank)
        end
    end
end

local function wrathLeaders(world)
    return world:private("GetSpellRankLeaders")("Wrath")
end

test("a downranking limit picks the best rank from the highest ranks only", function()
    local world = newWorld()
    wrathRanks(world)
    world:scan()
    local best, eff, highest, highestNum, count, lowest, limited = wrathLeaders(world)
    equal(best, "Rank 1", "without a limit the most mana-efficient rank is the best")
    near(eff, 1.6, "its efficiency")
    equal(lowest, 0, "every rank is in the running")
    equal(limited, false, "no rank is held back")
    for limit, rank in ipairs({"Rank 6", "Rank 4", "Rank 3", "Rank 2", "Rank 1"}) do
        world.env.ForeverRankDB.downrankLimit = limit
        best, eff, highest, highestNum, count, lowest, limited = wrathLeaders(world)
        equal(best, rank, "best rank with a limit of " .. limit)
        equal(highest, "Rank 6", "highest rank")
        equal(highestNum, 6, "highest rank number")
        equal(count, 6, "measured ranks")
        equal(lowest, 6 - limit, "lowest rank in the running")
        equal(limited, limit < 5, "whether a rank below the limit is more efficient")
    end
    near(eff, 1.6, "a limit that reaches Rank 1 finds it again")
    world.env.ForeverRankDB.downrankLimit = 2
    near(select(2, wrathLeaders(world)), 0.81, "efficiency of the best rank within the limit")
end)

test("the limit counts down from the highest rank a character knows", function()
    -- Ranks 3 to 5 were never trained.
    local world = newWorld()
    wrathRanks(world, {[1] = true, [2] = true, [6] = true})
    world.env.ForeverRankDB.downrankLimit = 2
    world:scan()
    equal((wrathLeaders(world)), "Rank 6", "Rank 2 is four ranks down")
    world.env.ForeverRankDB.downrankLimit = 3
    equal((wrathLeaders(world)), "Rank 6", "three ranks down reaches Rank 3, which is not known")
    world.env.ForeverRankDB.downrankLimit = 4
    equal((wrathLeaders(world)), "Rank 2", "four ranks down reaches Rank 2")
    -- Equally efficient ranks: the higher one is the best, with a limit as without.
    local ladder = newWorld()
    for rank = 1, 8 do
        ladder:addSpell(rank, "Ladder", rank, "Heals the target for " .. rank * 100 .. ".", rank * 40)
        ladder:learn(rank)
    end
    ladder.env.ForeverRankDB.downrankLimit = 3
    ladder:scan()
    local best, _, _, _, _, lowest, limited = ladder:private("GetSpellRankLeaders")("Ladder")
    equal(best, "Rank 8", "ties go to the higher rank")
    equal(lowest, 5, "lowest rank in the running")
    equal(limited, false, "no rank below the limit is more efficient")
    -- A spell with fewer ranks than the limit reaches.
    local short = newWorld()
    twoRanks(short)
    short.env.ForeverRankDB.downrankLimit = 5
    short:scan()
    equal((short:private("GetSpellRankLeaders")("Badge Heal")), "Rank 1", "all of a short spell's ranks stay in the running")
    equal((short:private("GetSpellRankLeaders")("Unknown Spell")), nil, "a spell that was never measured has no best rank")
    equal(select(6, short:private("GetSpellRankLeaders")("Unknown Spell")), 0, "and no lowest rank")
end)

test("with a limit the badges, tooltips and summary name the best rank within it", function()
    local world = newWorld()
    wrathRanks(world)
    world.state.actions[1], world.state.actions[2], world.state.actions[3] = 1, 4, 6
    local low, mid, top = world:button("ActionButton1", 1), world:button("ActionButton2", 2), world:button("ActionButton3", 3)
    world:scan()
    equal(low.foreverRankBadge.text, "|cff00ff00R1|r", "Rank 1 is the best rank at first")
    equal(mid.foreverRankBadge.text, "|cffaaaaaaR4|r", "Rank 4 is one of the others")
    equal(top.foreverRankBadge.text, "|cffffd100R6|r", "Rank 6 is the highest")
    local reads = world.state.critReads
    world:slash("limit 2")
    world:drainTimers()
    equal(world.env.ForeverRankDB.downrankLimit, 2, "saved limit")
    equal(world:printed("Downranking limit: 2 ranks. A spell's best rank is picked from your highest rank "
        .. "and the 2 below it."), 1, "confirmation")
    equal(world:printed("Change it with"), 0, "no instructions after a change")
    equal(world.state.critReads, reads, "nothing is measured again")
    equal(low.foreverRankBadge.text, "|cffaaaaaaR1|r", "Rank 1 is out of the running")
    equal(mid.foreverRankBadge.text, "|cff00ff00R4|r", "Rank 4 is the best rank now")
    equal(top.foreverRankBadge.text, "|cffffd100R6|r", "the highest rank stays gold")

    local text = tooltipText(world:tooltip(4))
    assert(text:find("Downrank Status:\n|cff00ff00Best Within Your Limit|r", 1, true), "best rank's tooltip: " .. text)
    assert(not text:find("Peak Mana Efficiency", 1, true), "Rank 4 is not the most efficient rank")
    for _, id in ipairs({1, 6}) do
        text = tooltipText(world:tooltip(id))
        assert(text:find("Best Rank Within Limit:\n|cffffd100Rank 4|r (0.81 DPM)", 1, true),
            "tooltip of Rank " .. id .. ": " .. text)
        assert(not text:find("Best Rank Known", 1, true), "the limit is named on Rank " .. id)
        assert(not text:find("Downrank Status", 1, true), "Rank " .. id .. " is not the best rank")
    end
    assert(tooltipText(world:tooltip(1)):find("|cffffffff1.60|r", 1, true), "Rank 1 still shows its own efficiency")

    world:slash("")
    equal(world:printed("Wrath|r: |cff00ff00Rank 4|r (0.81 DPM"), 1, "summary line")
    equal(world:printed("| Highest: |cffffd100Rank 6|r"), 1, "summary names the highest rank")
    equal(world:printed("  Downranking limit: 2 ranks."), 1, "summary names the limit")

    -- One rank down: the highest rank is the better of the two, though not the most efficient of all.
    world:slash("limit 1")
    world:drainTimers()
    equal(top.foreverRankBadge.text, "|cff00ff00R6|r", "the highest rank is the best rank")
    equal(mid.foreverRankBadge.text, "|cffaaaaaaR4|r", "Rank 4 is out of the running")
    assert(tooltipText(world:tooltip(6)):find("Downrank Status:\n|cff00ff00Best Within Your Limit|r", 1, true),
        "the highest rank within the limit")

    world:slash("limit off")
    world:drainTimers()
    equal(world.env.ForeverRankDB.downrankLimit, 0, "limit removed")
    equal(world:printed("Downranking limit: none. Any rank can be a spell's best rank."), 1, "confirmation")
    equal(low.foreverRankBadge.text, "|cff00ff00R1|r", "Rank 1 is the best rank again")
    assert(tooltipText(world:tooltip(1)):find("Downrank Status:\n|cff00ff00Peak Mana Efficiency|r", 1, true),
        "wording without a limit")
    assert(tooltipText(world:tooltip(6)):find("Best Rank Known:\n|cffffd100Rank 1|r (1.60 DPM)", 1, true),
        "other ranks without a limit")
    world.state.prints = {}
    world:slash("")
    equal(world:printed("Downranking limit"), 0, "the summary only mentions a limit that is set")
    equal(world:printed("Wrath|r: |cff00ff00Rank 1|r (1.60 DPM"), 1, "summary without a limit")
end)

test("a limit that holds no better rank back leaves the tooltip wording alone", function()
    local world = newWorld()
    -- Rank 1 is the most efficient of the two and one rank down is allowed.
    twoRanks(world)
    -- The highest rank is the most efficient: nothing below it matters.
    world:addSpell(11, "Touch", 1, "Heals a friendly target for 60.", 25)
    world:addSpell(14, "Touch", 4, "Heals a friendly target for 500.", 185)
    world:learn(11)
    world:learn(14)
    world.env.ForeverRankDB.downrankLimit = 1
    world:scan()
    assert(tooltipText(world:tooltip(1)):find("Downrank Status:\n|cff00ff00Peak Mana Efficiency|r", 1, true), "best rank")
    assert(tooltipText(world:tooltip(2)):find("Best Rank Known:\n|cffffd100Rank 1|r (2.00 HPM)", 1, true), "other rank")
    assert(tooltipText(world:tooltip(14)):find("Downrank Status:\n|cff00ff00Peak Mana Efficiency|r", 1, true),
        "a highest rank that is the most efficient")
    assert(tooltipText(world:tooltip(11)):find("Best Rank Known:\n|cffffd100Rank 4|r (2.70 HPM)", 1, true),
        "the rank below the limit names it")
end)

test("the options panel offers the downranking limit as a dropdown", function()
    local world = strictWorld(function(w) w.settings = w:settingsAPI() end)
    local settings = world.settings
    equal(table.concat(settings.controls, ", "), "showBadges, includeCrit, downrankLimit, showMinimapButton",
        "order of the options")
    equal(#settings.checkboxes, 3, "checkboxes")
    equal(#settings.dropdowns, 1, "dropdowns")
    local dropdown, setting = settings.dropdowns[1], settings.values.downrankLimit
    equal(dropdown.key, "downrankLimit", "dropdown setting")
    equal(setting.variable, "FOREVERRANK_DOWNRANKLIMIT", "setting variable")
    equal(setting.varType, "number", "setting type")
    equal(setting.default, 0, "setting default")
    equal(setting.label, "Downranking limit", "setting name")
    equal(settings.values.showBadges.varType, "boolean", "checkbox settings stay boolean")
    equal(dropdown:labels(), "No limit, 1 rank, 2 ranks, 3 ranks, 4 ranks, 5 ranks", "choices")
    equal(dropdown:selected(), "No limit", "the default choice")
    assert(dropdown.tooltip:find("With a limit of 2 ranks, the best rank is picked from your highest rank and the two below it.",
        1, true), "the tooltip explains the limit")

    wrathRanks(world)
    world.state.actions[1], world.state.actions[2] = 1, 4
    local low, mid = world:button("ActionButton1", 1), world:button("ActionButton2", 2)
    world:scan()
    world:slash("window")
    clickSpell(world, "Wrath")
    equal(windowLines(world)[2], "- Wrath | Best: Rank 1 (1.60 DPM)", "window before")
    local reads = world.state.critReads
    dropdown:choose("2 ranks")
    equal(world.env.ForeverRankDB.downrankLimit, 2, "saved choice")
    equal(windowLines(world)[2], "- Wrath | Best: Rank 4 (0.81 DPM)", "the open window follows at once")
    world:drainTimers()
    equal(mid.foreverRankBadge.text, "|cff00ff00R4|r", "the badges follow")
    equal(low.foreverRankBadge.text, "|cffaaaaaaR1|r", "Rank 1 lost its green badge")
    equal(world.state.critReads, reads, "nothing is measured again")

    world:slash("limit 3")
    equal(setting.notified, 1, "the panel is told about a slash command")
    equal(dropdown:selected(), "3 ranks", "and shows the new limit")
    equal(windowLines(world)[2], "- Wrath | Best: Rank 3 (0.84 DPM)", "the window follows the slash command")
    world:slash("limit none")
    equal(dropdown:selected(), "No limit", "no limit again")
    -- A value that is no limit at all, set past the addon, reads as no limit and is cleaned up.
    world.env.ForeverRankDB.downrankLimit = 2.5
    equal((wrathLeaders(world)), "Rank 1", "not a limit")
    world:slash("help")
    equal(world.env.ForeverRankDB.downrankLimit, 0, "cleaned up by the next command")
end)

test("a client without dropdowns keeps its checkboxes and the slash command", function()
    for label, options in pairs({missing = {dropdowns = false}, unlisted = {containers = false},
            broken = {brokenDropdown = true}}) do
        local world = newWorld(nil, function(w) w.settings = w:settingsAPI(options) end)
        local settings = world.settings
        equal(settings.registered and settings.registered.name, "ForeverRank", label .. ": options registered")
        equal(table.concat(settings.controls, ", "), "showBadges, includeCrit, showMinimapButton", label .. ": checkboxes")
        equal(#settings.dropdowns, 0, label .. ": no dropdown")
        -- A client that has no dropdowns is not asked for a setting it cannot show.
        equal(settings.values.downrankLimit ~= nil, label == "broken", label .. ": limit setting")
        wrathRanks(world)
        world:scan()
        world:slash("limit 2")
        equal((wrathLeaders(world)), "Rank 4", label .. ": the limit still works")
        world:slash("options")
        equal(settings.opened, 77, label .. ": the options still open")
        world:slash("badges")
        equal(settings.values.showBadges.notified, 1, label .. ": checkboxes stay in step")
    end
end)

test("a saved limit that is not a whole number of ranks from 0 to 5 means no limit", function()
    for _, saved in ipairs({-1, 6, 2.5, 0.5, "2", true}) do
        local world = newWorld(nil, function(w) w.env.ForeverRankDB = {downrankLimit = saved} end)
        equal(world.env.ForeverRankDB.downrankLimit, 0, "saved " .. tostring(saved))
    end
    for saved = 0, 5 do
        local world = newWorld(nil, function(w) w.env.ForeverRankDB = reloaded({downrankLimit = saved}) end)
        equal(world.env.ForeverRankDB.downrankLimit, saved, "a saved limit of " .. saved .. " is kept")
    end
    local world = newWorld(nil, function(w) w.env.ForeverRankDB = {showBadges = false} end)
    equal(world.env.ForeverRankDB.downrankLimit, 0, "settings from a version without the limit")
    equal(world.env.ForeverRankDB.showBadges, false, "keep their other values")
    wrathRanks(world)
    world:scan()
    equal((wrathLeaders(world)), "Rank 1", "and behave as before")
end)

test("/frank limit explains itself and refuses what is not a limit", function()
    local world = newWorld()
    world:slash("limit")
    equal(world:printed("Downranking limit: none. Any rank can be a spell's best rank."), 1, "current limit")
    equal(world:printed("Change it with /frank limit <0-5>, or in the options."), 1, "how to change it")
    world:slash("limit 1")
    equal(world.env.ForeverRankDB.downrankLimit, 1, "one rank")
    equal(world:printed("Downranking limit: 1 rank. A spell's best rank is picked from your highest rank "
        .. "and the one below it."), 1, "wording for one rank")
    for count, bad in ipairs({"6", "-1", "2.5", "two", "1e9", "ranks"}) do
        world:slash("limit " .. bad)
        equal(world.env.ForeverRankDB.downrankLimit, 1, "limit after " .. bad)
        equal(world:printed("The downranking limit is a number of ranks from 1 to 5, or 0 for no limit. "
            .. "For example: /frank limit 2"), count, "explanation after " .. bad)
    end
    equal(world:printed("Downranking limit: 1 rank."), 1, "a refused limit is not confirmed")
    world:slash("limit")
    equal(world:printed("Downranking limit: 1 rank."), 2, "the current limit on request")
    world:slash("downrank 5")
    equal(world.env.ForeverRankDB.downrankLimit, 5, "the other name of the command, and the largest limit")
    world:slash("  LIMIT   OFF")
    equal(world.env.ForeverRankDB.downrankLimit, 0, "off, in any case and spacing")
    world:slash("limit 3")
    world:slash("limit 0")
    equal(world.env.ForeverRankDB.downrankLimit, 0, "0 is no limit")
    world:slash("limit 4 ranks please")
    equal(world.env.ForeverRankDB.downrankLimit, 4, "words after the number are ignored")
    equal(world:printed("Peak Mana Efficiency Summary"), 0, "none of this prints the summary")
    world:slash("help")
    equal(world:printed("/frank limit <0-5> - How many ranks below your highest may be the best rank (0: no limit)"), 1,
        "help names the command")
    -- Bug reports about the best rank need to say which limit was set.
    world:slash("debug")
    equal(world:printed("0 of them outside this instance. Downranking limit: 4 ranks."), 1, "debug names the limit")
    world:slash("limit off")
    world:slash("debug")
    equal(world:printed("0 of them outside this instance. Downranking limit: none."), 1, "debug without a limit")
    equal(world:printed("Debug stopped"), 0, "no errors")
end)

test("the rank window greys out the ranks below the limit", function()
    local world = strictWorld()
    wrathRanks(world)
    world:slash("limit 2")
    world:slash("window")
    clickSpell(world, "Wrath")
    local window, rows = world.env.ForeverRankWindow, windowRows(world)
    equal(rowText(rows[2]), "- Wrath | Best: Rank 4 (0.81 DPM)", "spell line")
    equal(rowText(rows[3]), "Rank 1 | 10 | 16 | 1.60 | 10.7", "a rank below the limit keeps its numbers")
    equal(rows[3].label.text, "|cff808080Rank 1|r", "the most efficient rank is below the limit")
    equal(rows[5].label.text, "|cff808080Rank 3|r", "the last rank below the limit")
    equal(rows[6].label.text, "|cff00ff00Rank 4|r", "the best rank within the limit")
    equal(rows[7].label.text, "|cffffffffRank 5|r", "a rank within the limit")
    equal(rows[8].label.text, "|cffffd100Rank 6|r", "the highest rank")
    for column, text in ipairs({"10", "16", "1.60", "10.7"}) do
        equal(rows[3].cells[column].text, "|cff808080" .. text .. "|r", "greyed column " .. column)
    end
    equal(rows[6].cells[3].text, "0.81", "numbers within the limit are not greyed")
    near(rows[3].bar.width, 56, "bars still compare with the most efficient rank")
    near(rows[6].bar.width, 56 * 0.81 / 1.6, "the best rank's bar")
    near(rows[6].bar.color[2], 0.8, "the best rank's bar is green")
    near(rows[3].bar.color[1], 0.5, "a greyed rank's bar is grey")
    near(rows[3].bar.color[4], 0.35, "and faint")
    near(rows[7].bar.color[3], 0.7, "other bars keep their color")
    equal(window.limit.text, "Downranking limit: 2 ranks", "the window names the limit")
    equal(window.footer.text, "Green: best per mana. Gold: highest rank. Grey: below your limit.", "legend")

    world:slash("limit 1")
    rows = windowRows(world)
    equal(rows[8].label.text, "|cff00ff00Rank 6|r", "a highest rank that is the best is green")
    equal(rows[6].label.text, "|cff808080Rank 4|r", "Rank 4 is below the limit now")
    equal(window.limit.text, "Downranking limit: 1 rank", "one rank")

    world:slash("limit off")
    rows = windowRows(world)
    equal(window.limit.text, "", "no limit, no note")
    equal(rows[3].label.text, "|cff00ff00Rank 1|r", "Rank 1 is the best again")
    equal(rows[3].cells[3].text, "1.60", "and no longer greyed")
    equal(rows[4].label.text, "|cffffffffRank 2|r", "other ranks are white")
    near(rows[4].bar.color[3], 0.7, "with their usual bar")
    near(rows[8].bar.width, 56 * 0.74375 / 1.6, "bars as before")
    equal(window.footer.text, "Green: best per mana. Gold: highest rank. Output includes estimated crits.", "legend without a limit")
    -- A spell without ranks is never below a limit.
    world:addSpell(9, "Gift", 1, "Heals the target for 90.", 30)
    world.state.spells[9].rank = ""
    world:learn(9)
    world:slash("limit 2")
    world:scan()
    clickSpell(world, "Gift")
    rows = windowRows(world)
    equal(rowText(rows[2]), "- Gift | 3.00 HPM", "a spell without ranks")
    equal(rows[3].label.text, "|cff00ff00(no rank)|r", "its single line is its best")
    equal(rows[3].cells[3].text, "3.00", "and is not greyed")
end)

test("a limit set in combat reaches the badges after the fight", function()
    local world = newWorld()
    wrathRanks(world)
    world.state.actions[1], world.state.actions[2] = 1, 4
    local low, mid = world:button("ActionButton1", 1), world:button("ActionButton2", 2)
    world:scan()
    world.state.combat = true
    world:slash("limit 2")
    world:drainTimers()
    equal(world.env.ForeverRankDB.downrankLimit, 2, "saved at once")
    equal(world:printed("Downranking limit: 2 ranks."), 1, "confirmed at once")
    equal(low.foreverRankBadge.text, "|cff00ff00R1|r", "badges are left alone in combat")
    world.state.combat = false
    world:event("PLAYER_REGEN_ENABLED")
    world:drainTimers()
    equal(mid.foreverRankBadge.text, "|cff00ff00R4|r", "the best rank within the limit after combat")
    equal(low.foreverRankBadge.text, "|cffaaaaaaR1|r", "Rank 1 after combat")
end)

test("the limit also applies to measurements kept from outside an instance", function()
    local world = newWorld()
    wrathRanks(world)
    world:scan()
    world:slash("limit 2")
    world:enterInstance()
    equal((wrathLeaders(world)), "Rank 4", "inside")
    local text = tooltipText(world:tooltip(6))
    assert(text:find("Best Rank Within Limit:\n|cffffd100Rank 4|r (0.81 DPM)", 1, true), "tooltip inside: " .. text)
    world:slash("limit off")
    equal((wrathLeaders(world)), "Rank 1", "and without the limit")
end)

-- Other client languages ---------------------------------------------------------
-- The sample descriptions are the client's own text: Flash of Light as captured
-- from the game in each language, the others as the build's templates read with
-- the spells' numbers.

local function numbersOf(world, text)
    local values, marks = world:private("ReadNumbers")(text)
    return table.concat(values, " "), marks
end

test("numbers are read in every notation the client's languages use", function()
    local world = localWorld("deDE")
    local function check(text, values, marks)
        local gotValues, gotMarks = numbersOf(world, text)
        equal(gotValues, values, "numbers in: " .. text)
        equal(gotMarks, marks, "marks in: " .. text)
    end
    check("Heilt ein befreundetes Ziel um 67 bis 76 Punkt(e).", "67 76", "nn")
    check("대상의 생명력을 67~76만큼", "67 76", "nn")
    check("恢复67到76点生命值。", "67 76", "nn")
    check("на 67 - 76 ед.", "67 76", "nn")
    check("Wirken in 1,5 Sek.", "1.5", "n")
    check("1.5 sec cast", "1.5", "n")
    check("0,25 Punkte", "0.25", "n")
    check("um 1.234 bis 2.345.678 Punkte", "1234 2345678", "nn")
    check("for 1,234 to 2,345,678 damage", "1234 2345678", "nn")
    check("de 1\194\160234 points", "1234", "n")
    check("de 1\226\128\175234 points", "1234", "n")
    check("de 1 234 points", "1 234", "nn")
    check("12345,678", "12345 678", "nn")
    check("1,2345", "1 2345", "nn")
    check("um 40% für 5 Sek.", "40 5", "%n")
    check("de 40 % pendant 5 s", "40 5", "%n")
    check("de 40\194\160% pendant 5 s", "40 5", "%n")
    check("de 40\226\128\175% pendant 5 s", "40 5", "%n")
    check("降低40％，持续5秒", "40 5", "%n")
    check("Heilt um 100. Dauert 5 Sek.", "100 5", "nn")
    check("Heilt um 100.5 Sek.", "100.5", "n")
    check("|cffffffff12|r von |cff00ff0034|r", "12 34", "nn")
    check("|cnCOLOR_2:12|r Punkte", "12", "n")
    check("|TInterface\\Icons\\Spell_Holy_Heal02:16|t 5 Punkte", "5", "n")
    check("|Hspell:19939|h[Lichtblitz]|h heilt um 5", "5", "n")
    -- Grammar marks are still in the text when an addon reads it; the client resolves them when drawing.
    check("H\195\164lt 2 |4Stunde:Stunden; lang an und heilt um 5", "2 5", "nn")
    check("\208\154\208\190\208\188\208\191\208\187\208\181\208\186\209\130 (2 |4\208\176:\208\177:\208\178;): +22", "2 22", "nn")
    check("9\235\182\132|1\236\157\180;\234\176\128; \236\167\128\235\130\152\235\169\180 5", "9 5", "nn")
    check("inflige 5 points |2 d\195\169g\195\162ts", "5", "n")
    check("\208\189\208\176\208\189\208\190\209\129\208\184\209\130 |3-6(\209\131\209\128\208\190\208\189) 7", "7", "n")
    check("Keine Zahlen.", "", "")
end)

local FLASH_OF_LIGHT = {
    deDE = "Heilt ein befreundetes Ziel um 67 bis 76 Punkt(e).",
    esES = "Cura un objetivo amigo en 67 a 76 p.",
    esMX = "Sana un objetivo amistoso en 67 a 76 p.",
    frFR = "Rend 67 à 76 points de vie à une cible alliée.",
    ptBR = "Cura 67 a 76 pontos de vida de um alvo aliado.",
    ruRU = "Исцеление дружественной цели на 67 - 76 ед.",
    koKR = "대상의 생명력을 67~76만큼 회복시킵니다.",
    zhCN = "治疗友方目标，恢复67到76点生命值。",
    zhTW = "治療友方目標，恢復67到76點生命力。",
}
local RANK_TWO = {deDE = "Rang 2", esES = "Rango 2", esMX = "Rango 2", frFR = "Rang 2", ptBR = "Grau 2",
    ruRU = "Уровень 2", koKR = "2 레벨", zhCN = "等级 2", zhTW = "等級 2"}

test("Flash of Light as the game shows it is read in every language", function()
    for locale, description in pairs(FLASH_OF_LIGHT) do
        local world = localWorld(locale)
        local parsed = assert(world:private("ParseSpellValues")(description, 19939), "not read in " .. locale)
        equal(parsed.kind, "HEAL", "kind in " .. locale)
        equal(parsed.mode, "DIRECT", "mode in " .. locale)
        near(parsed.directAvg, 71.5, "amount in " .. locale)
        equal(parsed.dotAvg, 0, "no periodic part in " .. locale)
        -- The whole way: spell book, rank, cost, tooltip.
        world:addSpell(19939, "Flash", 2, description, 50)
        world.state.spells[19939].rank = RANK_TWO[locale]
        world:learn(19939)
        world:scan()
        local result = world:evaluate(19939)
        equal(result.rankNum, 2, "rank number in " .. locale)
        near(result.basePerMana, 1.43, "healing per mana in " .. locale)
        local text = tooltipText(world:tooltip(19939))
        assert(text:find("ForeverRank", 1, true) and text:find("1.43", 1, true), "tooltip in " .. locale .. ": " .. text)
        world:event("PLAYER_LOGIN")
        equal(world:printed("game language"), 0, "no language notice in " .. locale)
    end
end)

test("each language's word order is followed", function()
    local renew = {
        deDE = "Heilt das Ziel 15 Sek. lang um 45 Schadenspunkt(e).",
        esES = "Cura el objetivo en 45 p. de daño durante 15 s.",
        frFR = "Rend 45 points de vie à la cible en 15 s.",
        ruRU = "Излечение цели на 45 ед. в течение 15 сек.",
        koKR = "15초에 걸쳐 대상의 생명력을 총 45만큼 회복시킵니다.",
        zhCN = "治疗目标，在15秒内恢复总计45点生命值。",
    }
    for locale, description in pairs(renew) do
        local parsed = assert(localWorld(locale):private("ParseSpellValues")(description, 139), "Renew in " .. locale)
        equal(parsed.kind .. " " .. parsed.mode, "HEAL PERIODIC", "Renew in " .. locale)
        equal(parsed.dotAvg, 45, "Renew's total in " .. locale)
        equal(parsed.duration, 15, "Renew's duration in " .. locale)
        equal(parsed.directAvg, 0, "Renew has no direct part in " .. locale)
    end
    local german = localWorld("deDE"):private("ParseSpellValues")
    local regrowth = assert(german("Heilt ein befreundetes Ziel um 89 bis 103 und über 21 Sek. um weitere 91.", 8936))
    equal(regrowth.mode, "HYBRID", "Regrowth")
    equal(regrowth.directAvg, 96, "Regrowth's direct part")
    equal(regrowth.dotAvg, 91, "Regrowth's periodic part")
    equal(regrowth.duration, 21, "Regrowth's duration")
    local fireball = assert(german("Schleudert eine glühende Kugel hinaus, die 15 bis 23 Punkt(e) Feuerschaden sowie 4 Sek. "
        .. "lang 2 Punkt(e) zusätzlichen Feuerschaden verursacht.", 133))
    equal(fireball.kind .. " " .. fireball.mode, "DAMAGE HYBRID", "Fireball")
    equal(fireball.directAvg, 19, "Fireball's direct part")
    equal(fireball.dotAvg, 2, "Fireball's periodic part")
    equal(fireball.duration, 4, "Fireball's duration")
    local burn = assert(german("Entzieht dem Ziel 199 bis 211 Punkte Mana. Für jeden auf diese Weise entzogenen "
        .. "Manapunkt erleidet das Ziel 0,5 Punkte Schattenschaden.", 8129))
    equal(burn.kind, "DAMAGE", "Mana Burn")
    near(burn.directAvg, 102.5, "Mana Burn deals half of what it drains")
    local shield = assert(german("Nutzt die Seelenkraft des Gruppenmitglieds zum Abschirmen und absorbiert dabei 48 Punkt(e) "
        .. "Schaden. Hält 30 Sek. lang an. Nachdem das Ziel einmal abgeschirmt wurde, kann es 15 Sek. lang nicht "
        .. "wieder abgeschirmt werden.", 17))
    equal(shield.kind .. " " .. shield.mode, "HEAL ABSORB", "Power Word: Shield")
    equal(shield.directAvg, 48, "the shield's size")
end)

test("periodic amounts given per tick are multiplied out", function()
    local german = localWorld("deDE"):private("ParseSpellValues")
    local tranquility = assert(german("Regeneriert 10 Sek. lang alle 2 Sek. 91 Gesundheit aller Gruppenmitglieder "
        .. "innerhalb von 20 Metern. Der Druide muss diesen Zauber kanalisieren, um ihn aufrechtzuerhalten.", 740))
    equal(tranquility.kind .. " " .. tranquility.mode, "HEAL PERIODIC", "Tranquility")
    equal(tranquility.dotAvg, 455, "five ticks of 91")
    equal(tranquility.duration, 10, "Tranquility's duration")
    equal(tranquility.isChanneled, true, "Tranquility is channelled")
    equal(tranquility.isAoE, true, "Tranquility heals the party")
    local french = localWorld("frFR"):private("ParseSpellValues")
    local missiles = assert(french("Lance des projectiles des arcanes sur l'ennemi et inflige 25 points de dégâts "
        .. "des Arcanes toutes les secondes pendant 3 s.", 5143))
    equal(missiles.kind .. " " .. missiles.mode, "DAMAGE PERIODIC", "Arcane Missiles")
    equal(missiles.dotAvg, 75, "three ticks of 25")
    equal(missiles.duration, 3, "Arcane Missiles' duration")
    -- A tick can be a range, and the interval a fixed number of seconds.
    local world = localWorld("deDE", {deDE = "DP;nnn;;t2*0.5+3*0.5/f2/1;1=901\nDP;nnnn;;t1/2/3;3=902"})
    local parse = world:private("ParseSpellValues")
    equal(parse("7 Sek. lang 10 bis 20 Schaden", 901).dotAvg, 45, "a range every 2 seconds for 7")
    equal(parse("10 Schaden alle 3 Sek. für 10 Sek., 5 Meter", 902).dotAvg, 30, "whole ticks only")
    equal(parse("10 Schaden alle 0 Sek. für 10 Sek., 5 Meter", 902), nil, "no interval, no reading")
end)

test("a duration the client prints in minutes is not taken for seconds", function()
    local long = {
        deDE = {"Heilt das Ziel 2 Min. lang um 45 Schadenspunkt(e).", "Heilt das Ziel 2 Stunden lang um 45 Schadenspunkt(e).",
            "Heilt das Ziel 1 Tag lang um 45 Schadenspunkt(e)."},
        esES = {"Cura el objetivo en 45 p. de daño durante 2 min.", "Cura el objetivo en 45 p. de daño durante 1 hora."},
        frFR = {"Rend 45 points de vie à la cible en 2 min.", "Rend 45 points de vie à la cible en 2 heures."},
        ruRU = {"Излечение цели на 45 ед. в течение 2 мин.", "Излечение цели на 45 ед. в течение 2 ч."},
        koKR = {"2분에 걸쳐 대상의 생명력을 총 45만큼 회복시킵니다."},
        zhCN = {"治疗目标，在2分钟内恢复总计45点生命值。"},
    }
    for locale, descriptions in pairs(long) do
        local parse = localWorld(locale):private("ParseSpellValues")
        for _, description in ipairs(descriptions) do
            equal(parse(description, 139), nil, "Renew with a long duration in " .. locale .. ": " .. description)
        end
    end
    -- A long time in a number the shape does not use as a duration changes nothing.
    local world = localWorld("deDE", {deDE = "HA;nn;1;;=17"})
    equal(world:private("ParseSpellValues")("Absorbiert 48 Schaden. Hält 10 Min. lang an.", 17).directAvg, 48,
        "a shield that lasts minutes")
    -- "min" is a unit; a word that merely starts like one is not.
    local french = localWorld("frFR", {frFR = "HP;nn;;1;2=139"})
    equal(french:private("ParseSpellValues")("Rend 45 points en 15 minimes.", 139).duration, 15, "not a unit")
    equal(french:private("ParseSpellValues")("Rend 45 points en 15 min", 139), nil, "a unit at the end of the text")
    local russian = localWorld("ruRU", {ruRU = "HP;nn;;1;2=139"})
    equal(russian:private("ParseSpellValues")("На 45 ед. за 15 чудесных сек.", 139).duration, 15, "a word that starts like the hour")
    equal(russian:private("ParseSpellValues")("На 45 ед. за 15 ч", 139), nil, "the hour itself")
    -- A unit that ends in a full stop is complete wherever the next word starts.
    local german = localWorld("deDE"):private("ParseSpellValues")
    equal(german("Heilt das Ziel 2 |4Stunde:Stunden; lang um 45 Schadenspunkt(e).", 139), nil, "hours before the client draws them")
    equal(localWorld("zhTW", {zhTW = "HP;nn;;1;2=139"}):private("ParseSpellValues")(
        "\229\155\158\229\190\16945\233\187\158\239\188\140\230\140\129\231\186\1402|4\229\176\143\230\153\130:\229\176\143\230\153\130;\227\128\130", 139),
        nil, "hours on a client that writes them without a space")
    equal(german("Heilt das Ziel 2 Min.lang um 45 Schadenspunkt(e).", 139), nil, "no space after the unit")
    equal(german("Heilt das Ziel 2\194\160Min. lang um 45 Schadenspunkt(e).", 139), nil, "a no-break space before the unit")
    -- Every time a tick-by-tick shape uses is checked: the duration and the interval.
    local ticking = localWorld("deDE", {deDE = "DP;nnnn;;t1/2/3;=903\nDP;nnnn;;t1/2/3;3=902"}):private("ParseSpellValues")
    equal(ticking("10 Schaden alle 3 Sek. für 10 Sek., 5 Meter", 903).dotAvg, 30, "seconds throughout")
    equal(ticking("10 Schaden alle 3 Sek. für 10 Min., 5 Meter", 903), nil, "ticks over minutes")
    equal(ticking("10 Schaden alle 3 Min. für 10 Sek., 5 Meter", 902), nil, "an interval in minutes")
    -- Without the client's formats nothing is known about units, and nothing is refused.
    local bare = localWorld("deDE", nil, function(w)
        w.env.SPELL_DURATION_MIN, w.env.SPELL_DURATION_HOURS, w.env.SPELL_DURATION_DAYS = nil, nil, nil
    end)
    equal(bare:private("ParseSpellValues")("Heilt das Ziel 2 Min. lang um 45 Schadenspunkt(e).", 139).duration, 2,
        "no formats to go by")
end)

test("a description that does not fit its shape is left alone", function()
    local world = localWorld("deDE")
    local parse = world:private("ParseSpellValues")
    equal(parse("Heilt ein befreundetes Ziel um 67 bis 76 Punkt(e) und 5 weitere.", 19939), nil, "one number too many")
    equal(parse("Heilt ein befreundetes Ziel um 67 Punkt(e).", 19939), nil, "one number too few")
    equal(parse("Heilt ein befreundetes Ziel um 67% bis 76 Punkt(e).", 19939), nil, "a percentage where an amount was")
    equal(parse("Heilt ein befreundetes Ziel um 67 bis 76 Punkt(e).", 999999), nil, "a spell without a shape")
    equal(parse("", 19939), nil, "no text")
    equal(parse(nil, 19939), nil, "no description")
    equal(parse(FLASH_OF_LIGHT.deDE, nil), nil, "no spell")
    local hidden = {}
    world.state.secret[hidden] = true
    equal(parse(FLASH_OF_LIGHT.deDE, hidden), nil, "hidden spell")
    -- Text the client hides is still a string, and must not be looked at.
    local hiddenText = "Heilt ein befreundetes Ziel um 1 bis 3 Punkt(e)."
    equal(parse(hiddenText, 19939).directAvg, 2, "readable text")
    world.state.secret[hiddenText] = true
    equal(parse(hiddenText, 19939), nil, "hidden text")
    -- English wording means nothing here: only shapes are used.
    equal(parse("Heals a friendly target for 67.", 424242), nil, "English text without a shape")
end)

test("a spell whose description changes with a talent has a shape for each wording", function()
    local world = localWorld("deDE", {deDE = "DP;nn;;2;1|DPa;nnn;;2;1=339\nHD;n;1;;|HD;n%;1;;=901,902"})
    local parse = world:private("ParseSpellValues")
    local plain = assert(parse("Verursacht im Verlauf von 12 Sek. insgesamt 20 Naturschaden. Nur ein Ziel.", 339))
    equal(plain.dotAvg, 20, "without the talent")
    equal(plain.isAoE, false, "one target")
    local talented = assert(parse("Verursacht im Verlauf von 12 Sek. insgesamt 20 Naturschaden. Bis zu 3 Ziele.", 339))
    equal(talented.dotAvg, 20, "with the talent")
    equal(talented.duration, 12, "with the talent: duration")
    equal(talented.isAoE, true, "several targets")
    equal(parse("Verursacht 20 Naturschaden.", 339), nil, "a third wording")
    equal(parse("Heilt um 300 und 10% mehr.", 902).directAvg, 300, "the second shape of a line with two spells")
    equal(parse("Heilt um 300.", 901).directAvg, 300, "the first shape of a line with two spells")
end)

test("in other languages only the tooltip's description line is read", function()
    local function world()
        local w = localWorld("deDE", {deDE = "HD;n;1;;=77"})
        w:addSpell(77, "Heilung", 1, nil, 50)
        w:learn(77)
        return w
    end
    local function lines(descriptionType, wrap)
        return {
            {type = 13, leftText = "Heilung", rightText = "Rang 1"},
            {type = 0, leftText = "50 Mana", rightText = "40 m Reichweite"},
            {type = 0, leftText = "Spontanzauber"},
            {type = descriptionType, leftText = "Heilt um 300.", wrapText = wrap},
        }
    end
    local marked = world()
    local text = tooltipText(marked:tooltip(77, nil, lines(34, true)))
    assert(text:find("6.00", 1, true), "300 healing for 50 mana, not 50 for 50: " .. text)
    equal(#world():tooltip(77, nil, lines(0, true)).lines, 0, "a line the client does not mark as the description")
    -- A client without that mark: the description is the line that wraps.
    local unmarked = world()
    unmarked.env.Enum.TooltipDataLineType.SpellDescription = nil
    assert(tooltipText(unmarked:tooltip(77, nil, lines(0, true))):find("6.00", 1, true), "the wrapping line")
    equal(#unmarked:tooltip(77, nil, lines(0, nil)).lines, 0, "no line wraps")
    -- English text is recognised by its wording and needs no mark.
    local english = newWorld()
    english:addSpell(77, "Heal", 1, nil, 50)
    english:learn(77)
    assert(tooltipText(english:tooltip(77, nil, {{leftText = "50 Mana"}, {leftText = "Heals the target for 300."}}))
        :find("6.00", 1, true), "English tooltip line")
end)

test("a German client gets tooltip lines, badges, the summary and the rank list", function()
    local world = localWorld("deDE", nil, function(w) w.kit = strictWidgets(w) end)
    world:addSpell(19750, "Lichtblitz", 1, "Heilt ein befreundetes Ziel um 48 bis 54 Punkt(e).", 35)
    world:addSpell(19939, "Lichtblitz", 2, FLASH_OF_LIGHT.deDE, 50)
    world.state.spells[19750].rank, world.state.spells[19939].rank = "Rang 1", "Rang 2"
    world:learn(19750)
    world:learn(19939)
    world.state.actions[1] = 19750
    local button = world:button("ActionButton1", 1)
    world:event("PLAYER_LOGIN")
    world:scan()
    local best, efficiency, _, _, count = world:private("GetSpellRankLeaders")("Lichtblitz")
    equal(best, "Rang 1", "best rank")
    near(efficiency, 51 / 35, "its healing per mana")
    equal(count, 2, "both ranks measured")
    equal(button.foreverRankBadge and button.foreverRankBadge.text, "|cff00ff00R1|r", "badge")
    local text = tooltipText(world:tooltip(19939))
    assert(text:find("Best Rank Known", 1, true) and text:find("Rang 1", 1, true), "tooltip names the better rank: " .. text)
    world:slash("")
    equal(world:printed("Lichtblitz"), 1, "summary line")
    equal(world:printed("game language"), 0, "no language notice")
    world:slash("window")
    local found = false
    for _, line in ipairs(windowLines(world)) do
        if line:find("Lichtblitz", 1, true) then found = true end
    end
    equal(found, true, "the rank window lists the spell")
    equal(world.env.ForeverRankWindow.footer.text:find("game language", 1, true), nil, "no language footer")
end)

test("the shapes are only loaded for the client's own language", function()
    local german = localWorld("deDE")
    equal(german.addon.shapes, nil, "the packed tables are released after loading")
    local shapes = german:private("localeShapes")
    assert(shapes[19939] and shapes[139], "German shapes are unpacked")
    -- An English client never unpacks anything and reads by wording.
    local packed = shippedShapes()
    packed.enUS = "HD;n;1;;=1"
    local english = newWorld(nil, function(w)
        w.env.GetLocale = function() return "enUS" end
        w.addon = {shapes = packed}
    end)
    equal(english.addon.shapes, nil, "released on English clients too")
    equal(english:private("ParseSpellValues")("Heals the target for 100 to 200.", 1).directAvg, 150, "English wording")
    equal(english:private("ParseSpellValues")(FLASH_OF_LIGHT.deDE, 19939), nil, "German text on an English client")
    -- A language the file does not cover gets the notice and nothing else.
    local italian = localWorld("itIT")
    italian:event("PLAYER_LOGIN")
    equal(italian:printed("does not know your game language (itIT) yet"), 1, "notice")
    equal(italian:private("ParseSpellValues")("Cura il bersaglio di 100.", 1), nil, "nothing is read")
    -- A client that hands the addon no table at all still loads.
    local bare = newWorld(nil, function(w)
        w.env.GetLocale = function() return "deDE" end
        w.addon = false
    end)
    bare:event("PLAYER_LOGIN")
    equal(bare:printed("does not know your game language (deDE) yet"), 1, "notice without shapes")
    -- A known language with nothing to show says so without blaming the language.
    local empty = localWorld("deDE", nil, function(w) w.kit = strictWidgets(w) end)
    empty:slash("")
    equal(empty:printed("No supported multi-rank"), 1, "empty summary")
    equal(empty:printed("game language"), 0, "no notice under an empty summary")
    empty:slash("window")
    equal(empty.env.ForeverRankWindow.footer.text, "No supported healing or damage spells found yet.", "empty window")
end)

test("a damaged shapes file reads nothing instead of raising errors", function()
    local good = "HD;n;1;;"
    local bad = {"HD;n;2;;", "HD;n;0;;", "HD;n;;2;", "HD;n;;t1/2/1;1", "HD;n;;t1/f1/2;", "HD;n;1;;2", "HP;nn;;t1/2;",
        "HD;n;x;;", "XD;n;1;;", "HZ;n;1;;", "HD;x;1;;", "HD;n;1;", "HD;n;1;;;", "", "HP;nn;;1-2;"}
    local lines = {good .. "=1"}
    for index, code in ipairs(bad) do lines[#lines + 1] = code .. "=" .. (100 + index) end
    lines[#lines + 1] = good .. "|HD;n;5;;=200"
    lines[#lines + 1] = "nonsense"
    lines[#lines + 1] = "HD;n;1;;=abc"
    local world = localWorld("deDE", {deDE = table.concat(lines, "\n")})
    local parse = world:private("ParseSpellValues")
    equal(parse("Heilt um 300.", 1).directAvg, 300, "the sound line still works")
    for index, code in ipairs(bad) do
        equal(parse("Heilt um 300.", 100 + index), nil, "damaged shape: " .. code)
        equal(parse("Heilt um 300 und 400.", 100 + index), nil, "damaged shape with two numbers: " .. code)
    end
    equal(parse("Heilt um 300.", 200).directAvg, 300, "the sound half of a line with a damaged alternative")
    -- Something other than text where the shapes should be.
    for _, shapes in ipairs({{deDE = 5}, {deDE = {}}, "text", 7}) do
        local odd = newWorld(nil, function(w)
            w.env.GetLocale = function() return "deDE" end
            w.addon = {shapes = shapes}
        end)
        odd:event("PLAYER_LOGIN")
        equal(odd:printed("does not know your game language (deDE) yet"), 1, "unusable shapes count as none")
    end
end)

test("the shipped shapes file is well formed", function()
    local shapes = shippedShapes()
    local locales = {"deDE", "esES", "esMX", "frFR", "ptBR", "ruRU", "koKR", "zhCN", "zhTW"}
    local count = 0
    for _ in pairs(shapes) do count = count + 1 end
    equal(count, #locales, "languages in the file")
    for _, locale in ipairs(locales) do
        local packed = assert(shapes[locale], "no shapes for " .. locale)
        -- What the addon makes of the file on a client in that language.
        local unpacked = localWorld(locale):private("localeShapes")
        local seen, spells = {}, 0
        for line in packed:gmatch("[^\n]+") do
            local codes, ids = line:match("^([^=]+)=([%d,]+)$")
            assert(codes, locale .. ": malformed line: " .. line)
            local alternatives = 0
            for _ in codes:gmatch("[^|]+") do alternatives = alternatives + 1 end
            for id in ids:gmatch("%d+") do
                assert(not seen[id], locale .. ": spell listed twice: " .. id)
                seen[id], spells = true, spells + 1
                local list = assert(unpacked[tonumber(id)], locale .. ": spell " .. id .. " was not unpacked")
                equal(#list, alternatives, locale .. ": shapes of spell " .. id)
                for _, shape in ipairs(list) do
                    local function within(slot)
                        assert(not slot or (slot >= 1 and slot <= #shape.marks), locale .. ": slot out of range in " .. codes)
                    end
                    for _, terms in ipairs({shape.direct, shape.total or {}, shape.tick or {}}) do
                        for _, term in ipairs(terms) do within(term[1]) end
                    end
                    within(shape.duration)
                    within(shape.tickDuration)
                    within(shape.intervalSlot)
                    assert(#shape.direct + #(shape.total or {}) + #(shape.tick or {}) > 0, locale .. ": no amount in " .. codes)
                end
            end
        end
        assert(spells > 700, locale .. ": only " .. spells .. " spells")
    end
end)

test("/frank debug shows how a description's numbers were read", function()
    local world = localWorld("deDE", nil, function(w) w.tip = w:gameTooltip() end)
    world:addSpell(19939, "Lichtblitz", 2, FLASH_OF_LIGHT.deDE, 50)
    world:learn(19939)
    world:scan()
    world.tip.data = {type = 1, id = 19939, lines = {{type = 13, leftText = "Lichtblitz", rightText = "Rang 2"},
        {type = 34, leftText = FLASH_OF_LIGHT.deDE, wrapText = true}}}
    world.tip.shown = true
    world:slash("debug")
    equal(world:printed("Description understood: true."), 1, "understood")
    equal(world:printed("Number marks in its description: \"nn\". Known for this spell: \"nn\"."), 1, "marks")
    world.state.spells[19939].desc = "Heilt ein befreundetes Ziel um 67 bis 76 Punkt(e) und 5% mehr."
    world:slash("debug")
    equal(world:printed("Number marks in its description: \"nn%\". Known for this spell: \"nn\"."), 1, "marks that do not fit")
    equal(world:printed("Debug stopped"), 0, "no errors")
    -- English clients read by wording and have no marks to show.
    local english = newWorld(nil, function(w) w.tip = w:gameTooltip() end)
    twoRanks(english)
    english:scan()
    english.tip.data = {type = 1, id = 2, lines = {{type = 34, leftText = "Heals the target for 150."}}}
    english.tip.shown = true
    english:slash("debug")
    equal(english:printed("Number marks"), 0, "no marks on English clients")
end)

-- tools/make_shapes.py builds its worlds with this harness and runs no tests.
if FOREVERRANK_HARNESS_ONLY then return {newWorld = newWorld, strictWorld = strictWorld} end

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
