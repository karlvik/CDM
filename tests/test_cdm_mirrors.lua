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
