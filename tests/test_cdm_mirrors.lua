-- Run from the repository root with Lua 5.1: lua tests/test_cdm_mirrors.lua
-- Only the WoW boundary is simulated. Load complete addon chunks so tests
-- exercise the same locals, hooks and module registrations as the client.
local function loadModule(path, exports)
    local file = assert(io.open("CDM/" .. path .. ".lua", "rb"))
    local source = file:read("*a")
    file:close()
    return assert(loadstring(source .. "\nreturn " .. exports, "@" .. path))()
end

local function noop() end
local secret = {}
function issecretvalue(v) return v == secret end
function wipe(t) for k in pairs(t) do t[k] = nil end end
table.wipe = wipe
LibStub, CreateFont = noop, noop
EventRegistry = { RegisterCallback = noop }
local combat, pending, refresh, bindFailure, lastUnit, errors = false, {}, nil, false, nil, 0
function InCombatLockdown() return combat end
function GetTime() return 10 end
function GetBuildInfo() return nil, nil, nil, 120200 end
function geterrorhandler()
    return function(err)
        if not tostring(err):match("simulated failure") then print(err); os.exit(1) end
        errors = errors + 1
    end
end
C_Timer = { After = function(_, f) pending[#pending + 1] = f end }
local function flush()
    local batch = pending
    pending = {}
    for _, callback in ipairs(batch) do callback() end
end

local lastFill, sparkTarget, hooks = nil, nil, {}
local delayed
function hooksecurefunc(frame, key, fn)
    hooks[frame] = hooks[frame] or {}
    hooks[frame][key] = fn
end
local methods = {}
for key in ("SetFrameLevel SetFrameStrata SetSize SetPoint ClearAllPoints SetAlpha SetAllPoints "
    .. "SetStatusBarTexture SetStatusBarColor EnableMouse HookScript SetEnabled SetDrawEdge SetDrawSwipe "
    .. "SetSwipeColor SetTexture SetTexCoord SetDesaturated SetVertexColor SetBlendMode UpdateAllAuras"):gmatch("%S+") do
    methods[key] = noop
end
function CreateFrame()
    return setmetatable({fd = {}, shown = true}, {__index = methods})
end
function methods:CreateTexture() return CreateFrame() end
function methods:SetDesaturation(n) self.desat = n end
function methods:SetShown(v) self.shown = v end
function methods:Show() self.shown = true end
function methods:Hide() self.shown = false end
function methods:IsShown() return self.shown end
methods.IsVisible = methods.IsShown
function methods:GetEffectiveScale() return 1 end
methods.GetEffectiveAlpha = methods.GetEffectiveScale
function methods:GetRect() return 0, 0, 120, 20 end
function methods:GetFrameLevel() return 4 end
function methods:GetFrameStrata() return "MEDIUM" end
function methods:GetStatusBarTexture() return self end
function methods:GetTexture() return 1 end
function methods:GetStatusBarColor() return 1, 1, 1, 1 end
function methods:SetMinMaxValues(_, max) self.max = max end
function methods:GetMinMaxValues() return 0, self.max end
function methods:SetValue(value) assert(value ~= secret); self.value = value end
function methods:SetText(text) self.text = text end
function methods:SetTimerDuration(timer)
    self.timer = timer
    self.binds = (self.binds or 0) + 1
end
function methods:SetReverse(value) self.reverse = value end
function methods:SetUseAuraDisplayTime(value) self.aura = value end
function methods:SetCooldownFromDurationObject(timer) self.timer = timer end
function methods:Clear() self.timer = nil end
function methods:SetUnit(unit) lastUnit = unit end
function methods:AddAuraSlot(_, _, options)
    if delayed then delayed[#delayed + 1] = options.initializeFrame
    else options.initializeFrame(CreateFrame()) end
end
function methods:SetDurationBar(fill)
    if bindFailure then error("simulated failure") end
    lastFill = fill
end
function methods:SetApplicationBar(fill, opts)
    assert(opts.maxApplications == 8)
    self:SetDurationBar(fill)
end
UIParent = CreateFrame()
Enum = { StatusBarInterpolation = {Immediate = 0, ExponentialEaseOut = 1},
    StatusBarTimerDirection = {RemainingTime = 1}, CooldownViewerCategory = {} }
C_DurationUtil = { CreateDuration = function() return {SetTimeFromStart = noop} end }
local records = {
    {spellID = 100}, {spellID = 200, linkedSpellIDs = {100}},
    {spellID = 300, overrideTooltipSpellID = 100}, {spellID = 400},
}
C_CooldownViewer = {
    GetCooldownViewerCategorySet = function() return {1, 2, 3, 4} end,
    GetCooldownViewerCooldownInfo = function(id) return records[id] end,
}
local gcd, cooldownReads = false, 0
C_Spell = {
    GetSpellCooldown = function(id)
        assert(id == 200)
        cooldownReads = cooldownReads + 1
        return {isActive = true, isOnGCD = gcd}
    end,
    GetSpellCooldownDuration = function(id) assert(id == 200); return "cast" end,
    GetSpellChargeDuration = function(id) assert(id == 200); return "charge" end,
}
CDM = {
    GetFrameData = function(frame) return frame.fd end,
    IsSafeNumber = function(v) return type(v) == "number" end,
    CONST = {
        VIEWERS = {ESSENTIAL = "E", UTILITY = "U", BUFF = "B", BUFF_BAR = "T"},
        VIEWERS_WITH_OVERRIDE = {E = true, U = true}, SWIPE_COLOR = {},
        VIEWER_CATEGORIES_COOLDOWN = {1},
        ResolveViewerEntryIdentity = function(i) return i.overrideTooltipSpellID or i.spellID end,
    },
    Pixel = {Snap = function(v) return v end, GetSize = function() return 1 end, DisableTextureSnap = noop},
    BUFFBAR = {TYPE_TIMER = "timer", TYPE_STACK = "stack", IsUsableSID = function() return true end,
        GetSortedThresholds = function() return {} end},
    GroupContainerUtils = {CreateDescriptor = noop},
    RegisterRefreshCallback = function(_, name, callback) if name == "auraRender" then refresh = callback end end,
    RegisterCombatStateHandler = noop, RegisterEvent = noop, ResetFrameSpellCache = noop,
    GetCurrentSpecID = function() return 1 end,
    ForEachSpellMatchCandidate = function(_, _, callback) callback(100) end,
    AuraFormats = {AddVariants = function(ids, id) if id then ids[id] = true end end, AddFrameIDs = noop},
    db = {ungroupedCooldownOverrides = {[1] = {
        [100] = {showAuraOverlay = true, glowState = "always"}, [300] = {showAuraOverlay = false},
    }}},
}
CDM.L = setmetatable({}, {__index = function(_, k) return k end})
local perfNow = 0
GetTimePreciseSec = function() return perfNow end
dofile("CDM/Core/Performance.lua")
local mirrors = loadModule("Core/CooldownMirrors",
    "{UpdateTimer=UpdateTimer, MirrorDesaturation=MirrorDesaturation, Bound=Bound, bySource=bySource, CopySpellIdentity=CopySpellIdentity}")
dofile("CDM/Core/Style.lua")
dofile("CDM/Modules/CooldownGroups.lua")
local render, runPair = loadModule("Modules/BuffBarTimers", [[Renderers, function(first, second)
    local list = {{bar = first}, {bar = second}}
    GetEntries = function() return list end
    BuildCfgList = function() return {} end
    AssignFramesToConfigs = function() return {} end
    barFrames = {first.frame, second.frame}
    return Tick()
end]])
dofile("CDM/Modules/AuraRenderer.lua")

CDM:RebuildAuraOverlayEnabledMap()
local overlays = CDM._auraOverlayEnabled
assert(overlays[1].auraOverlay and overlays[2].glowState == "always")
for i = 2, 4 do assert(not overlays[i] or not overlays[i].auraOverlay) end
overlays[2] = nil

local source, icon = CreateFrame(), CreateFrame()
source.cooldownID, icon.cooldownID = 2, 2
icon.fd.cdmCooldownMirror, icon.fd.cdmViewerName = true, "U"
icon.Icon, icon.Cooldown = CreateFrame(), CreateFrame()
icon.cooldownInfo = {spellID = 200, linkedSpellID = 100, spellIDForCategory = 100}
mirrors.bySource[source] = icon
assert(mirrors.Bound(source) == icon)
source.cooldownID = 3
assert(not mirrors.Bound(source))
source.cooldownID = 2
source.wasSetFromAura, source.auraInstanceID, source.auraDataUnit = true, secret, "player"
source.cooldownDesaturated = false
mirrors.UpdateTimer(source, icon)
assert(icon.Icon.desat == 1 and icon.Cooldown.timer == "cast")
assert(not icon.Cooldown.reverse and not icon.Cooldown.aura and not icon.fd.engineAura)
gcd = true
mirrors.UpdateTimer(source, icon)
assert(icon.Icon.desat == 0)
gcd = false
source.wasSetFromAura, source.auraInstanceID = false, nil
source.wasSetFromCharges, source.cooldownDesaturated = true, secret
mirrors.UpdateTimer(source, icon)
assert(icon.Icon.desat == 0 and icon.Cooldown.timer == "charge")
source.wasSetFromCharges = false
local reads = cooldownReads
mirrors.MirrorDesaturation(source, icon, true)
CDM:ApplyAuraOverride(icon)
assert(icon.Icon.desat == 1 and cooldownReads == reads)
icon.fd.cdmViewerName = "E"
source.wasSetFromAura, source.auraInstanceID = true, secret
overlays[2] = {auraOverlay = true}
mirrors.UpdateTimer(source, icon)
assert(icon.fd.engineAura and icon.Cooldown.aura and icon.Icon.desat == 0)
overlays[2] = nil
mirrors.UpdateTimer(source, icon)
assert(not icon.fd.engineAura and not icon.Cooldown.aura and icon.Icon.desat == 1)
flush()
print("PASS pooled items, overlay isolation, colors, GCD, charges and override removal")

local function setup()
    local bar, child = CreateFrame(), CreateFrame()
    bar._bar, bar._spark, bar._timerText = CreateFrame(), CreateFrame(), CreateFrame()
    bar._stackText, bar._barBorderHost = CreateFrame(), {}
    child.cooldownID = 5
    child.cooldownInfo = {selfAura = true, hasAura = true, spellID = 500}
    child.auraDataCached = {duration = 20, expirationTime = 25}
    local cfg = {spellID = 500, barType = "timer", showDuration = false, showName = false,
        showApplications = false, showSpark = true, iconPosition = "HIDDEN"}
    return bar, cfg, {blzChild = child, isActive = true}
end
local styleSpark = CDM.StyleSolidBarSpark
function CDM.StyleSolidBarSpark(spark, fill, ...)
    sparkTarget = fill
    return styleSpark(spark, fill, ...)
end
do
    local old = methods.AddAuraSlot
    function methods:AddAuraSlot(...)
        perfNow = perfNow + 0.003
        return old(self, ...)
    end
    local a, ac, ax = setup()
    local b, bc, bx = setup()
    render.timer(a, ac, ax)
    render.timer(b, bc, bx)
    flush()
    assert((not not a.fd.fillBound) ~= (not not b.fd.fillBound))
    flush()
    assert(a.fd.fillBound and b.fd.fillBound)
    methods.AddAuraSlot = old
    perfNow = 0
    print("PASS costly aura creations split across frames")
end

local bar, cfg, ctx = setup()
render.timer(bar, cfg, ctx)
assert(bar._bar.binds == 1 and not bar.fd.fillBound)
flush()
render.timer(bar, cfg, ctx)
assert(bar.fd.fillBound and bar._slotFill and bar._bar.value == 0 and not bar._spark.shown)
assert(lastUnit == "player" and lastFill == sparkTarget and lastFill ~= bar._bar)
combat = true
ctx.blzChild.auraSpellID = 500
ctx.blzChild.auraDataCached = secret
render.timer(bar, cfg, ctx)
flush()
render.timer(bar, cfg, ctx)
assert(bar.fd.fillBound and bar._slotFill)
ctx.blzChild.auraSpellID = 501
render.timer(bar, cfg, ctx)
flush()
assert(not bar.fd.fillBound)
combat = false
CDM.QueueAuraPositions()
flush()
assert(bar.fd.fillBound)
ctx.isActive = false
render.timer(bar, cfg, ctx)
assert(not bar.fd.fillBound)
flush()
print("PASS timer binding, spark, combat identity changes and retirement")

bar, cfg, ctx = setup()
bindFailure = true
render.timer(bar, cfg, ctx)
flush()
assert(errors == 1 and not bar.fd.fillBound)
render.timer(bar, cfg, ctx)
assert(bar._bar.binds == 1 and not bar._slotFill)
ctx.blzChild.auraDataCached.expirationTime = 30
render.timer(bar, cfg, ctx)
assert(bar._bar.binds == 2)
bindFailure = false
refresh()
flush()
render.timer(bar, cfg, ctx)
assert(bar._slotFill)
bar, cfg, ctx = setup()
ctx.blzChild.cooldownInfo.selfAura = false
render.timer(bar, cfg, ctx)
flush()
assert(lastUnit == "target" and bar.fd.fillBound)
bar, cfg, ctx = setup()
ctx.blzChild.totemData, ctx.blzChild.fd.totemTimer = {slot = 1}, {}
render.timer(bar, cfg, ctx)
render.timer(bar, cfg, ctx)
assert(bar._bar.timer == ctx.blzChild.fd.totemTimer and bar._bar.binds == 1 and not bar.fd.engineAura)
flush()
print("PASS failed binding, public fallback, extension, rebuild, target and totem")

bar, cfg, ctx = setup()
cfg.barType, cfg.maxStacks = "stack", 8
bar._bar.max = 8
ctx.blzChild.auraDataCached = {applications = secret}
render.stack(bar, cfg, ctx)
assert(not bar.fd.fillBound and bar._bar.value == 8)
flush()
render.stack(bar, cfg, ctx)
assert(bar._slotFill and not bar._spark.shown and bar._bar.value == 0 and sparkTarget == lastFill)
ctx.blzChild.auraDataCached.applications = 4
render.stack(bar, cfg, ctx)
assert(not bar.fd.fillBound and bar._spark.shown and bar._bar.value == 4)
flush()
ctx.blzChild.auraDataCached = secret
cfg.barType = "timer"
render.timer(bar, cfg, ctx)
flush()
assert(bar.fd.fillBound and sparkTarget == lastFill)
assert(errors == 1)
print("PASS stack handoff, readable count and reused bar")

-- A delayed initializer for a retired slot must not take over a reused bar.
delayed = {}
bar, cfg, ctx = setup()
render.timer(bar, cfg, ctx)
flush()
assert(not bar.fd.fillBound and #delayed == 1)
cfg.spellID = 502
render.timer(bar, cfg, ctx)
flush()
assert(#delayed == 2)
delayed[1](CreateFrame())
assert(not bar.fd.fillBound)
delayed[2](CreateFrame())
assert(bar.fd.fillBound)
delayed = nil
hooks[bar].SetAlpha()
bar._bar:Hide()
flush()
assert(not bar.fd.fillBound)
bar._bar:Show()
CDM.QueueAuraPositions()
flush()
assert(bar.fd.fillBound)
print("PASS stale callback rejection, hide and restore")

local identity = {spellID = 200, overrideSpellID = 201}
mirrors.CopySpellIdentity(identity, {spellID = secret, overrideSpellID = secret})
assert(identity.spellID == 200 and identity.overrideSpellID == 201)
mirrors.CopySpellIdentity(identity, {spellID = 200})
assert(identity.overrideSpellID == nil)
print("PASS hidden identity and public override removal")

-- A single error is reported once and cannot starve the next entry.
local goodTicks = 0
render.broken = function() error("simulated failure") end
render.healthy = function() goodTicks = goodTicks + 1; return true end
local first = {barType = "broken", frame = CreateFrame()}
local second = {barType = "healthy", frame = CreateFrame()}
assert(runPair(first, second) and runPair(first, second))
assert(goodTicks == 2 and errors == 2)
print("PASS independent bar updates after an injected failure")

-- A zero-alpha parent does not cause OnShow when it fades back in.
bar, cfg, ctx = setup()
function bar:GetEffectiveAlpha() return self.opacity end
bar.opacity = 0
render.timer(bar, cfg, ctx)
flush()
assert(not bar.fd.fillBound)
bar.opacity = 1
CDM.QueueAuraPositions()
flush()
assert(bar.fd.fillBound)
print("PASS delayed parent visibility")

-- Restyling custom stack counts during lockdown must leave the ordinary
-- mirror text available until the replacement formatter is actually bound.
function methods:SetAlpha(value) self.opacity = value end
function methods:CreateFontString() return CreateFrame() end
function methods:SetFont(path, size) assert(type(path) == "string" and type(size) == "number") end
methods.SetIgnoreParentScale, methods.SetTextColor = noop, noop
methods.SetApplicationCount = noop
CDM.Pixel.FontSize = CDM.Pixel.Snap
CDM.CONST.GetBaseFontPath = function() return "test.ttf" end
CDM.CONST.GetBaseFontOutline = function() return "OUTLINE" end
C_StringUtil = {CreateNumericRuleFormatter = function() return {SetBreakpoints = noop} end}
local override = {stackTextShowSingle = true}
CDM.ResolveBuffSpellOverrideForFrame = function() return override end
dofile("CDM/Modules/BuffStackText.lua")
local buff, count = CreateFrame(), CreateFrame()
buff.Applications = {Applications = count}
buff.fd.cdmCooldownMirror = true
buff.cooldownID, buff.cooldownInfo = 8, {spellID = 800}
local updateCount = hooks[CDM].ApplyStyle
updateCount(CDM, buff)
assert(count.opacity == 1)
flush()
assert(count.opacity == 0)
combat = true
override.stackTextThresholdEnabled = true
updateCount(CDM, buff)
flush()
assert(count.opacity == 1)
combat = false
CDM.QueueAuraPositions()
flush()
assert(count.opacity == 0)
override = nil
updateCount(CDM, buff)
flush()
assert(count.opacity == 1)
override = {hideStacks = true}
updateCount(CDM, buff)
flush()
assert(count.opacity == 0)
print("PASS stack count formatting, combat fallback, restore and hide")

-- A duration text failure must not discard a good fill or suppress a
-- readable local countdown. Secret time must never reach Lua formatting.
function methods:GetFont() return "test.ttf", 12, "OUTLINE" end
function methods:GetTextColor() return 1, 1, 1, 1 end
function methods:GetNumPoints() return 0 end
CDM.AuraFormats.Options = function() return {} end
CDM.AuraFormats.Bind = function() return false end
bar, cfg, ctx = setup()
cfg.showDuration, cfg.timerDecimals = true, false
render.timer(bar, cfg, ctx)
flush()
render.timer(bar, cfg, ctx)
assert(bar.fd.fillBound and not bar.fd.timerBound)
assert(bar._timerText.shown and bar._timerText.text == "15")
ctx.blzChild.auraDataCached = secret
render.timer(bar, cfg, ctx)
assert(not bar._timerText.shown)
CDM.AuraFormats.Bind = function() return true end
refresh()
flush()
render.timer(bar, cfg, ctx)
assert(bar.fd.timerBound and not bar._timerText.shown)
print("PASS independent timer fill and text bindings")

CDM.L = setmetatable({}, {__index = function(_, k) return k end})
CDM.CONST.ALL_VIEWER_NAMES = {"MockViewer"}
MockViewer = {}
CDM.GetBuffBarEntries = function() return {{bar = cfg}} end
CDM.BuffBarTimers_GetBar = function() return bar end
local output, originalPrint = {}, print
print = function(line) output[#output + 1] = line end
CDM.PrintMirrorStatus()
print = originalPrint
assert(output[2]:find("MockViewer") and output[3]:find("Aura slot bound"))
print("PASS renderer status report")

-- Resource tests distinguish permitted unit power from untagged counters.
local power, rawPower, casts, activeAuras = 2, 24, secret, {}
local pt = {}
for i, key in ipairs({"Mana", "Rage", "Focus", "Energy", "ComboPoints", "Runes", "RunicPower",
    "SoulShards", "LunarPower", "HolyPower", "Maelstrom", "Chi", "Insanity", "ArcaneCharges",
    "Fury", "Pain", "Essence"}) do pt[key] = i end
Enum.PowerType = pt
CurveConstants = {}
C_SpellBook = {IsSpellKnown = function() return false end}
C_Spell.GetSpellCastCount = function() return casts end
C_UnitAuras = {GetPlayerAuraBySpellID = function(id) return activeAuras[id] end}
C_StringUtil.TruncateWhenZero = function(v) return v end
CDM.CONST.WHITE = {r=1,g=1,b=1,a=1}
CDM.CONST.MAELSTROM_WEAPON_SPELL_ID = 344179
CDM.CONST.TIP_OF_THE_SPEAR_SPELL_ID = 260286
CDM.CONST.DEVOURER_RESOURCE_AURA_SPELL_ID = 1225789
CDM.CONST.DEVOURER_COLLAPSING_STAR_SPELL_ID = 1227702
CDM.CONST.DEVOURER_VOID_METAMORPHOSIS_SPELL_ID = 1217607
IsMounted, UnitInVehicle, GetShapeshiftFormID = noop, noop, noop
function UnitClass() return "Warlock", "WARLOCK" end
function UnitPower(_, _, raw) if raw then return rawPower end; return power end
function UnitPowerMax() return 5 end
function CDM:GetBarSetting(_, key) if key == "tagEnabled" then return true end end
function CDM:GetCurrentSpecID() return 267 end
methods.SetScript = noop
function methods:IsProtected() return false end
function methods:SetFormattedText(fmt, value) self.text = value end
local intervals = {}
function methods:SetApplicationBar(fill, opts)
    intervals[#intervals + 1] = {opts.minApplications, opts.maxApplications}
end
local setSpec = loadModule("Modules/Resources", "function(id) currentSpecID = id end")
local trackers = loadModule("Modules/Resources_Trackers", [[{
    maelstrom = SeedMaelstrom, spear = SeedTipOfTheSpear, devourer = SeedDevourer,
    charges = GetReadyCharges, ignore = OnIgnorePainSetText,
    setIgnore = function(f) ignorePainFrame = f end,
    configureEssence = function(glow, native, colorEnabled, glowEnabled)
        useEssenceSlot = native
        cachedEssenceBurstGlow = glowEnabled ~= false
        LCG, GetSpellInfo, UnitPartialPower = glow, function() end, function() return 0 end
        cachedEssenceReadyColor = {r=1,g=0,b=0,a=1}
        cachedEssenceBurstColor = {r=0,g=0,b=1,a=1}
        cachedEssenceBurstColorEnabled = colorEnabled ~= false
    end,
}]])
dofile("CDM/Modules/Resources_Conditions.lua")
dofile("CDM/Modules/Tags.lua")
local function resource(kind, n)
    local widget = CreateFrame()
    widget.powerType, widget.isPipBar, widget.pips = kind, true, {}
    widget.barKey = CDM.POWER_TYPE_TO_BAR_KEY[kind]
    for i = 1, n do widget.pips[i] = CreateFrame() end
    CDM.resourceBars[kind] = widget
    return widget
end
local function tag(kind)
    local f = CreateFrame()
    f.powerType, f.text, f.parentBar = kind, CreateFrame(), CDM.resourceBars[kind]
    CDM.TAGS:UpdateTagText(f)
    return f
end
local update = CDM._Res.UpdateBarValue
do
    local essence = resource(pt.Essence, 5)
    for _, pip in ipairs(essence.pips) do
        function pip:SetValue(value) self.value = value end
        function pip:SetStatusBarColor(r, g, b) self.blue = b end
    end
    local glow = {
        PixelGlow_Start = function(bar) bar.glowing = true end,
        PixelGlow_Stop = function(bar) bar.glowing = false end,
    }
    trackers.configureEssence(glow, false)
    local handlers, register = {}, CDM.RegisterEvent
    function CDM:RegisterEvent(event, handler) handlers[event] = handler end
    CDM._Res.EnableEvokerTracking()
    CDM.RegisterEvent = register
    local show, hide = "SPELL_ACTIVATION_OVERLAY_SHOW", "SPELL_ACTIVATION_OVERLAY_HIDE"
    handlers[show](show, 359618)
    assert(essence.glowing and essence.pips[1].blue == 1)
    power = secret
    handlers[hide](hide, 359618)
    assert(not essence.glowing and essence.pips[1].blue == 0)
    handlers[show](show, 369299)
    handlers[show](show, 392268)
    handlers[hide](hide, 369299)
    assert(essence.glowing and essence.pips[1].blue == 1 and essence.pips[1].value == secret)
    handlers[hide](hide, nil)
    assert(not essence.glowing and essence.pips[1].blue == 0)
    CDM._Res.DisableEvokerTracking()
    handlers[show](show, 359618)
    assert(not essence.glowing)
    print("PASS legacy Essence Burst overlays, restricted power, overlapping procs and reset")

    local create, add, listen = CreateFrame, methods.AddAuraSlot, CDM.RegisterCombatStateHandler
    local previousRenderers = CDM.GlowRenderers
    dofile("CDM/Core/GlowRenderers.lua")
    local proxy, onCombat, onUpdate, onHide, slots, animations = nil, nil, nil, nil, 0, 0
    local fills, regions = {}, {}
    function CDM:RegisterCombatStateHandler(callback) onCombat = callback end
    function essence:HookScript(event, handler)
        if event == "OnUpdate" then onUpdate = handler else onHide = handler end
    end
    function essence:GetWidth() return 120 end
    function essence:GetHeight() return 20 end
    essence.pipPositions, essence.pipWidths = {}, {}
    essence._lastPipTexturePath = "test"
    for i, pip in ipairs(essence.pips) do
        essence.pipPositions[i], essence.pipWidths[i] = (i - 1) * 24, 24
        function pip:GetValue() return self.value end
    end
    function CreateFrame(kind, name, parent, template)
        local frame = create()
        if kind == "Frame" and parent == UIParent then
            proxy = frame
            frame.SetScale = noop
            function proxy:SetPoint(_, target) assert(target == UIParent) end
        elseif kind == "AuraContainer" then
            assert(parent == proxy and parent ~= essence)
        elseif kind == "StatusBar" then
            assert(parent == proxy)
            function frame:SetValue(value) self.value = value end
            fills[frame] = true
        else
            error("unexpected frame in aura subtree")
        end
        return frame
    end
    function methods:AddAuraSlot(key, filter, opts)
        assert(not combat and filter == "HELPFUL" and key == "essenceBurst")
        local ids = opts.candidateFilters.includeSpellIDs
        assert(ids[359618] and ids[369299] and ids[392268])
        slots = slots + 1
        regions, animations = {}, 0
        local button = create()
        function button:SetAllPoints(target) assert(target == proxy) end
        function button:CreateTexture(_, layer)
            local texture = create()
            if layer == "ARTWORK" then
                function texture:SetAllPoints(target)
                    assert(fills[target], "aura texture anchored to a live pip")
                    self.target = target
                end
                function texture:SetVertexColor(_, _, b) self.blue = b end
                table.insert(regions, texture)
            else
                texture.SetColorTexture = noop
                function texture:CreateAnimationGroup()
                    animations = animations + 1
                    return { SetLooping = noop, Play = noop, CreateAnimation = function()
                        return { SetFromAlpha = noop, SetToAlpha = noop, SetDuration = noop, SetStartDelay = noop }
                    end }
                end
            end
            return texture
        end
        opts.initializeFrame(button)
    end
    trackers.configureEssence(glow, true)
    essence.activePipCount = 5
    combat = true
    CDM._Res.SyncEssenceBurst(essence)
    assert(not proxy and slots == 0)
    combat = false
    onCombat(false)
    assert(lastUnit == "player" and animations == 8 and #regions == 5)
    combat = true
    update(pt.Essence)
    for _, region in ipairs(regions) do
        assert(region.target.value == secret and region.blue == 1)
    end
    power = 2
    update(pt.Essence)
    assert(regions[2].target.value == 1 and regions[3].target.value == 0)
    onHide()
    assert(proxy.opacity == 0)
    onUpdate(essence)
    assert(proxy.opacity == 1)
    combat = false
    CDM._Res.SyncEssenceBurst(essence)
    assert(slots == 1)
    trackers.configureEssence(glow, true, false, true)
    CDM._Res.SyncEssenceBurst(essence)
    assert(animations == 8 and #regions == 0)
    trackers.configureEssence(glow, true, true, false)
    essence.activePipCount = 4
    CDM._Res.SyncEssenceBurst(essence)
    assert(animations == 0 and #regions == 4)
    local oldErrorHandler, reports = geterrorhandler, 0
    function geterrorhandler() return function() reports = reports + 1 end end
    function methods:AddAuraSlot() error("simulated denied aura binding") end
    essence.activePipCount = 5
    CDM._Res.SyncEssenceBurst(essence)
    CDM._Res.SyncEssenceBurst(essence)
    onUpdate(essence)
    assert(reports == 1 and proxy.opacity == 0)
    geterrorhandler = oldErrorHandler
    CDM.GlowRenderers = previousRenderers
    CreateFrame, methods.AddAuraSlot, CDM.RegisterCombatStateHandler = create, add, listen
    power = 2
    CDM.resourceBars[pt.Essence] = nil
    print("PASS Essence Burst aura slot, combat deferral, glow and fill bindings")
end
local fragments = resource("SoulFragments", 6)
update("SoulFragments")
assert(fragments.pips[1].value == 0)
casts = 4
update("SoulFragments")
assert(fragments.pips[1].value == 4)
local charge = {currentCharges = secret, isActive = false}
assert(trackers.charges(charge, 200, 3) == 3)
charge.isActive = true
assert(trackers.charges(charge, 200, 3) == 0)
gcd = true
assert(trackers.charges(charge, 200, 3) == 1)
charge.currentCharges = 2
assert(trackers.charges(charge, 200, 3) == 2)
print("PASS cast counts and restricted spell charges")

local stacks = resource("MaelstromWeapon", 3)
activeAuras[344179] = {applications = secret}
trackers.maelstrom()
update("MaelstromWeapon")
flush()
assert(#intervals == 3 and stacks.pips[1].value == 0)
local mt = tag("MaelstromWeapon")
assert(mt.text.text == secret and mt._lastDisplayValue == nil)
activeAuras[344179].applications = 2
trackers.maelstrom()
update("MaelstromWeapon")
flush()
assert(stacks.pips[1].value == 2 and not stacks.pips[1].fd.engineAura)
local souls = resource("DevourerSoulFragments", 2)
activeAuras[1225789] = {applications = secret}
trackers.devourer()
update("DevourerSoulFragments")
flush()
assert(#intervals == 5 and intervals[5][2] % 5 == 0)
activeAuras[1217607] = {auraInstanceID = secret}
combat = true
activeAuras[1227702] = {applications = secret}
trackers.devourer()
update("DevourerSoulFragments")
flush()
assert(#intervals == 7 and not souls.pips[1].fd.engineAura)
assert(souls.pips[1].fd.alternateFill.fd.engineAura)
activeAuras[1227702].applications = 13
trackers.devourer()
update("DevourerSoulFragments")
flush()
assert(souls.pips[1].value == 2.6 and not souls.pips[1].fd.alternateFill.fd.engineAura)
combat = false
activeAuras[260286] = {applications = secret, expirationTime = secret}
trackers.spear()
assert(CDM:GetTipOfTheSpearExpirationTime() == nil)
print("PASS aura pips, public recovery, tag cache and Devourer scaling")

setSpec(267)
local shards = resource(pt.SoulShards, 5)
update(pt.SoulShards)
assert(shards.pips[3].value == 0.4)
rawPower = secret
for _, pip in ipairs(shards.pips) do
    function pip:SetValue(value) self.value = value end
end
update(pt.SoulShards)
assert(shards.pips[2].max == 20 and shards.pips[2].value == secret)
assert(tag(pt.SoulShards).text.text == 2)
rawPower = 30
update(pt.SoulShards)
assert(shards.pips[2].max == 1 and shards.pips[3].value == 1)
print("PASS fractional soul shards and secret power recovery")
methods.CanBeAccessedInContext = function() return true end
local ip, source = CreateFrame(), CreateFrame()
CDM.resourceBars.IgnorePain = ip
trackers.setIgnore(source)
trackers.ignore(source, secret)
flush()
assert(ip.fd.engineAura and ip.value == 0 and intervals[#intervals][2] == 100)
trackers.ignore(source, 70)
flush()
assert(ip.value == 70 and not ip.fd.engineAura)
CDM.useCooldownMirrors = false
charge.currentCharges = secret
assert(trackers.charges(charge, 200, 3) == secret)
activeAuras[344179].applications = secret
trackers.maelstrom()
for _, pip in ipairs(stacks.pips) do
    function pip:SetValue(value) self.value = value end
end
update("MaelstromWeapon")
assert(stacks.pips[1].value == secret)
print("PASS Ignore Pain recovery and legacy client counters")

local start, duration, enabled = 10, 30, 1
local function itemTiming() return start, duration, enabled end
C_Container = {GetItemCooldown = itemTiming}
GetInventoryItemCooldown = itemTiming
methods.RegisterEvent, methods.UnregisterEvent = noop, noop
local evaluate = loadModule("Core/TrackerCooldownWatcher", "DoEvaluateCooldownWatches")
local changes, ready = 0, {}
local function changed(kind, id, s, d, e, active, endTime)
    assert(s ~= secret and d ~= secret and e ~= secret)
    changes = changes + 1
    ready[kind] = endTime
end
CDM.WatchItemCooldown("test", 42, changed)
CDM.WatchInventorySlotCooldown("test", 13, changed)
evaluate()
assert(changes == 0)
duration = secret
evaluate()
evaluate()
assert(changes == 4 and not ready.item and not ready.slot)
duration = 30
evaluate()
evaluate()
assert(changes == 6 and ready.item == 40 and ready.slot == 40)
CDM.UnwatchAllCooldowns("test")
print("PASS restricted item and slot timing, recovery and deduplication")

local queued, restored = 0, 0
CDM.RegisterViewerDesc = noop
CDM.CreateTracker = function() return {Queue = function() queued = queued + 1 end} end
CDM.CONST.ITEM_COOLDOWN_GCD_MIN = 2
C_Item = {GetItemCount = function() return 1 end}
C_Spell.GetSpellCooldownDuration = noop
local done, watchItems, entries = loadModule("Modules/CustomCooldowns",
    "OnCustomCooldownDone, RegisterCustomWatches, iconEntries")
entries[1] = {isItem = true, id = 42, alternateItemID = 43, itemSpellID = 44}
local icon = {cdmCustomEntry = entries[1], Icon = {SetDesaturation = function() restored = restored + 1 end}}
done(icon)
assert(queued == 1 and restored == 0)
duration = 1
done(icon)
assert(queued == 1 and restored == 1)
local watched = {}
CDM.WatchItemCooldown = function(_, id) watched[id] = true end
CDM.WatchSpellState = function(_, id) watched[id] = true end
watchItems()
assert(watched[42] and watched[43] and watched[44])
print("PASS custom item completion, GCD exclusion and alternate potion watches")

local handlers, onCombat = {}, nil
function CDM:RegisterEvent(event, callback) handlers[event] = callback end
function CDM:RegisterCombatStateHandler(callback) onCombat = callback end
local dispatch = loadModule("Core/TrackerSpellCooldownWatcher", "DoDispatchSpellWatchers")
local calls = 0
local function receive(cd, charges)
    assert(cd and charges)
    calls = calls + 1
end
assert(not CDM.WatchSpellState("a", secret, receive))
assert(CDM.WatchSpellState("a", 123, receive))
assert(CDM.WatchSpellState("b", 123, receive))
handlers.SPELL_UPDATE_COOLDOWN("SPELL_UPDATE_COOLDOWN", secret)
handlers.SPELL_UPDATE_CHARGES("SPELL_UPDATE_CHARGES", secret)
CDM.UnwatchAllSpellStates("a")
dispatch()
dispatch()
assert(calls == 1)
CDM.UnwatchAllSpellStates("b")
handlers.SPELL_UPDATE_CHARGES("SPELL_UPDATE_CHARGES", secret)
dispatch()
assert(calls == 1)
print("PASS shared spell events, charge coalescing and owner removal")

local hiddenBar = true
CDM.CONST.GetConfigValue = function(_, default) return hiddenBar end
GetUnitEmpowerHoldAtMaxTime = function() return 500 end
UnitEmpoweredStagePercentages = function() return {0.4, secret} end
local castDuration = {GetRemainingDuration = function() return secret end}
UnitCastingInfo = function() return secret, secret, secret, secret, secret, nil, nil, secret, secret, secret end
UnitCastingDuration = function() return castDuration end
CDM.CastBarTicks = {Hide = noop}
local timing, segments, refreshCast, tickCast = loadModule("Modules/PlayerCastBar",
    "SetCastTiming, SetCastSegments, RefreshBarData, OnUpdate")
local liveCast = CreateFrame()
liveCast.barObj, liveCast.spellName, liveCast.txtObj = CreateFrame(), CreateFrame(), CreateFrame()
liveCast.GetScript, liveCast.GetWidth = noop, function() return 100 end
liveCast.cdmNameMaxChars = 5
function liveCast.barObj:GetTimerDuration() return self.timer end
refreshCast(liveCast)
tickCast(liveCast)
assert(liveCast.barObj.timer == castDuration and liveCast.castID == nil)
assert(liveCast.spellName.text == secret and liveCast.txtObj.text == secret)
print("PASS native timer and text with restricted cast fields")
local cast = {isEmpowered = true}
timing(cast, 1000, 3000)
assert(cast.cdmTotalDuration == 2.5)
segments(cast, 2)
assert(cast.empowerActiveCount == 0)
timing(cast, secret, secret)
assert(not cast.curStartTime and not cast.curEndTime and not cast.cdmTotalDuration)
cast.isEmpowered = false
timing(cast, 5000, 6500)
assert(cast.curEndTime == 6.5 and cast.cdmTotalDuration == 1.5)
PlayerCastingBarFrame = CreateFrame()
function PlayerCastingBarFrame:IsProtected() return true end
function PlayerCastingBarFrame:GetAlpha() return 0.8 end
function PlayerCastingBarFrame:SetAlpha(v) assert(not combat); self.alpha = v end
CDM:DisableBlizzardPlayerCastBar()
assert(PlayerCastingBarFrame.alpha == 0)
hiddenBar, combat = false, true
CDM:DisableBlizzardPlayerCastBar()
combat = false
onCombat(false)
assert(PlayerCastingBarFrame.alpha == 0.8)
print("PASS cast timing, restricted empower stages and visibility after combat")

C_SpellBook.IsSpellKnownOrInSpellBook = function() return true end
local mass, count = loadModule("Modules/MassDisintegrate", "OnEvent, function() return stacks end")
mass("SPELL_ACTIVATION_OVERLAY_GLOW_SHOW", 357208)
mass("UNIT_SPELLCAST_SUCCEEDED", "player", nil, secret)
assert(count() == 0)
mass("UNIT_SPELLCAST_SUCCEEDED", "player", nil, 357208)
assert(count() == 1)
mass("PLAYER_DEAD")
assert(count() == 0)
local lust, succeeded = loadModule("Modules/CustomBuffs", "ActivateBloodlustFromDebuff, OnSpellCastSucceeded")
CDM.db = {customBuffRegistry = {[2825] = {duration = 40}, [secret] = {duration = 1}}}
succeeded("UNIT_SPELLCAST_SUCCEEDED", "player", nil, secret)
lust({duration = secret, expirationTime = 600}, 2825)
lust({duration = 600, expirationTime = secret}, 2825)
lust({duration = 600, expirationTime = 500}, 2825)
assert(not next(CDM.CustomBuffs.activeBuffs))
print("PASS Evoker event routing and restricted custom buff triggers")

dofile("CDM/Core/TrackerUtils.lua")
local listening, received, unitEvent = true, 0
function methods:RegisterUnitEvent(event, unit)
    assert(event == "UNIT_AURA" and unit == "player")
end
function methods:SetScript(key, fn) if key == "OnEvent" then unitEvent = fn end end
CDM.RegisterTrackerEvents({IsEnabled = function() return listening end}, {"BAG_UPDATE_DELAYED"}, "UNIT_AURA",
    function(event, unit)
        if event == "UNIT_AURA" then assert(unit == "player") end
        received = received + 1
    end)
handlers.BAG_UPDATE_DELAYED("BAG_UPDATE_DELAYED")
unitEvent(nil, "UNIT_AURA", "player")
listening = false
handlers.BAG_UPDATE_DELAYED("BAG_UPDATE_DELAYED")
unitEvent(nil, "UNIT_AURA", "player")
assert(received == 2)
listening = true
unitEvent(nil, "UNIT_AURA", "player")
assert(received == 3)
C_DurationUtil = {CreateDuration = function()
    return {SetTimeFromStart = function(self, startTime, length) self.finish = startTime + length end}
end}
local item = CreateFrame()
item.Cooldown = CreateFrame()
CDM.SetTrackerTimer(item, 10, 30)
local timer = item.Cooldown.timer
CDM.SetTrackerTimer(item, 20, 40)
assert(item.Cooldown.timer == timer and timer.finish == 60)
print("PASS tracker enable and disable, player events and shared duration reuse")

do
    -- Use a deterministic clock and the actual command handler.
    local memory, captureText = 100, nil
    UpdateAddOnMemoryUsage = noop
    GetAddOnMemoryUsage = function() return memory end
    CDM.BindRefreshPerf = noop
    CDM.SetupPerfMethods()
    local originalValueUpdate = CDM._Res.UpdateBarValue
    local command = CDM.PerfCommand
    local child = function(v)
        perfNow = perfNow + 0.002
        if v == "fail" then error("profile error") end
        return nil, v, nil, 4
    end
    local originalChild = child
    local parent = function()
        perfNow = perfNow + 0.003
        return child("ok")
    end
    CDM.PerfBind("Test.child", child, function(fn) child = fn end)
    CDM.PerfBind("Test.parent", parent, function(fn) parent = fn end)
    assert(not command("status") and not command("performance") and not command(""))
    assert(command("  PeRF START  "))
    assert(child ~= originalChild and CDM._Res.UpdateBarValue ~= originalValueUpdate)
    local a,b,c,d = parent()
    assert(a == nil and b == "ok" and c == nil and d == 4)
    CDM.PerfCount("UNIT_AURA")
    command("perf start")
    local ok, failure = pcall(child, "fail")
    assert(not ok and failure:find("profile error"))
    perfNow, memory = 1, 120
    command("perf stop")
    assert(child == originalChild and not CDM.PerfCount and CDM._Res.UpdateBarValue == originalValueUpdate)
    combat = true
    command("perf report")
    combat = false
    UISpecialFrames, tinsert = {}, table.insert
    local make = CreateFrame
    function CreateFrame(kind, name)
        local f = make()
        f.TitleText = make()
        f.GetName = function() return name end
        f.SetMultiLine, f.SetFontObject, f.SetAutoFocus = noop, noop, noop
        f.SetWidth, f.SetScrollChild, f.SetCursorPosition, f.SetFocus = noop, noop, noop, noop
        f.ClearFocus, f.HighlightText, f.SetVerticalScroll = noop, noop, noop
        if kind == "EditBox" then f.SetText = function(_, text) captureText = text end end
        return f
    end
    UIParent.GetWidth, UIParent.GetHeight = function() return 1280 end, function() return 720 end
    methods.GetWidth = UIParent.GetWidth
    perfNow = 10
    command("perf report")
    assert(captureText:find("Measured time 7.000 ms/s", 1, true), captureText)
    assert(captureText:find("Test.parent   1   1.00   3.000   5.000", 1, true))
    assert(captureText:find("Test.child   2   2.00   4.000   4.000   2.0000   2.0000   1", 1, true))
    assert(captureText:find("UNIT_AURA   1   1.00", 1, true))
    assert(captureText:find("+20.0 KiB", 1, true))
    GetAddOnMemoryUsage = function() error("unavailable") end
    command("perf start")
    command("perf stop")
    command("perf report")
    assert(captureText:find("Memory delta unavailable") and not captureText:find("Test.child", 1, true))
    command("perf start")
    command("perf reset")
    assert(child == originalChild and not CDM.PerfCount)
    print("PASS profiler commands, nested timings, errors, memory fallback, copy window and reset")
end

do
    dofile("CDM/Core/SpecChange.lua")
    local spec, full, scoped, switches = 267, 0, 0, 0
    GetSpecialization = function() return 1 end
    GetSpecializationInfo = function() return spec end
    local mock = {
        loginFinished = true, GetCurrentSpecID = GetSpecializationInfo,
        InitializeSpecChangeSystem = CDM.InitializeSpecChangeSystem,
        RefreshAllForSetup = function() full = full + 1 end,
        RegisterCombatStateHandler = function(self, f) self.combat = f end,
        RegisterTalentDataHandler = function(self, f) self.talent = f end,
        RegisterSpecStateHandler = function(self, f) self.spec = f end,
        InvalidateSpecIDCache = noop, RefreshSpecData = noop, RebuildAuraOverlayEnabledMap = noop,
        CheckSpecProfileSwitch = function() switches = switches + 1 end,
        Refresh = function(_, a, b)
            if not a then full = full + 1
            else assert(a == "LAYOUT" and b == "TRACKERS"); scoped = scoped + 1 end
        end,
    }
    mock:InitializeSpecChangeSystem()
    combat = true
    for i = 1, 10 do
        mock.talent("TRAIT_CONFIG_UPDATED")
        mock.talent("SPELLS_CHANGED")
    end
    flush()
    assert(full == 0 and scoped == 0 and not mock.pendingSpecChange)
    combat = false
    mock.combat(false)
    flush()
    assert(scoped == 1 and full == 0)
    spec = 266
    mock.spec("player", "PLAYER_SPECIALIZATION_CHANGED")
    mock.talent("SPELLS_CHANGED")
    flush()
    assert(full == 1 and switches == 1)
    print("PASS combat talent coalescing and genuine spec switch")
end

do
    EventUtil = {ContinueOnAddOnLoaded = noop}
    local tick
    function methods:SetScript(key, fn)
        if key == "OnUpdate" then tick = function() fn(self) end end
    end
    dofile("CDM/Init.lua")
    local layout, style, deferred = 0, 0, 0
    CDM:RegisterRefreshCallback("layout", function() layout = layout + 1 end, 1, {"LAYOUT"})
    CDM:RegisterRefreshCallback("style", function() style = style + 1 end, 2, {"STYLE"})
    CDM.PerfCount = function(key) if key == "Refresh.deferred" then deferred = deferred + 1 end end
    CDM.loginFinished, combat = true, true
    for i = 1, 12 do CDM:Refresh(); tick() end
    assert(deferred == 12 and layout == 0 and style == 0)
    CDM:Refresh("LAYOUT")
    tick()
    assert(layout == 1 and style == 0)
    combat = false
    CDM:FlushDeferredRefresh()
    tick()
    CDM:FlushDeferredRefresh()
    tick()
    assert(layout == 2 and style == 1)
    combat = true
    CDM:Refresh()
    CDM:RefreshAllForSetup()
    tick()
    combat = false
    CDM:FlushDeferredRefresh()
    tick()
    assert(layout == 3 and style == 2)
    print("PASS full refresh coalescing, scoped updates and setup in combat")
end
