local AddonName = "CDM"
local CDM = _G[AddonName]
local ns, L, C = CDM._OptionsNS, CDM.L, CDM.CONST
local M = CDM.BUFFBAR
local Charge = CDM.ChargeBars
local Pixel = CDM.Pixel
local LSM = LibStub("LibSharedMedia-3.0")
local GetSpellTexture = C_Spell.GetSpellTexture
local GetSpellName = C_Spell.GetSpellName

function ns.CreateBuffBarPreview(parent, compact)
    local preview = CreateFrame("Frame", nil, parent)
    preview:SetSize(280, compact and 72 or 108)
    local titleIcon = CreateFrame("Frame", nil, preview)
    titleIcon:SetSize(26, 26)
    titleIcon:SetPoint("TOPLEFT", 0, 0)
    local titleTexture = titleIcon:CreateTexture(nil, "ARTWORK")
    titleTexture:SetAllPoints()
    local title = preview:CreateFontString(nil, "ARTWORK", "CDM_Font18")
    title:SetPoint("TOPLEFT", titleIcon, "TOPRIGHT", 8, 0)
    title:SetPoint("BOTTOMRIGHT", preview, "TOPRIGHT", -4, -26)
    title:SetJustifyH("LEFT")
    title:SetWordWrap(false)
    title:SetTextColor(C.GOLD.r, C.GOLD.g, C.GOLD.b, 1)
    titleIcon:SetShown(not compact)
    title:SetShown(not compact)

    local wrap = CreateFrame("Frame", nil, preview)
    local icon = wrap:CreateTexture(nil, "ARTWORK")
    local fill = CreateFrame("StatusBar", nil, wrap)
    local background = fill:CreateTexture(nil, "BACKGROUND")
    background:SetAllPoints()
    local barBorder = CreateFrame("Frame", nil, wrap)
    local iconBorder = CreateFrame("Frame", nil, wrap)
    local textHost = CreateFrame("Frame", nil, fill)
    textHost:SetAllPoints()
    textHost:SetFrameLevel(fill:GetFrameLevel() + 1)
    local spark = textHost:CreateTexture(nil, "ARTWORK")
    spark:Hide()
    local name = textHost:CreateFontString(nil, "OVERLAY")
    local duration = textHost:CreateFontString(nil, "OVERLAY")
    local stacks = textHost:CreateFontString(nil, "OVERLAY")
    local ticks, thresholds = {}, {}
    local bar
    local progress = 60

    local function UpdateSample()
        if not bar then return end
        if bar.barType == M.TYPE_CHARGE then
            wrap:Show()
            local host = fill.chargeHost
            local ready = math.floor(host.max * progress / 100)
            Charge.Fill(host, ready, nil, 0.6)
            stacks:SetText(tostring(ready))
            duration:SetText(bar.timerDecimals and bar.decimalThreshold > 4 and "4.0" or "4")
            return
        end
        local isStack = bar.barType == M.TYPE_STACK
        local count = isStack and math.floor(progress * bar.maxStacks / 100 + 0.5) or 3
        local remaining = progress * 12 / 100
        wrap:SetShown(not isStack or bar.alwaysShow ~= false or count > 0)
        fill:SetMinMaxValues(0, isStack and bar.maxStacks or 12)
        fill:SetValue(isStack and count or remaining)
        local color = bar.barColor
        if isStack then
            for _, threshold in ipairs(thresholds) do
                if count >= threshold.stacks then color = threshold.color or color end
            end
        end
        fill:SetStatusBarColor(color.r, color.g, color.b, color.a or 1)
        stacks:SetText(tostring(count))
        duration:SetText(bar.timerDecimals ~= false and remaining < bar.decimalThreshold
            and string.format("%.1f", remaining) or tostring(math.ceil(remaining)))
    end

    local function StyleText(text, size, color, point, x, y)
        text:SetFont(C.GetBaseFontPath(), size, C.GetBaseFontOutline())
        text:SetTextColor(color.r, color.g, color.b, color.a or 1)
        text:SetShadowOffset(0, 0)
        text:SetWordWrap(false)
        text:ClearAllPoints()
        if point then text:SetPoint(point, point == "CENTER" and wrap or fill, point, x, y) end
    end

    local function StyleBorder(host, target, shown)
        host:SetShown(shown)
        if not shown or not CDM.BORDER then return end
        host:ClearAllPoints()
        host:SetAllPoints(target)
        host:SetFrameLevel(fill:GetFrameLevel() + 2)
        CDM.BORDER:CreateBorder(host, { forceUpdate = true })
        if CDM.BORDER.activeBorders then CDM.BORDER.activeBorders[host] = nil end
    end

    function preview:Refresh()
        if not bar then return end
        local width = bar.width or 0
        if width == 0 then
            width = (CDM.CalculateEssentialRow1Width and CDM.CalculateEssentialRow1Width()) or 200
        end
        width = math.min(math.max(60, width), math.max(60, self:GetWidth() - 20))
        local height = bar.height or 20
        wrap:SetScale(1)
        local pixel = Pixel.GetSize(wrap)
        width = math.floor(width / pixel + 0.5) * pixel
        height = math.floor(height / pixel + 0.5) * pixel
        local iconGap = math.floor(bar.iconGap / pixel + 0.5) * pixel
        wrap:SetSize(width, height)
        wrap:ClearAllPoints()
        Pixel.SetGridPoint(wrap, "CENTER", preview, "TOP", 0, compact and -34 or -64)
        icon:SetTexture((bar.spellID and GetSpellTexture(bar.spellID)) or 134400)
        C.ApplyIconTexCoord(icon, C.GetEffectiveZoomAmount())
        icon:SetSize(height, height)
        icon:ClearAllPoints()
        fill:ClearAllPoints()
        icon:SetShown(bar.iconPosition ~= "HIDDEN")
        local fillWidth = width
        if bar.iconPosition == "HIDDEN" then
            fill:SetPoint("LEFT", wrap)
        elseif bar.iconPosition == "RIGHT" then
            icon:SetPoint("RIGHT", wrap)
            fill:SetPoint("LEFT", wrap)
            fillWidth = width - height - iconGap
        else
            icon:SetPoint("LEFT", wrap)
            fill:SetPoint("LEFT", icon, "RIGHT", iconGap, 0)
            fillWidth = width - height - iconGap
        end
        fillWidth = math.max(1, fillWidth)
        fill:SetSize(fillWidth, height)
        local charge = bar.barType == M.TYPE_CHARGE
        StyleBorder(barBorder, fill, not bar.hideBorder and not (charge and bar.chargeSpacing > 0))
        StyleBorder(iconBorder, icon, bar.hideBorder ~= true and bar.iconPosition ~= "HIDDEN")
        local texture = LSM:Fetch("statusbar", bar.texture) or C.TEX_WHITE8X8
        fill:SetStatusBarTexture(texture)
        if fill.chargeHost and not charge then fill.chargeHost:Hide() end
        background:SetShown(not charge)
        textHost:SetFrameLevel(fill:GetFrameLevel() + (charge and 9 or 1))
        if charge then
            fill:SetMinMaxValues(0, 1)
            fill:SetValue(0)
            local _, _, max = Charge.Resolve(bar.spellID, bar.baseSpellID)
            Charge.Layout(fill, bar, max or 2, texture, fillWidth, height)
            barBorder:SetFrameLevel(fill:GetFrameLevel() + 8)
        end
        spark:SetShown(not charge and bar.showSpark == true)
        if not charge and bar.showSpark == true then
            local border = bar.hideBorder ~= true and barBorder.border
            if border and not border:IsShown() then border = nil end
            CDM.StyleSolidBarSpark(spark, fill, height, border)
        end
        background:SetTexture(texture)
        local bg = bar.bgColor
        background:SetVertexColor(bg.r, bg.g, bg.b, bg.a or 1)
        StyleText(name, bar.nameFontSize, bar.nameColor, "LEFT", bar.nameOffsetX, bar.nameOffsetY)
        name:SetPoint("RIGHT", fill, "RIGHT", -30, bar.nameOffsetY)
        name:SetJustifyH("LEFT")
        local label = bar.name or (bar.spellID and GetSpellName(bar.spellID)) or L["Unknown"]
        title:SetText(label)
        titleIcon:ClearAllPoints()
        titleIcon:SetPoint("TOPLEFT", math.max(0, (self:GetWidth() - 34 - title:GetStringWidth()) / 2), 0)
        titleTexture:SetTexture((bar.spellID and GetSpellTexture(bar.spellID)) or 134400)
        C.ApplyIconTexCoord(titleTexture, C.GetEffectiveZoomAmount())
        if bar.nameMaxChars > 0 and #label > bar.nameMaxChars then
            label = label:sub(1, bar.nameMaxChars) .. "..."
        end
        name:SetText(label)
        name:SetShown(bar.showName ~= false)
        if charge then
            StyleText(duration, bar.durationFontSize, bar.durationColor)
            Charge.AnchorTimer(duration, fill.chargeHost, bar.durationOffsetY)
        else
            StyleText(duration, bar.durationFontSize, bar.durationColor, bar.durationPosition,
                bar.durationOffsetX, bar.durationOffsetY)
        end
        duration:SetShown(bar.barType ~= M.TYPE_STACK and bar.showDuration ~= false)
        StyleText(stacks, bar.applicationsFontSize, bar.applicationsColor, bar.applicationsPosition,
            bar.applicationsOffsetX, bar.applicationsOffsetY)
        stacks:SetShown(bar.showApplications ~= false)
        for _, tick in ipairs(ticks) do tick:Hide() end
        wipe(thresholds)
        if bar.barType == M.TYPE_STACK then
            for _, threshold in ipairs(M.GetSortedThresholds(bar)) do thresholds[#thresholds + 1] = threshold end
            if bar.tickWidth > 0 and bar.maxStacks > 1 then
                for index, value in ipairs(M.ParseTickValues(bar.tickValues, bar.maxStacks)) do
                    local tick = ticks[index] or textHost:CreateTexture(nil, "ARTWORK")
                    ticks[index] = tick
                    local color = bar.tickColor
                    tick:SetColorTexture(color.r, color.g, color.b, color.a or 1)
                    M.PlaceStackTick(tick, fill, fillWidth, value, bar.maxStacks, bar.tickWidth)
                    tick:Show()
                end
            end
        end
        UpdateSample()
    end

    function preview:SetBar(value)
        bar = value
        self:Refresh()
    end
    preview:SetScript("OnSizeChanged", function(self) self:Refresh() end)
    preview:Hide()
    return preview
end
