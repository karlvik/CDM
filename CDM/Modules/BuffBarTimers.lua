local AddonName = "CDM"
local CDM = _G[AddonName]

local CDM_C = CDM and CDM.CONST or {}
local VIEWERS = CDM_C.VIEWERS
local BORDER = CDM.BORDER
local GCU = CDM.GroupContainerUtils

local LSM = LibStub("LibSharedMedia-3.0")
local Pixel = CDM.Pixel
local Snap = Pixel.Snap

local InCombatLockdown = InCombatLockdown
local issecretvalue = issecretvalue
local GetTime = GetTime
local GetTotemDuration = GetTotemDuration
local math_floor = math.floor
local math_ceil = math.ceil
local math_max = math.max
local math_min = math.min
local format = string.format
local table_wipe = wipe

-- On 12.2, a tracking bar owns the public fill until an aura slot has
-- bound its replacement. The 12.1 path still mirrors the viewer directly.
--
-- Bars are fully self-contained (see BuffBarModel.lua): every visual is read
-- off the bar itself, never off a global. Groups own placement only. Bars live
-- either ungrouped (rendered against the buff-bar viewer's anchor container) or
-- inside a group (rendered against that group's own container).

local supportsAuraBars = select(4, GetBuildInfo()) >= 120100

-- Frame-level plan, all relative to a bar's StatusBar.
--
-- Threshold overlays chain upward one level each (overlay i sits at base + i),
-- so the band they occupy must be RESERVED: with a fixed border offset of +1
-- the second overlay onwards climbs over the border and paints across it.
-- Everything that has to stay above the fill therefore clears the whole band.
local MAX_THRESHOLD_LEVELS = 12
local LEVEL_BORDER = MAX_THRESHOLD_LEVELS + 1
local LEVEL_TICKS  = MAX_THRESHOLD_LEVELS + 2
local LEVEL_TEXT   = MAX_THRESHOLD_LEVELS + 4

local M = CDM.BUFFBAR
local Charge = CDM.ChargeBars
local GetSpellTexture, GetSpellName = C_Spell.GetSpellTexture, C_Spell.GetSpellName
local IsUsableSID = M.IsUsableSID

-- In restricted content (combat, M+, PvP) aura data is a Secret Value. It may
-- be passed to C functions and compared against nil with `~= nil`, but never
-- truth-tested (`if x then`), compared, concatenated or printed -- so every
-- guard below must nil-check with `~= nil` BEFORE calling this.
local function IsSecret(v)
    return issecretvalue and issecretvalue(v)
end

local function GetSpecID()
    return (CDM.GetCurrentSpecID and CDM:GetCurrentSpecID()) or nil
end

local function GetBuffBarViewer()
    return _G[VIEWERS.BUFF_BAR]
end

-- IsPlayerSpell is deprecated; C_SpellBook.IsSpellKnown is the 11.x+ form.
local function SpellIsKnown(sid)
    if C_SpellBook and C_SpellBook.IsSpellKnown then
        local ok, known = pcall(C_SpellBook.IsSpellKnown, sid)
        if ok then return known and true or false end
    end
    if IsPlayerSpell then return IsPlayerSpell(sid) and true or false end
    return true
end

-- Canonical spell id for a viewer frame. Returns nil when the id is secret,
-- which the assignment passes treat as "trust the sticky binding".
local function GetCanonicalSID(frame)
    if not frame then return nil end
    if frame.GetAuraSpellID then
        local ok, sid = pcall(frame.GetAuraSpellID, frame)
        if ok and IsUsableSID(sid) then return sid end
    end
    if frame.GetSpellID then
        local ok, sid = pcall(frame.GetSpellID, frame)
        if ok and IsUsableSID(sid) then return sid end
    end
    local info = frame.cooldownInfo
    if type(info) == "table" then
        if IsUsableSID(info.overrideSpellID) then return info.overrideSpellID end
        if IsUsableSID(info.spellID) then return info.spellID end
    end
    return nil
end

-- Comparisons go through IsUsableSID first: a secret id throws on `==`, and
-- cooldownInfo carries secret ids in combat (GetCanonicalSID guards the very
-- same fields). An unguarded compare here would propagate out of the layout
-- pass, which does not pcall this path.
local function MatchesSID(info, sid)
    if not info or not IsUsableSID(sid) then return false end
    if IsUsableSID(info.overrideSpellID) and info.overrideSpellID == sid then return true end
    if IsUsableSID(info.spellID) and info.spellID == sid then return true end
    local linked = info.linkedSpellIDs
    if linked then
        for i = 1, #linked do
            local lid = linked[i]
            if IsUsableSID(lid) and lid == sid then return true end
        end
    end
    return false
end

local function GetFrameCooldownInfo(frame)
    local cdID = frame and frame.cooldownID
    if not cdID then return frame and frame.cooldownInfo or nil end
    local gci = C_CooldownViewer and C_CooldownViewer.GetCooldownViewerCooldownInfo
    if not gci then return frame.cooldownInfo end
    local ok, info = pcall(gci, cdID)
    if ok and info then return info end
    return frame.cooldownInfo
end

-- Does this config want that spell id? Honours the captured talent base form.
local function CfgWantsSID(cfg, sid)
    if not sid then return false end
    if cfg.spellID and cfg.spellID > 0 then
        if sid == cfg.spellID then return true end
        if cfg.baseSpellID and cfg.baseSpellID > 0 and sid == cfg.baseSpellID then return true end
    end
    return false
end

-- While talented, cooldownInfo reports the override in overrideSpellID and the
-- base in spellID; capture the base so the bar still matches once untalented.
local function MatchFrameToConfig(frame, cfg)
    local info = GetFrameCooldownInfo(frame)
    if type(info) ~= "table" then return false end

    if IsUsableSID(cfg.spellID) and not cfg.baseSpellID
        and IsUsableSID(info.overrideSpellID) and info.overrideSpellID == cfg.spellID
        and IsUsableSID(info.spellID) and info.spellID ~= cfg.spellID then
        cfg.baseSpellID = info.spellID
    end

    if cfg.spellID and cfg.spellID > 0 then
        if MatchesSID(info, cfg.spellID) then return true end
        if cfg.baseSpellID and cfg.baseSpellID > 0 and MatchesSID(info, cfg.baseSpellID) then
            return true
        end
    end
    return false
end

-- One config -> at most one frame, each frame consumed once. Eclipse-style
-- sibling frames share one cooldownInfo, so greedy matching would bind both
-- configs to whichever enumerates first.

local assignment    = {}
local frameScratch  = {}
local consumedSet   = {}
local frameSID      = {}
local stickyFrame   = {}     -- cfg -> frame (frame refs NEVER touch cfg itself)
local assignDirty   = true
local assignedFor   = nil

-- Flat view of every configured bar, rebuilt whenever composition changes.
local allEntries = {}
local entriesDirty = true
local entriesSpec = nil
local hasChargeBars = false

function CDM.InvalidateBuffBarTimerFrames()
    wipe(stickyFrame)
    assignDirty = true
end

local function InvalidateEntries()
    entriesDirty = true
    assignDirty = true
end
CDM.InvalidateBuffBarEntries = InvalidateEntries

-- Ordered list of every bar in the spec, ungrouped first then per group.
local function GetEntries()
    local specID = GetSpecID()
    if not entriesDirty and entriesSpec == specID then return allEntries end
    entriesDirty = false
    entriesSpec = specID
    M.CollectAllBars(allEntries, specID)
    hasChargeBars = false
    for i = #allEntries, 1, -1 do
        if allEntries[i].bar.barType == M.TYPE_CHARGE then
            hasChargeBars = true
        elseif not supportsAuraBars then
            -- Only the viewer-backed bars require 12.1.
            table.remove(allEntries, i)
        end
    end
    return allEntries
end
CDM.GetBuffBarEntries = GetEntries

local function FrameStillActive(frames, target)
    for i = 1, #frames do
        if frames[i] == target then return true end
    end
    return false
end

-- `bars` here is the flat list of bar configs (not the raw db list) so that
-- grouped and ungrouped bars compete for viewer frames in one pass.
local scratchCfgList = {}
local function BuildCfgList()
    local entries = GetEntries()
    table_wipe(scratchCfgList)
    for i = 1, #entries do
        local cfg = entries[i].bar
        if cfg.barType ~= M.TYPE_CHARGE then scratchCfgList[#scratchCfgList + 1] = cfg end
    end
    return scratchCfgList
end

local function AssignFramesToConfigs(bars)
    -- The pairing only moves on composition edges; the table identity check
    -- catches spec swaps that replace it without an invalidation site.
    if not assignDirty and assignedFor == bars then
        return assignment
    end
    assignDirty = false
    assignedFor = bars
    wipe(assignment)
    if not bars or #bars == 0 then return assignment end

    local viewer = GetBuffBarViewer()
    local pool = viewer and viewer.itemFramePool
    if not pool then return assignment end

    -- Snapshot once (enumeration is consumed); resolve canonical ids once
    -- rather than O(configs x frames) pcalls per tick.
    wipe(frameScratch)
    wipe(frameSID)
    local n = 0
    for frame in CDM.EnumerateViewerFrames(viewer) do
        n = n + 1
        frameScratch[n] = frame
        frameSID[frame] = GetCanonicalSID(frame)
    end

    wipe(consumedSet)

    -- Pass 1: sticky. Frame object identity never goes secret, so a pairing
    -- locked in out of combat survives when the id turns secret mid-fight.
    for _, cfg in ipairs(bars) do
        local bound = stickyFrame[cfg]
        if bound and not consumedSet[bound] and FrameStillActive(frameScratch, bound) then
            local sid = frameSID[bound]
            if sid then
                -- Clean read available: keep only if still the right variant
                -- (self-heals a recycled pool frame).
                if CfgWantsSID(cfg, sid) then
                    assignment[cfg] = bound
                    consumedSet[bound] = true
                else
                    stickyFrame[cfg] = nil
                end
            else
                -- Secret: trust the binding locked in earlier.
                assignment[cfg] = bound
                consumedSet[bound] = true
            end
        end
    end

    -- Pass 2: exact per-frame identity. Locks the sticky binding.
    for _, cfg in ipairs(bars) do
        if not assignment[cfg] then
            for i = 1, n do
                local frame = frameScratch[i]
                if not consumedSet[frame] then
                    local sid = frameSID[frame]
                    if sid and CfgWantsSID(cfg, sid) then
                        assignment[cfg] = frame
                        consumedSet[frame] = true
                        stickyFrame[cfg] = frame
                        break
                    end
                end
            end
        end
    end

    -- Pass 3: cooldownInfo/linkedSpellIDs fallback. Do NOT sticky a fuzzy
    -- match -- let a later clean read re-pair it exactly in pass 2.
    for _, cfg in ipairs(bars) do
        if not assignment[cfg] then
            for i = 1, n do
                local frame = frameScratch[i]
                if not consumedSet[frame] and MatchFrameToConfig(frame, cfg) then
                    assignment[cfg] = frame
                    consumedSet[frame] = true
                    break
                end
            end
        end
    end

    return assignment
end

CDM.AssignBuffBarTimerFrames = AssignFramesToConfigs
CDM.BuildBuffBarCfgList = BuildCfgList

-- Which Blizzard frames our own bars currently mirror. Layout.lua excludes
-- these from Blizzard's own row so the buff is not drawn twice. Alpha is
-- restored for any frame that stops being mirrored.
local mirroredFrames = setmetatable({}, { __mode = "k" })
local prevMirrored = setmetatable({}, { __mode = "k" })

function CDM.GetBuffBarTimerMirroredFrames()
    local cfgList = BuildCfgList()
    wipe(mirroredFrames)
    if #cfgList > 0 then
        local map = AssignFramesToConfigs(cfgList)
        for _, frame in pairs(map) do
            mirroredFrames[frame] = true
        end
    end
    -- Restore anything we hid last pass that is no longer mirrored.
    for frame in pairs(prevMirrored) do
        if not mirroredFrames[frame] and CDM.CanAccessViewerObject(frame) then
            if frame.SetAlpha then frame:SetAlpha(1) end
            prevMirrored[frame] = nil
        end
    end
    for frame in pairs(mirroredFrames) do
        prevMirrored[frame] = true
    end
    return mirroredFrames
end

-- Picker source: what Blizzard currently shows in the CDM buff-bar viewer.
-- Consumed by the Options "Add Bar" picker.

function CDM.GetBuffBarTrackedSpells()
    local result = {}
    local viewer = GetBuffBarViewer()
    if not viewer or not viewer.itemFramePool then return result end

    local seen = {}
    for frame in CDM.EnumerateViewerFrames(viewer) do
        if frame:IsShown() or frame.cooldownInfo then
            local sid = GetCanonicalSID(frame)
            if sid and not seen[sid] then
                seen[sid] = true
                local name = C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(sid)
                if C_Spell and C_Spell.GetSpellSubtext then
                    local sub = C_Spell.GetSpellSubtext(sid)
                    if sub and sub ~= "" then name = (name or ("Spell " .. sid)) .. " (" .. sub .. ")" end
                end
                result[#result + 1] = {
                    spellID = sid,
                    name = name or ("Spell " .. sid),
                    icon = C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(sid),
                    layoutIndex = frame.layoutIndex or 0,
                }
            end
        end
    end

    table.sort(result, function(a, b)
        if a.layoutIndex ~= b.layoutIndex then return a.layoutIndex < b.layoutIndex end
        return a.spellID < b.spellID
    end)
    return result
end

-- Blizzard bar FontString discovery (cached; never stored on the Blizz frame)

local blizzFS = setmetatable({}, { __mode = "k" })

local function GetBlizzBarFontStrings(blizzBar)
    if not blizzBar then return nil, nil end
    local cached = blizzFS[blizzBar]
    if cached then
        return cached.nameFS or nil, cached.timerFS or nil
    end
    -- The StatusBar carries 2 FontStrings: [1] spell name, [2] timer.
    local nameFS, timerFS
    local idx = 0
    local regions = { blizzBar:GetRegions() }
    for i = 1, #regions do
        local rgn = regions[i]
        if rgn and rgn.GetObjectType and rgn:GetObjectType() == "FontString" then
            idx = idx + 1
            if idx == 1 then nameFS = rgn
            elseif idx == 2 then timerFS = rgn end
        end
    end
    blizzFS[blizzBar] = { nameFS = nameFS or false, timerFS = timerFS or false }
    return nameFS, timerFS
end

-- Local time formatting -- ONLY for self-driven bars where numbers are clean.
-- Whole seconds use ceil, matching Blizzard's aura timers: a buff with 16.5s
-- left reads "17", not "16". Flooring showed every buff a second low.

local function FormatTime(remaining)
    if remaining >= 3600 then return format("%dh", math_floor(remaining / 3600)) end
    if remaining >= 60   then return format("%dm", math_floor(remaining / 60))   end
    if remaining >= 10   then return format("%d",  math_ceil(remaining))         end
    return format("%.1f", remaining)
end

-- Hosts. Ungrouped bars render into the buff-bar viewer's anchor container
-- (preserving the old behaviour and the Positions tab controls); each group
-- gets its own movable container.

local ungroupedHost
local groupContainers = {}

local function GetContainerForAnchorTarget(anchorTarget)
    local anchorContainers = CDM.anchorContainers
    if not anchorContainers then return nil end
    if anchorTarget == "essential" then
        return anchorContainers[CDM_C.VIEWERS.ESSENTIAL]
    end
    if anchorTarget == "buff" then
        return anchorContainers[CDM_C.VIEWERS.BUFF]
    end
    if anchorTarget == "buffBar" then
        return anchorContainers[CDM_C.VIEWERS.BUFF_BAR]
    end
    return nil
end

local barGroupSets = { groups = nil }
CDM.buffBarGroupContainers = groupContainers
CDM.buffBarGroupSets = barGroupSets

local bbDescriptor = GCU and GCU.CreateDescriptor({
    containers = groupContainers,
    namePrefix = "CDM_BuffBarGroup",
    callbackPrefix = "CDM_BuffBarGroup_",
    getSets = function() return barGroupSets end,
})

-- The fallback host is only a stand-in for the window before the viewer's
-- anchor container exists. Cache the real container permanently, but never the
-- fallback -- doing so would strand every ungrouped bar on a frame the
-- Positions tab does not drive.
local ungroupedFallbackHost

local function GetUngroupedHost()
    if ungroupedHost then return ungroupedHost end

    local viewer = GetBuffBarViewer()
    if viewer and CDM.GetOrCreateAnchorContainer then
        local container = CDM:GetOrCreateAnchorContainer(viewer)
        if container then
            ungroupedHost = container
            return ungroupedHost
        end
    end

    if not ungroupedFallbackHost then
        ungroupedFallbackHost = _G["CDM_BBTHost"]
            or CreateFrame("Frame", "CDM_BBTHost", UIParent)
        if not ungroupedFallbackHost:GetPoint() then
            ungroupedFallbackHost:SetSize(200, 20)
            ungroupedFallbackHost:SetPoint("CENTER")
        end
    end
    return ungroupedFallbackHost
end

-- Host for an entry: its group's container, or the ungrouped host.
local function GetHostFor(entry)
    if entry.groupIndex and bbDescriptor then
        return bbDescriptor:GetOrCreateContainer(entry.groupIndex)
    end
    return GetUngroupedHost()
end

-- Our bars

local barFrames = {}          -- index (into entries) -> our bar frame

local function CreateBar(index, parent)
    local wrap = CreateFrame("Frame", nil, parent)

    local sb = CreateFrame("StatusBar", nil, wrap)
    sb:SetAllPoints(wrap)
    wrap._bar = sb

    local bg = sb:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(sb)
    wrap._bg = bg

    -- Tick marks sit above the fill and its threshold overlays, but BELOW the
    -- text overlay, so a tick never stripes the stack number. Both clear the
    -- reserved threshold band (see the frame-level plan above).
    local tickHost = CreateFrame("Frame", nil, wrap)
    tickHost:SetAllPoints(sb)
    tickHost:SetFrameLevel(sb:GetFrameLevel() + LEVEL_TICKS)
    wrap._tickHost = tickHost

    local textOverlay = CreateFrame("Frame", nil, wrap)
    textOverlay:SetAllPoints(sb)
    textOverlay:SetFrameLevel(sb:GetFrameLevel() + LEVEL_TEXT)

    local spark = textOverlay:CreateTexture(nil, "ARTWORK")
    spark:Hide()
    wrap._spark = spark

    local nameText = textOverlay:CreateFontString(nil, "OVERLAY")
    wrap._nameText = nameText

    local timerText = textOverlay:CreateFontString(nil, "OVERLAY")
    wrap._timerText = timerText

    local stackText = textOverlay:CreateFontString(nil, "OVERLAY")
    wrap._stackText = stackText

    -- The icon lives on its own frame so it can carry a border of its own,
    -- matching what ApplyBarStyle did for Blizzard's bars.
    local iconFrame = CreateFrame("Frame", nil, wrap)
    local icon = iconFrame:CreateTexture(nil, "ARTWORK")
    icon:SetAllPoints(iconFrame)
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    wrap._iconFrame = iconFrame
    wrap._icon = icon

    -- Border hosts. Borders are drawn by CDM.BORDER onto a dedicated frame
    -- laid over the target, exactly as EnsureIconBorder does in Style.lua.
    wrap._barBorderHost = CreateFrame("Frame", nil, wrap)
    wrap._iconBorderHost = CreateFrame("Frame", nil, wrap)

    wrap:Hide()
    barFrames[index] = wrap
    return wrap
end

-- Create/refresh a border on a host frame covering `target`. Mirrors
-- EnsureIconBorder in Style.lua: rebuild only when the border version moves.
-- Empty frameData: ResolveCurrentBorderColor falls through to the configured
-- borderColor, which is what a plain bar wants (no pandemic/override state).
local borderCtx = {}
local function EnsureBorder(bar, hostKey, verKey, target, levelOffset)
    local bh = bar[hostKey]
    if not bh or not BORDER then return end

    if CDM_C.GetConfigValue("borderFile", "1 Pixel") == "None" then
        if bh.border then bh.border:Hide() end
        return
    end

    local version = CDM.borderStyleVersion or 0
    if bar[verKey] ~= version or not bh.border then
        bar[verKey] = version
        BORDER:CreateBorder(bh, { forceUpdate = true })
        local inner = bh.border
        if inner and inner.SetBackdropBorderColor then
            local color = BORDER:ResolveCurrentBorderColor(borderCtx)
            if color then inner:SetBackdropBorderColor(color.r, color.g, color.b, 1) end
        end
    elseif bh.border and not bh.border:IsShown() then
        bh.border:Show()
    end

    bh:ClearAllPoints()
    bh:SetAllPoints(target)
    bh:SetFrameLevel((target:GetFrameLevel() or 0) + (levelOffset or 1))
end

local function ResolveTexture(name)
    return (LSM and LSM:Fetch("statusbar", name or "Solid"))
        or "Interface\\TargetingFrame\\UI-StatusBar"
end

local function EffectiveWidth(cfg)
    local w = cfg.width or 0
    if w == 0 then
        w = (CDM.CalculateEssentialRow1Width and CDM.CalculateEssentialRow1Width()) or 200
    end
    return Snap(w)
end

-- Stack-bar scaffolding, defined below StyleBar (it needs ResolveTexture and
-- the model helpers) but called from inside it.
local BuildStackLayers, BuildTicks, ReleaseStackLayers, ReleaseTicks
local AnchorStackOverlays

local function StyleSpark(bar, cfg, height)
    if cfg.barType == M.TYPE_CHARGE then bar._spark:Hide(); return end
    local fd = CDM.is122 and CDM.GetFrameData(bar)
    local slotOwnsSpark = fd and fd.fillBound
    bar._spark:SetShown(cfg.showSpark == true and not slotOwnsSpark)
    if cfg.showSpark ~= true then return end
    local border = cfg.hideBorder ~= true and bar._barBorderHost.border
    if border and not border:IsShown() then border = nil end
    CDM.StyleSolidBarSpark(bar._spark, bar._bar, height, border)
end

-- Style one bar entirely from its own config. `offsetAccum` is how far the
-- run of bars already extends inside this host, and `grow` comes from the
-- owning group (or the bar itself when ungrouped).
local function StyleBar(bar, cfg, offsetAccum, grow, host)
    local h = Snap(cfg.height or 20)
    local width = EffectiveWidth(cfg)
    local sb = bar._bar

    bar:SetParent(host)
    bar:SetSize(width, h)
    bar._layoutPoint = grow == "UP" and "BOTTOMLEFT" or "TOPLEFT"
    bar._layoutOffset = grow == "UP" and offsetAccum or -offsetAccum
    bar._layoutHeight = h

    -- Anchor the icon FRAME (the texture fills it); the frame is what a border
    -- can be laid over.
    local iconSize = h
    local iconPos = cfg.iconPosition or "LEFT"
    local iconGap = Snap(cfg.iconGap or 1)
    local icf = bar._iconFrame
    if iconPos == "HIDDEN" then
        icf:Hide()
        sb:ClearAllPoints()
        sb:SetPoint("LEFT", bar, "LEFT", 0, 0)
        sb:SetPoint("RIGHT", bar, "RIGHT", 0, 0)
    else
        icf:Show()
        icf:SetSize(iconSize, iconSize)
        icf:ClearAllPoints()
        sb:ClearAllPoints()
        if iconPos == "RIGHT" then
            icf:SetPoint("RIGHT", bar, "RIGHT", 0, 0)
            sb:SetPoint("LEFT", bar, "LEFT", 0, 0)
            sb:SetPoint("RIGHT", icf, "LEFT", -iconGap, 0)
        else
            icf:SetPoint("LEFT", bar, "LEFT", 0, 0)
            sb:SetPoint("LEFT", icf, "RIGHT", iconGap, 0)
            sb:SetPoint("RIGHT", bar, "RIGHT", 0, 0)
        end
    end
    sb:SetHeight(h)

    local texture = ResolveTexture(cfg.texture)
    sb:SetStatusBarTexture(texture)
    bar._timerEnd, bar._totemTimer = nil, nil
    bar._chargeRevision, bar._chargeDuration = nil, nil
    if sb.chargeHost and cfg.barType ~= M.TYPE_CHARGE then sb.chargeHost:Hide() end
    bar._bg:SetShown(cfg.barType ~= M.TYPE_CHARGE)
    if cfg.barType == M.TYPE_CHARGE then
        sb:SetMinMaxValues(0, 1)
        sb:SetValue(0)
        bar._chargeTexture = texture
        bar._chargeWidth = math_max(1, width - (iconPos == "HIDDEN" and 0 or h + iconGap))
        bar._chargeLayoutDirty = true
        bar._timerText:SetAlpha(1)
    elseif CDM.is122 and cfg.barType == M.TYPE_TIMER then
        Pixel.DisableTextureSnap(sb:GetStatusBarTexture())
    end
    local bc = cfg.barColor
    sb:SetStatusBarColor(bc.r, bc.g, bc.b, bc.a or 1)
    bar._bg:SetTexture(texture)
    local bgc = cfg.bgColor
    bar._bg:SetVertexColor(bgc.r, bgc.g, bgc.b, bgc.a or 0.8)

    local fontPath = CDM_C.GetBaseFontPath()
    local fontOutline = CDM_C.GetBaseFontOutline()

    local nameText = bar._nameText
    -- Pixel.FontSize pre-multiplies by the UI scale, so the FontString must
    -- ignore its parent's scale or the size is applied twice -- that is what
    -- made the text render smaller than Blizzard's at the same configured size.
    nameText:SetIgnoreParentScale(true)
    nameText:SetFont(fontPath, Pixel.FontSize(cfg.nameFontSize or 15), fontOutline)
    local nc = cfg.nameColor
    nameText:SetTextColor(nc.r, nc.g, nc.b, nc.a or 1)
    nameText:SetShadowOffset(0, 0)
    nameText:SetWordWrap(false)
    nameText:SetJustifyH("LEFT")
    nameText:ClearAllPoints()
    nameText:SetPoint("LEFT", sb, "LEFT", cfg.nameOffsetX or 2, cfg.nameOffsetY or 0)
    nameText:SetPoint("RIGHT", sb, "RIGHT", -30, cfg.nameOffsetY or 0)
    nameText:SetShown(cfg.showName ~= false)

    local durPos = cfg.durationPosition or "RIGHT"
    local timerText = bar._timerText
    timerText:SetIgnoreParentScale(true)
    timerText:SetFont(fontPath, Pixel.FontSize(cfg.durationFontSize or 15), fontOutline)
    local dc = cfg.durationColor
    timerText:SetTextColor(dc.r, dc.g, dc.b, dc.a or 1)
    timerText:SetShadowOffset(0, 0)
    timerText:SetJustifyH(cfg.barType == M.TYPE_CHARGE and "CENTER" or durPos)
    if cfg.barType ~= M.TYPE_CHARGE then
        timerText:ClearAllPoints()
        -- Centre includes the icon, while edge anchors stay on the fill.
        if durPos == "CENTER" then
            timerText:SetPoint("CENTER", bar, "CENTER", cfg.durationOffsetX or -2, cfg.durationOffsetY or 0)
        else
            timerText:SetPoint(durPos, sb, durPos, cfg.durationOffsetX or -2, cfg.durationOffsetY or 0)
        end
    end

    local stackPos = cfg.applicationsPosition or "CENTER"
    local stackText = bar._stackText
    stackText:SetIgnoreParentScale(true)
    stackText:SetFont(fontPath, Pixel.FontSize(cfg.applicationsFontSize or 15), fontOutline)
    local ac = cfg.applicationsColor
    stackText:SetTextColor(ac.r, ac.g, ac.b, ac.a or 1)
    stackText:SetShadowOffset(0, 0)
    stackText:SetJustifyH(stackPos)
    stackText:ClearAllPoints()
    if stackPos == "CENTER" then
        stackText:SetPoint("CENTER", bar, "CENTER", cfg.applicationsOffsetX or 0, cfg.applicationsOffsetY or 0)
    else
        stackText:SetPoint(stackPos, sb, stackPos, cfg.applicationsOffsetX or 0, cfg.applicationsOffsetY or 0)
    end
    stackText:SetShown(cfg.showApplications ~= false)

    -- Stack scaffolding: the fill range encodes the scale, so the C layer does
    -- count/maxStacks and Lua never divides. A timer bar's range is driven by
    -- the mirrored Blizzard bar instead, so only rebuild here for stack bars.
    if cfg.barType == M.TYPE_STACK then
        -- NormalizeBar guarantees maxStacks >= 1, so the span is never zero.
        sb:SetMinMaxValues(0, cfg.maxStacks)
        sb:SetValue(0)
        BuildStackLayers(bar, cfg)
        BuildTicks(bar, cfg, width - (iconPos == "HIDDEN" and 0 or iconSize + iconGap))
        bar._tickHost:Show()
    else
        ReleaseStackLayers(bar)
        ReleaseTicks(bar)
        bar._tickHost:Hide()
    end

    -- Borders last: they overlay the finished geometry. The bar's own border
    -- sits above the whole threshold-overlay band so a high threshold cannot
    -- paint over it; the icon border has no overlays to clear.
    local outerBorder = not cfg.hideBorder and not (cfg.barType == M.TYPE_CHARGE and cfg.chargeSpacing > 0)
    bar._barBorderHost:SetShown(outerBorder)
    bar._iconBorderHost:SetShown(cfg.hideBorder ~= true and iconPos ~= "HIDDEN")
    if outerBorder then
        EnsureBorder(bar, "_barBorderHost", "_barBorderVer", sb, LEVEL_BORDER)
    end
    if cfg.hideBorder ~= true and iconPos ~= "HIDDEN" then
        EnsureBorder(bar, "_iconBorderHost", "_iconBorderVer", icf, 1)
    end

    StyleSpark(bar, cfg, h)
    return width, h
end

-- Set by BuffBarDecimals.lua: _engBtn / _engFS are the engine's slot button and
-- FontString -- both are forbidden to read after initializeFrame and throw in
-- combat. While _engineOwnsTimer is set, the engine's FS is the visible one and
-- the tick only hides its own.
local function MirrorFill(sb, blizzBar)
    local lo, hi = blizzBar:GetMinMaxValues()
    local value = blizzBar:GetValue()
    if CDM.is122 and (IsSecret(lo) or IsSecret(hi) or IsSecret(value)) then return end
    sb:SetMinMaxValues(lo, hi)
    sb:SetValue(value)
end

-- Stack-bar scaffolding
--
-- A stack bar reuses the base StatusBar as its fill, ranged (0, maxStacks), and
-- stacks threshold recolors on top of it as full-width StatusBars ranged
-- (T-1, T). Behaviour falls out of SetValue alone:
--   count < T-1  -> clamps to min -> 0% wide  -> invisible
--   count >= T   -> clamps to max -> 100% wide -> fully recolored
-- Highest crossed threshold wins purely by DRAW ORDER: overlay i is parented to
-- overlay i-1, and a child always renders above its parent. No `count >= T`
-- comparison ever runs, which is exactly what makes this legal when the count
-- is a secret value.

ReleaseStackLayers = function(bar)
    local layers = bar._thrOverlays
    if not layers then return end
    -- Top-down: overlay i is parented to overlay i-1, so releasing a parent
    -- first would orphan the rest of the chain.
    for i = #layers, 1, -1 do
        local ov = layers[i]
        if ov then
            ov:Hide()
            ov:ClearAllPoints()
            ov:SetParent(nil)
        end
        layers[i] = nil
    end
end

ReleaseTicks = function(bar)
    local ticks = bar._ticks
    if not ticks then return end
    for i = #ticks, 1, -1 do
        local t = ticks[i]
        if t then
            t:Hide()
            t:ClearAllPoints()
            t:SetParent(nil)
        end
        ticks[i] = nil
    end
end

-- Anchoring is the detail that breaks everything if missed: overlays anchor to
-- the base bar's FILL TEXTURE, never to the frame. Anchored to the frame they
-- span the full width, so the bar reads as permanently full the instant the
-- lowest threshold is crossed.
--
-- This must re-run on every rebuild: changing the status bar texture makes
-- GetStatusBarTexture() return a NEW object, and overlays still anchored to the
-- old one silently stop tracking the fill.
AnchorStackOverlays = function(bar)
    local layers = bar._thrOverlays
    if not layers or #layers == 0 then return end
    local sb = bar._bar
    local fillTex = sb and sb:GetStatusBarTexture()
    if not fillTex then return end
    for i = 1, #layers do
        local ov = layers[i]
        if ov then
            ov:ClearAllPoints()
            ov:SetAllPoints(fillTex)
        end
    end
end

BuildStackLayers = function(bar, cfg)
    ReleaseStackLayers(bar)
    bar._thrOverlays = bar._thrOverlays or {}

    local maxStacks = cfg.maxStacks or 0
    if maxStacks < 1 then return end

    local thresholds = M.GetSortedThresholds(cfg)
    local sb = bar._bar
    local baseLevel = sb:GetFrameLevel()
    local parent = sb

    -- Hard cap: the levels above the fill are reserved for the border, ticks
    -- and text, so the chain must not grow past its band.
    local count = math_min(#thresholds, MAX_THRESHOLD_LEVELS)

    for i = 1, count do
        local t = thresholds[i]
        local ov = CreateFrame("StatusBar", nil, parent)
        ov:SetStatusBarTexture(ResolveTexture(cfg.texture))
        -- The (T-1, T) range is what turns "is this threshold crossed" into a
        -- clamp the C layer performs, instead of a Lua comparison.
        ov:SetMinMaxValues(t.stacks - 1, t.stacks)
        ov:SetValue(t.stacks - 1)
        local c = t.color
        if type(c) == "table" then
            ov:SetStatusBarColor(c.r or 1, c.g or 1, c.b or 1, c.a or 1)
        end
        ov:SetFrameLevel(baseLevel + i)
        bar._thrOverlays[i] = ov
        -- Chain: each overlay parents to the previous so draw order ascends
        -- with threshold value.
        parent = ov
    end

    AnchorStackOverlays(bar)
end

-- Snap the left edge after centring so odd-width dividers also land on pixels.
function M.PlaceStackTick(tick, host, fillWidth, value, maxStacks, tickWidth)
    local pixel = Pixel.GetSize(host)
    local pixels = math_max(1, math_floor(fillWidth / pixel + 0.5))
    local thickness = math_min(pixels, math_max(1, math_floor(tickWidth + 0.5)))
    local left = math_floor(value * pixels / maxStacks - thickness / 2 + 0.5)
    local offset = math_max(0, math_min(left, pixels - thickness)) * pixel
    tick:ClearAllPoints()
    tick:SetWidth(thickness * pixel)
    tick:SetPoint("TOPLEFT", host, "TOPLEFT", offset, 0)
    tick:SetPoint("BOTTOMLEFT", host, "BOTTOMLEFT", offset, 0)
    Pixel.DisableTextureSnap(tick)
end

BuildTicks = function(bar, cfg, fillWidth)
    ReleaseTicks(bar)
    bar._ticks = bar._ticks or {}

    local maxStacks = cfg.maxStacks or 0
    local tickWidth = cfg.tickWidth or 1
    if maxStacks < 2 or tickWidth <= 0 then return end

    local values = M.ParseTickValues(cfg.tickValues, maxStacks)
    if #values == 0 then return end

    if fillWidth <= 0 then return end

    local host = bar._tickHost
    local tc = cfg.tickColor or { r = 0, g = 0, b = 0, a = 1 }

    for i = 1, #values do
        local n = values[i]
        local tex = host:CreateTexture(nil, "OVERLAY")
        tex:SetColorTexture(tc.r or 0, tc.g or 0, tc.b or 0, tc.a or 1)
        M.PlaceStackTick(tex, host, fillWidth, n, maxStacks, tickWidth)
        bar._ticks[i] = tex
    end
end

-- Icon / name resolution

local function ResolveIconSpellID(cfg)
    local sid = cfg.spellID
    if C_Spell and C_Spell.GetOverrideSpell and IsUsableSID(sid) then
        local ov = C_Spell.GetOverrideSpell(sid)
        if IsUsableSID(ov) and ov ~= sid then return ov end
    end
    -- Saved the override form, now untalented: the saved form is no longer a
    -- known spell but its captured base is -- show the base form's icon.
    if IsUsableSID(cfg.baseSpellID) and IsUsableSID(sid)
        and not SpellIsKnown(sid) and SpellIsKnown(cfg.baseSpellID) then
        return cfg.baseSpellID
    end
    return sid
end

-- Matches PlayerCastBar's cdmNameMaxChars handling.
local function TruncateName(str, maxChars)
    if not maxChars or maxChars <= 0 or not str then return str end
    if #str <= maxChars then return str end
    return str:sub(1, maxChars) .. "..."
end

local function UpdateIconAndName(bar, cfg, blzChild, blizzBar)
    -- Icon priority: Blizzard's own texture (already override-resolved), then
    -- live aura data (Roll the Bones), then the config's spell. Non-config
    -- writes clear the cached id so the fallback can't skip against it.
    local ic = bar._icon
    if (cfg.iconPosition or "LEFT") ~= "HIDDEN" and ic then
        local wrote = false
        local blizzIcon = blzChild and (blzChild.Icon or (blzChild.Bar and blzChild.Bar.Icon))
        if CDM.is122 and blizzIcon then blizzIcon = blizzIcon.Icon or blizzIcon end
        if blizzIcon and blizzIcon.GetTexture then
            local ok, t = pcall(blizzIcon.GetTexture, blizzIcon)
            if ok and not IsSecret(t) and t then
                ic:SetTexture(t)
                bar._lastIconSID = nil
                wrote = true
            end
        end
        if not wrote and blzChild and blzChild.auraInstanceID ~= nil and blzChild.auraDataUnit
            and not IsSecret(blzChild.auraInstanceID) then
            local ok, ad = pcall(C_UnitAuras.GetAuraDataByAuraInstanceID,
                blzChild.auraDataUnit, blzChild.auraInstanceID)
            if ok and not IsSecret(ad) and ad and not IsSecret(ad.icon) and ad.icon then
                ic:SetTexture(ad.icon)
                bar._lastIconSID = nil
                wrote = true
            end
        end
        if not wrote then
            local sid = ResolveIconSpellID(cfg)
            if sid and bar._lastIconSID ~= sid then
                bar._lastIconSID = sid
                local t = C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(sid)
                if t then ic:SetTexture(t) end
            end
        end
    end

    -- Name: aura data first (same source as the icon, so it always matches the
    -- actual buff), then Blizzard's FontString (can be stale after pool
    -- recycling), then the spell info.
    if cfg.showName ~= false and not bar._nameSet then
        local nameStr
        if blzChild and blzChild.auraInstanceID ~= nil and blzChild.auraDataUnit
            and not IsSecret(blzChild.auraInstanceID) then
            local ok, ad = pcall(C_UnitAuras.GetAuraDataByAuraInstanceID,
                blzChild.auraDataUnit, blzChild.auraInstanceID)
            if ok and not IsSecret(ad) and ad and not IsSecret(ad.name) and ad.name then nameStr = ad.name end
        end
        if not nameStr and blizzBar then
            local nameFS = GetBlizzBarFontStrings(blizzBar)
            if nameFS then
                local ok, txt = pcall(nameFS.GetText, nameFS)
                if ok and not IsSecret(txt) and txt then nameStr = txt end
            end
        end
        if not nameStr and IsUsableSID(cfg.spellID) then
            nameStr = C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(cfg.spellID)
        end
        if nameStr then
            bar._nameText:SetText(TruncateName(nameStr, cfg.nameMaxChars))
            bar._nameSet = true
        end
    end
end

-- Stack counts
--
-- In restricted content (combat, M+, PvP) applications is a Secret Value. It
-- may be passed to C functions (SetValue/SetText) and nil-checked, but never
-- compared, truth-tested, concatenated or printed. Everything below is built
-- around that: the count is carried opaquely and only ever handed to a setter.
-- (IsSecret is defined at the top of the file.)

-- SetText with a secret errors on some clients, so fall back to blanking.
-- Returns whether anything was written, so the caller knows to hide the
-- FontString.
--
-- Zero is suppressed: an empty bar already reads as "no stacks". That test is
-- only legal on a clean value -- a secret count is passed through untouched,
-- since comparing it would taint.
local function SetStackText(fontString, value)
    if IsSecret(value) then
        if not pcall(fontString.SetText, fontString, value) then
            fontString:SetText("")
            return false
        end
        return true
    end

    if value == nil or value == 0 then
        fontString:SetText("")
        return false
    end

    fontString:SetText(value)
    return true
end

-- Aura lookup, cost-ordered. Caches the resolved name and the winning filter on
-- the bar frame so steady state is one API call, not three. Both caches are
-- cleared whenever the bar is rebound to a different config.
local FILTERS = { "HELPFUL", "HELPFUL|PLAYER", "HARMFUL", "HARMFUL|PLAYER" }

local function GetAuraData(bar, cfg, blzChild, unit)
    -- 1. The frame already caches the aura table it is displaying: zero API
    --    calls. Absent on some 12.0 builds, hence the nil-check.
    local cached = blzChild and blzChild.auraDataCached
    if cached then return cached end

    -- 2. Direct by spell id, player only.
    if unit == "player" and C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID then
        if IsUsableSID(cfg.spellID) then
            local ad = C_UnitAuras.GetPlayerAuraBySpellID(cfg.spellID)
            if ad then return ad end
        end
        if IsUsableSID(cfg.baseSpellID) then
            local ad = C_UnitAuras.GetPlayerAuraBySpellID(cfg.baseSpellID)
            if ad then return ad end
        end
    end

    -- 3. By name. Resolve once; `false` memoises a failed lookup so it is not
    --    retried every tick.
    if bar._spellName == nil and IsUsableSID(cfg.spellID) then
        bar._spellName = (C_Spell and C_Spell.GetSpellName
            and C_Spell.GetSpellName(cfg.spellID)) or false
    end
    local name = bar._spellName
    if name and C_UnitAuras and C_UnitAuras.GetAuraDataBySpellName then
        local winning = bar._spellNameFilter
        if winning then
            local ok, ad = pcall(C_UnitAuras.GetAuraDataBySpellName, unit, name, winning)
            if ok and ad then return ad end
            bar._spellNameFilter = nil   -- miss: re-scan and re-cache below
        end
        for i = 1, #FILTERS do
            local f = FILTERS[i]
            local ok, ad = pcall(C_UnitAuras.GetAuraDataBySpellName, unit, name, f)
            if ok and ad then
                bar._spellNameFilter = f
                return ad
            end
        end
    end

    -- 4. Last resort. NEVER feed a secret instance id to this: pcall does not
    --    suppress the taint violation, so guard before the call. The nil test
    --    must be `~= nil` -- a bare `if x then` truth-tests the secret itself,
    --    which taints before IsSecret ever runs.
    if blzChild and blzChild.auraInstanceID ~= nil and not IsSecret(blzChild.auraInstanceID) then
        local u = blzChild.auraDataUnit or unit
        if u then
            local ok, ad = pcall(C_UnitAuras.GetAuraDataByAuraInstanceID, u, blzChild.auraInstanceID)
            if ok and ad then return ad end
        end
    end

    return nil
end

-- Three separate returns, deliberately, so no caller ever truth-tests a secret.
--   tracking   (plain bool) -- the aura is up
--   count      (MAY BE SECRET) -- opaque, only ever passed to a setter
--   unreadable (plain bool) -- up, but the count cannot be read
local function ReadStackCount(bar, cfg, blzChild, fbAura, isActive)
    local auraData = fbAura
    if CDM.is122 and blzChild and isActive then
        local cached = blzChild.auraDataCached
        if IsSecret(cached) then return true, nil, true end
        if cached then
            -- A restricted instance ID does not imply a restricted count.
            auraData = cached
        elseif IsSecret(blzChild.auraInstanceID) then
            return true, nil, true
        end
    end
    if IsSecret(auraData) then return true, nil, true end
    if not auraData then
        -- Presence is a nil-check on auraInstanceID only; comparing it taints.
        local present = isActive or (blzChild and blzChild.auraInstanceID ~= nil)
        if not present then return false, nil, false end
        local unit = (blzChild and blzChild.auraDataUnit) or "player"
        auraData = GetAuraData(bar, cfg, blzChild, unit)
    end

    if auraData == nil then
        -- Up, but the count is unknowable.
        if isActive then return true, nil, true end
        return false, nil, false
    end

    if IsSecret(auraData) then return true, nil, true end
    local apps = auraData.applications
    if CDM.is122 and IsSecret(apps) then return true, nil, true end
    -- Blizzard OMITS applications entirely at a single stack. Without this
    -- every one-stack aura would render as an empty bar.
    if apps == nil then return true, 1, false end
    return true, apps, false
end

-- Push one value to the fill and every threshold overlay. The value may be
-- secret; it only ever reaches SetValue.
local function SetAllBarsValue(bar, value)
    bar._bar:SetValue(value)
    local layers = bar._thrOverlays
    if layers then
        for i = 1, #layers do
            layers[i]:SetValue(value)
        end
    end
end

-- Fail-open: aura up but count unreadable. Fill the base completely and keep
-- the overlays dark -- drawing empty would read as "buff expired", a worse lie
-- than "active, count unknown". Max is read back off the widget rather than
-- recomputed.
local function SetAllBarsFull(bar)
    local sb = bar._bar
    local _, hi = sb:GetMinMaxValues()
    sb:SetValue(hi or 0)
    local layers = bar._thrOverlays
    if layers then
        for i = 1, #layers do
            local ov = layers[i]
            local lo = ov:GetMinMaxValues()
            ov:SetValue(lo or 0)
        end
    end
end

-- Stack text on a TIMER bar: shown only when the count is cleanly readable and
-- above 1, matching the old behaviour.
local function UpdateTimerStackText(bar, cfg, blzChild, fbAura)
    local stackText = bar._stackText
    if not stackText or cfg.showApplications == false then
        if stackText then stackText:Hide() end
        return
    end

    local count
    if IsSecret(fbAura) then
        stackText:Hide()
        return
    elseif fbAura then
        local c = fbAura.applications
        if type(c) == "number" and not IsSecret(c) then count = c end
    elseif blzChild and blzChild.auraInstanceID ~= nil and blzChild.auraDataUnit
        and not IsSecret(blzChild.auraInstanceID) then
        local ok, ad = pcall(C_UnitAuras.GetAuraDataByAuraInstanceID,
            blzChild.auraDataUnit, blzChild.auraInstanceID)
        if ok and ad then
            local c = ad.applications
            if type(c) == "number" and not IsSecret(c) then count = c end
        end
    end

    if count and count > 1 then
        stackText:SetText(count)
        stackText:Show()
    else
        stackText:SetText("")
        stackText:Hide()
    end
end

-- Renderers, dispatched on cfg.barType.
--
-- Each returns true when the bar showed something this tick (drives the idle
-- sleeper). `ctx` carries the resolved per-tick state so a renderer never
-- repeats the frame lookup.

local Renderers = {}

local function UseEngine(bar, cfg, source, enabled)
    local fd = CDM.GetFrameData(bar)
    local unit = source and source.auraDataUnit
    local auraID = source and source.auraSpellID
    local linkedID = source and source.cooldownInfo and source.cooldownInfo.linkedSpellID
    if IsSecret(auraID) then auraID = nil end
    if IsSecret(linkedID) then linkedID = nil end
    local kind, maxStacks = cfg and cfg.barType, cfg and cfg.maxStacks
    local sid = cfg and cfg.spellID
    if fd.trackingKind == kind and fd.trackingMax == maxStacks and fd.trackingSID == sid
        and fd.trackingAuraID == auraID and fd.trackingLinkedID == linkedID
        and fd.engineAura == enabled and fd.trackingSource == source
        and fd.trackingConfig == cfg and fd.trackingUnit == unit then return end
    fd.trackingAuraID, fd.trackingLinkedID = auraID, linkedID
    fd.engineAura, fd.trackingSource, fd.trackingConfig, fd.trackingUnit = enabled, source, cfg, unit
    fd.trackingKind, fd.trackingMax, fd.trackingSID = kind, maxStacks, sid
    fd.bindingRevision = (fd.bindingRevision or 0) + 1
    fd.fillBound, fd.timerBound = false, false
    bar._slotFill = nil
    if cfg then bar._spark:SetShown(cfg.showSpark == true) end
    CDM.QueueAuraRender(bar)
end

local function RenderAuraTimer(bar, cfg, ctx)
    local blzChild, blizzBar, fbAura = ctx.blzChild, ctx.blizzBar, ctx.fbAura
    local native = ctx.isActive and blzChild
    local aura = fbAura
    if native then aura = native.auraDataCached end
    local info = native and native.cooldownInfo
    if not (native and native.totemData) then bar._totemTimer = nil end
    local hidden = IsSecret(aura) or (aura and (IsSecret(aura.duration) or IsSecret(aura.expirationTime)))
    local timed = not hidden and aura and type(aura.duration) == "number"
        and type(aura.expirationTime) == "number" and aura.duration > 0 and aura.expirationTime > 0
    local knownAura = info and (info.selfAura == true or (info.selfAura == false and info.hasAura == true))
    local restricted = hidden or (native and not timed and
        IsSecret(native.auraInstanceID))
    -- Keep a known aura on one binding across combat transitions. Totems
    -- have no aura slot and must retain their native timer.
    local request = not (native and native.totemData) and (restricted or (timed and knownAura))
    UseEngine(bar, cfg, native or nil, request == true)
    if not request and (not timed or (native and native.totemData)) then
        bar._timerEnd = nil
        return false
    end

    if not bar:IsShown() then bar:Show() end
    local fd = CDM.GetFrameData(bar)
    local ownsFill = request and fd.fillBound == true
    if bar._slotFill ~= ownsFill then
        bar._slotFill = ownsFill
        bar._spark:SetShown(cfg.showSpark == true and not ownsFill)
        if ownsFill then
            bar._timerEnd = nil
            bar._bar:SetValue(0)
            bar._timerText:Hide()
        end
    end
    if not ownsFill and timed then
        -- Bind once per application or extension. Rewriting the range or
        -- value during a drain interrupts the native timer.
        if bar._timerEnd ~= aura.expirationTime or bar._timerLength ~= aura.duration then
            local timer = bar._durationObject or C_DurationUtil.CreateDuration()
            timer:SetTimeFromStart(aura.expirationTime - aura.duration, aura.duration)
            bar._bar:SetMinMaxValues(0, 1)
            bar._bar:SetTimerDuration(timer, Enum.StatusBarInterpolation.Immediate,
                Enum.StatusBarTimerDirection.RemainingTime)
            bar._durationObject = timer
            bar._timerEnd, bar._timerLength = aura.expirationTime, aura.duration
        end
    elseif not ownsFill then
        -- A request is not a binding. Preserve a running public timer
        -- during handoff, otherwise show activity without invented time.
        if not bar._timerEnd or bar._timerEnd <= GetTime() then
            bar._timerEnd = nil
            bar._bar:SetMinMaxValues(0, 1)
            bar._bar:SetValue(1)
        end
    end

    -- A valid fill does not imply SetDurationText accepted the formatter.
    -- Only use the public expiration while it remains readable.
    local remaining = timed and not fd.timerBound and aura.expirationTime - GetTime()
    if remaining and remaining > 0 and cfg.showDuration ~= false then
        local threshold = cfg.timerDecimals ~= false and (cfg.decimalThreshold or 5) or 0
        if remaining < threshold then
            bar._timerText:SetText(format("%.1f", remaining))
        elseif remaining <= 59 then
            bar._timerText:SetText(format("%d", math_ceil(remaining)))
        elseif remaining <= 3599 then
            local seconds = math_ceil(remaining)
            bar._timerText:SetText(format("%d:%02d", math_floor(seconds / 60), seconds % 60))
        else
            bar._timerText:SetText(FormatTime(remaining))
        end
        bar._timerText:Show()
    else
        bar._timerText:Hide()
    end
    UpdateIconAndName(bar, cfg, blzChild, blizzBar)
    UpdateTimerStackText(bar, cfg, blzChild, fbAura)
    return true
end

Renderers[M.TYPE_TIMER] = function(bar, cfg, ctx)
    local blzChild, blizzBar, fbAura = ctx.blzChild, ctx.blizzBar, ctx.fbAura
    if CDM.is122 and RenderAuraTimer(bar, cfg, ctx) then return true end
    if bar._engineOwnsTimer or cfg.showDuration == false then
        bar._timerText:Hide()
    end

    if ctx.isActive then
        if not bar:IsShown() then bar:Show() end
        local sb = bar._bar

        local data = CDM.is122 and blzChild and blzChild.totemData
        local slot = not IsSecret(data) and data and data.slot
        local totem = not IsSecret(slot) and type(slot) == "number" and GetTotemDuration and GetTotemDuration(slot)
        if totem then
            if bar._totemTimer ~= totem then
                sb:SetMinMaxValues(0, 1)
                sb:SetTimerDuration(totem, Enum.StatusBarInterpolation.Immediate,
                    Enum.StatusBarTimerDirection.RemainingTime)
                bar._totemTimer = totem
            end
        elseif blizzBar then
            bar._totemTimer = nil
            pcall(MirrorFill, sb, blizzBar)
            -- Fill colour is StyleBar's (cfg.barColor); mirroring Blizzard's
            -- here would overwrite it every tick.
        end

        pcall(UpdateIconAndName, bar, cfg, blzChild, blizzBar)
        pcall(UpdateTimerStackText, bar, cfg, blzChild, nil)

        -- Engine-owned when decimals are bound; otherwise a verbatim
        -- passthrough of Blizzard's FontString.
        if cfg.showDuration ~= false then
            if bar._engineOwnsTimer then
                bar._timerText:Hide()
            else
                local _, timerFS = GetBlizzBarFontStrings(blizzBar)
                if timerFS then
                    local ok, txt = pcall(timerFS.GetText, timerFS)
                    if ok then bar._timerText:SetText(txt) end
                end
                bar._timerText:Show()
            end
        else
            bar._timerText:Hide()
        end
        return true
    end

    if fbAura then
        -- Self-driven: only safe while the numbers are clean.
        if not bar:IsShown() then bar:Show() end
        local sb = bar._bar
        local dur, exp = fbAura.duration, fbAura.expirationTime
        local secret = (issecretvalue and (issecretvalue(dur) or issecretvalue(exp)))
        if not secret and type(dur) == "number" and type(exp) == "number"
            and dur > 0 and exp > 0 then
            local remaining = exp - GetTime()
            if remaining < 0 then remaining = 0 end
            sb:SetMinMaxValues(0, dur)
            sb:SetValue(remaining)
            if cfg.showDuration ~= false and not bar._engineOwnsTimer then
                bar._timerText:SetText(FormatTime(remaining))
                bar._timerText:Show()
            end
        else
            -- Secret or infinite: full bar, no countdown.
            sb:SetMinMaxValues(0, 1)
            sb:SetValue(1)
            if cfg.showDuration ~= false then bar._timerText:SetText("") end
        end
        UpdateIconAndName(bar, cfg, blzChild, blizzBar)
        UpdateTimerStackText(bar, cfg, blzChild, fbAura)
        return true
    end

    return false
end

-- STACK BAR
--
-- Fill is stacks-out-of-max, driven entirely in the C layer: the StatusBar is
-- ranged (0, maxStacks) at style time and SetValue(count) does the division.
-- Lua never divides, never compares the count, and never truth-tests it -- that
-- is what keeps this correct when the count is a secret value.
--
-- Three branches, all keyed on PLAIN booleans returned by ReadStackCount:
--   not tracking -> empty bar, literal "0"
--   unreadable   -> full bar, blank text (fail-open, see SetAllBarsFull)
--   readable     -> SetValue(count), SetStackText(count)
Renderers[M.TYPE_STACK] = function(bar, cfg, ctx)
    local blzChild, fbAura = ctx.blzChild, ctx.fbAura

    local tracking, count, unreadable =
        ReadStackCount(bar, cfg, blzChild, fbAura, ctx.isActive)

    if CDM.is122 then
        local engine = tracking and unreadable == true
        UseEngine(bar, cfg, ctx.isActive and blzChild or nil, engine)
        local ownsFill = engine and CDM.GetFrameData(bar).fillBound == true
        if bar._slotFill ~= ownsFill then
            bar._slotFill = ownsFill
            bar._spark:SetShown(cfg.showSpark == true and not ownsFill)
        end
    end
    local showText = cfg.showApplications ~= false
    local stackText = bar._stackText

    -- The timer FontString has no role on a stack bar.
    bar._timerText:Hide()

    if not tracking then
        -- Aura is down. With alwaysShow the bar stays up as an empty track so
        -- it holds its slot in the layout; without it the bar hides entirely
        -- and the Tick's caller collapses the gap.
        if cfg.alwaysShow == false then
            if bar:IsShown() then
                bar:Hide()
                bar._nameSet = nil
            end
            return false, true
        end

        SetAllBarsValue(bar, 0)
        -- No count at zero stacks: an empty bar already says "none", and a
        -- literal "0" just adds noise.
        stackText:SetText("")
        stackText:Hide()
        if not bar:IsShown() then bar:Show() end
        -- Not active (the sleeper may retire the ticker) but visibility is
        -- ours: the shared hide must not pull this empty bar down.
        return false, true
    end

    if not bar:IsShown() then bar:Show() end

    if unreadable then
        -- Never clear the public fill before the base application slot binds.
        if bar._slotFill then SetAllBarsValue(bar, 0) else SetAllBarsFull(bar) end
        stackText:SetText("")
        stackText:Hide()
    else
        SetAllBarsValue(bar, count)
        if showText then
            -- SetStackText suppresses a clean zero, so honour its answer
            -- rather than showing an empty FontString.
            stackText:SetShown(SetStackText(stackText, count))
        else
            stackText:Hide()
        end
    end

    pcall(UpdateIconAndName, bar, cfg, blzChild, ctx.blizzBar)
    return true
end


-- The tick

local ticker, reportedTickError
local accum = 0
local idleTicks = 0
local IDLE_LIMIT = 30

local function Wake()
    if ticker and not ticker:IsShown() then
        idleTicks = 0
        ticker:Show()
    end
end
CDM.BuffBarTimers_Wake = Wake

-- A charge event can affect multiple spells. Coalesce bursts until the next
-- tick, and let native status bars animate between events.
local chargeRevision = 0
local function ChargesChanged()
    chargeRevision = chargeRevision + 1
    if hasChargeBars then Wake() end
end
CDM:RegisterEvent("SPELL_UPDATE_CHARGES", ChargesChanged)
CDM:RegisterTalentDataHandler(ChargesChanged)
CDM:RegisterEvent("PLAYER_ENTERING_WORLD", ChargesChanged)
CDM:RegisterEvent("PLAYER_REGEN_ENABLED", ChargesChanged)
CDM:RegisterEvent("PLAYER_REGEN_DISABLED", function()
    chargeRevision = chargeRevision + 1
    Wake()
end)

local tickCtx = {}

local function RenderEntry(bar, cfg, blzChild)
    if cfg.barType == M.TYPE_CHARGE then
        if bar._chargeRevision ~= chargeRevision then
            local duration, sid = Charge.Update(bar, cfg, bar._chargeTexture, bar._chargeWidth, bar._layoutHeight)
            bar._chargeRevision, bar._chargeDuration = chargeRevision, duration
            if sid then
                bar._icon:SetTexture(GetSpellTexture(sid))
                if cfg.showName then
                    bar._nameText:SetText(TruncateName(GetSpellName(sid), cfg.nameMaxChars))
                end
            end
        end
        if bar._chargeDuration and cfg.showDuration then
            Charge.UpdateText(bar._timerText, cfg, bar._chargeDuration)
            return true, true
        end
        return false, true
    end
    if blzChild and not CDM.CanAccessViewerObject(blzChild) then blzChild = nil end

    -- IsActive(), not IsShown(): items stay shown while inactive unless
    -- Blizzard's "Hide When Inactive" is on. pcall'd -- an unprotected
    -- read throws under the 12.1 combat restriction and kills the tick.
    local isActive = false
    if blzChild then
        if blzChild.IsActive then
            local ok, a = pcall(blzChild.IsActive, blzChild)
            if ok and not IsSecret(a) then isActive = a and true or false end
        elseif blzChild.IsShown then
            local ok, s = pcall(blzChild.IsShown, blzChild)
            if ok and not IsSecret(s) then isActive = s and true or false end
        end
    end

    -- The viewer can fail to bind a fresh aura, and some spells have no
    -- CDM presence at all. Known-ID query, never a scan.
    local fbAura
    if not isActive and IsUsableSID(cfg.spellID)
        and C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID then
        fbAura = C_UnitAuras.GetPlayerAuraBySpellID(cfg.spellID)
        if not IsSecret(fbAura) and not fbAura and IsUsableSID(cfg.baseSpellID) then
            fbAura = C_UnitAuras.GetPlayerAuraBySpellID(cfg.baseSpellID)
        end
        -- Keep the memo dirty while a fallback is live so the next tick
        -- re-pairs the moment the real frame appears.
        if IsSecret(fbAura) or fbAura then assignDirty = true end
    end

    tickCtx.blzChild = blzChild
    tickCtx.blizzBar = blzChild and blzChild.Bar
    tickCtx.isActive = isActive
    tickCtx.fbAura = fbAura

    -- Two distinct answers: `active` drives the idle sleeper,
    -- `owned` means the renderer has already decided this bar's
    -- visibility and the shared hide below must keep its hands off
    -- (a stack bar with Always Show On stays up while it is down).
    local render = Renderers[cfg.barType] or Renderers[M.TYPE_TIMER]
    return render(bar, cfg, tickCtx)
end

-- A bad aura or widget must not stall every subsequent bar.
local function TryRenderEntry(bar, cfg, source)
    local ok, active, owned = pcall(RenderEntry, bar, cfg, source)
    if ok then return active, owned end
    if not bar._renderError then
        bar._renderError = true
        geterrorhandler()(active)
    end
    return false, true
end

local function Tick()
    local entries = GetEntries()
    if #entries == 0 then return false end

    local cfgList = BuildCfgList()
    local map = AssignFramesToConfigs(cfgList)
    local live = false

    for i = 1, #entries do
        local cfg = entries[i].bar
        local bar = barFrames[i]
        if bar then
            local active, owned = TryRenderEntry(bar, cfg, map[cfg])
            if active then
                live = true
            elseif not owned and bar:IsShown() then
                bar:Hide()
                bar._nameSet = nil
            end
        end
    end

    return live
end

-- Rebuild

local function UpdateGroupContainers()
    if not bbDescriptor then return end
    local groups = M.GetGroups()
    barGroupSets.groups = groups

    local active = {}
    for groupIndex, groupData in ipairs(groups) do
        local container = bbDescriptor:GetOrCreateContainer(groupIndex)
        bbDescriptor:UpdateContainerPosition(groupIndex, groupData, GetContainerForAnchorTarget)
        local at = groupData.anchorTarget or "screen"
        if not container:IsShown() and not GCU.IsTargetAnchored(at) then
            container:Show()
        end
        active[groupIndex] = true
    end

    for idx, container in pairs(groupContainers) do
        if not active[idx] then container:Hide() end
    end

    bbDescriptor:SyncCallbacks(GetContainerForAnchorTarget)
end

-- Bumped on every rebuild so a deferred callback from a superseded rebuild
-- can detect that it is stale and bail.
local rebuildToken = 0

-- Per-host layout accumulators, reused across rebuilds.
local hostOffset = {}   -- where the NEXT bar starts (includes trailing spacing)
local hostExtent = {}   -- where the run of bars actually ends
local hostWidth = {}

local function Rebuild()
    InvalidateEntries()
    local entries = GetEntries()

    UpdateGroupContainers()

    table_wipe(hostOffset)
    table_wipe(hostExtent)
    table_wipe(hostWidth)

    for i = 1, #entries do
        local entry = entries[i]
        local cfg = entry.bar
        local host = GetHostFor(entry)
        --@do-not-package@
        if CDM.PerfCount then CDM.PerfCount(barFrames[i] and "Bar.reused" or "Bar.created") end
        --@end-do-not-package@
        local bar = barFrames[i] or CreateBar(i, host)
        bar._nameSet = nil
        bar._lastIconSID = nil

        -- Frames are pooled by position, so slot i can be handed a DIFFERENT
        -- bar than last rebuild. Any engine timer binding still on it belongs
        -- to the old bar and would write that spell's time here; drop it and
        -- let BuffBarDecimals_Sync rebind below. The FontStrings are cleared
        -- after StyleBar, which is what gives them a font.
        -- Identity check covers a frame being handed a different bar; the
        -- spellID check covers the SAME bar being retargeted at a new spell,
        -- which leaves the table identity unchanged.
        local rebound = bar._boundCfg ~= cfg or bar._boundSID ~= cfg.spellID
        if CDM.is122 and (rebound or bar._boundType ~= cfg.barType) then
            UseEngine(bar, cfg, nil, false)
            bar._boundType = cfg.barType
        end
        bar._renderError = nil
        if rebound then
            bar._boundCfg = cfg
            bar._boundSID = cfg.spellID
            bar._engBtn, bar._engFS = nil, nil
            bar._engineOwnsTimer = nil
            -- Drop the aura lookup caches: keeping them would resolve the OLD
            -- spell's name and silently track the wrong aura.
            bar._spellName = nil
            bar._spellNameFilter = nil
        end

        -- Grow/spacing are placement, so they belong to whatever owns the run:
        -- the group when grouped, and the shared buff-bar globals for the
        -- ungrouped stack. Individual bars never carry them.
        local group = entry.group
        local grow, spacing
        if group then
            grow = group.grow or "DOWN"
            spacing = Snap(group.spacing or 1)
        else
            grow = CDM_C.GetConfigValue("buffBarGrowDirection", "DOWN")
            spacing = Snap(CDM_C.GetConfigValue("buffBarSpacing", 1))
        end

        local offset = hostOffset[host] or 0
        local width, h = StyleBar(bar, cfg, offset, grow, host)

        -- Safe only now: StyleBar has assigned the fonts, and SetText on an
        -- unfonted FontString throws.
        if rebound then
            bar._timerText:SetText("")
            bar._timerText:SetAlpha(1)
            bar._stackText:SetText("")
        end

        -- Track the run's true extent separately from the next bar's start, so
        -- the trailing gap never inflates the host.
        hostOffset[host] = offset + h + spacing
        hostExtent[host] = offset + h
        hostWidth[host] = math_max(hostWidth[host] or 0, width)
    end

    for i = #entries + 1, #barFrames do
        local bar = barFrames[i]
        if bar then
            bar:Hide()
            if CDM.is122 then UseEngine(bar, nil, nil, false) end
            bar._engBtn, bar._engFS = nil, nil
            bar._engineOwnsTimer = nil
            -- Clear the pairing too: if this slot is reused later the identity
            -- check above must see it as a fresh binding.
            bar._boundCfg = nil
            bar._boundSID = nil
        end
    end

    -- Size each host to the run of bars it actually holds. The trailing
    -- spacing added by the loop is not part of the visible stack.
    for host, extent in pairs(hostExtent) do
        if host.SetSize then
            local w = hostWidth[host] or 200
            host:SetSize(w, math_max(1, extent))
        end
    end

    -- A centred host can move half a pixel when its final width or height
    -- changes parity. Snap each bar against the finished host rectangle.
    for i = 1, #entries do
        local bar = barFrames[i]
        bar:ClearAllPoints()
        Pixel.SetGridPoint(bar, bar._layoutPoint, bar:GetParent(), bar._layoutPoint, 0, bar._layoutOffset)
    end

    CDM.InvalidateBuffBarTimerFrames()
    if CDM.BuffBarDecimals_Sync then CDM.BuffBarDecimals_Sync() end
    if CDM.QueueAuraPositions then CDM.QueueAuraPositions() end

    -- Slider changes can rebuild faster than the ticker runs. Apply charge
    -- geometry and values together so no intermediate frame is displayed.
    if hasChargeBars then
        for i = 1, #entries do
            local cfg = entries[i].bar
            if cfg.barType == M.TYPE_CHARGE then
                TryRenderEntry(barFrames[i], cfg, nil)
            end
        end
    end

    -- Deferred re-anchor for stack overlays and ticks. Widget geometry is not
    -- resolved until after layout: GetStatusBarTexture() and GetWidth() both
    -- return stale values synchronously after a rebuild, so the overlays would
    -- stay pinned to the previous fill texture and the ticks land at the wrong
    -- offsets. `rebuildToken` makes a stale callback from a superseded rebuild
    -- a no-op.
    rebuildToken = rebuildToken + 1
    local token = rebuildToken
    C_Timer.After(0, function()
        if token ~= rebuildToken then return end
        local live = GetEntries()
        for i = 1, #live do
            local cfg = live[i].bar
            local bar = barFrames[i]
            if bar then
                StyleSpark(bar, cfg, bar._layoutHeight)
                if cfg.barType == M.TYPE_STACK then
                    AnchorStackOverlays(bar)
                    BuildTicks(bar, cfg, bar._bar:GetWidth())
                end
            end
        end
    end)

    Wake()
end

CDM.BuffBarTimers_GetBar = function(i) return barFrames[i] end
CDM.BuffBarTimers_Rebuild = Rebuild

-- Driver: 60Hz behind an accumulator, with an idle sleeper.

local function EnsureTicker()
    if ticker then return ticker end
    ticker = CreateFrame("Frame")
    ticker:SetScript("OnUpdate", function(self, elapsed)
        accum = accum + elapsed
        if accum < 0.016 then return end
        accum = accum % 0.016
        -- Backstop: an unhandled error inside Tick would otherwise propagate
        -- out of OnUpdate every frame. Treat a failed tick as "not live" so
        -- the sleeper still retires it instead of erroring forever.
        local ok, live = pcall(Tick)
        if not ok then
            if not reportedTickError then
                reportedTickError = true
                geterrorhandler()(live)
            end
            live = false
        end
        if live then
            idleTicks = 0
        else
            idleTicks = idleTicks + 1
            if idleTicks > IDLE_LIMIT then
                self:Hide()
            end
        end
    end)
    return ticker
end

-- Reconcile / hooks

function CDM.ReconcileBuffBarTimers()
    if not supportsAuraBars and not ticker then
        InvalidateEntries()
        if #GetEntries() == 0 then return end
    end
    EnsureTicker()
    Rebuild()
end

function CDM.OnBuffBarTimersProfileApplied()
    CDM.ReconcileBuffBarTimers()
end

CDM:RegisterRefreshCallback("buffBarTimers", function()
    CDM.ReconcileBuffBarTimers()
end, 55, { "BUFF_DATA", "LAYOUT", "STYLE", "CONSTANTS" })

-- Composition edges: retire the assignment memo and wake the sleeper.
CDM:RegisterEvent("UNIT_AURA", function(_, unit)
    if unit ~= "player" and not (CDM.is122 and unit == "target") then return end
    assignDirty = true
    Wake()
end)

CDM:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED", function(_, unit)
    if unit ~= "player" then return end
    Wake()
end)

--@do-not-package@
CDM.PerfBind("Bars.Tick", Tick, function(fn) Tick = fn end)
CDM.PerfBind("Bars.AssignFramesToConfigs", AssignFramesToConfigs, function(fn) AssignFramesToConfigs = fn end)
CDM.PerfBind("Bars.RenderEntry", RenderEntry, function(fn) RenderEntry = fn end)
CDM.PerfBind("Bars.Rebuild", Rebuild, function(fn)
    Rebuild, CDM.BuffBarTimers_Rebuild = fn, fn
end)
--@end-do-not-package@
