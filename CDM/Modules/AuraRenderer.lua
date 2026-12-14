local CDM = _G["CDM"]
if not CDM.useCooldownMirrors then return end

local C = CDM.CONST
local GetFrameData = CDM.GetFrameData
local InCombatLockdown = InCombatLockdown
local IsSecret = issecretvalue
local After = C_Timer.After
local type, pairs, ipairs = type, pairs, ipairs
local records, pending, batch = {}, {}, {}
local scheduled, positions, restyle
local Schedule
local clock = GetTimePreciseSec or GetTime
local creationDeadline
local CREATION_BUDGET = 0.0015
local format = CDM.AuraFormats
local playerFilters = { "HELPFUL" }
local targetFilters = { "HARMFUL|PLAYER", "HELPFUL|PLAYER" }

-- Keep the restricted slot subtree out of the layout's anchor family. Only
-- the proxy moves after initialization. The slot is never queried again.
local function SetBound(record, bound)
    local fd = GetFrameData(record.frame)
    if bound and (not fd.engineAura or fd.bindingRevision ~= record.revision) then return end
    if fd.countText then
        if fd.countBound ~= bound then
            fd.countBound = bound
            fd.countText:SetAlpha((bound or fd.hideCount) and 0 or 1)
        end
        return
    end
    if not record.cfg then return end
    fd.timerBound = bound and record.timerBound == true
    if fd.fillBound == bound then return end
    fd.fillBound = bound
    if CDM.BuffBarTimers_Wake then CDM.BuffBarTimers_Wake() end
end

local function StandDown(record)
    SetBound(record, false)
    record.proxy:SetAlpha(0)
end

local function Place(record)
    local proxy, rect = record.proxy, record.rect
    if not record.enabled or not rect:IsVisible()
        or record.revision ~= GetFrameData(record.frame).bindingRevision then
        StandDown(record)
        return
    end
    local x, y, w, h = rect:GetRect()
    if IsSecret(x) or IsSecret(y) or IsSecret(w) or IsSecret(h)
        or not x or not y or not w or not h or w <= 0 or h <= 0 then
        StandDown(record)
        return
    end
    local scale = rect:GetEffectiveScale() / UIParent:GetEffectiveScale()
    if record.x ~= x or record.y ~= y or record.w ~= w or record.h ~= h or record.scale ~= scale then
        if InCombatLockdown() and proxy:IsProtected() then
            record.deferred = true
            StandDown(record)
            return
        end
        proxy:ClearAllPoints()
        proxy:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", x * scale, y * scale)
        proxy:SetSize(w * scale, h * scale)
        record.x, record.y, record.w, record.h, record.scale = x, y, w, h, scale
    end
    if not record.ready then
        StandDown(record)
        return
    end
    SetBound(record, record.ready == true)
    proxy:SetAlpha(rect:GetEffectiveAlpha())
end

local function CopyText(button, original, rect, anchor, offset, level)
    local host = CreateFrame("Frame", nil, button)
    host:SetAllPoints()
    host:SetFrameLevel(level)
    local text = host:CreateFontString(nil, "OVERLAY")
    local path, size, flags
    if original then path, size, flags = original:GetFont() end
    text:SetIgnoreParentScale(true)
    text:SetFont(path or C.GetBaseFontPath(), size or CDM.Pixel.FontSize(14), flags or C.GetBaseFontOutline())
    if original then text:SetTextColor(original:GetTextColor()) end
    local point, parent, relative, x, y
    if original and original:GetNumPoints() > 0 then point, parent, relative, x, y = original:GetPoint() end
    if point == "CENTER" and parent == anchor and anchor ~= rect then x = (x or 0) + offset end
    text:SetPoint(point or "CENTER", host, relative or "CENTER", x or 0, y or 0)
    return text
end

-- A second slot draws the same proportional fill with a threshold color.
-- Its formatter sizes a mask entirely inside the engine-owned button.
local function CountMask(button, threshold, op)
    local low, high = threshold, nil
    if op == "gt" then low = threshold + 1
    elseif op == "lt" then low, high = 0, threshold
    elseif op == "lte" then low, high = 0, threshold + 1
    elseif op == "eq" then high = threshold + 1 end
    local points = {}
    local function Add(n, text)
        points[#points + 1] = { threshold = n, format = text, rounding = Enum.NumericRuleFormatRounding.Nearest }
    end
    if low > 0 then Add(0, ".") end
    Add(low, string.rep("W", 100))
    if high then Add(high, ".") end
    local formatter = C_StringUtil.CreateNumericRuleFormatter()
    formatter:SetBreakpoints(points)
    local measure = button:CreateFontString(nil, "OVERLAY")
    measure:SetFont(STANDARD_TEXT_FONT, 32, "")
    measure:SetWordWrap(false)
    measure:SetAlpha(0)
    measure:SetPoint("TOPLEFT", button, "TOPLEFT", -48, 24)
    local mask = button:CreateMaskTexture()
    mask:SetTexture(C.TEX_WHITE8X8, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE", "NEAREST")
    mask:SetPoint("TOPRIGHT", measure, "TOPRIGHT", 0, 2)
    mask:SetPoint("BOTTOMLEFT", button, "BOTTOMLEFT", -52, -24)
    button:SetApplicationCount(measure, { formatter = formatter })
    return mask
end

local function ColorThreshold(button, fill, threshold)
    fill:GetStatusBarTexture():AddMaskTexture(CountMask(button, threshold.stacks, "gte"))
    local c = threshold.color or {}
    fill:SetStatusBarColor(c.r or 1, c.g or 1, c.b or 1, c.a or 1)
end

local function InitSlot(button, record, threshold, index)
    local frame, proxy, rect = record.frame, record.proxy, record.rect
    button:EnableMouse(false)
    button:ClearAllPoints()
    button:SetAllPoints(proxy)
    local data = GetFrameData(frame)
    if record.resourceAuraID then
        -- Each resource pip covers a public application interval. The engine
        -- receives the aura count directly, including partial Devourer pips.
        local fill = CreateFrame("StatusBar", nil, button)
        fill:SetAllPoints()
        fill:SetFrameLevel(proxy:GetFrameLevel())
        local texture = rect:GetStatusBarTexture()
        fill:SetStatusBarTexture(texture and texture:GetTexture() or C.TEX_WHITE8X8)
        fill:SetStatusBarColor(rect:GetStatusBarColor())
        fill:SetMinMaxValues(record.resourceMin, record.resourceMax)
        button:SetApplicationBar(fill, {
            minApplications = record.resourceMin, maxApplications = record.resourceMax,
            interpolation = Enum.StatusBarInterpolation.Immediate,
        })
        return
    end
    if data.glowThreshold then
        local mask = CountMask(button, data.glowThreshold, data.glowOperator)
        CDM.GlowRenderers.StartAuraGlow(button, mask, data, rect:GetWidth(), rect:GetHeight())
        return
    end
    if data.auraStackTextStyle then
        local s = data.auraStackTextStyle
        local text = button:CreateFontString(nil, "OVERLAY")
        text:SetIgnoreParentScale(true)
        text:SetFont(s[1], s[2], s[3])
        text:SetTextColor(s[4], s[5], s[6], s[7])
        text:SetPoint(s[14], button, s[15], s[16], s[17])
        local formatter = C_StringUtil.CreateNumericRuleFormatter()
        formatter:SetBreakpoints(data.countBreakpoints)
        button:SetApplicationCount(text, { formatter = formatter })
        return
    end
    local cfg, stack = record.cfg, record.stack
    local level = proxy:GetFrameLevel() + (cfg and 0 or 2) + index
    local cd, text, formatter, offset = nil, nil, nil, 0
    if frame.Cooldown then
        cd = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
        cd:SetAllPoints()
        cd:EnableMouse(false)
        cd:SetFrameLevel(level)
        cd:SetDrawEdge(false)
        cd:SetDrawBling(false)
        cd:SetHideCountdownNumbers(true)
        local db = CDM.db
        local overlay = CDM._auraOverlayEnabled and CDM._auraOverlayEnabled[frame.cooldownID]
        local gold = not frame.Applications and overlay and overlay.auraDefaultStyle
        local color = gold and C.AURA_SWIPE_COLOR or db.swipeColor or C.SWIPE_COLOR
        cd:SetSwipeTexture(db.zoomIcons and C.TEX_WHITE8X8 or "Interface\\HUD\\UI-HUD-CoolDownManager-Icon-Swipe")
        cd:SetSwipeColor(color.r, color.g, color.b, color.a)
        cd:SetReverse(not gold)
        cd:SetDrawSwipe(not GetFrameData(frame).cdmVisualsHidden)
        button:SetDurationCooldown(cd)
        if frame.viewerFrame.timerShown == false or GetFrameData(frame).cdmCooldownTextHidden then return end
        text = frame.Cooldown.Text or frame.Cooldown.text
        if not text then
            for i = 1, select("#", frame.Cooldown:GetRegions()) do
                local region = select(i, frame.Cooldown:GetRegions())
                if region:IsObjectType("FontString") then text = region; break end
            end
        end
        formatter = CDM.CooldownFormatter.Get()
    else
        local fill = CreateFrame("StatusBar", nil, button)
        fill:SetAllPoints()
        fill:SetFrameLevel(level)
        local texture = rect:GetStatusBarTexture()
        fill:SetStatusBarTexture(texture and texture:GetTexture() or C.TEX_WHITE8X8)
        fill:SetStatusBarColor(rect:GetStatusBarColor())
        local opts = { interpolation = Enum.StatusBarInterpolation.Immediate }
        if stack then
            opts.minApplications, opts.maxApplications = 0, cfg.maxStacks
            button:SetApplicationBar(fill, opts)
            if threshold then ColorThreshold(button, fill, threshold); return end
        else
            fill:SetMinMaxValues(0, 1)
            CDM.Pixel.DisableTextureSnap(fill:GetStatusBarTexture())
            opts.interpolation = Enum.StatusBarInterpolation.ExponentialEaseOut
            opts.direction = Enum.StatusBarTimerDirection.RemainingTime
            button:SetDurationBar(fill, opts)
        end
        if cfg and cfg.showSpark then
            -- Only the base slot reaches here. Keep its spark above every
            -- threshold layer, anchored to the engine-driven fill texture.
            local host = CreateFrame("Frame", nil, button)
            host:SetAllPoints(fill)
            host:SetFrameLevel(level + 13)
            local spark = host:CreateTexture(nil, "ARTWORK")
            local border = not cfg.hideBorder and frame._barBorderHost.border
            if border and not border:IsShown() then border = nil end
            CDM.StyleSolidBarSpark(spark, fill, cfg.height or 20, border)
            CDM.Pixel.DisableTextureSnap(spark)
        end
        if cfg and cfg.iconPosition ~= "HIDDEN" then
            offset = ((cfg.height or 20) + (cfg.iconGap or 1)) * (cfg.iconPosition == "RIGHT" and 0.5 or -0.5)
        elseif frame.Bar then
            local pos = GetFrameData(frame).cdmLastBarIconPosition
            if pos ~= "HIDDEN" then
                offset = (frame:GetWidth() - rect:GetWidth()) * (pos == "RIGHT" and 0.5 or -0.5)
            end
        end
        if stack then
            if cfg.showApplications ~= false then
                local count = CopyText(button, frame._stackText, rect, frame, offset, level + 13)
                button:SetApplicationCount(count, {})
            end
            return
        end
        if cfg then
            if cfg.showDuration == false then return end
            text = frame._timerText
            if cfg.timerDecimals ~= false then formatter = format.Decimal(cfg.decimalThreshold) end
        else
            text = frame.Bar.Duration
            if not text:IsShown() then return end
        end
    end
    local timer = CopyText(button, text, rect, frame, offset, level + 2)
    local bound = format.Bind(button, timer, format.Options(formatter))
    if cfg then
        record.timerBound = bound
    elseif not bound and cd then
        cd:SetHideCountdownNumbers(false)
    end
end

local function Release(record)
    SetBound(record, false)
    record.ready, record.timerBound = nil, nil
    record.enabled = false
    record.proxy:SetAlpha(0)
    if record.container and not InCombatLockdown() then
        local container = record.container
        record.container = nil
        if container.SetEnabled then container:SetEnabled(false) end
        container:Hide()
        record.key = nil
    end
end

local function CreateSlot(record, ids, unit)
    local proxy = record.proxy
    proxy:SetFrameStrata(record.rect:GetFrameStrata())
    -- Keep threshold layers below the existing ticks and text.
    proxy:SetFrameLevel(record.rect:GetFrameLevel() + 1)
    Place(record)
    local container = CreateFrame("AuraContainer", nil, proxy, "CustomAuraContainerTemplate")
    if CDM.PerfCount then CDM.PerfCount("Aura.containerCreated") end
    record.container = container
    container:ClearAllPoints()
    container:SetSize(1, 1)
    container:SetPoint("CENTER", proxy)
    local filters = unit == "target" and targetFilters or playerFilters
    local function AddSlot(filter, key, threshold, index)
        container:AddAuraSlot(key, filter, {
            candidateFilters = { includeSpellIDs = ids },
            initializeFrame = function(button)
                if record.container ~= container then return end
                local ok, err = pcall(InitSlot, button, record, threshold, index)
                if ok then
                    if not threshold then
                        record.ready = true
                        if record.enabled and not record.building then Place(record) end
                    end
                elseif not record.failed then
                    record.failed = true
                    geterrorhandler()(err)
                end
            end,
        })
    end
    local thresholds = record.stack and CDM.BUFFBAR.GetSortedThresholds(record.cfg)
    for i, filter in ipairs(filters) do
        AddSlot(filter, "cdm" .. i, nil, 0)
        if thresholds then
            for j = 1, math.min(12, #thresholds) do
                AddSlot(filter, "cdm" .. i .. "color" .. j, thresholds[j], j)
            end
        end
    end
    container:SetUnit(unit)
    container:UpdateAllAuras()
end

local function Sync(frame, rebuild)
    local fd = GetFrameData(frame)
    local record = records[frame]
    local overlay = frame.Cooldown and not frame.Applications and CDM._auraOverlayEnabled
        and CDM._auraOverlayEnabled[frame.cooldownID]
    if not fd.engineAura or (frame.Cooldown and not frame.Applications
        and not (overlay and overlay.auraOverlay)) then
        fd.fillBound = false
        if record then
            record.enabled = false
            record.waiting = nil
            StandDown(record)
            if rebuild then
                if InCombatLockdown() then record.deferred = true else Release(record) end
            end
        end
        return
    end
    local cfg, source = fd.trackingConfig, fd.trackingSource or frame
    local info = source.cooldownInfo
    local target = source.auraDataUnit == "target" or (not source.auraDataUnit and info
        and info.selfAura == false and info.hasAura == true)
    local unit = target and "target" or "player"
    local auraID = source.auraSpellID
    local linkedID = source.cooldownInfo and source.cooldownInfo.linkedSpellID
    if IsSecret(auraID) then auraID = nil end
    if IsSecret(linkedID) then linkedID = nil end
    local key = tostring(source.cooldownID or "") .. "/" .. unit .. "/" .. tostring(cfg and cfg.spellID or "")
    -- Temporary restrictions can remove the live IDs. Keep the existing slot
    -- when its candidate set already includes every known variant.
    local changed = record and record.ids and (record.styleKey ~= fd.slotStyleKey
        or (auraID and not record.ids[auraID])
        or (linkedID and not record.ids[linkedID])
        or (cfg and (record.barType ~= cfg.barType or record.maxStacks ~= cfg.maxStacks)))
    local rect = fd.resourceWidget or frame.Bar or frame._bar or frame
    if not record then
        local proxy = CreateFrame("Frame", nil, UIParent)
        proxy:EnableMouse(false)
        proxy:SetSize(1, 1)
        proxy:SetPoint("CENTER")
        proxy:SetAlpha(0)
        record = { frame = frame, proxy = proxy, rect = rect }
        records[frame] = record
        local function Changed() CDM.QueueAuraRender(frame) end
        frame:HookScript("OnHide", function() StandDown(record) end)
        frame:HookScript("OnShow", Changed)
        frame:HookScript("OnSizeChanged", Changed)
        hooksecurefunc(frame, "SetAlpha", Changed)
    end
    if record.container and (rebuild or changed or record.key ~= key or record.cfg ~= cfg
        or (record.failed and record.revision ~= fd.bindingRevision)) then
        if InCombatLockdown() then
            record.deferred = true
            if changed or record.key ~= key or record.cfg ~= cfg then
                record.enabled = false
                StandDown(record)
                return
            end
        else
            if CDM.PerfCount then CDM.PerfCount("Aura.rebuild") end
            Release(record)
        end
    end
    record.waiting = nil
    record.revision = fd.bindingRevision
    record.enabled = true
    if not record.container then
        if not frame:IsVisible() or frame:GetEffectiveAlpha() == 0 then
            record.waiting = true
            record.enabled = false
            return
        end
        -- Yield only new native bindings. Existing timers, visibility and
        -- movement continue in this flush, even when creation is expensive.
        if creationDeadline and clock() >= creationDeadline then
            record.enabled = false
            StandDown(record)
            pending[frame] = pending[frame] or true
            Schedule()
            if CDM.PerfCount then CDM.PerfCount("Aura.creationQueued") end
            return
        end
        local ids = {}
        if cfg then
            format.AddVariants(ids, cfg.spellID)
            format.AddVariants(ids, cfg.baseSpellID)
        end
        if fd.resourceAuraID then ids[fd.resourceAuraID] = true end
        format.AddVariants(ids, auraID)
        format.AddVariants(ids, linkedID)
        format.AddFrameIDs(ids, source, {}, 1)
        if source.cooldownInfo then format.AddVariants(ids, source.cooldownInfo.spellID) end
        if not next(ids) then record.enabled = false; return end
        record.cfg, record.key, record.failed, record.unit = cfg, key, nil, unit
        record.ids, record.styleKey = ids, fd.slotStyleKey
        record.resourceAuraID, record.resourceMin, record.resourceMax = fd.resourceAuraID, fd.resourceMin, fd.resourceMax
        record.barType = cfg and cfg.barType
        record.maxStacks = cfg and cfg.maxStacks
        record.stack = record.barType == "stack"
        if not creationDeadline then creationDeadline = clock() + CREATION_BUDGET end
        record.building = true
        local ok, err = pcall(CreateSlot, record, ids, unit)
        record.building = nil
        if not ok then
            record.failed = true
            record.ready = nil
            record.enabled = false
            StandDown(record)
            geterrorhandler()(err)
            return
        end
    end
    Place(record)
end

local function Flush()
    creationDeadline = nil
    scheduled = false
    if CDM.PerfCount and restyle then CDM.PerfCount("Aura.fullRestyle") end
    local rebuild, move = restyle, positions
    restyle, positions = nil, nil
    -- Hooks fired by this batch enqueue work for the next frame. Never
    -- mutate the set being traversed from inside a slot initializer.
    batch, pending = pending, batch
    local combat = InCombatLockdown()
    for frame, record in pairs(records) do
        if not combat and record.deferred then
            record.deferred = nil
            batch[frame] = "rebuild"
        elseif rebuild then
            batch[frame] = "rebuild"
        elseif move and not batch[frame] then
            batch[frame] = record.waiting and "sync" or "place"
        end
    end
    for frame, request in pairs(batch) do
        batch[frame] = nil
        local ok, err
        if request == "place" then
            ok, err = pcall(Place, records[frame])
        else
            ok, err = pcall(Sync, frame, rebuild or request == "rebuild")
        end
        if not ok then
            local record = records[frame]
            if record then
                record.enabled = false
                StandDown(record)
            end
            if not record or not record.failed then geterrorhandler()(err) end
            if record then record.failed = true end
        end
    end
end

Schedule = function()
    if scheduled then return end
    scheduled = true
    After(0, Flush)
end

function CDM.QueueAuraRender(frame)
    local record = records[frame]
    if record then
        local fd = GetFrameData(frame)
        if not fd.engineAura or record.revision ~= fd.bindingRevision then
            record.enabled = false
            StandDown(record)
        end
    end
    pending[frame] = pending[frame] or true
    Schedule()
end

function CDM.SetResourceAuraFill(widget, spellID, low, high)
    local fd = GetFrameData(widget)
    -- Void Metamorphosis swaps counters during combat. Give each spell
    -- its own binding so the previous container can stay intact until regen.
    if not fd.resourceWidget and (fd.alternateFill or (spellID and fd.primarySpell and fd.primarySpell ~= spellID)) then
        if spellID and spellID ~= fd.primarySpell then
            if not fd.alternateFill then
                fd.alternateFill = CreateFrame("Frame", nil, widget)
                fd.alternateFill:SetAllPoints(widget)
                GetFrameData(fd.alternateFill).resourceWidget = widget
            end
            CDM.SetResourceAuraFill(fd.alternateFill, spellID, low, high)
            spellID, low, high = nil, nil, nil
        else
            CDM.SetResourceAuraFill(fd.alternateFill)
        end
    end
    fd.primarySpell = fd.primarySpell or spellID
    if fd.resourceAuraID == spellID and fd.resourceMin == low and fd.resourceMax == high then return end
    fd.resourceAuraID, fd.resourceMin, fd.resourceMax = spellID, low, high
    fd.engineAura = spellID ~= nil
    fd.bindingRevision = (fd.bindingRevision or 0) + 1
    -- Reuse the same binding when an aura goes public and becomes secret
    -- again. Never reuse its range for a different spell or pip.
    fd.slotStyleKey = spellID and (spellID .. "/" .. low .. "/" .. high) or nil
    CDM.QueueAuraRender(widget)
end

function CDM.QueueAuraPositions()
    positions = true
    Schedule()
end

-- Diagnostics only inspect addon-owned bookkeeping, never the restricted
-- subtree, aura values or timer contents.
function CDM.PrintMirrorStatus()
    local L = CDM.L
    print(L["CDM 12.2 renderer status"])
    for _, name in ipairs(C.ALL_VIEWER_NAMES) do
        local viewer = _G[name]
        if viewer then
            local total, shown, restricted = CDM.GetCooldownMirrorStatus(viewer)
            local overlays, gray = 0, 0
            for frame in CDM.EnumerateViewerFrames(viewer) do
                local fd = GetFrameData(frame)
                if fd.cdmAuraOverrideActive then overlays = overlays + 1 end
                if fd.mirrorDesaturated then gray = gray + 1 end
            end
            if total then
                print(string.format(L["%s  %d/%d shown, %d restricted sources, %d aura overrides, %d base icons desaturated"],
                    name, shown, total, restricted, overlays, gray))
            else
                print(string.format(L["%s  Viewer not initialized"], name))
            end
        end
    end
    for i, entry in ipairs(CDM.GetBuffBarEntries()) do
        local bar = CDM.BuffBarTimers_GetBar(i)
        if bar then
            local fd, record = GetFrameData(bar), records[bar]
            local mode
            if bar._renderError then mode = L["Render error since last rebuild"]
            elseif not bar:IsVisible() then mode = L["Hidden"]
            elseif fd.engineAura and record and record.failed then mode = L["Aura slot error"]
            elseif fd.fillBound and entry.bar.barType ~= CDM.BUFFBAR.TYPE_STACK
                and entry.bar.showDuration ~= false and not fd.timerBound then mode = L["Aura fill only"]
            elseif fd.fillBound then mode = L["Aura slot bound"]
            elseif fd.engineAura and record and record.deferred then mode = L["Waiting for combat to end"]
            elseif fd.engineAura then mode = L["Waiting for aura slot"]
            elseif bar._totemTimer then mode = L["Totem timer"]
            elseif bar._timerEnd then mode = L["Duration timer"]
            elseif entry.bar.barType == CDM.BUFFBAR.TYPE_STACK then mode = L["Local stack bar"]
            else mode = L["Viewer or fallback fill"] end
            print(string.format(L["Tracking bar %d (spell %s)  %s"], i, tostring(entry.bar.spellID or "-"), mode))
        end
    end
end

local function Refresh()
    restyle = true
    Schedule()
end

CDM:RegisterRefreshCallback("resourceAuraRender", function()
    for frame, record in pairs(records) do
        if record.resourceAuraID then pending[frame] = "rebuild" end
    end
    Schedule()
end, 81, { "RESOURCES" })

CDM:RegisterRefreshCallback("auraRender", Refresh, 80, { "STYLE", "CD_DATA", "BUFF_DATA" })
CDM:RegisterCombatStateHandler(function(combat)
    if not combat then CDM.QueueAuraPositions() end
end)
CDM:RegisterEvent("PLAYER_TARGET_CHANGED", function()
    for _, record in pairs(records) do
        if record.container and record.unit == "target" then
            record.container:UpdateAllAuras()
        end
    end
end)

CDM.PerfBind("Aura.Flush", Flush, function(fn) Flush = fn end)
CDM.PerfBind("Aura.Sync", Sync, function(fn) Sync = fn end)
CDM.PerfBind("Aura.Place", Place, function(fn) Place = fn end)
CDM.PerfBind("Aura.CreateSlot", CreateSlot, function(fn) CreateSlot = fn end)
