local CDM = _G["CDM"]
local CDM_C, Pixel = CDM.CONST, CDM.Pixel
local math_floor = math.floor
local math_min, math_max, math_ceil = math.min, math.max, math.ceil
local GetSpellCooldown = C_Spell.GetSpellCooldown
local GetSpellCharges = C_Spell.GetSpellCharges
local GetSpellChargeDuration = C_Spell.GetSpellChargeDuration
local GetOverrideSpell = C_Spell.GetOverrideSpell
local IsKnown = C_SpellBook.IsSpellKnownOrInSpellBook
local issecretvalue = issecretvalue
local Charge = {}
CDM.ChargeBars = Charge

-- Spell charges lack the quantity tag required by 12.2 status bars.
-- During recharge, one is a lower bound for spells with more than two charges.
function Charge.Ready(info, spellID, max)
    local current = info.currentCharges
    if not issecretvalue(current) then return current or 0 end
    if not CDM.is122 then return current end
    if issecretvalue(info.isActive) then return 0 end
    if not info.isActive then return max end
    local cd = GetSpellCooldown(spellID)
    if not issecretvalue(cd) and cd and not issecretvalue(cd.isActive) and cd.isActive
        and not issecretvalue(cd.isOnGCD) and not cd.isOnGCD then return 0 end
    return 1
end

function Charge.Anchor(recharge, fillTexture, segmentWidth, height)
    -- Match whatever statusbar texture the bar itself resolved to, so the
    -- recharge segment honours the user's texture choice.
    local texturePath = fillTexture.GetTexture and fillTexture:GetTexture()
    recharge:SetStatusBarTexture(texturePath or CDM_C.TEX_WHITE8X8)
    local rechargeTexture = recharge:GetStatusBarTexture()
    if rechargeTexture then
        rechargeTexture:SetHorizTile(false)
        rechargeTexture:SetVertTile(false)
    end

    -- Anchoring to the fill texture (not the bar) is what makes the recharge
    -- segment slide along with the charge count.
    recharge:ClearAllPoints()
    recharge:SetPoint("LEFT", fillTexture, "RIGHT", 0, 0)
    recharge:SetSize(segmentWidth, height)
end

function Charge.SetDuration(recharge, duration)
    if duration then
        recharge:SetTimerDuration(
            duration,
            Enum.StatusBarInterpolation.Immediate,
            Enum.StatusBarTimerDirection.ElapsedTime
        )
        recharge:Show()
    else
        recharge:SetValue(0)
        recharge:Hide()
    end
end

function Charge.LayoutPips(bar, max, spacing, texturePath, bgTexturePath, bgColor, includeGaps, width, height)
    bar.pips = bar.pips or {}
    if max < 1 then
        for _, pip in ipairs(bar.pips) do pip:Hide() end
        return
    end

    width, height = width or bar:GetWidth(), height or bar:GetHeight()
    local pixel = Pixel.GetSize(bar)
    local pixels = math_max(max, math_floor(width / pixel + 0.5))
    local gap = math_max(0, math_floor(spacing / pixel + 0.5))
    if max > 1 then
        gap = math_min(gap, math_floor((pixels - max) / (max - 1)))
    else
        gap = 0
    end
    local usable = pixels - gap * (max - 1)
    local single = includeGaps and gap == 0
    local count = single and 1 or max
    local previous = 0
    height = math_max(1, math_floor(height / pixel + 0.5)) * pixel
    for i = 1, count do
        local pip = bar.pips[i]
        if not pip then
            pip = CreateFrame("Frame", nil, bar)
            local clip = CreateFrame("Frame", nil, pip)
            clip:SetAllPoints(pip)
            clip:SetClipsChildren(true)
            local display = CreateFrame("StatusBar", nil, clip)
            display.barKey = bar.barKey
            display.bg = display:CreateTexture(nil, "BACKGROUND")
            display.bg:SetAllPoints(display)
            pip.chargeDisplay = display
            bar.pips[i] = pip
        end
        -- Round cumulative boundaries so the last edge lands exactly on
        -- the bar edge, even when the segments differ by one pixel.
        local boundary = single and pixels or math_floor(i * usable / max + 0.5)
        local left = previous + (i - 1) * gap
        local span = boundary - previous
        previous = boundary
        pip:ClearAllPoints()
        pip:SetPoint("TOPLEFT", bar, "TOPLEFT", left * pixel, 0)
        pip:SetSize(span * pixel, height)
        local display = pip.chargeDisplay
        display:ClearAllPoints()
        if includeGaps then
            -- All clips share a single moving timer anchor. The native fill
            -- advances by one segment plus one gap for each ready charge.
            display:SetPoint("TOPLEFT", bar, "TOPLEFT", 0, 0)
            display:SetSize((pixels + gap) * pixel, height)
        else
            display:SetPoint("TOPLEFT", pip, "TOPLEFT", -(i - 1) * span * pixel, 0)
            display:SetSize(span * max * pixel, height)
        end
        display:SetStatusBarTexture(texturePath)
        local displayTexture = display:GetStatusBarTexture()
        displayTexture:SetHorizTile(false)
        displayTexture:SetVertTile(false)
        Pixel.DisableTextureSnap(displayTexture)
        display.bg:SetTexture(bgTexturePath)
        display.bg:SetHorizTile(false)
        display.bg:SetVertTile(false)
        Pixel.DisableTextureSnap(display.bg)
        display.bg:SetVertexColor(bgColor.r, bgColor.g, bgColor.b, bgColor.a)
        display._mageLayoutMax = nil
        pip:Show()
    end
    for i = count + 1, #bar.pips do bar.pips[i]:Hide() end
    return count, usable * pixel / max, height, pixel
end

-- Only cache public maxima. Restricted charge counts go straight to widgets.
local maxima = {}
function Charge.Resolve(id, base)
    if not CDM.BUFFBAR.IsUsableSID(id) then return end
    if not CDM.BUFFBAR.IsUsableSID(base) then base = id end
    local override = GetOverrideSpell(base)
    local sid = CDM.BUFFBAR.IsUsableSID(override) and override ~= base and override or id
    if not IsKnown(sid) then
        if not IsKnown(base) then return end
        sid = base
    end
    local info = GetSpellCharges(sid)
    if issecretvalue(info) then return end
    if not info and base ~= sid then
        sid = base
        info = GetSpellCharges(sid)
    end
    if issecretvalue(info) or not info then return end
    local max = info.maxCharges
    if CDM.IsSafeNumber(max) then
        maxima[sid] = max
    else
        max = maxima[sid]
    end
    if max and max > 0 then return sid, info, max end
end

-- The editor and live bars use the same clipping and segment geometry.
function Charge.Layout(parent, cfg, max, texture, width, height)
    local host = parent.chargeHost
    if not host then
        host = CreateFrame("Frame", nil, parent)
        host:SetAllPoints(parent)
        host.ticks = {}
        parent.chargeHost = host
    end
    host:Show()
    host.max = max
    local count, segment, snappedHeight, pixel = Charge.LayoutPips(host, max, cfg.chargeSpacing, texture, texture,
        cfg.bgColor, true, width, height)
    height = snappedHeight
    host.count = count
    for i = 1, count do
        local pip = host.pips[i]
        if cfg.chargeSpacing > 0 and not cfg.hideBorder and CDM.BORDER then
            if not pip.borderFrame then
                pip.borderFrame = CreateFrame("Frame", nil, pip)
                pip.borderFrame:SetAllPoints(pip)
                pip.borderFrame:SetFrameLevel(host:GetFrameLevel() + 5)
            end
            pip.borderFrame:Show()
            CDM.BORDER:CreateBorder(pip.borderFrame, { forceUpdate = true })
        elseif pip.borderFrame then
            pip.borderFrame:Hide()
        end
        local display = pip.chargeDisplay
        local recharge = display.recharge
        if not recharge then
            recharge = CreateFrame("StatusBar", nil, display)
            recharge:SetMinMaxValues(0, 1)
            display.recharge = recharge
        end
        Charge.Anchor(recharge, display:GetStatusBarTexture(), segment, height)
        display:SetMinMaxValues(0, max)
        local ready, charging = cfg.barColor, cfg.rechargingColor
        display:SetStatusBarColor(ready.r, ready.g, ready.b, ready.a or 1)
        recharge:SetStatusBarColor(charging.r, charging.g, charging.b, charging.a or 1)
    end
    local thickness = cfg.tickWidth * pixel
    local color = cfg.tickColor
    local dividers = cfg.chargeSpacing <= 0 and thickness > 0 and max - 1 or 0
    if not host.dividers then
        host.dividers = CreateFrame("Frame", nil, host)
        host.dividers:SetAllPoints(host)
        host.dividers:SetFrameLevel(host:GetFrameLevel() + 6)
    end
    for i = 1, dividers do
        local tick = host.ticks[i] or Pixel.CreateSolidTexture(host.dividers, "OVERLAY", 7)
        host.ticks[i] = tick
        tick:SetVertexColor(color.r, color.g, color.b, color.a or 1)
        tick:SetSize(thickness, height)
        tick:ClearAllPoints()
        tick:SetPoint("LEFT", host, "LEFT", math_floor(i * segment / pixel - cfg.tickWidth / 2 + 0.5) * pixel, 0)
        tick:Show()
    end
    for i = dividers + 1, #host.ticks do host.ticks[i]:Hide() end
    return host
end

function Charge.AnchorTimer(text, host, offsetY)
    text:ClearAllPoints()
    text:SetJustifyH("CENTER")
    text:SetPoint("CENTER", host.pips[1].chargeDisplay.recharge, "CENTER", 0, offsetY or 0)
end

function Charge.Fill(host, ready, duration, sample)
    for i = 1, host.count do
        local display = host.pips[i].chargeDisplay
        display:SetValue(ready)
        if sample then
            display.recharge:SetValue(sample)
            display.recharge:Show()
        else
            Charge.SetDuration(display.recharge, duration)
        end
    end
end

function Charge.Update(bar, cfg, texture, width, height)
    local sid, info, max = Charge.Resolve(cfg.spellID, cfg.baseSpellID)
    if not sid then bar:Hide(); return end
    local active = not issecretvalue(info.isActive) and info.isActive == true
    local host = bar._bar.chargeHost
    if not host or host.max ~= max or bar._chargeLayoutDirty then
        host = Charge.Layout(bar._bar, cfg, max, texture, width, height)
        Charge.AnchorTimer(bar._timerText, host, cfg.durationOffsetY)
        bar._chargeLayoutDirty = nil
    end
    local duration = active and GetSpellChargeDuration(sid)
    Charge.Fill(host, Charge.Ready(info, sid, max), duration)
    if cfg.showApplications then
        local current = info.currentCharges
        if issecretvalue(current) then
            if not pcall(bar._stackText.SetText, bar._stackText, current) then bar._stackText:SetText("") end
        else
            bar._stackText:SetText(current)
        end
    end
    bar._timerText:SetShown(cfg.showDuration and active and duration ~= nil)
    bar:Show()
    return duration, sid
end

function Charge.UpdateText(text, cfg, duration)
    local remaining = duration:GetRemainingDuration()
    -- A restricted duration can be formatted by the widget but cannot be
    -- compared to the threshold or rounded in Lua.
    local secret = issecretvalue(remaining)
    local decimals = cfg.timerDecimals and (secret or remaining < cfg.decimalThreshold)
    if not decimals and not secret then remaining = math_ceil(remaining) end
    text:SetFormattedText(decimals and "%.1f" or "%.0f", remaining)
end
