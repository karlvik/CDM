local CDM = _G["CDM"]
local C = CDM.CONST
local GetFrameData = CDM.GetFrameData
local IsSecret = issecretvalue
local GetSpellTexture = C_Spell.GetSpellTexture
local GetSpellCooldownDuration = C_Spell.GetSpellCooldownDuration
local GetSpellChargeDuration = C_Spell.GetSpellChargeDuration
local hooksecurefunc = hooksecurefunc
local InCombatLockdown = InCombatLockdown

local mirrors = select(4, GetBuildInfo()) >= 120200
CDM.useCooldownMirrors = mirrors

local function CanAccess(object)
    if not mirrors then return true end
    if IsSecret(object) or not object or not object.CanBeAccessedInContext then return false end
    local allowed = object:CanBeAccessedInContext()
    return not IsSecret(allowed) and allowed == true
end
CDM.CanAccessViewerObject = CanAccess

local viewers = {}
local function AccessibleItems(viewer)
    if not mirrors or not viewer.itemFramePool then return true end
    for item in viewer.itemFramePool:EnumerateActive() do
        if not CanAccess(item) then return false end
    end
    return true
end

CDM.CanReadNativeViewer = AccessibleItems

-- Only this module enumerates native cooldown items on 12.2. Buff items
-- still use the native path, so don't return them during aura restrictions.
local function Empty() end
function CDM.EnumerateViewerFrames(viewer)
    if mirrors then
        local state = viewers[viewer]
        if state then return next, state.active, nil end
        if viewer == _G[C.VIEWERS.ESSENTIAL] or viewer == _G[C.VIEWERS.UTILITY]
            or not AccessibleItems(viewer) then
            return Empty
        end
    end
    return viewer.itemFramePool:EnumerateActive()
end

if not mirrors then return end

local bySource = setmetatable({}, { __mode = "k" })
local hooked = setmetatable({}, { __mode = "k" })

local function Plain(value)
    if not IsSecret(value) then return value end
    return nil
end

local function Number(value)
    if not IsSecret(value) and type(value) == "number" then return value end
    return nil
end

-- A pooled item can receive a new ID before the viewer's next layout.
local function Bound(source)
    local frame = bySource[source]
    if frame and frame.cooldownID == Number(source.cooldownID) then return frame end
end
CDM.GetCooldownMirror = Bound

-- Grouping and style code compares IDs and uses them as table keys. Keep
-- transient or secret Blizzard fields out of those paths.
local function CopyIdentity(frame, record)
    local info = frame.cooldownInfo
    local prevSpell, prevOverride, prevTooltip = info.spellID, info.overrideSpellID, info.overrideTooltipSpellID
    info.spellID = Number(record.spellID)
    info.overrideSpellID = Number(record.overrideSpellID)
    info.overrideTooltipSpellID = Number(record.overrideTooltipSpellID)
    info.linkedSpellID = Number(record.linkedSpellID)
    info.equipSlot = Number(record.equipSlot)
    info.category = Number(record.category)
    info.spellCategoryID = Number(record.spellCategoryID)
    info.spellIDForCategory = Number(record.spellIDForCategory)
    info.overrideSpellIDForCategory = Number(record.overrideSpellIDForCategory)
    local linked = Plain(record.linkedSpellIDs)
    wipe(info.linkedSpellIDs)
    if linked then
        for _, id in ipairs(linked) do
            if Number(id) then info.linkedSpellIDs[#info.linkedSpellIDs + 1] = id end
        end
    end
    return prevSpell ~= info.spellID or prevOverride ~= info.overrideSpellID or prevTooltip ~= info.overrideTooltipSpellID
end

local function GetSpellID(frame)
    local info = frame.cooldownInfo
    return Number(info.linkedSpellID) or Number(info.overrideTooltipSpellID)
        or Number(info.overrideSpellID) or Number(info.spellID)
end

local function HasCharges(frame)
    return frame.wasSetFromCharges
end

local function RefreshSpellTexture(frame, texture)
    local info = frame.cooldownInfo
    if not texture and Number(info.equipSlot) then
        texture = Plain(GetInventoryItemTexture("player", info.equipSlot))
    end
    if not texture and Number(info.spellCategoryID) then
        local _, _, icon = C.GetNativeItemCategoryInfo(C.ResolveViewerEntryIdentity(info))
        texture = icon
    end
    local sid = GetSpellID(frame)
    frame.Icon:SetTexture(texture or (sid and Plain(GetSpellTexture(sid))) or 134400)
end

local function RefreshIconColor(frame, outOfRange)
    frame.spellOutOfRange = outOfRange
    local sid = GetSpellID(frame)
    local colors = CooldownViewerConstants
    local tint = colors.ITEM_USABLE_COLOR
    if outOfRange then
        tint = colors.ITEM_NOT_IN_RANGE_COLOR
    elseif sid then
        local usable, mana = C_Spell.IsSpellUsable(sid)
        if not IsSecret(usable) and not IsSecret(mana) and not usable then
            tint = mana and colors.ITEM_NOT_ENOUGH_MANA_COLOR or colors.ITEM_NOT_USABLE_COLOR
        end
    end
    frame.Icon:SetVertexColor(tint:GetRGBA())
    frame.OutOfRange:SetShown(outOfRange == true)
end

local function OnEnter(frame)
    local slot = Number(frame.cooldownInfo.equipSlot)
    local sid = GetSpellID(frame)
    if not slot and not sid then return end
    GameTooltip:SetOwner(frame, "ANCHOR_RIGHT")
    if slot then GameTooltip:SetInventoryItem("player", slot)
    else GameTooltip:SetSpellByID(sid) end
end

local function OnLeave(frame)
    if GameTooltip:IsOwned(frame) then GameTooltip:Hide() end
end

local function CreateIcon(state, id)
    local frame = CreateFrame("Frame", nil, state.root)
    frame:Hide()
    frame:SetSize(40, 40)
    frame:SetMouseClickEnabled(false)
    frame:SetScript("OnEnter", OnEnter)
    frame:SetScript("OnLeave", OnLeave)
    frame.viewerFrame = state.viewer
    frame.cooldownID = id
    frame.cooldownInfo = { linkedSpellIDs = {} }
    frame.GetSpellID = GetSpellID
    frame.HasVisualDataSource_Charges = HasCharges
    frame.RefreshSpellTexture = RefreshSpellTexture
    frame.RefreshIconColor = RefreshIconColor

    local icon = frame:CreateTexture(nil, "ARTWORK")
    icon:SetAllPoints()
    frame.Icon = icon
    local ring = frame:CreateTexture(nil, "OVERLAY")
    ring:SetAtlas("UI-HUD-CoolDownManager-IconOverlay")
    local edge = state.name == C.VIEWERS.ESSENTIAL and 8 or 5
    ring:SetPoint("TOPLEFT", -edge, edge)
    ring:SetPoint("BOTTOMRIGHT", edge, -edge)
    local shade = frame:CreateTexture(nil, "OVERLAY")
    shade:SetAllPoints()
    shade:SetAtlas("UI-CooldownManager-OORshadow")
    shade:SetAlpha(0.5)
    shade:Hide()
    frame.OutOfRange = shade
    local mask = frame:CreateMaskTexture()
    mask:SetAtlas("UI-HUD-CoolDownManager-Mask")
    mask:SetAllPoints()
    icon:AddMaskTexture(mask)
    shade:AddMaskTexture(mask)

    local cd = CreateFrame("Cooldown", nil, frame)
    cd:SetAllPoints()
    cd:EnableMouse(false)
    cd:SetScript("OnCooldownDone", function()
        if frame.cooldownInfo then CDM:ApplyAuraOverride(frame) end
    end)
    frame.Cooldown = cd
    local count = CreateFrame("Frame", nil, frame)
    count:SetAllPoints()
    count.Current = count:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
    count.Current:SetPoint("BOTTOMRIGHT", -2, 2)
    count:Hide()
    frame.ChargeCount = count
    local fd = GetFrameData(frame)
    fd.cdmViewerName = state.name
    fd.cdmCooldownMirror = true
    return frame
end

local function UpdateCount(source, frame)
    local count = source.cooldownChargesCount
    local shown = source.cooldownChargesShown
    local holder = frame.ChargeCount
    if not IsSecret(count) and count == nil then
        holder:Hide()
    elseif IsSecret(shown) then
        holder.Current:SetText(C_StringUtil.TruncateWhenZero(count))
        holder:Show()
    elseif shown then
        holder.Current:SetText(count)
        holder:Show()
    else
        holder:Hide()
    end
end

-- Blizzard's Lua record selects the timer. Never send a secret numeric
-- start/duration to SetCooldown, even on our own cooldown widget.
local function UpdateTimer(source, frame)
    local info = frame.cooldownInfo
    local sid = Number(info.spellIDForCategory) or Number(info.overrideSpellIDForCategory)
        or Number(info.overrideSpellID) or Number(info.spellID) or GetSpellID(frame)
    frame.wasSetFromCharges = Plain(source.wasSetFromCharges) == true
    frame.wasSetFromAura = Plain(source.wasSetFromAura) == true
    frame.cooldownUseAuraDisplayTime = Plain(source.cooldownUseAuraDisplayTime) == true
    frame.auraInstanceID = source.auraInstanceID
    frame.auraDataUnit = Plain(source.auraDataUnit)
    local cd = frame.Cooldown
    local db = CDM.db or CDM.defaults
    local overlay = CDM._auraOverlayEnabled and CDM._auraOverlayEnabled[frame.cooldownID]
    local aura = frame.wasSetFromAura and overlay and overlay.auraOverlay
    local charge = frame.wasSetFromCharges and not aura
    local duration, start, seconds
    if aura or not sid or Plain(source.wasSetFromItem) or Number(info.equipSlot) then
        local totem = Plain(source.totemData)
        local slot = totem and Number(totem.slot)
        if slot and GetTotemDuration then duration = GetTotemDuration(slot) end
        start, seconds = Number(source.cooldownStartTime), Number(source.cooldownDuration)
    elseif charge then
        duration = GetSpellChargeDuration(Number(info.overrideSpellID) or Number(info.spellID) or sid)
    else
        duration = GetSpellCooldownDuration(sid, db.hideGCDSwipe == true)
    end

    local fd = GetFrameData(frame)
    fd.cdmInternalWrite = true
    cd:SetUseAuraDisplayTime(aura == true)
    cd:SetDrawSwipe(not charge or not db.chargeHideSwipe)
    cd:SetDrawEdge(charge and db.chargeShowEdge == true or false)
    if duration then
        cd:SetCooldownFromDurationObject(duration)
    elseif start and seconds and seconds > 0 and start > 0 then
        cd:SetCooldown(start, seconds, Number(source.cooldownModRate) or 1)
    else
        cd:Clear()
    end
    fd.cdmInternalWrite = false
    if not Number(info.overrideSpellID) and not Number(info.spellID) then
        frame.Icon:SetDesaturated(Plain(source.cooldownDesaturated) == true)
    end
    CDM:ApplyAuraOverride(frame, overlay)
end

local function OnTimer(source)
    local frame = Bound(source)
    local record = frame and Plain(source.cooldownInfo)
    if record then
        -- A linked aura can change without a new layout or cooldown ID.
        frame.cooldownInfo.overrideSpellID = Number(record.overrideSpellID)
        frame.cooldownInfo.overrideTooltipSpellID = Number(record.overrideTooltipSpellID)
        frame.cooldownInfo.linkedSpellID = Number(record.linkedSpellID)
        frame.cooldownInfo.spellIDForCategory = Number(record.spellIDForCategory)
        frame.cooldownInfo.overrideSpellIDForCategory = Number(record.overrideSpellIDForCategory)
        UpdateTimer(source, frame)
    end
end

local function OnCount(source)
    local frame = Bound(source)
    if frame then UpdateCount(source, frame) end
end

local function OnColor(source)
    local frame = Bound(source)
    if frame then frame:RefreshIconColor(Plain(source.spellOutOfRange)) end
end

local function HookSource(source)
    if hooked[source] then return end
    -- Post-hooks on Lua updates also work when the item was already
    -- restricted at login. No engine getters on the item in these callbacks.
    hooksecurefunc(source, "RefreshSpellCooldownInfo", OnTimer)
    hooksecurefunc(source, "RefreshSpellChargeInfo", OnCount)
    hooksecurefunc(source, "RefreshIconColor", OnColor)
    hooksecurefunc(source.Icon, "SetTexture", function(_, texture)
        local frame = Bound(source)
        if frame then frame:RefreshSpellTexture(Plain(texture)) end
    end)
    hooked[source] = true
end

local function ApplySettings(state, frame, source)
    local viewer = state.viewer
    frame:SetMouseMotionEnabled(viewer.tooltipsShown == true)
    frame.Cooldown:SetHideCountdownNumbers(viewer.timerShown == false)
    -- Alpha zero alone leaves a hover target in the old grid.
    if not InCombatLockdown() and CanAccess(source) then
        source:SetMouseMotionEnabled(false)
    end
end

function CDM.SyncCooldownMirrors(viewer)
    local state = viewers[viewer]
    if not state or not viewer.itemFramePool then return end
    local nextActive = state.scratch
    wipe(nextActive)
    for source in viewer.itemFramePool:EnumerateActive() do
        local id = Number(source.cooldownID)
        local info = Plain(source.cooldownInfo)
        if id and info then
            local frame = state.icons[id]
            if not frame then
                frame = CreateIcon(state, id)
                state.icons[id] = frame
            end
            local changed = CopyIdentity(frame, info)
            if state.active[frame] ~= source or changed then
                CDM:ResetFrameSpellCache(frame)
                GetFrameData(frame).cdmLastStyledVName = nil
                state.dirty = true
            end
            frame.layoutIndex = Number(source.layoutIndex) or 0
            nextActive[frame] = source
            bySource[source] = frame
            HookSource(source)
        elseif id and state.icons[id] and state.active[state.icons[id]] == source then
            -- A partial record is not a removal. Keep its last paint.
            nextActive[state.icons[id]] = source
        end
    end
    for frame, source in pairs(state.active) do
        if nextActive[frame] ~= source and bySource[source] == frame then
            bySource[source] = nil
        end
        if not nextActive[frame] then
            frame:Hide()
            CDM.RetireMirrorGlow(frame)
        end
    end
    state.scratch, state.active = state.active, nextActive
end

-- Publish only after layout succeeds. A cold restricted reload cannot rely
-- on having seen a texture or timer write before the hooks were installed.
function CDM.PaintCooldownMirrors(viewer)
    local state = viewers[viewer]
    if not state then return end
    local enabled = next(state.active) ~= nil
    if not state.dirty and state.enabled == enabled then return end
    for frame, source in pairs(state.active) do
        if Bound(source) == frame and Plain(source.cooldownInfo) then
            ApplySettings(state, frame, source)
            local texture
            if CanAccess(source) and CanAccess(source.Icon) then
                texture = Plain(source.Icon:GetTexture())
            end
            frame:RefreshSpellTexture(texture)
            OnColor(source)
            UpdateCount(source, frame)
            UpdateTimer(source, frame)
        end
    end
    if state.enabled ~= enabled then
        state.enabled = enabled
        state.writingAlpha = true
        viewer:SetAlpha(enabled and 0 or state.alpha)
        state.writingAlpha = false
    end
    state.root:SetShown(enabled and viewer:IsShown())
    state.dirty = nil
end

local function QueueLayout(state)
    state.dirty = true
    if state.queued then return end
    state.queued = true
    C_Timer.After(0, function()
        state.queued = nil
        CDM:ForceReanchor(state.viewer)
    end)
end

function CDM.SetupCooldownMirrors(viewer, name)
    if viewers[viewer] then return end
    local root = CreateFrame("Frame", "CDM_" .. name .. "Mirrors", UIParent)
    root:SetFrameStrata(C.STRATA_MAIN)
    root:SetFrameLevel(10)
    root:SetAllPoints(UIParent)
    root:EnableMouse(false)
    root:Hide()
    local state = {
        viewer = viewer, name = name, root = root, alpha = viewer:GetAlpha(),
        icons = {}, active = {}, scratch = {}, enabled = false,
    }
    viewers[viewer] = state
    root:SetAlpha(state.alpha)
    hooksecurefunc(viewer, "SetAlpha", function(_, alpha)
        if state.writingAlpha or IsSecret(alpha) then return end
        state.alpha = alpha
        root:SetAlpha(alpha)
        if state.enabled and alpha ~= 0 then
            state.writingAlpha = true
            viewer:SetAlpha(0)
            state.writingAlpha = false
        end
    end)
    viewer:HookScript("OnHide", function() root:Hide() end)
    viewer:HookScript("OnShow", function()
        root:SetShown(state.enabled)
        QueueLayout(state)
    end)
    local function Refresh()
        QueueLayout(state)
        if CDM.QueueBuffReplacements then CDM:QueueBuffReplacements() end
    end
    -- Same-sized settings changes replace IDs in-place without RefreshLayout.
    hooksecurefunc(viewer, "RefreshLayout", Refresh)
    hooksecurefunc(viewer, "OnCooldownDataChanged", Refresh)
    hooksecurefunc(viewer, "SetTooltipsShown", Refresh)
    hooksecurefunc(viewer, "SetTimerShown", Refresh)
end

function CDM.GetCooldownMirrorStatus(viewer)
    local state = viewers[viewer]
    if not state then return end
    local total, shown, restricted = 0, 0, 0
    for frame, source in pairs(state.active) do
        total = total + 1
        if frame:IsVisible() then shown = shown + 1 end
        if not CanAccess(source) then restricted = restricted + 1 end
    end
    return total, shown, restricted
end

CDM:RegisterRefreshCallback("cooldownMirrors", function()
    for viewer, state in pairs(viewers) do
        state.dirty = true
        CDM.PaintCooldownMirrors(viewer)
    end
end, 47, { "STYLE", "CD_DATA" })

local recoveryQueued
local function Recover()
    if recoveryQueued then return end
    recoveryQueued = true
    C_Timer.After(0, function()
        recoveryQueued = nil
        for viewer, state in pairs(viewers) do
            state.dirty = true
            CDM:ForceReanchor(viewer)
        end
        for _, name in ipairs({ C.VIEWERS.BUFF, C.VIEWERS.BUFF_BAR }) do
            local viewer = _G[name]
            if viewer and viewer.itemFramePool and AccessibleItems(viewer) then
                CDM.RecoverNativeViewer(viewer)
                if name == C.VIEWERS.BUFF_BAR and CDM.InvalidateBuffBarTimerFrames then
                    CDM.InvalidateBuffBarTimerFrames()
                end
                CDM:ForceReanchor(viewer)
            end
        end
        if CDM.QueueBuffReplacements then CDM:QueueBuffReplacements() end
    end)
end

CDM:RegisterEvent("ADDON_RESTRICTION_STATE_CHANGED", Recover)
CDM:RegisterEvent("PLAYER_ENTERING_WORLD", Recover)
CDM:RegisterCombatStateHandler(function(inCombat)
    if not inCombat then Recover() end
end)
