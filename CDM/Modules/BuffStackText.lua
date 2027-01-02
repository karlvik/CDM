local AddonName = "CDM"
local CDM = _G[AddonName]
local CDM_C = CDM.CONST
local GetFrameData = CDM.GetFrameData
local Pixel = CDM.Pixel
local InCombatLockdown = InCombatLockdown
local GetCooldownViewerCooldownInfo = C_CooldownViewer.GetCooldownViewerCooldownInfo
local issecretvalue = issecretvalue
local After = C_Timer.After
local floor, min, max = math.floor, math.min, math.max
local records = {}
local EMPTY = {}
local Sync, Queue, Retry

local function Safe(value)
    return not issecretvalue or not issecretvalue(value)
end

local function UsableID(value)
    return Safe(value) and type(value) == "number" and value > 0
end

local function Byte(value)
    value = tonumber(value) or 0
    if value ~= value then value = 0 end
    return floor(min(1, max(0, value)) * 255 + 0.5)
end

local function BuildBreakpoints(ov)
    -- The native-text overlay owns singles, even when threshold coloring is enabled.
    local threshold = max(2, floor(tonumber(ov.stackTextThreshold) or 2))
    local color = ov.stackTextThresholdColor or { r = 1, g = 0, b = 0 }
    local colored = string.format("|cFF%02X%02X%02X%%d|r", Byte(color.r), Byte(color.g), Byte(color.b))
    local points = { { threshold = 0, format = "" } }
    if threshold > 2 then points[#points + 1] = { threshold = 2, format = "%d" } end
    points[#points + 1] = { threshold = threshold, format = colored }
    return points, threshold .. ":" .. colored
end

local function Native(record, alpha)
    local text = record.frame.Applications and record.frame.Applications.Applications
    if text then text:SetAlpha(alpha) end
    local charges = record.frame.ChargeCount and record.frame.ChargeCount.Current
    if charges then charges:SetAlpha(record.hideStacks and 0 or 1) end
end

local function Deactivate(record)
    record.active = false
    -- Cleanup must not prevent recovery if a frame is temporarily inaccessible.
    local hidden = true
    if record.host then hidden = pcall(record.host.SetAlpha, record.host, 0) end
    local restored = pcall(Native, record, record.hideStacks and 0 or 1)
    if not hidden then Retry(record) end
    if not restored then Retry(record) end
end

local function Park(record)
    record.hideStacks = nil
    Deactivate(record)
    record.cooldownID = nil
    record.candidateKey = nil
    for _, source in ipairs(record.sources) do
        source.generation = (source.generation or 0) + 1
        source.button, source.text, source.bound = nil, nil, nil
        source.candidateKey = nil
        source.rebuild = true
        source.refresh = true
    end
end

Retry = function(record)
    if record.retryQueued then return end
    record.retryQueued = true
    After(0.5, function()
        record.retryQueued = false
        Queue(record)
    end)
end

local function Accessible(button)
    if button.CanBeAccessedInContext then return button:CanBeAccessedInContext() end
    return not button:IsForbidden()
end

local function GetStyle(ov, frameData)
    ov = ov.textOverride and ov or EMPTY
    local db = CDM.db
    if not db then return end
    local sets = CDM.BuffGroupSets
    local sid = frameData.buffCategorySpellID
    local groupIndex = UsableID(sid) and sets and sets.grouped and sets.grouped[sid]
    local group = groupIndex and sets.groups and sets.groups[groupIndex]
    local base = group or db
    local point = ov.countPosition or (group and (group.countPosition or "BOTTOMRIGHT"))
        or db.countPositionMain or "TOP"
    local x = ov.countOffsetX or (group and (group.countOffsetX or 0)) or db.countOffsetXMain or 0
    local y = ov.countOffsetY or (group and (group.countOffsetY or 0)) or db.countOffsetYMain or 0
    local color = ov.countColor or base.countColor or { r = 1, g = 1, b = 1, a = 1 }
    -- Native anchors/colors can stay secret after combat. Only public configuration
    -- belongs in the signature; frame-level changes are not text-style changes.
    local style = { CDM_C.GetBaseFontPath(), Pixel.FontSize(ov.countFontSize or base.countFontSize or 15),
        CDM_C.GetBaseFontOutline(), color.r, color.g, color.b, color.a or 1,
        0, 0, 0, 1, 0, 0, point, point, Pixel.Snap(x), Pixel.Snap(y) }
    return style, table.concat(style, ":")
end

local singles = {}
local UpdateSlot

local function RefreshSingle(frame)
    local text = singles[frame]
    if not text then return end
    local show = false
    if CDM.CanAccessViewerObject(frame) then
        local native = frame.Applications and frame.Applications.Applications
        local active = frame.isActive
        if Safe(active) and active == nil then
            local id = frame.auraInstanceID
            active = Safe(id) and id ~= nil
        end
        if Safe(active) and active == true and Safe(native) and native then
            local value = native:GetText()
            show = Safe(value) and (value == nil or value == "")
        end
    end
    text:SetShown(show)
end

local function DisableSingle(frame)
    if singles[frame] then
        singles[frame]:Hide()
        singles[frame] = nil
    end
end

local function UpdateSingle(frame, fd, ov)
    if not (ov and ov.stackTextShowSingle and not ov.hideStacks) then
        DisableSingle(frame)
        return
    end
    local style, key = GetStyle(ov, fd)
    if not style then DisableSingle(frame); return end
    local host = fd.singleStackHost
    if not host then
        -- Applications itself can be hidden when Blizzard has no count to show.
        host = CreateFrame("Frame", nil, frame)
        host:SetAllPoints()
        host:EnableMouse(false)
        fd.singleStackHost = host
        local text = host:CreateFontString(nil, "OVERLAY", nil, 7)
        fd.singleStackText = text
        text:Hide()
        text:SetIgnoreParentScale(true)
        text:SetShadowOffset(0, 0)
        if frame.RefreshActive then hooksecurefunc(frame, "RefreshActive", RefreshSingle) end
        if frame.OnCooldownIDSet then
            hooksecurefunc(frame, "OnCooldownIDSet", function()
                DisableSingle(frame)
                -- Older viewers already queue Sync when a pooled icon changes spells.
                if UpdateSlot then After(0, function() UpdateSlot(frame) end) end
            end)
        end
    end
    host:SetFrameLevel(frame:GetFrameLevel() + 7)
    local text = fd.singleStackText
    if ov.stackTextThresholdEnabled and (tonumber(ov.stackTextThreshold) or 2) <= 1 then
        local c = ov.stackTextThresholdColor or { r = 1, g = 0, b = 0 }
        style[4], style[5], style[6] = c.r, c.g, c.b
        key = key .. ":" .. table.concat(style, ":", 4, 6)
    end
    if fd.singleStackStyle ~= key then
        text:SetFont(style[1], style[2], style[3])
        text:SetText("1")
        text:SetTextColor(style[4], style[5], style[6], style[7])
        text:ClearAllPoints()
        text:SetPoint(style[14], host, style[15], style[16], style[17])
        fd.singleStackStyle = key
    end
    singles[frame] = text
    RefreshSingle(frame)
end

if CDM.is122 then
    local pending
    CDM:RegisterEvent("UNIT_AURA", function(_, unit)
        if pending or (unit ~= "player" and unit ~= "target") or not next(singles) then return end
        pending = true
        After(0, function()
            pending = nil
            for frame in pairs(singles) do RefreshSingle(frame) end
        end)
    end)
    -- The 12.2 slot owns its text for life. Never poll its binding or
    -- parent an engine subtree to a movable icon.
    UpdateSlot = function(frame)
        if not CDM.CanAccessViewerObject(frame) or not frame.Applications then
            DisableSingle(frame)
            return
        end
        local fd = GetFrameData(frame)
        if fd.cdmViewerName ~= CDM_C.VIEWERS.BUFF and not fd.cdmCooldownBuffSpellID then
            DisableSingle(frame)
            return
        end
        local ov = CDM.ResolveBuffSpellOverrideForFrame(frame, fd)
        UpdateSingle(frame, fd, ov)
        local custom = ov and not ov.hideStacks and ov.stackTextThresholdEnabled
        local native = frame.Applications.Applications
        local hidden = ov and ov.hideStacks == true
        if not custom and not fd.countHost then
            native:SetAlpha(hidden and 0 or 1)
            return
        end
        if not fd.countHost then
            fd.countHost = CreateFrame("Frame", nil, frame)
            fd.countHost:SetAllPoints()
            fd.countHost:SetFrameLevel(frame:GetFrameLevel() + 7)
        end
        local data = GetFrameData(fd.countHost)
        data.trackingSource = frame
        data.countText, data.hideCount = native, hidden
        local styleKey
        if custom then
            local style, fontKey = GetStyle(ov, fd)
            local points, ruleKey = BuildBreakpoints(ov)
            if style then
                data.auraStackTextStyle, data.countBreakpoints = style, points
                styleKey = fontKey .. "/" .. ruleKey
            end
        end
        data.engineAura = styleKey ~= nil
        if data.slotStyleKey ~= styleKey then
            data.slotStyleKey = styleKey
            data.bindingRevision = (data.bindingRevision or 0) + 1
            data.countBound = false
        end
        native:SetAlpha((hidden or data.countBound) and 0 or 1)
        CDM.QueueAuraRender(fd.countHost)
    end
    hooksecurefunc(CDM, "ApplyStyle", function(_, frame) if frame then UpdateSlot(frame) end end)
    hooksecurefunc(CDM, "ApplyUngroupedBuffOverrides", function(_, frame) if frame then UpdateSlot(frame) end end)
    return
end

local function StyleButton(record, source)
    local button, text = source.button, source.text
    assert(not InCombatLockdown() and Accessible(button))
    local s = record.style
    button:SetAllPoints(record.frame)
    button:SetFrameStrata("MEDIUM")
    button:SetFrameLevel(record.frame:GetFrameLevel() + 7)
    if button.SetMouseMotionEnabled then button:SetMouseMotionEnabled(false) end
    if button.SetMouseClickEnabled then button:SetMouseClickEnabled(false) end
    text:SetIgnoreParentScale(true)
    assert(text:SetFont(s[1], s[2], s[3]))
    text:SetTextColor(s[4], s[5], s[6], s[7])
    text:SetShadowColor(s[8], s[9], s[10], s[11])
    text:SetShadowOffset(s[12], s[13])
    text:ClearAllPoints()
    text:SetPoint(s[14], button, s[15], s[16], s[17])
end

local function CreateSource(record, source)
    assert(not InCombatLockdown())
    source.generation = (source.generation or 0) + 1
    local generation = source.generation
    source.button, source.text, source.bound = nil, nil, nil
    source.ready = nil
    source.rebuild = true
    if source.container then
        -- Retain a partially retired container until all cleanup succeeds.
        source.container:Hide()
        if source.container.SetEnabled then source.container:SetEnabled(false) end
        -- SetUnit requires a string. Hidden, disabled containers unregister their unit events.
        source.container = nil
    end
    local container = CreateFrame("AuraContainer", nil, record.host, "CustomAuraContainerTemplate")
    source.container = container
    assert(container.AddAuraSlot and container.SetAuraSlotCandidateFilters)
    container:SetSize(1, 1)
    container:SetPoint("TOPLEFT", record.frame, "TOPLEFT")
    container:AddAuraSlot("stacks", source.filter, {
        candidateFilters = { includeSpellIDs = EMPTY },
        initializeFrame = function(button)
            if source.generation ~= generation then return end
            Deactivate(record)
            source.bound = nil
            local ok = pcall(function()
                assert(not InCombatLockdown() and Accessible(button) and button.SetApplicationCount)
                if source.text then source.text:Hide() end
                source.button = button
                source.text = button:CreateFontString(nil, "OVERLAY")
                StyleButton(record, source)
                button:SetApplicationCount(source.text, { formatter = record.formatter })
                source.bound = true
                source.rebuild = false
                source.styleKey = record.styleKey
                source.refresh = true
            end)
            if not ok then
                source.button, source.text, source.bound = nil, nil, nil
                source.rebuild = true
                Retry(record)
            elseif not record.syncing then
                Queue(record)
            end
        end,
    })
    container:SetUnit(source.unit)
    if container.SetEnabled then container:SetEnabled(true) end
    container:Show()
    source.ready = true
    source.refresh = true
    source.candidateKey = nil
end

local function ResolveCandidates(id)
    -- Query by cooldown ID: frame.cooldownInfo can still describe its previous occupant.
    local info = GetCooldownViewerCooldownInfo(id)
    if not Safe(info) or type(info) ~= "table" then return end
    local ids, sorted = {}, {}
    local function Add(sid)
        if UsableID(sid) and not ids[sid] then
            ids[sid] = true
            sorted[#sorted + 1] = sid
        end
    end
    Add(info.spellID)
    Add(info.overrideSpellID)
    Add(info.overrideTooltipSpellID)
    local linked = info.linkedSpellIDs
    if Safe(linked) and type(linked) == "table" then
        for _, sid in ipairs(linked) do Add(sid) end
    end
    if #sorted == 0 then return end
    table.sort(sorted)
    return ids, id .. ":" .. table.concat(sorted, ",")
end

local function EnsureInfrastructure(record)
    if not record.hostReady then
        if InCombatLockdown() then Retry(record); return false end
        if not record.host then record.host = CreateFrame("Frame", nil, record.frame) end
        record.host:SetAlpha(0)
        record.host:SetAllPoints(record.frame)
        record.host:EnableMouse(false)
        record.hostReady = true
    end
    for _, source in ipairs(record.sources) do
        if not source.ready or source.rebuild or source.styleKey ~= record.styleKey then
            Deactivate(record)
            if InCombatLockdown() then
                Retry(record)
                return false
            end
            CreateSource(record, source)
            if not source.bound then Retry(record); return false end
        end
    end
    return true
end

local function CheckBinding(source)
    if not source.bound or not source.button or not source.text then return false end
    -- This getter returns the registered FontString, never an application-count value.
    local ok, text = pcall(function() return source.button:GetApplicationCount() end)
    -- An inaccessible getter does not prove that a successfully registered binding was lost.
    if not ok then return nil end
    if not Safe(text) then return nil end
    return text == source.text
end

Sync = function(record)
    if not CDM.CanAccessViewerObject(record.frame) then DisableSingle(record.frame); return end
    local frame = record.frame
    local frameData = GetFrameData(frame)
    if frameData.cdmViewerName ~= CDM_C.VIEWERS.BUFF and not frameData.cdmCooldownBuffSpellID then
        DisableSingle(frame)
        Park(record)
        return
    end
    local id = frame.cooldownID
    if not UsableID(id) then
        DisableSingle(frame)
        Park(record)
        -- Released pool frames have no ID. OnCooldownIDSet queues them when reused.
        if not Safe(id) then Retry(record) end
        return
    end
    if record.cooldownID ~= id then Park(record) end
    local ov = CDM.ResolveBuffSpellOverrideForFrame(frame, frameData)
    UpdateSingle(frame, frameData, ov)
    if ov and ov.hideStacks then
        Park(record)
        record.cooldownID = id
        record.hideStacks = true
        Native(record, 0)
        return
    end
    record.hideStacks = nil
    if not (ov and ov.stackTextThresholdEnabled) then
        Park(record)
        return
    end
    record.cooldownID = id
    record.style, record.styleKey = GetStyle(ov, frameData)
    if not record.style then Deactivate(record); Retry(record); return end
    local points, signature = BuildBreakpoints(ov)
    if not record.formatter then
        if InCombatLockdown() then Deactivate(record); Retry(record); return end
        if not (C_StringUtil and C_StringUtil.CreateNumericRuleFormatter) then Retry(record); return end
        record.formatter = C_StringUtil.CreateNumericRuleFormatter()
        assert(record.formatter)
    end
    if record.signature ~= signature then
        record.formatter:SetBreakpoints(points)
        record.signature = signature
        for _, source in ipairs(record.sources) do source.refresh = true end
    end
    local ids, candidateKey = ResolveCandidates(id)
    if not ids then Deactivate(record); Retry(record); return end
    if record.candidateKey and record.candidateKey ~= candidateKey then Park(record) end
    record.cooldownID, record.candidateKey = id, candidateKey
    for _, source in ipairs(record.sources) do
        local bound = CheckBinding(source)
        if bound == nil then
            Deactivate(record)
            Retry(record)
            return
        elseif source.bound and not bound then
            source.button, source.text, source.bound = nil, nil, nil
            source.rebuild = true
            Deactivate(record)
        end
    end
    if not EnsureInfrastructure(record) then return end
    for _, source in ipairs(record.sources) do
        if source.candidateKey ~= candidateKey then
            source.container:SetAuraSlotCandidateFilters("stacks", { includeSpellIDs = ids })
            source.candidateKey = candidateKey
            source.refresh = true
        end
        if source.refresh then
            source.container:UpdateAllAuras()
            source.refresh = false
        end
    end
    for _, source in ipairs(record.sources) do
        local bound = CheckBinding(source)
        if bound == nil then
            Deactivate(record)
            Retry(record)
            return
        elseif source.rebuild or not bound then
            source.button, source.text, source.bound = nil, nil, nil
            source.rebuild = true
            Deactivate(record)
            Retry(record)
            return
        end
    end
    record.host:SetAlpha(1)
    Native(record, 0)
    record.active = true
end

Queue = function(record)
    if record.queued then return end
    record.queued = true
    After(0, function()
        record.queued = false
        record.syncing = true
        local ok = pcall(Sync, record)
        record.syncing = false
        if not ok then
            Deactivate(record)
            for _, source in ipairs(record.sources) do source.refresh = true end
            Retry(record)
        end
    end)
end

hooksecurefunc(CDM, "ApplyStyle", function(_, frame, viewerName)
    if not frame or frame.isCustomBuff then return end
    local record = GetFrameData(frame).stackTextOverlay
    if viewerName ~= CDM_C.VIEWERS.BUFF and not GetFrameData(frame).cdmCooldownBuffSpellID then
        DisableSingle(frame)
        if record then Park(record) end
        return
    end
    if not record then
        record = { frame = frame, sources = {
            { unit = "player", filter = "HELPFUL" },
            { unit = "target", filter = "HARMFUL|PLAYER" },
        } }
        GetFrameData(frame).stackTextOverlay = record
        records[frame] = record
        if frame.OnCooldownIDSet then
            hooksecurefunc(frame, "OnCooldownIDSet", function()
                if not CDM.CanAccessViewerObject(frame) then return end
                local id = frame.cooldownID
                if not UsableID(id) or record.cooldownID ~= id then Park(record) end
                Queue(record)
            end)
        end
    end
    Queue(record)
end)

hooksecurefunc(CDM, "ApplyUngroupedBuffOverrides", function(_, frame)
    local record = frame and GetFrameData(frame).stackTextOverlay
    if record then Queue(record) end
end)

hooksecurefunc(CDM, "ApplyGroupStyleOverrides", function()
    for _, record in pairs(records) do Queue(record) end
end)

CDM:RegisterEvent("PLAYER_TARGET_CHANGED", function()
    for _, record in pairs(records) do
        record.sources[2].refresh = true
        Deactivate(record)
        Queue(record)
    end
end)

CDM:RegisterEvent("UNIT_AURA", function(_, unit)
    if unit ~= "player" and unit ~= "target" then return end
    for _, record in pairs(records) do Queue(record) end
end)

CDM:RegisterCombatStateHandler(function(inCombat)
    if inCombat then return end
    for _, record in pairs(records) do Queue(record) end
end)
