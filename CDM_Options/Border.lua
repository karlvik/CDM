local Runtime = _G["CDM"]
if not Runtime then return end
local API = Runtime.API
local ns = Runtime._OptionsNS
local CDM = Runtime
local UI = ns.ConfigUI
local L = Runtime.L

local OUTLINE_OPTIONS = {
    { value = "",             label = L["None"] },
    { value = "OUTLINE",      label = L["Outline"] },
    { value = "THICKOUTLINE", label = L["Thick Outline"] },
    { value = "SLUG",         label = L["Slug"] },
}

local function OutlineLabel(value)
    return UI.GetOptionLabel(OUTLINE_OPTIONS, value, L["Outline"])
end

local function FontDropdown(rc, yOff, page)
    local lbl = rc:CreateFontString(nil, "ARTWORK", "CDM_Font14")
    lbl:SetText(L["Font"])
    lbl:SetPoint("TOPLEFT", 0, yOff)

    local dd = UI.CreateDropdown(rc)
    dd:SetPoint("TOPLEFT", lbl, "BOTTOMLEFT", 0, -10)
    dd:SetWidth(220)
    dd:SetDefaultText(CDM.db.textFont or CDM.defaults.textFont or "Expressway")
    UI.SetupMediaDropdown(dd, "font",
        function() return CDM.db.textFont end,
        function(name) CDM.db.textFont = name; API:Refresh("STYLE") end,
        function(name) dd:SetDefaultText(name) end)
    page.fontDropdown = dd
end

local function OutlineDropdown(rc, yOff, page)
    local lbl = rc:CreateFontString(nil, "ARTWORK", "CDM_Font14")
    lbl:SetText(L["Font Outline"])
    lbl:SetPoint("TOPLEFT", 0, yOff)

    local dd = UI.CreateDropdown(rc)
    dd:SetPoint("TOPLEFT", lbl, "BOTTOMLEFT", 0, -10)
    dd:SetWidth(220)
    dd:SetDefaultText(OutlineLabel(CDM.db.textFontOutline))
    UI.SetupValueDropdown(dd, OUTLINE_OPTIONS,
        function() return CDM.db.textFontOutline end,
        function(value, label)
            CDM.db.textFontOutline = value
            dd:SetDefaultText(label)
            API:Refresh("STYLE")
        end)
    page.outlineDropdown = dd
end

local stylingExpanded = { font = true }

local function BuildBorders(subPage, page)
    local content, scrollFrame = UI.CreateScrollableTab(subPage, "CDM_StylingScrollFrame", 520)
    local scrollChild = scrollFrame:GetScrollChild()
    local sections = {}
    local expanders = {}
    function page.OpenSearchSection(_, _, header, restore)
        local expand = expanders[L[header]]
        if expand then return expand(restore) end
    end

    local function UpdateScrollHeight()
        local height = 40
        for i, section in ipairs(sections) do
            height = height + section:GetHeight()
            if i > 1 then height = height + 14 end
        end
        content:SetHeight(height - 20)
        scrollChild:SetHeight(height)
    end

    local function CollapsibleSection(key, label, contentHeight)
        local section = CreateFrame("Frame", nil, content)
        section:SetWidth(520)
        local previous = sections[#sections]
        if previous then
            section:SetPoint("TOPLEFT", previous, "BOTTOMLEFT", 0, -14)
        else
            section:SetPoint("TOPLEFT")
        end

        local header = CreateFrame("Button", nil, section)
        header:SetPoint("TOPLEFT")
        header:SetSize(520, 24)
        local arrow = header:CreateTexture(nil, "ARTWORK")
        arrow:SetTexture("Interface\\AddOns\\CDM\\Media\\Textures\\CollapseArrow")
        arrow:SetPoint("LEFT")
        arrow:SetSize(14, 14)
        arrow:SetVertexColor(1, 0.82, 0, 1)
        local title = UI.CreateHeader(header, label)
        title:ClearAllPoints()
        title:SetPoint("LEFT", arrow, "RIGHT", 8, 0)
        local highlight = header:CreateTexture(nil, "HIGHLIGHT")
        highlight:SetAllPoints()
        highlight:SetColorTexture(1, 0.82, 0, 0.08)

        local body = CreateFrame("Frame", nil, section)
        body:SetPoint("TOPLEFT", 0, -30)
        body:SetSize(520, contentHeight)
        local function UpdateSection()
            local expanded = stylingExpanded[key] == true
            body:SetShown(expanded)
            arrow:SetRotation(expanded and 0 or math.pi / 2)
            section:SetHeight(expanded and (30 + contentHeight) or 24)
            UpdateScrollHeight()
        end
        function section:SetContentHeight(height)
            contentHeight = height
            body:SetHeight(height)
            UpdateSection()
        end
        expanders[label] = function(restore)
            if stylingExpanded[key] then return section end
            if restore then
                restore[#restore + 1] = function()
                    stylingExpanded[key] = false
                    UpdateSection()
                end
            end
            stylingExpanded[key] = true
            UpdateSection()
            return section
        end
        header:SetScript("OnClick", function()
            stylingExpanded[key] = not stylingExpanded[key]
            UI.CloseAllDropdownMenus()
            UpdateSection()
        end)
        sections[#sections + 1] = section
        UpdateSection()
        return body, section
    end

    local font = CollapsibleSection("font", L["Global Font"], 120)
    FontDropdown(font, 0, page)
    OutlineDropdown(font, -55, page)

    -- Countdown formatting applies to every cooldown icon, including groups.
    local timer, timerSection = CollapsibleSection("cooldownTimer", L["Cooldown Timer"], 90)
    page.controls.cooldownDecimalThreshold = UI.CreateModernSliderPrecise(timer, L["Show decimals below"],
        0, 10, CDM.db.cooldownDecimalThreshold, 0.5, 1, function(v)
            CDM.db.cooldownDecimalThreshold = v
            API:Refresh("STYLE")
        end)
    page.controls.cooldownDecimalThreshold:SetPoint("TOPLEFT")

    local thresholdControls = CreateFrame("Frame", nil, timer)
    thresholdControls:SetPoint("TOPLEFT", 0, -96)
    thresholdControls:SetSize(520, 90)
    local function UpdateThresholdControls()
        local enabled = CDM.db.cooldownColorThresholdEnabled == true
        thresholdControls:SetShown(enabled)
        timerSection:SetContentHeight(enabled and 186 or 90)
    end
    page.controls.cooldownColorThresholdEnabled = UI.CreateModernCheckbox(timer, L["Color below threshold"],
        CDM.db.cooldownColorThresholdEnabled, function(checked)
            CDM.db.cooldownColorThresholdEnabled = checked
            UpdateThresholdControls()
            API:Refresh("STYLE")
        end)
    page.controls.cooldownColorThresholdEnabled:SetPoint("TOPLEFT", 0, -60)

    page.controls.cooldownColorThreshold = UI.CreateModernSliderPrecise(thresholdControls,
        L["Threshold (seconds)"], 1, 30, CDM.db.cooldownColorThreshold, 0.5, 1, function(v)
            CDM.db.cooldownColorThreshold = v
            API:Refresh("STYLE")
        end)
    page.controls.cooldownColorThreshold:SetPoint("TOPLEFT")
    local thresholdColor = UI.CreateColorSwatch(thresholdControls, L["Color"], "cooldownColorThresholdColor", "STYLE")
    thresholdColor:SetPoint("TOPLEFT", 0, -60)
    subPage:HookScript("OnShow", UpdateThresholdControls)
    UpdateThresholdControls()

    local rc = CollapsibleSection("border", L["Border Settings"], 290)
    local yOff = 0

    local lblDropdown = rc:CreateFontString(nil, "ARTWORK", "CDM_Font14")
    lblDropdown:SetText(L["Border Texture"])
    lblDropdown:SetPoint("TOPLEFT", 0, yOff); yOff = yOff - 25

    local ddBorder = UI.CreateDropdown(rc)
    ddBorder:SetPoint("TOPLEFT", 0, yOff); yOff = yOff - 40
    ddBorder:SetWidth(220)
    ddBorder:SetDefaultText(CDM.db.borderFile or L["Select Border..."])
    page.dropdown = ddBorder

    UI.SetupMediaDropdown(
        ddBorder,
        "border",
        function() return CDM.db.borderFile end,
        function(name)
            CDM.db.borderFile = name
            API:Refresh("STYLE")
        end,
        function(name)
            ddBorder:SetDefaultText(name)
        end
    )

    local colorPicker = UI.CreateColorSwatch(rc, L["Border Color"], "borderColor", "STYLE")
    colorPicker:SetPoint("TOPLEFT", 0, yOff); yOff = yOff - 45
    page.colorPicker = colorPicker

    page.controls.b0 = UI.CreateModernSlider(rc, L["Border Size"], 1, 50, CDM.db.borderSize, function(v) CDM.db.borderSize = v; API:Refresh("STYLE") end)
    page.controls.b0:SetPoint("TOPLEFT", 0, yOff); yOff = yOff - 60

    page.controls.b1 = UI.CreateModernSlider(rc, L["Border Offset X"], -50, 50, CDM.db.borderOffsetX, function(v) CDM.db.borderOffsetX = v; API:Refresh("STYLE") end)
    page.controls.b1:SetPoint("TOPLEFT", 0, yOff); yOff = yOff - 60

    page.controls.b2 = UI.CreateModernSlider(rc, L["Border Offset Y"], -50, 50, CDM.db.borderOffsetY, function(v) CDM.db.borderOffsetY = v; API:Refresh("STYLE") end)
    page.controls.b2:SetPoint("TOPLEFT", 0, yOff); yOff = yOff - 60

    local swipe = CollapsibleSection("swipe", L["Cooldown Swipe"], 108)

    page.hideGCDSwipeCheckbox = UI.CreateModernCheckbox(
        swipe,
        L["Hide GCD Swipe"],
        CDM.db.hideGCDSwipe,
        function(checked)
            CDM.db.hideGCDSwipe = checked
            API:Refresh("STYLE")
        end
    )
    page.hideGCDSwipeCheckbox:SetPoint("TOPLEFT")

    local swipeColorLabel = swipe:CreateFontString(nil, "OVERLAY", "CDM_Font14")
    swipeColorLabel:SetText(L["Swipe Color"])
    swipeColorLabel:SetPoint("TOPLEFT", page.hideGCDSwipeCheckbox, "BOTTOMLEFT", 0, -14)

    local swipeInit = CDM.db.swipeColor or { r = 0, g = 0, b = 0, a = 0.6 }
    local swipeColorPicker = UI.CreateSimpleColorPicker(swipe, swipeInit, function(r, g, b)
        CDM.db.swipeColor = { r = r, g = g, b = b, a = CDM.db.swipeColor and CDM.db.swipeColor.a or 0.6 }
        API:Refresh("STYLE")
    end)
    swipeColorPicker:SetPoint("LEFT", swipeColorLabel, "RIGHT", 6, 0)

    local swipeAlphaSlider = UI.CreateModernSlider(swipe, L["Swipe Opacity"], 0, 100,
        math.floor((swipeInit.a or 0.6) * 100),
        function(v)
            local sc = CDM.db.swipeColor or { r = 0, g = 0, b = 0, a = 0.6 }
            CDM.db.swipeColor = { r = sc.r, g = sc.g, b = sc.b, a = v / 100 }
            API:Refresh("STYLE")
        end)
    swipeAlphaSlider:SetPoint("TOPLEFT", swipeColorLabel, "BOTTOMLEFT", 0, -10)

    local pressOverlay = CollapsibleSection("pressOverlay", L["Press Overlay"], 110)
    local keybindings = CollapsibleSection("keybindings", L["Keybindings"], 350)
    ns._CreateAssistPanel(pressOverlay, keybindings, page)
    subPage:HookScript("OnShow", UpdateScrollHeight)
end

local function CreateBorderTab(page)
    BuildBorders(page, page)
end

API:RegisterConfigTab("border", L["Styling"], CreateBorderTab, 4)
