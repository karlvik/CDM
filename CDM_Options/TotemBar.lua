local CDM = _G["CDM"]
local API, ns, L = CDM.API, CDM._OptionsNS, CDM.L
local UI = ns.ConfigUI
local _, class = UnitClass("player")

local function CreatePreview(page, content)
    local panel = CreateFrame("Frame", nil, content)
    panel:SetPoint("TOP", content, "TOPLEFT", 505, -72)
    local background = panel:CreateTexture(nil, "BACKGROUND")
    background:SetAllPoints()
    background:SetColorTexture(0.14, 0.14, 0.16, 0.65)

    local anchor = CreateFrame("Frame", nil, panel)
    anchor:SetSize(1, 1)
    anchor:SetPoint("CENTER")
    local buttons = {}
    local function Restart(cooldown)
        if anchor:IsVisible() then cooldown:SetCooldown(GetTime(), cooldown.durationSeconds) end
    end

    -- Liquid Magma, Wind Rush, Spirit Link and Tremor.
    for i, spellID in ipairs({ 192222, 192077, 98008, 8143 }) do
        local button = CreateFrame("Frame", nil, anchor)
        local texture = button:CreateTexture(nil, "ARTWORK")
        texture:SetAllPoints()
        texture:SetTexture(C_Spell.GetSpellTexture(spellID) or 134400)
        local cooldown = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
        cooldown:SetAllPoints()
        cooldown:SetDrawEdge(false)
        if cooldown.SetUseCircularEdge then cooldown:SetUseCircularEdge(false) end
        cooldown:SetSwipeColor(0, 0, 0, 0.3)
        cooldown.durationSeconds = 6 + 4 * i
        cooldown:SetScript("OnCooldownDone", Restart)
        button.texture, button.cooldown = texture, cooldown
        buttons[i] = button
    end

    local function Refresh()
        if not anchor:IsVisible() then return end
        local db = CDM.db
        local width, height = db.totemBarIconWidth, db.totemBarIconHeight
        local span = (#buttons - 1) * ((db.totemBarVertical and height or width) + db.totemBarSpacing)
        local barWidth = width + (db.totemBarVertical and 0 or span)
        local barHeight = height + (db.totemBarVertical and span or 0)
        -- Scale only the sample when it would extend into the controls or below the last row.
        local scale = math.min(1, 156 / barWidth, 360 / barHeight)
        panel:SetSize(barWidth * scale + 12, barHeight * scale + 12)
        anchor:SetScale(scale)
        for _, button in ipairs(buttons) do
            CDM:StyleTotemIcon(button, button.texture, button.cooldown)
        end
        CDM:LayoutTotemButtons(anchor, buttons, #buttons)
    end

    local function Start()
        if not anchor:IsVisible() then return end
        local now = GetTime()
        for i, button in ipairs(buttons) do
            local cooldown = button.cooldown
            cooldown:SetCooldown(now - (5 - i) * 2, cooldown.durationSeconds)
        end
        Refresh()
    end
    page:HookScript("OnShow", Start)
    page:HookScript("OnHide", function()
        for _, button in ipairs(buttons) do button.cooldown:Clear() end
    end)
    API:RegisterRefreshCallback("totemBarPreview", Refresh, 90, { "STYLE", "LAYOUT" })
    Start()
end

function ns.CreateTotemBarSettings(page, header)
    local root = UI.CreateScrollableTab(page, "CDM_TotemBarScrollFrame", 492, 650)
    local controls = page.controls
    CreatePreview(page, root)
    local content = CreateFrame("Frame", nil, root)
    content:SetAllPoints(root)
    local sliders = {}

    local function UpdateEnabled(enabled)
        content:SetAlpha(enabled and 1 or 0.45)
        controls.totemBarVertical:SetEnabled(enabled)
        controls.totemBarGrowth:SetEnabled(enabled)
        controls.totemBarBorderColor:SetEnabled(enabled)
        for _, slider in ipairs(sliders) do
            slider.Slider:SetEnabled(enabled)
            if not enabled then slider.Input:ClearFocus() end
            slider.Input:SetEnabled(enabled)
        end
    end

    local function Place(key, widget, x, y)
        controls[key] = widget
        widget:SetPoint("TOPLEFT", content, "TOPLEFT", x, -y)
        return widget
    end

    local function Header(label, y)
        local header = UI.CreateHeader(content, label)
        header:ClearAllPoints()
        header:SetPoint("TOPLEFT", 0, -y)
    end

    local function Set(key, value)
        CDM.db[key] = value
        API:Refresh("STYLE")
    end

    local function Slider(key, label, y, low, high)
        local slider = Place(key, UI.CreateModernSlider(content, label, low, high, CDM.db[key],
            function(value) Set(key, UI.RoundToInt(value)) end, 185, 210), 0, y)
        sliders[#sliders + 1] = slider
        return slider
    end

    local function Dropdown(key, label, y, options, onChange)
        local title = content:CreateFontString(nil, "OVERLAY", "CDM_Font14")
        title:SetText(label)
        title:SetPoint("TOPLEFT", 0, -y - 7)
        local dropdown = Place(key, UI.CreateDropdown(content), 200, y)
        dropdown:SetWidth(190)
        dropdown:SetDefaultText(UI.GetOptionLabel(options, CDM.db[key]))
        UI.SetupValueDropdown(dropdown, options, function() return CDM.db[key] end,
            function(value, text)
                dropdown:SetDefaultText(text)
                Set(key, value)
                if onChange then onChange() end
            end)
    end

    local enabledClasses = CDM.db.totemBarClasses
    local enabled = type(enabledClasses) == "table" and enabledClasses[class] == true
    controls.totemBarClasses = UI.CreateModernCheckbox(page, L["Enable Totem Bar for this class"],
        enabled, function(checked)
            local current = CDM.db.totemBarClasses
            local classes = type(current) == "table" and CopyTable(current) or {}
            classes[class] = checked or nil
            Set("totemBarClasses", next(classes) and classes or nil)
            UpdateEnabled(checked)
        end)
    controls.totemBarClasses:SetPoint("LEFT", header, "LEFT", 0, 0)

    Header(L["Layout"], 44)
    local function GrowthKey()
        return CDM.db.totemBarVertical and "totemBarVerticalGrowth" or "totemBarHorizontalGrowth"
    end
    local function GrowthOptions()
        if CDM.db.totemBarVertical then
            return { { value = "DOWN", label = L["Down"] }, { value = "UP", label = L["Up"] },
                { value = "CENTER", label = L["Center"] } }
        end
        return { { value = "RIGHT", label = L["Right"] }, { value = "LEFT", label = L["Left"] },
            { value = "CENTER", label = L["Center"] } }
    end
    local growth = Place("totemBarGrowth", UI.CreateDropdown(content), 200, 106)
    growth:SetWidth(190)
    local title = content:CreateFontString(nil, "OVERLAY", "CDM_Font14")
    title:SetText(L["Growth Direction"])
    title:SetPoint("TOPLEFT", 0, -113)
    local function UpdateGrowth()
        growth:SetDefaultText(UI.GetOptionLabel(GrowthOptions(), CDM.db[GrowthKey()]))
    end
    UI.SetupValueDropdown(growth, GrowthOptions, function() return CDM.db[GrowthKey()] end,
        function(value)
            Set(GrowthKey(), value)
            UpdateGrowth()
        end)
    UpdateGrowth()
    Dropdown("totemBarVertical", L["Orientation"], 72, {
        { value = false, label = L["Horizontal"] }, { value = true, label = L["Vertical"] },
    }, UpdateGrowth)
    local widthSlider = Slider("totemBarIconWidth", L["Icon Width"], 146, 12, 80)
    local heightSlider = Slider("totemBarIconHeight", L["Icon Height"], 188, 12, 80)
    Slider("totemBarSpacing", L["Spacing"], 230, 0, 30)
    Slider("totemBarTimerSize", L["Font Size"], 272, 6, 40)
    Place("totemBarBorderColor", UI.CreateColorSwatch(content, L["Border Color"], "totemBarBorderColor", "STYLE"), 0, 312)

    Header(L["Position"], 354)
    local xSlider = Slider("totemBarOffsetX", L["X Offset"], 384, -1600, 1600)
    local ySlider = Slider("totemBarOffsetY", L["Y Offset"], 426, -1000, 1000)
    UpdateEnabled(enabled)
    page:HookScript("OnShow", function()
        widthSlider:UpdateUIValue(CDM.db.totemBarIconWidth)
        heightSlider:UpdateUIValue(CDM.db.totemBarIconHeight)
        xSlider:UpdateUIValue(CDM.db.totemBarOffsetX)
        ySlider:UpdateUIValue(CDM.db.totemBarOffsetY)
    end)
    ns.RegisterAnchorPositionUpdater("totem_bar", function(x, y)
        if not page:IsShown() then return end
        xSlider:UpdateUIValue(x)
        ySlider:UpdateUIValue(y)
    end)
end
