local Runtime = _G["CDM"]
if not Runtime then return end
local API = Runtime.API
local ns = Runtime._OptionsNS
local CDM = Runtime
local UI = ns.ConfigUI
local L = Runtime.L

local UTILITY_ANCHOR_OPTIONS = {
    { value = "essential", label = L["Essential Viewer"] },
    { value = "screen", label = L["Screen"] },
}

-- Renders the Essential or Utility viewer settings into the Cooldowns editor's
-- right panel. ctx: rc, view, registerDropdown, rerender (rebuilds the panel
-- in place when a checkbox changes which controls are shown), isActive.
function ns.RenderCooldownBarSettings(ctx)
    local Shared = ns.GroupEditorShared
    local isUtility = ctx.view == "utility"

    -- Reused panels only clear child frames, so every region lives on this body.
    local body = CreateFrame("Frame", nil, ctx.rc)
    body:SetPoint("TOPLEFT")
    body:SetPoint("TOPRIGHT")
    local b = Shared.CreatePanelBuilder(body, ctx.registerDropdown, ctx.rerender)

    b.Title(isUtility and L["Utility"] or L["Essential"])
    b.DBSlider(L["Spacing"], "spacing", -1, 30, "LAYOUT")

    if isUtility then
        b.SizeSlider(L["Icon Width"], "sizeUtility", "w")
        b.SizeSlider(L["Icon Height"], "sizeUtility", "h")
        b.Checkbox(L["Wrap Utility Bar"], "utilityWrap")
        if CDM.db.utilityWrap then
            b.DBSlider(L["Max Per Row"], "maxRowUtil", 1, 20, "LAYOUT")
            b.Checkbox(L["Unlock Utility Bar"], "utilityUnlock")
            if CDM.db.utilityUnlock then
                b.Checkbox(L["Display Vertical"], "utilityVertical")
            end
        end
    else
        b.DBSlider(L["Max Per Row"], "maxRowEss", 1, 20, "LAYOUT")
        b.SizeSlider(L["Row 1 Width"], "sizeEssRow1", "w")
        b.SizeSlider(L["Row 1 Height"], "sizeEssRow1", "h")
        b.SizeSlider(L["Row 2 Width"], "sizeEssRow2", "w")
        b.SizeSlider(L["Row 2 Height"], "sizeEssRow2", "h")
    end

    b.y = b.y - 10
    b.Title(L["Text"])
    b.Header(L["Cooldown"], true)
    -- The cooldown color is shared by both viewers.
    b.Swatch(L["Color"], "cooldownColor")
    if isUtility then
        b.DBSlider(L["Font Size"], "utilityCooldownFontSize", 8, 32, "STYLE")
    else
        b.DBSlider(L["Row 1 Font Size"], "cooldownFontSize", 8, 32, "STYLE")
        b.DBSlider(L["Row 2 Font Size"], "essRow2CooldownFontSize", 8, 32, "STYLE")
    end

    b.Header(L["Charges"], true, 6)
    if isUtility then
        b.Swatch(L["Color"], "utilityChargeColor")
        b.DBSlider(L["Font Size"], "utilityChargeFontSize", 8, 32, "STYLE")
        b.PositionDropdown(L["Position"], "utilityChargePosition")
        b.DBSlider(L["X Offset"], "utilityChargeOffsetX", -50, 50, "STYLE")
        b.DBSlider(L["Y Offset"], "utilityChargeOffsetY", -50, 50, "STYLE")
    else
        b.Swatch(L["Color"], "chargeColor")
        b.DBSlider(L["Row 1 Font Size"], "chargeFontSize", 8, 32, "STYLE")
        b.DBSlider(L["Row 2 Font Size"], "essRow2ChargeFontSize", 8, 32, "STYLE")
        b.PositionDropdown(L["Position"], "chargePosition")
        b.DBSlider(L["X Offset"], "chargeOffsetX", -50, 50, "STYLE")
        b.DBSlider(L["Y Offset"], "chargeOffsetY", -50, 50, "STYLE")
    end

    if isUtility then
        b.Header(L["Anchor"], false, 10)
        local anchorDropdown = b.Dropdown(L["Anchor To"])
        anchorDropdown:SetDefaultText(UI.GetOptionLabel(UTILITY_ANCHOR_OPTIONS, CDM.db.utilityAnchor))
        UI.SetupValueDropdown(anchorDropdown, UTILITY_ANCHOR_OPTIONS,
            function() return CDM.db.utilityAnchor end,
            function(value, label)
                CDM.db.utilityAnchor = value
                anchorDropdown:SetDefaultText(label)
                API:Refresh("LAYOUT")
            end)
        local xSlider = b.DBSlider(L["X Offset"], "utilityXOffset", -600, 600, "LAYOUT")
        local ySlider = b.DBSlider(L["Y Offset"], "utilityYOffset", -600, 600, "LAYOUT")
        if ns.RegisterAnchorPositionUpdater then
            ns.RegisterAnchorPositionUpdater("utility", function(x, y)
                if not ctx.isActive() then return end
                xSlider:UpdateUIValue(x)
                ySlider:UpdateUIValue(y)
            end)
        end
    end

    ctx.rc:SetHeight(b.Finish())
end

local function CreateLayoutTab(page)
    local Shared = ns.GroupEditorShared
    -- Both editors share a scroll child and settings panel. The visible strip
    -- and the owner of the selected group can differ.
    local editor = { buffs = false, buffPanel = false, targets = {} }
    local buttons = CreateFrame("Frame", nil, page)
    local stripBottom = -(16 + 40 + 2 * 6 + 6)
    buttons:SetPoint("TOPLEFT", Shared.LEFT_INSET, stripBottom)
    buttons:SetPoint("TOPRIGHT", -10, stripBottom)
    buttons:SetHeight(26)
    local actions = CreateFrame("Frame", nil, buttons)
    actions:SetPoint("LEFT")
    actions:SetSize(Shared.GROUP_ROW_W, 26)
    local function AddButton(label, point)
        local button = UI.CreateTextButton(actions)
        button:SetSize((Shared.GROUP_ROW_W - 4) / 2, 22)
        button:SetPoint(point)
        button:SetText(label)
        return button
    end
    editor.addGroup = AddButton(L["Add Group"], "LEFT")
    editor.addBuffGroup = AddButton(L["Add Buff Group"], "RIGHT")
    local columnX = (Shared.LEFT_INSET + Shared.GROUP_ROW_W + Shared.RIGHT_X) / 2
    UI.CreatePagePanels(page, buttons, 10, buttons:GetHeight() / 2 + 2, columnX)

    local scroll = CreateFrame("ScrollFrame", "CDM_CDGroups_LeftScroll", page, "ScrollFrameTemplate")
    UI.StyleScrollBar(scroll)
    scroll:SetPoint("TOPLEFT", buttons, "BOTTOMLEFT", -Shared.SCROLL_LEFT_PAD, -4)
    scroll:SetPoint("BOTTOMLEFT", page, "BOTTOMLEFT", Shared.LEFT_INSET - Shared.SCROLL_LEFT_PAD, 20)
    local width = Shared.LEFT_WIDTH + Shared.SCROLL_LEFT_PAD
    scroll:SetWidth(width)
    local list = CreateFrame("Frame", nil, scroll)
    list:SetSize(width, 1)
    scroll:SetScrollChild(list)
    local function Section()
        local section = CreateFrame("Frame", nil, list)
        section:SetSize(width, 1)
        return section
    end
    editor.groups = Section()
    editor.buffGroups = Section()
    editor.groups:SetPoint("TOPLEFT")
    editor.buffGroups:SetPoint("TOPLEFT", editor.groups, "BOTTOMLEFT")
    function editor.ResizeList()
        list:SetHeight(editor.groups:GetHeight() + editor.buffGroups:GetHeight() + 40)
    end

    local right = CreateFrame("Frame", nil, page)
    right:SetPoint("TOPLEFT", buttons, "BOTTOMLEFT", Shared.RIGHT_X - Shared.LEFT_INSET, -4)
    right:SetPoint("BOTTOMRIGHT", -10, 20)
    local placeholder = right:CreateFontString(nil, "OVERLAY", "CDM_Font14")
    editor.panel = Shared.CreateRightPanelManager(right, placeholder, Shared.DestroyFrame)
    function editor.Activate(buffPanel)
        if editor.buffPanel == buffPanel then return end
        editor.buffPanel = buffPanel
        if buffPanel then editor.ClearCooldownSelection() else editor.ClearBuffSelection() end
    end
    function editor.SetViewer(buffs)
        editor.buffs = buffs
        editor.buffStrip:SetShown(buffs)
        editor.cooldownStrip:SetShown(not buffs)
    end
    ns._CreateBuffGroupsPanel(page, editor)
    ns._CreateCooldownGroupsPanel(page, editor)
    editor.SetViewer(false)
end

API:RegisterConfigTab("layout", L["CDM"], CreateLayoutTab, 2)
