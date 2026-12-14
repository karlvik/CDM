local CDM = _G["CDM"]
local C = CDM.CONST
local GetFrameData = CDM.GetFrameData
local IsSecret = issecretvalue
local GetSpellTexture = C_Spell.GetSpellTexture
local GetViewerInfo = C_CooldownViewer and C_CooldownViewer.GetCooldownViewerCooldownInfo
local GetSpellCooldown = C_Spell.GetSpellCooldown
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
-- Until a viewer is bound, exposing pooled items would install legacy hooks.
local function Empty() end
function CDM.EnumerateViewerFrames(viewer)
    if not mirrors then return viewer.itemFramePool:EnumerateActive() end
    local state = viewers[viewer]
    if state then return next, state.active, nil end
    return Empty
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
local function CopySpellIdentity(info, record)
    local prevSpell, prevOverride = info.spellID, info.overrideSpellID
    local prevTooltip, prevLinked = info.overrideTooltipSpellID, info.linkedSpellID
    -- A restricted refresh can temporarily withhold a known ID. Only a
    -- public nil clears an override on the same cooldown record.
    if not IsSecret(record.spellID) then info.spellID = Number(record.spellID) end
    if not IsSecret(record.overrideSpellID) then info.overrideSpellID = Number(record.overrideSpellID) end
    if not IsSecret(record.overrideTooltipSpellID) then info.overrideTooltipSpellID = Number(record.overrideTooltipSpellID) end
    info.linkedSpellID = Number(record.linkedSpellID)
    info.spellIDForCategory = Number(record.spellIDForCategory)
    info.overrideSpellIDForCategory = Number(record.overrideSpellIDForCategory)
    return prevSpell ~= info.spellID or prevOverride ~= info.overrideSpellID
        or prevTooltip ~= info.overrideTooltipSpellID or prevLinked ~= info.linkedSpellID
end

local function CopyIdentity(frame, record)
    local info = frame.cooldownInfo
    local changed = CopySpellIdentity(info, record)
    info.equipSlot = Number(record.equipSlot)
    info.category = Number(record.category)
    info.selfAura = Plain(record.selfAura)
    info.hasAura = Plain(record.hasAura)
    if frame.Bar and GetViewerInfo and (info.selfAura == nil or info.hasAura == nil) then
        local entry = Plain(GetViewerInfo(frame.cooldownID))
        if entry then
            if info.selfAura == nil then info.selfAura = Plain(entry.selfAura) end
            if info.hasAura == nil then info.hasAura = Plain(entry.hasAura) end
        end
    end
    info.spellCategoryID = Number(record.spellCategoryID)
    local linked = Plain(record.linkedSpellIDs)
    wipe(info.linkedSpellIDs)
    if linked then
        for _, id in ipairs(linked) do
            if Number(id) then info.linkedSpellIDs[#info.linkedSpellIDs + 1] = id end
        end
    end
    return changed
end

local function GetSpellID(frame)
    local info = frame.cooldownInfo
    return Number(info.linkedSpellID) or Number(info.overrideTooltipSpellID)
        or Number(info.overrideSpellID) or Number(info.spellID)
end

local function HasCharges(frame)
    return frame.wasSetFromCharges
end

-- Keep Blizzard's base color separate from temporary aura overrides. Only
-- derive a replacement when the source's decision is unavailable.
local function MirrorDesaturation(source, frame, value)
    local fd = GetFrameData(frame)
    local overlay = CDM._auraOverlayEnabled and CDM._auraOverlayEnabled[frame.cooldownID]
    local nativeAura = Plain(source.wasSetFromAura) or Plain(source.cooldownUseAuraDisplayTime)
    local castInstead = nativeAura and not (overlay and overlay.auraOverlay)
    if castInstead or IsSecret(value) or value == nil then
        -- Blizzard keeps its aura colored. When that display is disabled,
        -- derive saturation from the cast spell, never its linked buff.
        local info = frame.cooldownInfo
        local sid = info.overrideSpellID or info.spellID
        local charges = Plain(source.wasSetFromCharges)
        local state = not charges and sid and GetSpellCooldown(sid)
        value = false
        if not IsSecret(state) and state and Plain(state.isActive) == true
            and not IsSecret(state.isOnGCD) then
            local gcd = state.isOnGCD
            if gcd == nil then gcd = Plain(source.isOnGCD) end
            value = gcd ~= true and not (nativeAura and not castInstead)
        end
    end
    fd.mirrorDesaturated = value == true
    if not fd.cdmAuraOverrideActive then
        frame.Icon:SetDesaturation(fd.mirrorDesaturated and 1 or 0)
    end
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
    local icon = frame.Bar and frame.Icon.Icon or frame.Icon
    icon:SetTexture(texture or (sid and Plain(GetSpellTexture(sid))) or 134400)
end

local function RefreshIconColor(frame, outOfRange)
    frame.spellOutOfRange = outOfRange
    -- Linked and tooltip IDs can be passive auras, never test their usability.
    local info = frame.cooldownInfo
    local sid = info.overrideSpellID or info.spellID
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

local QueueLayout

local function IsActive(frame)
    return frame.isActive
end

local function GetAuraSpellID(frame)
    return frame.auraSpellID or GetSpellID(frame)
end

-- Existing glow, replacement and notification handlers hook these methods.
local function Dispatch() end

local function CreateBuffParts(frame, bar)
    frame.IsActive = IsActive
    frame.GetAuraSpellID = GetAuraSpellID
    frame.OnActiveStateChanged = Dispatch
    frame.TriggerAuraAppliedAlert = Dispatch
    frame.TriggerAuraRemovedAlert = Dispatch
    frame.ShowPandemicStateFrame = Dispatch
    frame.HidePandemicStateFrame = Dispatch
    frame.RefreshData = Dispatch
    if bar then
        local icon = CreateFrame("Frame", nil, frame)
        icon.Icon = icon:CreateTexture(nil, "ARTWORK")
        icon.Icon:SetAllPoints()
        icon.Applications = icon:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
        frame.Icon = icon
        local fill = CreateFrame("StatusBar", nil, frame)
        fill:SetMinMaxValues(0, 1)
        fill.Name = fill:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        fill.Duration = fill:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        frame.Bar = fill
    else
        local holder = CreateFrame("Frame", nil, frame)
        holder:SetAllPoints()
        holder.Applications = holder:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
        holder.Applications:SetPoint("BOTTOMRIGHT", -2, 2)
        frame.Applications = holder
    end
end

local function SyncBuffData(source, frame)
    frame.auraInstanceID = source.auraInstanceID
    frame.auraDataUnit = Plain(source.auraDataUnit)
    frame.auraSpellID = Number(source.auraSpellID)
    frame.auraDataCached = source.auraDataCached
    frame.totemData = Plain(source.totemData)
    local info = Plain(source.cooldownInfo)
    if info then frame.cooldownInfo.linkedSpellID = Number(info.linkedSpellID) end
    local active = Plain(source.isActive)
    if active == nil then
        active = IsSecret(source.auraInstanceID) or source.auraInstanceID ~= nil or frame.totemData ~= nil
    end
    frame.isActive = active == true
end

local function BuffVisible(source, frame)
    if CanAccess(source) then
        local visible = Plain(source:IsShown())
        if visible ~= nil then return visible end
    end
    if not Plain(source.allowHideWhenInactive) or not Plain(source.hideWhenInactive) then return true end
    return frame.isActive or CDM.isEditModeActive == true
end

local function SyncEngineAura(frame, enabled)
    local fd = GetFrameData(frame)
    local linked = frame.cooldownInfo.linkedSpellID
    enabled = enabled == true
    if fd.engineAura == enabled and (not enabled or (fd.engineUnit == frame.auraDataUnit
        and fd.engineSpell == frame.auraSpellID and fd.engineLinked == linked)) then return end
    fd.engineAura, fd.engineUnit = enabled, frame.auraDataUnit
    fd.engineSpell, fd.engineLinked = frame.auraSpellID, linked
    CDM.QueueAuraRender(frame)
end

local function SetBuffTimer(frame, start, duration, rate, hidden)
    local fd = GetFrameData(frame)
    local slot = frame.totemData and Number(frame.totemData.slot)
    local obj = slot and GetTotemDuration and GetTotemDuration(slot)
    local timed = start and duration and duration > 0 and start + duration > GetTime()
    local engine = hidden and not obj and not slot
    if frame.Bar then
        if not timed or obj then fd.barStart = nil end
        fd.nativeTimer = obj ~= nil or timed == true
        fd.totemTimer = obj
        if obj then
            frame.Bar:SetTimerDuration(obj, Enum.StatusBarInterpolation.Immediate,
                Enum.StatusBarTimerDirection.RemainingTime)
        elseif timed then
            if fd.barStart ~= start or fd.barDuration ~= duration then
                local timer = fd.barTimer or C_DurationUtil.CreateDuration()
                timer:SetTimeFromStart(start, duration)
                frame.Bar:SetMinMaxValues(0, 1)
                frame.Bar:SetTimerDuration(timer, Enum.StatusBarInterpolation.Immediate,
                    Enum.StatusBarTimerDirection.RemainingTime)
                fd.barStart, fd.barDuration, fd.barTimer = start, duration, timer
            end
        else
            frame.Bar:SetMinMaxValues(0, 1)
            frame.Bar:SetValue(0)
            frame.Bar.Duration:SetText("")
        end
    elseif obj then
        frame.Cooldown:SetCooldownFromDurationObject(obj)
    elseif timed then
        frame.Cooldown:SetCooldown(start, duration, rate or 1)
    else
        frame.Cooldown:Clear()
    end
    SyncEngineAura(frame, engine)
end

local function PrimeBuff(source, frame)
    local data = frame.totemData or Plain(frame.auraDataCached)
    local exp = data and Number(data.expirationTime)
    local dur = data and Number(data.duration)
    local rate = data and (Number(data.timeMod) or Number(data.modRate))
    local hidden = IsSecret(source.totemData) or IsSecret(frame.auraDataCached)
        or (data and (IsSecret(data.expirationTime) or IsSecret(data.duration)))
        or (not data and IsSecret(source.auraInstanceID))
    SetBuffTimer(frame, exp and dur and exp - dur, dur, rate, hidden == true)
    local count = frame.Bar and frame.Icon.Applications or frame.Applications.Applications
    local native = frame.Bar and source.Icon.Applications or (source.Applications and source.Applications.Applications)
    if CanAccess(source) and CanAccess(native) then
        count:SetText(native:GetText())
    elseif data and IsSecret(data.applications) then
        count:SetText(C_StringUtil.TruncateWhenZero(data.applications))
    else
        local n = data and Number(data.applications)
        count:SetText(n and n > 1 and n or "")
    end
    if frame.Bar then
        local sid = GetAuraSpellID(frame)
        frame.Bar.Name:SetText(sid and C_Spell.GetSpellName(sid) or "")
    end
end

local buffEvents = { "TriggerAuraAppliedAlert", "TriggerAuraRemovedAlert",
    "ShowPandemicStateFrame", "HidePandemicStateFrame" }

local function HookBuff(source, state)
    local function Visibility(_, shown)
        local frame = Bound(source)
        if not frame or IsSecret(shown) then return end
        SyncBuffData(source, frame)
        if frame.sourceShown ~= shown then
            frame.sourceShown = shown
            QueueLayout(state)
        end
    end
    hooksecurefunc(source, "SetShown", Visibility)
    hooksecurefunc(source, "Show", function() Visibility(source, true) end)
    hooksecurefunc(source, "Hide", function() Visibility(source, false) end)
    hooksecurefunc(source, "OnActiveStateChanged", function()
        local frame = Bound(source)
        if not frame then return end
        SyncBuffData(source, frame)
        frame:OnActiveStateChanged()
        if state.bar and CDM.BuffBarTimers_Wake then CDM.BuffBarTimers_Wake() end
        QueueLayout(state)
    end)
    hooksecurefunc(source, "RefreshData", function()
        local frame = Bound(source)
        if not frame then return end
        SyncBuffData(source, frame)
        frame:RefreshData()
        -- A duration-object refresh can skip the numeric SetCooldown hook.
        if frame.Bar or IsSecret(frame.auraInstanceID) or IsSecret(frame.auraDataCached) then
            PrimeBuff(source, frame)
        end
        local countHost = GetFrameData(frame).countHost
        if countHost then CDM.QueueAuraRender(countHost) end
    end)
    for _, method in ipairs(buffEvents) do
        if source[method] then
            hooksecurefunc(source, method, function()
                local frame = Bound(source)
                if frame then frame[method](frame) end
            end)
        end
    end
    local text = state.bar and source.Icon.Applications or (source.Applications and source.Applications.Applications)
    if text then
        hooksecurefunc(text, "SetText", function(_, value)
            local frame = Bound(source)
            if frame then
                local dest = state.bar and frame.Icon.Applications or frame.Applications.Applications
                dest:SetText(value)
            end
        end)
    end
    if state.bar then
        -- A native bar refreshes every tick. Only pass on plain values.
        hooksecurefunc(source.Bar, "SetValue", function(_, value)
            local frame = Bound(source)
            if not frame or not Number(value) then return end
            local fd = GetFrameData(frame)
            if not fd.nativeTimer and not fd.engineAura and not frame.totemData then
                frame.Bar:SetValue(value)
            end
        end)
        for _, key in ipairs({ "Duration", "Name" }) do
            hooksecurefunc(source.Bar[key], "SetText", function(_, value)
                local frame = Bound(source)
                if frame and not IsSecret(value) and (key ~= "Duration" or not GetFrameData(frame).engineAura) then
                    frame.Bar[key]:SetText(value)
                end
            end)
        end
    else
        hooksecurefunc(source.Cooldown, "SetCooldown", function(_, start, duration, rate)
            local frame = Bound(source)
            if not frame then return end
            SyncBuffData(source, frame)
            SetBuffTimer(frame, Number(start), Number(duration), Number(rate),
                IsSecret(start) or IsSecret(duration) or IsSecret(rate))
        end)
        hooksecurefunc(source.Cooldown, "Clear", function()
            local frame = Bound(source)
            if frame then SetBuffTimer(frame, nil, nil, nil, false) end
        end)
    end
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
    frame.RefreshSpellTexture = RefreshSpellTexture
    local fd = GetFrameData(frame)
    fd.cdmViewerName = state.name
    fd.cdmCooldownMirror = true
    if state.buff then
        CreateBuffParts(frame, state.bar)
        if state.bar then return frame end
    else
        frame.HasVisualDataSource_Charges = HasCharges
        frame.RefreshIconColor = RefreshIconColor
    end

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
    frame.Cooldown = cd
    if state.buff then
        cd:SetReverse(true)
        cd:SetUseAuraDisplayTime(true)
        cd:SetDrawEdge(false)
        cd:SetDrawBling(false)
        return frame
    end
    cd:SetScript("OnCooldownDone", function()
        local fd = GetFrameData(frame)
        if fd.cdmInternalWrite or not frame.cooldownInfo then return end
        fd.mirrorDesaturated = false
        CDM:ApplyAuraOverride(frame)
    end)
    local count = CreateFrame("Frame", nil, frame)
    count:SetAllPoints()
    count.Current = count:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
    count.Current:SetPoint("BOTTOMRIGHT", -2, 2)
    count:Hide()
    frame.ChargeCount = count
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
    local linked = not frame.wasSetFromAura and (IsSecret(frame.auraInstanceID) or frame.auraInstanceID ~= nil)
    local aura = overlay and overlay.auraOverlay == true
        and (frame.wasSetFromAura or frame.cooldownUseAuraDisplayTime or linked)
    if not aura and (frame.wasSetFromAura or frame.cooldownUseAuraDisplayTime) then
        -- A category can point at the aura Blizzard chose to display. Use
        -- the cast spell for both the normal swipe and its desaturation.
        sid = Number(info.overrideSpellID) or Number(info.spellID) or sid
    end
    local charge = frame.wasSetFromCharges and not aura
    local duration, start, seconds
    if aura or not sid or Plain(source.wasSetFromItem) or Number(info.equipSlot) then
        local totem = Plain(source.totemData)
        local slot = totem and Number(totem.slot)
        if slot and GetTotemDuration then duration = GetTotemDuration(slot) end
        if not (aura and linked) then
            start, seconds = Number(source.cooldownStartTime), Number(source.cooldownDuration)
        end
    elseif charge then
        duration = GetSpellChargeDuration(Number(info.overrideSpellID) or Number(info.spellID) or sid)
    else
        duration = GetSpellCooldownDuration(sid, db.hideGCDSwipe == true)
    end

    local fd = GetFrameData(frame)
    local engine = aura == true and not duration and (not start or not seconds or seconds <= 0 or start <= 0)
    SyncEngineAura(frame, engine)
    fd.cdmInternalWrite = true
    if not (overlay and overlay.auraOverlay) then cd:SetReverse(false) end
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
    MirrorDesaturation(source, frame, source.cooldownDesaturated)
    CDM:ApplyAuraOverride(frame, overlay)
end

local function OnTimer(source)
    local frame = Bound(source)
    local record = frame and Plain(source.cooldownInfo)
    if record then
        -- A linked aura can change without a new layout or cooldown ID.
        local changed = CopySpellIdentity(frame.cooldownInfo, record)
        if changed then CDM:ResetFrameSpellCache(frame) end
        UpdateTimer(source, frame)
        if changed then
            frame:RefreshIconColor(Plain(source.spellOutOfRange))
        end
    end
end

local function OnCount(source)
    local frame = Bound(source)
    if frame then
        UpdateCount(source, frame)
        -- A charge update can arrive on either side of the cooldown event.
        -- Do not overwrite a newer texture hook with an old color snapshot.
        if frame.wasSetFromCharges ~= (Plain(source.wasSetFromCharges) == true) then
            OnTimer(source)
        end
    end
end

local function OnColor(source)
    local frame = Bound(source)
    if frame then frame:RefreshIconColor(Plain(source.spellOutOfRange)) end
end

local function HookSource(source, state)
    if hooked[source] then return end
    -- Post-hooks on Lua updates also work when the item was already
    -- restricted at login. No engine getters on the item in these callbacks.
    if state.buff then
        HookBuff(source, state)
    else
        hooksecurefunc(source.Icon, "SetDesaturated", function(_, value)
            local frame = Bound(source)
            if frame then MirrorDesaturation(source, frame, value) end
        end)
        hooksecurefunc(source, "RefreshSpellCooldownInfo", OnTimer)
        hooksecurefunc(source, "RefreshSpellChargeInfo", OnCount)
        hooksecurefunc(source, "RefreshIconColor", OnColor)
    end
    local texture = state.bar and source.Icon.Icon or source.Icon
    hooksecurefunc(texture, "SetTexture", function(_, texture)
        local frame = Bound(source)
        if frame then frame:RefreshSpellTexture(Plain(texture)) end
    end)
    hooked[source] = true
end

local function ApplySettings(state, frame, source)
    local viewer = state.viewer
    frame:SetMouseMotionEnabled(viewer.tooltipsShown == true)
    if frame.Cooldown then frame.Cooldown:SetHideCountdownNumbers(viewer.timerShown == false) end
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
            if CDM.PerfCount then
                CDM.PerfCount(not frame and "Mirror.created" or (state.active[frame] == source and "Mirror.retained" or "Mirror.reused"))
            end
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
            HookSource(source, state)
            if state.buff then
                SyncBuffData(source, frame)
                if state.active[frame] ~= source or CanAccess(source) or frame.sourceShown == nil then
                    frame.sourceShown = BuffVisible(source, frame)
                end
                frame:SetShown(frame.sourceShown)
                if not state.bar and CDM.NotifyBuffFrameSpellID then
                    CDM:NotifyBuffFrameSpellID(frame, CDM.GetBaseSpellID(frame))
                end
            end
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
            frame.sourceShown = nil
            SyncEngineAura(frame, false)
            CDM.RetireMirrorGlow(frame)
            if state.buff and CDM.PandemicGlow then CDM.PandemicGlow:Reset(frame) end
        end
    end
    if state.bar and CDM.InvalidateBuffBarTimerFrames then
        CDM.InvalidateBuffBarTimerFrames()
        CDM.BuffBarTimers_Wake()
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
            local icon = state.bar and source.Icon.Icon or source.Icon
            if CanAccess(source) and CanAccess(icon) then texture = Plain(icon:GetTexture()) end
            frame:RefreshSpellTexture(texture)
            if state.buff then
                PrimeBuff(source, frame)
            else
                OnColor(source)
                UpdateCount(source, frame)
                UpdateTimer(source, frame)
            end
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

QueueLayout = function(state)
    if not state.buff then state.dirty = true end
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
        buff = name == C.VIEWERS.BUFF or name == C.VIEWERS.BUFF_BAR,
        bar = name == C.VIEWERS.BUFF_BAR,
    }
    viewers[viewer] = state
    root:SetAlpha(state.alpha)
    hooksecurefunc(viewer, "SetAlpha", function(_, alpha)
        if state.writingAlpha or IsSecret(alpha) then return end
        state.alpha = alpha
        root:SetAlpha(alpha)
        CDM.QueueAuraPositions()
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
        state.dirty = true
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
end, 47, { "STYLE", "CD_DATA", "BUFF_DATA" })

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
        if CDM.QueueBuffReplacements then CDM:QueueBuffReplacements() end
    end)
end

CDM:RegisterEvent("ADDON_RESTRICTION_STATE_CHANGED", Recover)
CDM:RegisterEvent("PLAYER_ENTERING_WORLD", Recover)
CDM:RegisterCombatStateHandler(function(inCombat)
    if not inCombat then Recover() end
end)

CDM.PerfBind("Mirror.UpdateTimer", UpdateTimer, function(fn) UpdateTimer = fn end)
CDM.PerfBind("Mirror.UpdateCount", UpdateCount, function(fn) UpdateCount = fn end)
CDM.PerfBind("Mirror.SyncBuffData", SyncBuffData, function(fn) SyncBuffData = fn end)
CDM.PerfBind("Mirror.SetBuffTimer", SetBuffTimer, function(fn) SetBuffTimer = fn end)
CDM.PerfBind("Mirror.MirrorDesaturation", MirrorDesaturation, function(fn) MirrorDesaturation = fn end)
