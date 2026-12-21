local Runtime = _G["CDM"]
if not Runtime then return end
local API = Runtime.API
local ns = Runtime._OptionsNS
local CDM = Runtime
local UI = ns.ConfigUI
local L = Runtime.L
local Shared = ns.GroupEditorShared or {}

local function OnResourcesSpecChanged()
    if not ns.ConfigFrame or not ns.ConfigFrame:IsShown() then return end
    C_Timer.After(0.3, function()
        if not ns.ConfigFrame or not ns.ConfigFrame:IsShown() then return end
        API:RebuildConfigFrame("resources")
    end)
end
API:RegisterSpecStateHandler(OnResourcesSpecChanged)

local BAR_DISPLAY_NAMES = ns.BAR_DISPLAY_NAMES

local IsBarActiveForSpec = ns.IsBarActiveForSpec

local function IsGeneralBar(barKey)
    for _, key in ipairs(CDM.CLASS_BARS and CDM.CLASS_BARS["General"] or {}) do
        if key == barKey then return true end
    end
    return false
end

-- Shared with Anchor Mode so both list the same targets. Bars that would form
-- an anchor cycle or never appear together in a spec are left out.
function ns.GetResourceAnchorTargets(classKey, barKey)
    local function WouldCreateCycle(candidateKey)
        local visited = { [barKey] = true }
        local current = candidateKey
        while current do
            if visited[current] then return true end
            visited[current] = true
            local ck = IsGeneralBar(current) and "General" or classKey
            current = CDM:GetBarSettingForClass(ck, current, "anchorTo")
            if not current or current == "screen" or current == "essential"
               or current == "playerFrame" then
                return false
            end
        end
        return false
    end

    local options = {
        { value = "screen", label = L["Screen"] },
        { value = "playerFrame", label = L["Player Frame"] },
        { value = "essential", label = L["Essential Viewer"] },
    }
    local compatClassKey = classKey
    if classKey == "General" then
        local _, pc = UnitClass("player")
        compatClassKey = pc or classKey
    end

    local function AddBars(bars)
        for _, otherKey in ipairs(bars or {}) do
            if otherKey ~= barKey
               and CDM.AreBarKeysSpecCompatible(compatClassKey, barKey, otherKey)
               and not WouldCreateCycle(otherKey) then
                options[#options + 1] = { value = otherKey, label = BAR_DISPLAY_NAMES[otherKey] or otherKey }
            end
        end
    end
    AddBars(CDM.CLASS_BARS and CDM.CLASS_BARS[classKey])
    if classKey ~= "General" then
        AddBars(CDM.CLASS_BARS and CDM.CLASS_BARS["General"])
    end
    return options
end

-- Same class resolution the runtime uses for CDM:GetBarSetting.
function ns.GetResourceBarClassKey(barKey)
    if IsGeneralBar(barKey) then return "General" end
    local _, playerClass = UnitClass("player")
    return playerClass
end

local SECONDARY_COLOR_FIELDS = {
    Runes = { { key = "rechargingColor", label = L["Recharging"] } },
    Essence = {
        { key = "rechargingColor", label = L["Recharging"] },
    },
    SoulShards = { { key = "rechargingColor", label = L["Partial Fill"] } },
    Flurry = { { key = "rechargingColor", label = L["Recharging"] } },
    FireBlast = { { key = "rechargingColor", label = L["Recharging"] } },
    Prescience = { { key = "rechargingColor", label = L["Recharging"] } },
    ComboPoints = {
        ROGUE = {
            { key = "chargedColor", label = L["Charged"] },
            { key = "chargedEmptyColor", label = L["Charged Empty"] },
        },
        DRUID = {
            { key = "overflowingColor", label = L["Overflowing"] },
            { key = "overflowingEmptyColor", label = L["Overflowing Empty"] },
        },
    },
}

-- Bars that show a per-pip recharge countdown instead of a value tag. These
-- also skip the Conditions tab, which doesn't apply to them.
local USES_RECHARGE_TEXT = {
    Flurry = true, FireBlast = true, Prescience = true,
}
ns.ResourceRechargeBars = USES_RECHARGE_TEXT

local LEFT_INSET = Shared.LEFT_INSET or 35
local SLIDER_LABEL_W = 180
local SLIDER_W = 280
local CONTROL_X = SLIDER_LABEL_W + 4

local function CreateBarColorPicker(parent, label, classKey, barKey, settingKey, compact)
    local color = CDM:GetBarSettingForClass(classKey, barKey, settingKey) or { r = 1, g = 1, b = 1 }

    local row = CreateFrame("Frame", nil, parent)
    row:SetSize(250, 22)

    local nameText = row:CreateFontString(nil, "ARTWORK", "CDM_Font14")
    nameText:SetPoint("LEFT", 0, 0)
    nameText:SetText(label)

    local picker = UI.CreateSimpleColorPicker(row, color, function(r, g, b, a)
        CDM:SetBarSettingForClass(classKey, barKey, settingKey, { r = r, g = g, b = b, a = a or 1 })
        API:Refresh("RESOURCES")
    end, true)
    if compact then
        picker:SetPoint("LEFT", nameText, "RIGHT", 12, 0)
    else
        picker:SetPoint("LEFT", row, "LEFT", CONTROL_X, 0)
    end

    row.picker = picker
    row.nameText = nameText
    return row
end

local function ReadTicksConfig(classKey, barKey)
    local stored = CDM:GetBarSettingForClass(classKey, barKey, "ticks")
    local color = stored and stored.color
    local cfg = {
        enabled   = stored and stored.enabled or false,
        color     = {
            r = color and color.r or 1,
            g = color and color.g or 1,
            b = color and color.b or 1,
            a = color and color.a or 1,
        },
        thickness = stored and stored.thickness or 2,
        values    = {},
    }
    if stored and stored.values then
        for i, v in ipairs(stored.values) do
            if i > CDM.CONST.MAX_TICKS_PER_BAR then break end
            cfg.values[i] = v
        end
    end
    return cfg
end

local function WriteTicksConfig(classKey, barKey, cfg)
    CDM:SetBarSettingForClass(classKey, barKey, "ticks", cfg)
    API:Refresh("RESOURCES")
end

local function BuildTicksSection(rc, classKey, barKey, startYOff)
    if not CDM.CONST.BAR_KEYS_SUPPORTING_TICKS[barKey] then return startYOff end

    local container = CreateFrame("Frame", nil, rc)
    container:SetPoint("TOPLEFT", 0, startYOff)
    container:SetPoint("TOPRIGHT", rc, "TOPRIGHT", -8, startYOff)
    container:SetHeight(1)

    local sectionHeight = 0
    local header = UI.CreateSectionDivider(container, L["Ticks"])
    header:SetPoint("TOPLEFT", 0, 0)
    local placeLabel = container:CreateFontString(nil, "ARTWORK", "CDM_Font14")
    placeLabel:SetText(L["Tick Placement"])

    local function Rebuild()
        UI.ClearChildren(container)
        local cfg = ReadTicksConfig(classKey, barKey)
        local y = -25

        local enableCB = UI.CreateBrightCheckbox(container, L["Show Tick"],
            cfg.enabled,
            function(checked)
                cfg.enabled = checked and true or false
                WriteTicksConfig(classKey, barKey, cfg)
            end)
        enableCB:SetPoint("TOPLEFT", 0, y)

        local colorRow = CreateFrame("Frame", nil, container)
        colorRow:SetSize(180, 22)
        colorRow:SetPoint("TOPLEFT", 160, y)

        local colorLabel = colorRow:CreateFontString(nil, "ARTWORK", "CDM_Font14")
        colorLabel:SetPoint("LEFT", 0, 0)
        colorLabel:SetText(L["Tick Color"])

        local colorPicker = UI.CreateSimpleColorPicker(colorRow, cfg.color, function(r, g, b, a)
            cfg.color = { r = r, g = g, b = b, a = a or 1 }
            WriteTicksConfig(classKey, barKey, cfg)
        end, true)
        colorPicker:SetPoint("LEFT", colorLabel, "RIGHT", 8, 0)

        y = y - 32

        local thickSlider = UI.CreateInlineSlider(container, L["Thickness"], 1, 5,
            cfg.thickness or 2,
            function(v)
                cfg.thickness = UI.RoundToInt(v)
                WriteTicksConfig(classKey, barKey, cfg)
            end, SLIDER_LABEL_W, SLIDER_W)
        thickSlider:SetPoint("TOPLEFT", 0, y)
        y = y - 42

        placeLabel:SetPoint("TOPLEFT", 0, y)
        y = y - 22

        for i = 1, #cfg.values do
            local row = CreateFrame("Frame", nil, container)
            row:SetSize(160, 24)
            row:SetPoint("TOPLEFT", 0, y)

            local valBox = UI.CreateEditBox(row)
            valBox:SetSize(80, 22)
            valBox:SetPoint("LEFT", 0, 0)
            valBox:SetText(tostring(cfg.values[i]))
            valBox:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
            valBox:SetScript("OnEscapePressed", function(self)
                self:SetText(tostring(cfg.values[i] or 0))
                self:ClearFocus()
            end)
            valBox:SetScript("OnEditFocusLost", function(self)
                local num = tonumber(self:GetText())
                if num and num >= 0 and num ~= cfg.values[i] then
                    cfg.values[i] = num
                    WriteTicksConfig(classKey, barKey, cfg)
                end
            end)

            local delBtn = UI.CreateTextButton(row)
            delBtn:SetSize(20, 20)
            UI.ApplyCrossIcon(delBtn)
            delBtn:SetPoint("LEFT", valBox, "RIGHT", 6, 0)
            delBtn:SetScript("OnClick", function()
                table.remove(cfg.values, i)
                WriteTicksConfig(classKey, barKey, cfg)
                Rebuild()
            end)

            y = y - 26
        end

        if #cfg.values < CDM.CONST.MAX_TICKS_PER_BAR then
            local addBtn = UI.CreateTextButton(container)
            addBtn:SetSize(60, 22)
            addBtn:SetText(L["Add"])
            addBtn:SetPoint("TOPLEFT", 0, y)
            addBtn:SetScript("OnClick", function()
                cfg.values[#cfg.values + 1] = 0
                WriteTicksConfig(classKey, barKey, cfg)
                Rebuild()
            end)
            y = y - 26
        end

        local prevHeight = sectionHeight
        sectionHeight = math.abs(y)
        container:SetHeight(sectionHeight)
        if prevHeight > 0 and sectionHeight ~= prevHeight then
            rc:SetHeight((rc:GetHeight() or 0) + (sectionHeight - prevHeight))
        end
    end

    Rebuild()
    return startYOff - sectionHeight
end


local function CreateResourcesTab(page, tabId)
    local _, playerClass = UnitClass("player")
    local currentSpecID = API:GetCurrentSpecID()

    local selectedClassKey = nil
    local selectedBarKey = nil
    page.controls = page.controls or {}
    local resourceDropdown = UI.CreateDropdown(page, "CDM_Font14")
    page.controls.resourceDropdown = resourceDropdown
    resourceDropdown:SetPoint("TOPLEFT", LEFT_INSET, -13)
    resourceDropdown:SetSize(260, 30)
    resourceDropdown:SetDefaultText(L["Select a resource bar to configure"])

    local ShowBarSettings
    local barEnabled = UI.CreateBrightCheckbox(page, L["Enabled"], false, function(checked)
        ns.ResourceLoadUI.SetBarEnabled(selectedClassKey, selectedBarKey, checked)
        ShowBarSettings(selectedClassKey, selectedBarKey)
    end)
    barEnabled:SetWidth(130)
    barEnabled:SetPoint("LEFT", resourceDropdown, "RIGHT", 18, 0)

    local switch = UI.CreateCompactSwitch(page, L["Enable Resources"],
        function() return CDM.db.resourcesEnabled ~= false end,
        function(checked)
            CDM.db.resourcesEnabled = checked
            API:Refresh("RESOURCES", "LAYOUT")
        end)
    switch:SetPoint("TOPRIGHT", page, "TOPRIGHT", -30, -20)
    page.controls.resourcesEnabled = switch

    local rightArea = CreateFrame("Frame", nil, page)
    rightArea:SetPoint("TOPLEFT", LEFT_INSET, -55)
    rightArea:SetPoint("BOTTOMRIGHT", -10, 20)

    local tabInfo = {
        { id = "appearance", label = L["Appearance"] },
        { id = "layout", label = L["Layout"] },
        { id = "text", label = L["Text"] },
        { id = "conditions", label = L["Conditions"] },
        { id = "load", label = L["Load"] },
    }
    local subTabs = UI.CreateSubTabBar(rightArea, tabInfo, "appearance", nil, false, true)
    subTabs.barFrame:ClearAllPoints()
    subTabs.barFrame:SetPoint("TOPLEFT", 0, 0)
    subTabs.barFrame:SetPoint("TOPRIGHT", -20, 0)

    UI.CreatePagePanels(page, subTabs.barFrame, 30, -10)

    local managers = {}
    for _, info in ipairs(tabInfo) do
        local pg = subTabs.subPages[info.id]
        pg:ClearAllPoints()
        pg:SetPoint("TOPLEFT", subTabs.barFrame, "BOTTOMLEFT", 0, -25)
        pg:SetPoint("BOTTOMRIGHT", rightArea, "BOTTOMRIGHT")
        local placeholder = pg:CreateFontString(nil, "ARTWORK", "CDM_Font14")
        placeholder:SetPoint("CENTER")
        placeholder:SetText(L["Select a resource bar to configure"])
        UI.SetTextMuted(placeholder)
        managers[info.id] = Shared.CreateRightPanelManager(pg, placeholder, Shared.DestroyFrame)
    end
    subTabs.tabButtons.load:Hide()
    local condPage = subTabs.subPages.conditions
    local condManager = managers.conditions

    local currentSubTab = "appearance"
    local origSelectTab = subTabs.selectTab
    subTabs.selectTab = function(id)
        currentSubTab = id
        origSelectTab(id)
    end
    -- The helper's click handlers capture its original selector.
    for _, info in ipairs(tabInfo) do
        subTabs.tabButtons[info.id]:SetScript("OnClick", function() subTabs.selectTab(info.id) end)
    end

    local function BuildAppearance(rc, rightManager, classKey, barKey)
        local yOff = -6
        local colorHeader = UI.CreateSectionDivider(rc, L["Colors"])
        colorHeader:SetPoint("TOPLEFT", 0, yOff)
        yOff = yOff - 25

        if barKey ~= "Stagger" then
            local colorPicker = CreateBarColorPicker(rc, L["Bar Color"], classKey, barKey, "color")
            colorPicker:SetPoint("TOPLEFT", 0, yOff)
        end

        local bgColorPicker = CreateBarColorPicker(rc, L["Background"], classKey, barKey, "bgColor", barKey ~= "Stagger")
        bgColorPicker:SetPoint("TOPLEFT", barKey == "Stagger" and 0 or 280, yOff)
        yOff = yOff - 28

        if barKey == "Stagger" then
            local baseColorPicker = CreateBarColorPicker(rc, L["Base Color"], classKey, barKey, "lightColor")
            baseColorPicker:SetPoint("TOPLEFT", 0, yOff)
            yOff = yOff - 28

            local ceilingSlider = UI.CreateInlineSlider(rc, L["Bar Ceiling (% HP)"], 50, 500,
                CDM:GetBarSettingForClass(classKey, barKey, "ceilingPercent") or 100,
                function(v)
                    CDM:SetBarSettingForClass(classKey, barKey, "ceilingPercent", UI.RoundToInt(v))
                    API:Refresh("RESOURCES")
                end, SLIDER_LABEL_W, SLIDER_W)
            ceilingSlider:SetPoint("TOPLEFT", 0, yOff)
            yOff = yOff - 42

            for idx, tier in ipairs(CDM.CONST.STAGGER_TIERS) do
                local tierLabel = rc:CreateFontString(nil, "ARTWORK", "CDM_Font14")
                tierLabel:SetPoint("TOPLEFT", 0, yOff)
                tierLabel:SetText(string.format(L["Tier %d"], idx))
                yOff = yOff - 22

                local enabledCB = UI.CreateBrightCheckbox(rc, L["Enabled"],
                    CDM:GetBarSettingForClass(classKey, barKey, tier.enabled) and true or false,
                    function(checked)
                        CDM:SetBarSettingForClass(classKey, barKey, tier.enabled, checked)
                        API:Refresh("RESOURCES")
                    end)
                enabledCB:SetPoint("TOPLEFT", 0, yOff)

                local tierColorPicker = CreateBarColorPicker(rc, L["Color"], classKey, barKey, tier.color)
                tierColorPicker:SetPoint("TOPLEFT", 130, yOff)
                yOff = yOff - 28

                local thresholdSlider = UI.CreateInlineSlider(rc, L["Threshold (% HP)"], 0, 500,
                    CDM:GetBarSettingForClass(classKey, barKey, tier.threshold) or 0,
                    function(v)
                        CDM:SetBarSettingForClass(classKey, barKey, tier.threshold, UI.RoundToInt(v))
                        API:Refresh("RESOURCES")
                    end, SLIDER_LABEL_W, SLIDER_W)
                thresholdSlider:SetPoint("TOPLEFT", 0, yOff)
                yOff = yOff - 42
            end
        else
            local secondaries = SECONDARY_COLOR_FIELDS[barKey]
            if secondaries and not secondaries[1] then
                secondaries = secondaries[classKey]
            end
            if secondaries then
                for i, field in ipairs(secondaries) do
                    local sp = CreateBarColorPicker(rc, field.label, classKey, barKey, field.key, i % 2 == 0)
                    sp:SetPoint("TOPLEFT", (i - 1) % 2 * 280, yOff)
                    if i % 2 == 0 or i == #secondaries then yOff = yOff - 28 end
                end
            end
        end
        yOff = yOff - 10

        local textureHeader = UI.CreateSectionDivider(rc, L["Textures"])
        textureHeader:SetPoint("TOPLEFT", 0, yOff)
        yOff = yOff - 25

        local barTextureLabel = rc:CreateFontString(nil, "ARTWORK", "CDM_Font14")
        barTextureLabel:SetText(L["Bar Texture:"])
        barTextureLabel:SetPoint("TOPLEFT", 0, yOff)

        local ddBarTexture = UI.CreateDropdown(rc)
        UI.PositionDropdownRow(ddBarTexture, barTextureLabel, rc, CONTROL_X, yOff, SLIDER_W)
        ddBarTexture:SetDefaultText(CDM:GetBarSettingForClass(classKey, barKey, "barTexture") or "Solid")
        if rightManager and rightManager.RegisterDropdown then rightManager.RegisterDropdown(ddBarTexture) end
        UI.SetupMediaDropdown(ddBarTexture, "statusbar",
            function() return CDM:GetBarSettingForClass(classKey, barKey, "barTexture") end,
            function(name) CDM:SetBarSettingForClass(classKey, barKey, "barTexture", name); API:Refresh("RESOURCES") end,
            function(name) ddBarTexture:SetDefaultText(name) end, 5)
        yOff = yOff - 38

        local bgTextureLabel = rc:CreateFontString(nil, "ARTWORK", "CDM_Font14")
        bgTextureLabel:SetText(L["Background Texture:"])
        bgTextureLabel:SetPoint("TOPLEFT", 0, yOff)

        local ddBgTexture = UI.CreateDropdown(rc)
        UI.PositionDropdownRow(ddBgTexture, bgTextureLabel, rc, CONTROL_X, yOff, SLIDER_W)
        ddBgTexture:SetDefaultText(CDM:GetBarSettingForClass(classKey, barKey, "bgTexture") or "Solid")
        if rightManager and rightManager.RegisterDropdown then rightManager.RegisterDropdown(ddBgTexture) end
        UI.SetupMediaDropdown(ddBgTexture, "statusbar",
            function() return CDM:GetBarSettingForClass(classKey, barKey, "bgTexture") end,
            function(name) CDM:SetBarSettingForClass(classKey, barKey, "bgTexture", name); API:Refresh("RESOURCES") end,
            function(name) ddBgTexture:SetDefaultText(name) end, 5)
        yOff = yOff - 42

        local SMOOTH_ELIGIBLE = {Mana=1,Rage=1,Energy=1,Focus=1,RunicPower=1,LunarPower=1,Maelstrom=1,Insanity=1,Fury=1}
        if SMOOTH_ELIGIBLE[barKey] then
            local smoothCB = UI.CreateBrightCheckbox(rc, L["Smooth Fill"],
                CDM:GetBarSettingForClass(classKey, barKey, "smoothBars") ~= false,
                function(checked)
                    CDM:SetBarSettingForClass(classKey, barKey, "smoothBars", checked)
                    API:Refresh("RESOURCES")
                end)
            smoothCB:SetPoint("TOPLEFT", 0, yOff)
            yOff = yOff - 35
        end

        if barKey == "IgnorePain" then
            local hideIconCB = UI.CreateBrightCheckbox(rc, L["Hide Icon"],
                CDM:GetBarSettingForClass(classKey, barKey, "hideIcon") == true,
                function(checked)
                    CDM:SetBarSettingForClass(classKey, barKey, "hideIcon", checked)
                    API:Refresh("RESOURCES", "LAYOUT")
                end)
            hideIconCB:SetPoint("TOPLEFT", 0, yOff)
            yOff = yOff - 35
        end

        local borderHeader = UI.CreateSectionDivider(rc, L["Border"])
        borderHeader:SetPoint("TOPLEFT", 0, yOff)
        yOff = yOff - 25

        local showBorderCB = UI.CreateBrightCheckbox(rc, L["Show Border"],
            CDM:GetBarSettingForClass(classKey, barKey, "hideBorder") ~= true,
            function(checked)
                CDM:SetBarSettingForClass(classKey, barKey, "hideBorder", not checked)
                API:Refresh("RESOURCES")
                ShowBarSettings(classKey, barKey)
            end)
        showBorderCB:SetPoint("TOPLEFT", 0, yOff)
        showBorderCB:SetWidth(240)
        if CDM:GetBarSettingForClass(classKey, barKey, "hideBorder") ~= true then
            local borderColorPicker = CreateBarColorPicker(rc, L["Border Color"], classKey, barKey, "borderColor", true)
            borderColorPicker:SetPoint("TOPLEFT", 280, yOff - 2)
            local thicknessSlider = UI.CreateInlineSlider(rc, L["Border Thickness"], 1, 10,
                CDM:GetBarSettingForClass(classKey, barKey, "borderThickness") or 1,
                function(v)
                    CDM:SetBarSettingForClass(classKey, barKey, "borderThickness", UI.RoundToInt(v))
                    API:Refresh("RESOURCES")
                end, SLIDER_LABEL_W, SLIDER_W)
            thicknessSlider:SetPoint("TOPLEFT", 0, yOff - 28)
            yOff = yOff - 42
        end
        yOff = yOff - 38

        if barKey == "HolyPower" then
            local paladinHeader = UI.CreateSectionDivider(rc, L["Holy Power Effects"])
            paladinHeader:SetPoint("TOPLEFT", 0, yOff)
            yOff = yOff - 25

            local divinePurposeColorCB = UI.CreateBrightCheckbox(rc, L["Change color on Divine Purpose"],
                CDM:GetBarSettingForClass(classKey, barKey, "divinePurposeColorEnabled") == true,
                function(checked)
                    CDM:SetBarSettingForClass(classKey, barKey, "divinePurposeColorEnabled", checked)
                    API:Refresh("RESOURCES")
                    ShowBarSettings(classKey, barKey)
                end)
            divinePurposeColorCB:SetPoint("TOPLEFT", 0, yOff)
            yOff = yOff - 35

            if CDM:GetBarSettingForClass(classKey, barKey, "divinePurposeColorEnabled") == true then
                local divinePurposeColorPicker = CreateBarColorPicker(rc, L["Divine Purpose Color"], classKey, barKey, "divinePurposeColor")
                divinePurposeColorPicker:SetPoint("TOPLEFT", 0, yOff)
                yOff = yOff - 28
            end
        end

        if barKey == "Essence" then
            local essenceHeader = UI.CreateSectionDivider(rc, L["Essence Effects"])
            essenceHeader:SetPoint("TOPLEFT", 0, yOff)
            yOff = yOff - 25

            local dynColorsCB = UI.CreateBrightCheckbox(rc, L["Capped / nearly capped colors"],
                CDM:GetBarSettingForClass(classKey, barKey, "dynamicColors") ~= false,
                function(checked)
                    CDM:SetBarSettingForClass(classKey, barKey, "dynamicColors", checked)
                    API:Refresh("RESOURCES")
                    ShowBarSettings(classKey, barKey)
                end)
            dynColorsCB:SetPoint("TOPLEFT", 0, yOff)
            yOff = yOff - 35

            if CDM:GetBarSettingForClass(classKey, barKey, "dynamicColors") ~= false then
                local near = CreateBarColorPicker(rc, L["Nearly Capped"], classKey, barKey, "nearlyCapColor")
                near:SetPoint("TOPLEFT", 0, yOff)
                local cap = CreateBarColorPicker(rc, L["Capped"], classKey, barKey, "capColor", true)
                cap:SetPoint("TOPLEFT", 280, yOff)
                yOff = yOff - 32
            end

            local burstGlowCB = UI.CreateBrightCheckbox(rc, L["Glow on Essence Burst"],
                CDM:GetBarSettingForClass(classKey, barKey, "essenceBurstGlow") ~= false,
                function(checked)
                    CDM:SetBarSettingForClass(classKey, barKey, "essenceBurstGlow", checked)
                    API:Refresh("RESOURCES")
                end)
            burstGlowCB:SetPoint("TOPLEFT", 0, yOff)
            yOff = yOff - 35

            local burstColorCB = UI.CreateBrightCheckbox(rc, L["Change color on Essence Burst"],
                CDM:GetBarSettingForClass(classKey, barKey, "essenceBurstColorEnabled") == true,
                function(checked)
                    CDM:SetBarSettingForClass(classKey, barKey, "essenceBurstColorEnabled", checked)
                    API:Refresh("RESOURCES")
                    ShowBarSettings(classKey, barKey)
                end)
            burstColorCB:SetPoint("TOPLEFT", 0, yOff)
            yOff = yOff - 35

            if CDM:GetBarSettingForClass(classKey, barKey, "essenceBurstColorEnabled") == true then
                local burstColorPicker = CreateBarColorPicker(rc, L["Essence Burst Color"], classKey, barKey, "essenceBurstColor")
                burstColorPicker:SetPoint("TOPLEFT", 0, yOff)
                yOff = yOff - 28
            end
        end

        if USES_RECHARGE_TEXT[barKey] then
            local chargeTickSlider = UI.CreateInlineSlider(rc, L["Tick Width"], 1, 10,
                CDM:GetBarSettingForClass(classKey, barKey, "chargeTickWidth") or 1,
                function(v)
                    CDM:SetBarSettingForClass(classKey, barKey, "chargeTickWidth", UI.RoundToInt(v))
                    API:Refresh("RESOURCES")
                end, SLIDER_LABEL_W, SLIDER_W)
            chargeTickSlider:SetPoint("TOPLEFT", 0, yOff)
            yOff = yOff - 42

        end

        yOff = BuildTicksSection(rc, classKey, barKey, yOff)

        rc:SetHeight(math.abs(yOff) + 20)
    end

    local function BuildLayout(rc, rightManager, classKey, barKey)
        local yOff = -6
        local sizeHeader = UI.CreateSectionDivider(rc, L["Size"])
        sizeHeader:SetPoint("TOPLEFT", 0, yOff)
        yOff = yOff - 40

        local heightSlider = UI.CreateInlineSlider(rc, L["Height"], 4, 40,
            CDM:GetBarSettingForClass(classKey, barKey, "height") or 16,
            function(v)
                CDM:SetBarSettingForClass(classKey, barKey, "height", UI.RoundToInt(v))
                API:Refresh("RESOURCES", "LAYOUT")
            end, SLIDER_LABEL_W, SLIDER_W)
        heightSlider:SetPoint("TOPLEFT", 0, yOff)
        yOff = yOff - 42

        local widthSlider = UI.CreateInlineSlider(rc, L["Width (0 = Auto)"], 0, 600,
            CDM:GetBarSettingForClass(classKey, barKey, "width") or 0,
            function(v)
                local value = UI.RoundToInt(v)
                if value > 0 and value < 60 then value = 60 end
                CDM:SetBarSettingForClass(classKey, barKey, "width", value)
                API:Refresh("RESOURCES")
            end, SLIDER_LABEL_W, SLIDER_W)
        widthSlider:SetPoint("TOPLEFT", 0, yOff)
        yOff = yOff - 42

        heightSlider:HookScript("OnShow", function(self)
            self:UpdateUIValue(CDM:GetBarSettingForClass(classKey, barKey, "height") or 16)
        end)
        widthSlider:HookScript("OnShow", function(self)
            self:UpdateUIValue(CDM:GetBarSettingForClass(classKey, barKey, "width") or 0)
        end)

        if barKey == "ArcaneCharges" or barKey == "Essence" or barKey == "FireBlast"
            or barKey == "Flurry" or barKey == "Prescience" then
            local spacingSlider = UI.CreateInlineSlider(rc, L["Spacing (-1 = No Spacing)"], -1, 40,
                CDM:GetBarSettingForClass(classKey, barKey, "pipSpacing") or -1,
                function(v)
                    CDM:SetBarSettingForClass(classKey, barKey, "pipSpacing", UI.RoundToInt(v))
                    API:Refresh("RESOURCES")
                end, SLIDER_LABEL_W, SLIDER_W)
            spacingSlider:SetPoint("TOPLEFT", 0, yOff)
            yOff = yOff - 42
        end

        local posHeader = UI.CreateSectionDivider(rc, L["Position"])
        posHeader:SetPoint("TOPLEFT", 0, yOff)
        yOff = yOff - 25

        local anchorToLabel = rc:CreateFontString(nil, "ARTWORK", "CDM_Font14")
        anchorToLabel:SetText(L["Anchor To:"])
        anchorToLabel:SetPoint("TOPLEFT", 0, yOff)

        local anchorToOptions = ns.GetResourceAnchorTargets(classKey, barKey)

        local currentAnchorTo = CDM:GetBarSettingForClass(classKey, barKey, "anchorTo") or "screen"

        local ddAnchorTo = UI.CreateDropdown(rc)
        UI.PositionDropdownRow(ddAnchorTo, anchorToLabel, rc, CONTROL_X, yOff, SLIDER_W)
        ddAnchorTo:SetDefaultText(UI.GetOptionLabel(anchorToOptions, currentAnchorTo, currentAnchorTo))
        if rightManager and rightManager.RegisterDropdown then rightManager.RegisterDropdown(ddAnchorTo) end
        UI.SetupValueDropdown(ddAnchorTo, anchorToOptions,
            function() return CDM:GetBarSettingForClass(classKey, barKey, "anchorTo") or "screen" end,
            function(value)
                CDM:SetBarSettingForClass(classKey, barKey, "anchorTo", value)
                API:Refresh("RESOURCES", "LAYOUT")
                ShowBarSettings(classKey, barKey)
            end)
        yOff = yOff - 42

        local isBarAnchor = currentAnchorTo ~= "screen" and currentAnchorTo ~= "playerFrame" and currentAnchorTo ~= "essential"

        if currentAnchorTo == "screen" then
            local offsetXSlider = UI.CreateInlineSlider(rc, L["X Offset"], -600, 600,
                CDM:GetBarSettingForClass(classKey, barKey, "offsetX") or 0,
                function(v)
                    CDM:SetBarSettingForClass(classKey, barKey, "offsetX", UI.RoundToInt(v))
                    API:Refresh("RESOURCES")
                end, SLIDER_LABEL_W, SLIDER_W)
            offsetXSlider:SetPoint("TOPLEFT", 0, yOff)
            yOff = yOff - 42

            local offsetYSlider = UI.CreateInlineSlider(rc, L["Y Offset"], -600, 600,
                CDM:GetBarSettingForClass(classKey, barKey, "offsetY") or -200,
                function(v)
                    CDM:SetBarSettingForClass(classKey, barKey, "offsetY", UI.RoundToInt(v))
                    API:Refresh("RESOURCES")
                end, SLIDER_LABEL_W, SLIDER_W)
            offsetYSlider:SetPoint("TOPLEFT", 0, yOff)
            yOff = yOff - 42

            if ns.RegisterAnchorPositionUpdater then
                ns.RegisterAnchorPositionUpdater("resource_" .. barKey, function(x, y)
                    if selectedClassKey ~= classKey or selectedBarKey ~= barKey or not page:IsShown() then return end
                    offsetXSlider:UpdateUIValue(x)
                    offsetYSlider:UpdateUIValue(y)
                end)
            end

        elseif isBarAnchor then
            local spacingSlider = UI.CreateInlineSlider(rc, L["Bar Spacing"], -50, 50,
                CDM:GetBarSettingForClass(classKey, barKey, "barSpacing") or 1,
                function(v)
                    CDM:SetBarSettingForClass(classKey, barKey, "barSpacing", UI.RoundToInt(v))
                    API:Refresh("RESOURCES")
                end, SLIDER_LABEL_W, SLIDER_W)
            spacingSlider:SetPoint("TOPLEFT", 0, yOff)
            yOff = yOff - 42

            local stackDirLabel = rc:CreateFontString(nil, "ARTWORK", "CDM_Font14")
            stackDirLabel:SetText(L["Stack Direction:"])
            stackDirLabel:SetPoint("TOPLEFT", 0, yOff)

            local stackOptions = {
                { value = "below", label = L["Below"] },
                { value = "above", label = L["Above"] },
                { value = "right", label = L["Right of"] },
                { value = "left", label = L["Left of"] },
            }
            local aP = CDM:GetBarSettingForClass(classKey, barKey, "anchorPoint") or "TOP"
            local tP = CDM:GetBarSettingForClass(classKey, barKey, "anchorTargetPoint") or "BOTTOM"
            local currentDir = "below"
            if aP == "BOTTOM" and tP == "TOP" then currentDir = "above"
            elseif aP == "LEFT" and tP == "RIGHT" then currentDir = "right"
            elseif aP == "RIGHT" and tP == "LEFT" then currentDir = "left"
            end

            local ddStackDir = UI.CreateDropdown(rc)
            UI.PositionDropdownRow(ddStackDir, stackDirLabel, rc, CONTROL_X, yOff, SLIDER_W)
            for _, opt in ipairs(stackOptions) do
                if opt.value == currentDir then ddStackDir:SetDefaultText(opt.label) break end
            end
            if rightManager and rightManager.RegisterDropdown then rightManager.RegisterDropdown(ddStackDir) end
            UI.SetupValueDropdown(ddStackDir, stackOptions,
                function() return currentDir end,
                function(value)
                    local newAP, newTP
                    if value == "below" then newAP, newTP = "TOP", "BOTTOM"
                    elseif value == "above" then newAP, newTP = "BOTTOM", "TOP"
                    elseif value == "right" then newAP, newTP = "LEFT", "RIGHT"
                    elseif value == "left" then newAP, newTP = "RIGHT", "LEFT"
                    end
                    CDM:SetBarSettingForClass(classKey, barKey, "anchorPoint", newAP)
                    CDM:SetBarSettingForClass(classKey, barKey, "anchorTargetPoint", newTP)
                    API:Refresh("RESOURCES")
                    ShowBarSettings(classKey, barKey)
                end)
            yOff = yOff - 42

        else
            local anchorPts = {
                { value = "TOPLEFT", label = "TOPLEFT" }, { value = "TOP", label = "TOP" },
                { value = "TOPRIGHT", label = "TOPRIGHT" }, { value = "LEFT", label = "LEFT" },
                { value = "CENTER", label = "CENTER" }, { value = "RIGHT", label = "RIGHT" },
                { value = "BOTTOMLEFT", label = "BOTTOMLEFT" }, { value = "BOTTOM", label = "BOTTOM" },
                { value = "BOTTOMRIGHT", label = "BOTTOMRIGHT" },
            }

            local apLabel = rc:CreateFontString(nil, "ARTWORK", "CDM_Font14")
            apLabel:SetText(L["Bar Anchor Point:"])
            apLabel:SetPoint("TOPLEFT", 0, yOff)

            local ddAP = UI.CreateDropdown(rc)
            UI.PositionDropdownRow(ddAP, apLabel, rc, CONTROL_X, yOff, SLIDER_W)
            ddAP:SetDefaultText(CDM:GetBarSettingForClass(classKey, barKey, "anchorPoint") or "BOTTOM")
            if rightManager and rightManager.RegisterDropdown then rightManager.RegisterDropdown(ddAP) end
            UI.SetupValueDropdown(ddAP, anchorPts,
                function() return CDM:GetBarSettingForClass(classKey, barKey, "anchorPoint") or "BOTTOM" end,
                function(value)
                    CDM:SetBarSettingForClass(classKey, barKey, "anchorPoint", value)
                    ddAP:SetDefaultText(value)
                    API:Refresh("RESOURCES")
                end)
            yOff = yOff - 42

            local rpLabel = rc:CreateFontString(nil, "ARTWORK", "CDM_Font14")
            rpLabel:SetText(L["Target Point:"])
            rpLabel:SetPoint("TOPLEFT", 0, yOff)

            local ddTP = UI.CreateDropdown(rc)
            UI.PositionDropdownRow(ddTP, rpLabel, rc, CONTROL_X, yOff, SLIDER_W)
            ddTP:SetDefaultText(CDM:GetBarSettingForClass(classKey, barKey, "anchorTargetPoint") or "TOP")
            if rightManager and rightManager.RegisterDropdown then rightManager.RegisterDropdown(ddTP) end
            UI.SetupValueDropdown(ddTP, anchorPts,
                function() return CDM:GetBarSettingForClass(classKey, barKey, "anchorTargetPoint") or "TOP" end,
                function(value)
                    CDM:SetBarSettingForClass(classKey, barKey, "anchorTargetPoint", value)
                    ddTP:SetDefaultText(value)
                    API:Refresh("RESOURCES")
                end)
            yOff = yOff - 42

            local offsetXSlider = UI.CreateInlineSlider(rc, L["X Offset"], -600, 600,
                CDM:GetBarSettingForClass(classKey, barKey, "offsetX") or 0,
                function(v)
                    CDM:SetBarSettingForClass(classKey, barKey, "offsetX", UI.RoundToInt(v))
                    API:Refresh("RESOURCES")
                end, SLIDER_LABEL_W, SLIDER_W)
            offsetXSlider:SetPoint("TOPLEFT", 0, yOff)
            yOff = yOff - 42

            local offsetYSlider = UI.CreateInlineSlider(rc, L["Y Offset"], -600, 600,
                CDM:GetBarSettingForClass(classKey, barKey, "offsetY") or 0,
                function(v)
                    CDM:SetBarSettingForClass(classKey, barKey, "offsetY", UI.RoundToInt(v))
                    API:Refresh("RESOURCES")
                end, SLIDER_LABEL_W, SLIDER_W)
            offsetYSlider:SetPoint("TOPLEFT", 0, yOff)
            yOff = yOff - 42

            if ns.RegisterAnchorPositionUpdater then
                ns.RegisterAnchorPositionUpdater("resource_" .. barKey, function(x, y)
                    if selectedClassKey ~= classKey or selectedBarKey ~= barKey or not page:IsShown() then return end
                    offsetXSlider:UpdateUIValue(x)
                    offsetYSlider:UpdateUIValue(y)
                end)
            end
        end

        if barKey ~= "Mana" then
            yOff = ns.ResourceLoadUI.BuildVisibility(rc, rightManager, classKey, barKey, yOff, ShowBarSettings)
        end
        rc:SetHeight(math.abs(yOff) + 20)
    end

    local function BuildText(rc, rightManager, classKey, barKey)
        local yOff = -6
        -- Charge bars draw a recharge countdown on the recharging pip instead of
        -- a value tag, so they get their own text settings block.
        if USES_RECHARGE_TEXT[barKey] then
            local rechargeHeader = UI.CreateSectionDivider(rc, L["Cooldown Text"])
            rechargeHeader:SetPoint("TOPLEFT", 0, yOff)
            yOff = yOff - 30

            local rechargeCB = UI.CreateBrightCheckbox(rc, L["Enable Cooldown Text"],
                CDM:GetBarSettingForClass(classKey, barKey, "rechargeTextEnabled") ~= false,
                function(checked)
                    CDM:SetBarSettingForClass(classKey, barKey, "rechargeTextEnabled", checked)
                    API:Refresh("RESOURCES")
                    ShowBarSettings(classKey, barKey)
                end)
            rechargeCB:SetPoint("TOPLEFT", 0, yOff)
            yOff = yOff - 35

            if CDM:GetBarSettingForClass(classKey, barKey, "rechargeTextEnabled") == false then
                rc:SetHeight(math.abs(yOff) + 20)
                return
            end

            local rechargeFontSlider = UI.CreateInlineSlider(rc, L["Font Size"], 6, 32,
                CDM:GetBarSettingForClass(classKey, barKey, "rechargeTextFontSize") or 10,
                function(v)
                    CDM:SetBarSettingForClass(classKey, barKey, "rechargeTextFontSize", UI.RoundToInt(v))
                    API:Refresh("RESOURCES")
                end, SLIDER_LABEL_W, SLIDER_W)
            rechargeFontSlider:SetPoint("TOPLEFT", 0, yOff)
            yOff = yOff - 42

            local rechargeColorPicker = CreateBarColorPicker(rc, L["Text Color"], classKey, barKey, "rechargeTextColor")
            rechargeColorPicker:SetPoint("TOPLEFT", 0, yOff)
            yOff = yOff - 38

            rc:SetHeight(math.abs(yOff) + 20)
            return
        end

        local tagHeader = UI.CreateSectionDivider(rc, L["Tag (Value Text)"])
        tagHeader:SetPoint("TOPLEFT", 0, yOff)
        yOff = yOff - 30

        local tagEnabledCB = UI.CreateBrightCheckbox(rc, L["Enable Tag"],
            CDM:GetBarSettingForClass(classKey, barKey, "tagEnabled") ~= false,
            function(checked)
                CDM:SetBarSettingForClass(classKey, barKey, "tagEnabled", checked)
                API:Refresh("RESOURCES")
                ShowBarSettings(classKey, barKey)
            end)
        tagEnabledCB:SetPoint("TOPLEFT", 0, yOff)

        if CDM:GetBarSettingForClass(classKey, barKey, "tagEnabled") == false then
            rc:SetHeight(math.abs(yOff) + 55)
            return
        end

        if barKey == "TipOfTheSpear" then
            local tosTimeCB = UI.CreateBrightCheckbox(rc, L["Show aura time"],
                CDM:GetBarSettingForClass(classKey, barKey, "tagShowAuraTime") == true,
                function(checked)
                    CDM:SetBarSettingForClass(classKey, barKey, "tagShowAuraTime", checked)
                    API:Refresh("RESOURCES")
                end)
            tosTimeCB:SetPoint("LEFT", tagEnabledCB, "LEFT", 150, 0)
        end

        yOff = yOff - 35

        local tagFontSlider = UI.CreateInlineSlider(rc, L["Font Size"], 8, 32,
            CDM:GetBarSettingForClass(classKey, barKey, "tagFontSize") or 15,
            function(v)
                CDM:SetBarSettingForClass(classKey, barKey, "tagFontSize", UI.RoundToInt(v))
                API:Refresh("RESOURCES")
            end, SLIDER_LABEL_W, SLIDER_W)
        tagFontSlider:SetPoint("TOPLEFT", 0, yOff)
        yOff = yOff - 42

        local tagAnchorOptions = {
            { value = "LEFT", label = L["Left"] },
            { value = "CENTER", label = L["Center"] },
            { value = "RIGHT", label = L["Right"] },
        }
        local tagAnchorLabel = rc:CreateFontString(nil, "ARTWORK", "CDM_Font14")
        tagAnchorLabel:SetText(L["Tag Anchor:"])
        tagAnchorLabel:SetPoint("TOPLEFT", 0, yOff)

        local ddTagAnchor = UI.CreateDropdown(rc)
        UI.PositionDropdownRow(ddTagAnchor, tagAnchorLabel, rc, CONTROL_X, yOff, SLIDER_W)
        ddTagAnchor:SetDefaultText(CDM:GetBarSettingForClass(classKey, barKey, "tagAnchor") or "CENTER")
        if rightManager and rightManager.RegisterDropdown then rightManager.RegisterDropdown(ddTagAnchor) end
        UI.SetupValueDropdown(ddTagAnchor, tagAnchorOptions,
            function() return CDM:GetBarSettingForClass(classKey, barKey, "tagAnchor") end,
            function(value)
                CDM:SetBarSettingForClass(classKey, barKey, "tagAnchor", value)
                ddTagAnchor:SetDefaultText(value)
                API:Refresh("RESOURCES")
            end)
        yOff = yOff - 42

        local tagColorPicker = CreateBarColorPicker(rc, L["Tag Color"], classKey, barKey, "tagColor")
        tagColorPicker:SetPoint("TOPLEFT", 0, yOff)
        yOff = yOff - 28

        local tagXSlider = UI.CreateInlineSlider(rc, L["Tag X Offset"], -200, 200,
            CDM:GetBarSettingForClass(classKey, barKey, "tagOffsetX") or 0,
            function(v)
                CDM:SetBarSettingForClass(classKey, barKey, "tagOffsetX", UI.RoundToInt(v))
                API:Refresh("RESOURCES")
            end, SLIDER_LABEL_W, SLIDER_W)
        tagXSlider:SetPoint("TOPLEFT", 0, yOff)
        yOff = yOff - 42

        local tagYSlider = UI.CreateInlineSlider(rc, L["Tag Y Offset"], -50, 50,
            CDM:GetBarSettingForClass(classKey, barKey, "tagOffsetY") or 0,
            function(v)
                CDM:SetBarSettingForClass(classKey, barKey, "tagOffsetY", UI.RoundToInt(v))
                API:Refresh("RESOURCES")
            end, SLIDER_LABEL_W, SLIDER_W)
        tagYSlider:SetPoint("TOPLEFT", 0, yOff)
        yOff = yOff - 40

        if barKey == "Mana" then
            local pctCB = UI.CreateBrightCheckbox(rc, L["Display as %"],
                CDM:GetBarSettingForClass(classKey, barKey, "displayAsPercent") == true,
                function(checked)
                    CDM:SetBarSettingForClass(classKey, barKey, "displayAsPercent", checked)
                    API:Refresh("RESOURCES")
                end)
            pctCB:SetPoint("TOPLEFT", 0, yOff)
            yOff = yOff - 35
        end

        rc:SetHeight(math.abs(yOff) + 20)
    end

    local function BuildManaLoad(rc, manager, classKey, barKey)
        local yOff = -6
        if ns.ResourceLoadUI.GetLoadMode(classKey, barKey) == "never" then
            local hint = rc:CreateFontString(nil, "ARTWORK", "CDM_Font14")
            hint:SetPoint("TOPLEFT", 0, -6)
            hint:SetText(L["Enable Mana above to configure its visibility."])
            UI.SetTextSubtle(hint)
            yOff = -36
        else
            yOff = ns.ResourceLoadUI.BuildVisibility(rc, manager, classKey, barKey, yOff, ShowBarSettings)
        end
        rc:SetHeight(math.abs(yOff) + 20)
    end

    local scrollFrames = {}
    ShowBarSettings = function(classKey, barKey, resetScroll)
        barEnabled:SetChecked(ns.ResourceLoadUI.GetLoadMode(classKey, barKey) ~= "never")
        resourceDropdown:OverrideText(BAR_DISPLAY_NAMES[barKey] or barKey)
        local builders = { appearance = BuildAppearance, layout = BuildLayout, text = BuildText }
        if barKey == "Mana" then builders.load = BuildManaLoad end
        for _, info in ipairs(tabInfo) do
            local build = builders[info.id]
            if build then
                local manager = managers[info.id]
                local previous = scrollFrames[info.id]
                local offset = not resetScroll and previous and previous:GetVerticalScroll()
                local sf, rc = manager.CreateScrollContent(400)
                scrollFrames[info.id] = sf
                build(rc, manager, classKey, barKey)
                UI.RestoreScrollOffset(sf, offset)
            end
        end
    end

    local function SelectBar(classKey, barKey)
        selectedClassKey = classKey
        selectedBarKey = barKey
        subTabs.tabButtons.load:SetShown(barKey == "Mana")
        if barKey ~= "Mana" and currentSubTab == "load" then
            subTabs.selectTab("appearance")
        end
        ShowBarSettings(classKey, barKey, true)
        local condUI = ns.ResourceConditionsUI
        if condUI and condUI.ShowBarConditions then
            condUI.ShowBarConditions(condPage, condManager, classKey, barKey)
        end
        local condBtn = subTabs.tabButtons and subTabs.tabButtons["conditions"]
        if condBtn then
            if barKey == "Stagger" or barKey == "Ironfur" or barKey == "IgnorePain"
                or USES_RECHARGE_TEXT[barKey] then
                condBtn:Hide()
                if currentSubTab == "conditions" then subTabs.selectTab("appearance") end
            else
                condBtn:Show()
            end
        end
        subTabs.layoutSegments()
    end

    local faint = UI.TextColors.faint
    local notLoadedColor = CreateColor(faint.r, faint.g, faint.b, 1)

    -- The runtime's active list covers spec, learned spells and load conditions.
    -- It is not cleared when resources are disabled, so check that first.
    local function IsBarLoaded(barKey)
        if CDM.db.resourcesEnabled == false then return false end
        for _, activeKey in ipairs(CDM.activeBarKeys or {}) do
            if activeKey == barKey then return true end
        end
        return false
    end

    resourceDropdown:SetupMenu(function(_, rootDescription)
        local classBars = CDM.CLASS_BARS
        if not classBars then return end
        for _, classKey in ipairs({ "General", playerClass }) do
            local bars = classBars[classKey]
            if bars and #bars > 0 then
                for _, barKey in ipairs(bars) do
                    local label = BAR_DISPLAY_NAMES[barKey] or barKey
                    if not IsBarLoaded(barKey) then
                        -- Inline color survives the menu skin's font and selection recolor.
                        label = notLoadedColor:WrapTextInColorCode(label .. " " .. L["(Not loaded)"])
                    end
                    rootDescription:CreateRadio(label,
                        function() return selectedClassKey == classKey and selectedBarKey == barKey end,
                        function()
                            -- Rebuilding panels closes menus; let the selection finish first.
                            C_Timer.After(0, function()
                                if not page:IsShown() then return end
                                SelectBar(classKey, barKey)
                            end)
                        end)
                end
            end
        end
    end)

    local bars = CDM.CLASS_BARS and CDM.CLASS_BARS[playerClass]
    local initialBar = bars and bars[1]
    if bars then
        for _, barKey in ipairs(bars) do
            if IsBarActiveForSpec(barKey, currentSpecID) then
                initialBar = barKey
                break
            end
        end
    end
    if initialBar then
        SelectBar(playerClass, initialBar)
    elseif CDM.CLASS_BARS and CDM.CLASS_BARS.General and CDM.CLASS_BARS.General[1] then
        SelectBar("General", CDM.CLASS_BARS.General[1])
    end

    ns.SelectResourceBar = SelectBar
    function page.OpenSearchSection(id, resource, header)
        if header == "Visibility" and selectedBarKey == "Mana" then id = "load" end
        if id == "conditions" and not subTabs.tabButtons[id]:IsShown()
            or header == "Tag (Value Text)" and not resource and USES_RECHARGE_TEXT[selectedBarKey]
            or header == "Ticks" and not CDM.CONST.BAR_KEYS_SUPPORTING_TICKS[selectedBarKey] then
            resource = "Mana"
        end
        if resource then
            for _, class in ipairs({ "General", playerClass }) do
                for _, key in ipairs(CDM.CLASS_BARS[class] or {}) do
                    if key == resource and key ~= selectedBarKey then SelectBar(class, key) end
                end
            end
        end
        if subTabs.tabButtons[id]:IsShown() then
            subTabs.selectTab(id)
            return subTabs.subPages[id]
        end
    end
end

API:RegisterConfigTab("resources", L["Resources"], CreateResourcesTab, 10)
