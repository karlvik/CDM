local Runtime = _G["CDM"]
if not Runtime then return end
local API = Runtime.API
local ns = Runtime._OptionsNS
local CDM = Runtime
local UI = ns.ConfigUI
local L = Runtime.L

local generalExpanded = { essential = true }

local function CreateLayoutTab(page, tabId)
    local tabBar = UI.CreateSubTabBar(page, {
        { id = "cooldowns", label = L["Cooldowns"] },
        { id = "general", label = L["General"] },
        { id = "text", label = L["Text"] },
    }, "cooldowns", 100, true)

    local subPages = tabBar.subPages
    ns.SelectLayoutSubTab = tabBar.selectTab

    if ns._CreateCooldownGroupsPanel then
        ns._CreateCooldownGroupsPanel(subPages.cooldowns, page)
    end

    ns._CreateCooldownTextPanel(subPages.text, page)

    local generalPage = subPages.general

    local content, scrollFrame = UI.CreateScrollableTab(generalPage, "CDM_LayoutGeneralScrollFrame", 520)
    local scrollChild = scrollFrame:GetScrollChild()

    local sections = {}
    local sectionKeys = {}
    local sectionUpdaters = {}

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
        arrow:SetTexture("Interface\\AddOns\\CDM\\Media\\Textures\\collapse")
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
            local expanded = generalExpanded[key] == true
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
        header:SetScript("OnClick", function()
            generalExpanded[key] = not generalExpanded[key]
            UI.CloseAllDropdownMenus()
            UpdateSection()
        end)
        sections[#sections + 1] = section
        sectionKeys[#sections] = key
        sectionUpdaters[key] = UpdateSection
        UpdateSection()
        return section, body
    end

    -- Uncollapsible top block; registered in `sections` so the next section anchors below it.
    local topBlock = CreateFrame("Frame", nil, content)
    topBlock:SetPoint("TOPLEFT")
    topBlock:SetSize(520, 40)
    sections[#sections + 1] = topBlock

    generalPage.controls.l1 = UI.CreateModernSlider(topBlock, L["Icon Spacing"], -1, 30, CDM.db.spacing, function(v) CDM.db.spacing = v; API:Refresh("LAYOUT") end)
    generalPage.controls.l1:SetPoint("TOPLEFT")

    local _, essential = CollapsibleSection("essential", L["Essential"], 240)

    local maxRowEssSlider = UI.CreateModernSlider(essential, L["Max Icons Per Row"], 1, 20, CDM.db.maxRowEss, function(v)
        CDM.db.maxRowEss = v; API:Refresh("LAYOUT")
    end)
    maxRowEssSlider:SetPoint("TOPLEFT")

    local row1Width = ns.CreateIconSizeSlider(essential, L["Row 1 Width"], "sizeEssRow1", "w")
    row1Width:SetPoint("TOPLEFT", maxRowEssSlider, "BOTTOMLEFT", 0, -10)
    local row1Height = ns.CreateIconSizeSlider(essential, L["Row 1 Height"], "sizeEssRow1", "h")
    row1Height:SetPoint("TOPLEFT", row1Width, "BOTTOMLEFT", 0, -10)
    local row2Width = ns.CreateIconSizeSlider(essential, L["Row 2 Width"], "sizeEssRow2", "w")
    row2Width:SetPoint("TOPLEFT", row1Height, "BOTTOMLEFT", 0, -10)
    local row2Height = ns.CreateIconSizeSlider(essential, L["Row 2 Height"], "sizeEssRow2", "h")
    row2Height:SetPoint("TOPLEFT", row2Width, "BOTTOMLEFT", 0, -10)

    local utilitySection, utility = CollapsibleSection("utility", L["Utility"], 135)

    local utilityWidth = ns.CreateIconSizeSlider(utility, L["Width"], "sizeUtility", "w")
    utilityWidth:SetPoint("TOPLEFT")
    local utilityHeight = ns.CreateIconSizeSlider(utility, L["Height"], "sizeUtility", "h")
    utilityHeight:SetPoint("TOPLEFT", utilityWidth, "BOTTOMLEFT", 0, -10)

    local wrapCheckbox, utilWrapSlider, unlockCheckbox, verticalCheckbox
    local anchorLabel

    local function UpdateUnlockControls()
        local wrapOn = CDM.db.utilityWrap == true
        local unlockOn = CDM.db.utilityUnlock == true
        utilWrapSlider:SetShown(wrapOn)
        unlockCheckbox:SetShown(wrapOn)
        verticalCheckbox:SetShown(wrapOn and unlockOn)
        anchorLabel:ClearAllPoints()
        local previous = wrapOn and (unlockOn and verticalCheckbox or unlockCheckbox) or wrapCheckbox
        anchorLabel:SetPoint("TOPLEFT", previous, "BOTTOMLEFT", 0, -15)
        utilitySection:SetContentHeight(wrapOn and (unlockOn and 462 or 426) or 340)
    end

    wrapCheckbox = UI.CreateModernCheckbox(
        utility,
        L["Wrap Utility Bar"],
        CDM.db.utilityWrap,
        function(checked)
            CDM.db.utilityWrap = checked
            UpdateUnlockControls()
            API:Refresh("LAYOUT")
        end
    )
    wrapCheckbox:SetPoint("TOPLEFT", utilityHeight, "BOTTOMLEFT", 0, -15)

    utilWrapSlider = UI.CreateModernSlider(utility, L["Utility Max Icons Per Row"], 1, 20, CDM.db.maxRowUtil, function(v)
        CDM.db.maxRowUtil = v; API:Refresh("LAYOUT")
    end)
    utilWrapSlider:SetPoint("TOPLEFT", wrapCheckbox, "BOTTOMLEFT", 0, -10)

    unlockCheckbox = UI.CreateModernCheckbox(
        utility,
        L["Unlock Utility Bar"],
        CDM.db.utilityUnlock,
        function(checked)
            CDM.db.utilityUnlock = checked
            UpdateUnlockControls()
            API:Refresh("LAYOUT")
        end
    )
    unlockCheckbox:SetPoint("TOPLEFT", utilWrapSlider, "BOTTOMLEFT", 0, -10)

    verticalCheckbox = UI.CreateModernCheckbox(
        utility,
        L["Display Vertical"],
        CDM.db.utilityVertical,
        function(checked)
            CDM.db.utilityVertical = checked
            UpdateUnlockControls()
            API:Refresh("LAYOUT")
        end
    )
    verticalCheckbox:SetPoint("TOPLEFT", unlockCheckbox, "BOTTOMLEFT", 0, -10)

    anchorLabel = UI.CreateHeader(utility, L["Anchor"])

    local anchorToLabel = utility:CreateFontString(nil, "ARTWORK", "CDM_Font14")
    anchorToLabel:SetText(L["Anchor To"])
    anchorToLabel:SetPoint("TOPLEFT", anchorLabel, "BOTTOMLEFT", 0, -14)

    local anchorOptions = {
        { value = "essential", label = L["Essential Viewer"] },
        { value = "screen", label = L["Screen"] },
    }
    local anchorDropdown = UI.CreateDropdown(utility)
    anchorDropdown:SetPoint("TOPLEFT", anchorToLabel, "BOTTOMLEFT", 0, -5)
    anchorDropdown:SetSize(200, 26)
    anchorDropdown:SetDefaultText(UI.GetOptionLabel(anchorOptions, CDM.db.utilityAnchor))
    UI.SetupValueDropdown(anchorDropdown, anchorOptions,
        function() return CDM.db.utilityAnchor end,
        function(value, label)
            CDM.db.utilityAnchor = value
            anchorDropdown:SetDefaultText(label)
            API:Refresh("LAYOUT")
        end)

    local xOffsetSlider = UI.CreateModernSlider(utility, L["Utility X Offset"], -600, 600, CDM.db.utilityXOffset, function(v)
        CDM.db.utilityXOffset = v; API:Refresh("LAYOUT")
    end)
    xOffsetSlider:SetPoint("TOPLEFT", anchorDropdown, "BOTTOMLEFT", 0, -15)

    local yOffsetSlider = UI.CreateModernSlider(utility, L["Y Offset"], -600, 600, CDM.db.utilityYOffset, function(v)
        CDM.db.utilityYOffset = v; API:Refresh("LAYOUT")
    end)
    yOffsetSlider:SetPoint("TOPLEFT", xOffsetSlider, "BOTTOMLEFT", 0, -10)

    local function UpdateAnchorOffsets(x, y)
        xOffsetSlider:UpdateUIValue(x)
        yOffsetSlider:UpdateUIValue(y)
    end
    if ns.RegisterAnchorPositionUpdater then
        ns.RegisterAnchorPositionUpdater("utility", UpdateAnchorOffsets)
    end
    utility:HookScript("OnShow", function()
        anchorDropdown:SetDefaultText(UI.GetOptionLabel(anchorOptions, CDM.db.utilityAnchor))
        UpdateAnchorOffsets(CDM.db.utilityXOffset, CDM.db.utilityYOffset)
    end)

    UpdateUnlockControls()
    generalPage:HookScript("OnShow", UpdateScrollHeight)

    function ns.ShowLayoutGeneralSection(key)
        local update = sectionUpdaters[key]
        if not update then return end
        tabBar.selectTab("general")
        generalExpanded[key] = true
        update()
        local offset = 0
        for i, section in ipairs(sections) do
            if sectionKeys[i] == key then break end
            offset = offset + section:GetHeight() + 14
        end
        -- The scroll range catches up with the new content height on the next frame.
        C_Timer.After(0, function()
            scrollFrame:SetVerticalScroll(math.min(offset, scrollFrame:GetVerticalScrollRange()))
        end)
    end
end

API:RegisterConfigTab("layout", L["Cooldowns"], CreateLayoutTab, 2)
