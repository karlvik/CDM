local Runtime = _G["CDM"]
if not Runtime then return end
local API = Runtime.API
local ns = Runtime._OptionsNS
local CDM = Runtime
local L = Runtime.L
local CDM_C = CDM and CDM.CONST or {}
local UI = ns.ConfigUI
local Shared = ns.GroupEditorShared or {}
local M = CDM.BUFFBAR
local GetSpellTexture = C_Spell.GetSpellTexture
local GetSpellName = C_Spell.GetSpellName

local DestroyFrame = Shared.DestroyFrame

local PAGE_INSET = 12
local TOOLBAR_TOP = -12
local ROW_H = 30

local LIST_W = 208
local CONTENT_X = LIST_W + 16
local SLIDER_LABEL_W = 150
local SLIDER_W = 224
local COL_W = SLIDER_LABEL_W + 4 + SLIDER_W

local function SaveAndRefresh()
    if CDM.InvalidateBuffBarEntries then CDM.InvalidateBuffBarEntries() end
    API:Refresh("BUFF_DATA", "STYLE", "LAYOUT")
end

local function CreateSlider(parent, label, minVal, maxVal, currentVal, onChange)
    return UI.CreateModernSlider(parent, label, minVal, maxVal, currentVal,
        onChange, SLIDER_LABEL_W, SLIDER_W)
end

StaticPopupDialogs["CDM_CONFIRM_DELETE_BARGROUP"] = {
    text = "",
    button1 = YES,
    button2 = NO,
    OnAccept = function()
        local fn = StaticPopupDialogs["CDM_CONFIRM_DELETE_BARGROUP"]._pendingDelete
        StaticPopupDialogs["CDM_CONFIRM_DELETE_BARGROUP"]._pendingDelete = nil
        if fn then fn() end
    end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

local BUFF_TYPE_OPTIONS = {
    { value = M.TYPE_TIMER, label = L["Timer Bar"] },
    { value = M.TYPE_STACK, label = L["Stack Bar"] },
}

local CHARGE_OPTION = { value = M.TYPE_CHARGE, label = L["Charge Bar"] }
local BAR_TYPE_OPTIONS = { BUFF_TYPE_OPTIONS[1], BUFF_TYPE_OPTIONS[2], CHARGE_OPTION }

local function ChargeEntry(id)
    local sid = CDM.ChargeBars.Resolve(id)
    if not sid then return end
    local name = GetSpellName(sid)
    if name then return { spellID = sid, name = name, icon = GetSpellTexture(sid) } end
end

local function ChargeSpells()
    local entries, seen = {}, {}
    local bank = Enum.SpellBookSpellBank.Player
    for line = 1, C_SpellBook.GetNumSpellBookSkillLines() do
        local skill = C_SpellBook.GetSpellBookSkillLineInfo(line)
        if skill and not skill.offSpecID then
            for i = 1, skill.numSpellBookItems do
                local item = C_SpellBook.GetSpellBookItemInfo(skill.itemIndexOffset + i, bank)
                if item and item.spellID and not item.isPassive and not item.isOffSpec then
                    local entry = ChargeEntry(item.spellID)
                    if entry and not seen[entry.spellID] then
                        seen[entry.spellID] = true
                        entries[#entries + 1] = entry
                    end
                end
            end
        end
    end
    table.sort(entries, function(a, b)
        if a.name == b.name then return a.spellID < b.spellID end
        return a.name < b.name
    end)
    return entries
end

local ICON_POS_OPTIONS = {
    { value = "LEFT", label = L["Left"] },
    { value = "RIGHT", label = L["Right"] },
    { value = "HIDDEN", label = L["Hidden"] },
}

local GROW_OPTIONS = {
    { value = "DOWN", label = L["Down"] },
    { value = "UP", label = L["Up"] },
}

local function Action(parent, text, width, onClick, primary)
    local button = UI.CreateTextButton(parent, primary and CDM_C.GOLD or nil)
    button:SetSize(width, 24)
    button:SetText(text)
    button:SetScript("OnClick", onClick)
    return button
end

local function Label(parent, text, font)
    local label = parent:CreateFontString(nil, "OVERLAY", font or "CDM_Font14")
    label:SetJustifyH("LEFT")
    label:SetWordWrap(false)
    label:SetText(text)
    return label
end

local function CreateBarsTab(page)
    local si = GetSpecialization()
    local currentSpecID = si and GetSpecializationInfo(si) or nil
    local currentDB = CDM.db

    -- Selection is either a group (by index) or a bar (by table identity --
    -- indices shift when bars move between groups).
    local selectedGroupIndex = nil
    local selectedBar = nil
    local selectedBarGroupIndex = nil
    local browserGroupIndex = nil
    -- Which sub-tab the bar settings panel is showing. Persisted across the
    -- rebuilds that a setting change triggers, so toggling a checkbox does not
    -- bounce the user back to the first tab.
    local barSettingsTab = "appearance"

    local RefreshAll
    local ShowBarSettings
    local ShowGroupSettings
    local ShowPicker
    local collapsed = setmetatable({}, { __mode = "k" })
    local copiedStyle
    local FinishNaming, picker, addBar
    local function ClosePicker()
        if not picker or not picker:IsShown() then return false end
        picker:Hide()
        return true
    end
    ns.CloseBuffBarPicker = ClosePicker

    local function BarName(bar)
        return bar.name or (bar.spellID and GetSpellName(bar.spellID)) or L["Unknown"]
    end

    local function EnsureGroups()
        local groups = M.EnsureGroups(currentSpecID)
        if groups and #groups == 0 then
            groups[1] = M.CreateGroup(groups, L["BAR1"])
            return groups, true
        end
        return groups
    end
    local function GetGroups() return M.GetGroups(currentSpecID) end

    local function SelectBar(bar, index)
        FinishNaming(false)
        ClosePicker()
        collapsed[GetGroups()[index]] = nil
        selectedBar, selectedBarGroupIndex = bar, index
        selectedGroupIndex, browserGroupIndex = nil, index
        RefreshAll()
        ShowBarSettings(bar, index)
    end

    local function MoveBar(bar, index, slot)
        local group = GetGroups()[index]
        if not group then return end
        if slot then
            local bars = group.bars
            local removed, source, old = M.RemoveBar(bar, currentSpecID)
            if not removed then return end
            -- Slot is measured before lifting the source row.
            if source == group and old < slot then slot = slot - 1 end
            table.insert(bars, slot, bar)
        elseif not M.MoveBar(bar, index, currentSpecID) then
            return
        end
        SaveAndRefresh()
        SelectBar(bar, index)
    end

    local StartDrag, EndDrag, CancelDrag
    local rows = {}
    local groupScroll
    do
        local dragged, dragFrameCache, marked

        local function MarkTarget()
            if marked then marked.line:Hide(); marked = nil end
            if not groupScroll:IsMouseOver() then return end
            for _, row in ipairs(rows) do
                if row:IsVisible() and row:IsMouseOver() then
                    marked = row
                    local above = row.slot and select(2, GetCursorPosition()) / row:GetEffectiveScale()
                        > select(2, row:GetCenter())
                    local edge = above and "TOP" or "BOTTOM"
                    row.line:ClearAllPoints()
                    row.line:SetPoint(edge .. "LEFT", 0, 0)
                    row.line:SetPoint(edge .. "RIGHT", 0, 0)
                    row.line:Show()
                    return row.index, row.slot and (above and row.slot or row.slot + 1)
                end
            end
        end

        local function GetOrCreateDragFrame(bar)
            if not dragFrameCache then
                dragFrameCache = CreateFrame("Frame", nil, UIParent)
                dragFrameCache:SetSize(28, 28)
                dragFrameCache:SetFrameStrata("TOOLTIP")
                local icon = dragFrameCache:CreateTexture(nil, "ARTWORK")
                icon:SetAllPoints()
                dragFrameCache.icon = icon
                dragFrameCache:SetAlpha(0.8)
            end
            local tex = bar.spellID and GetSpellTexture(bar.spellID)
            if tex then
                dragFrameCache.icon:SetTexture(tex)
            else
                dragFrameCache.icon:SetColorTexture(0.3, 0.3, 0.3)
            end
            CDM_C.ApplyIconTexCoord(dragFrameCache.icon, CDM_C.GetEffectiveZoomAmount())
            return dragFrameCache
        end

        StartDrag = function(bar)
            if dragged then return end
            dragged = bar
            local df = GetOrCreateDragFrame(bar)
            df:SetScript("OnUpdate", function(self, elapsed)
                local x, y = GetCursorPosition()
                local scale = UIParent:GetEffectiveScale()
                self:ClearAllPoints()
                self:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x / scale, y / scale)
                if groupScroll:IsMouseOver() then
                    local cursor = y / groupScroll:GetEffectiveScale()
                    local direction = cursor > groupScroll:GetTop() - 12 and -1
                        or cursor < groupScroll:GetBottom() + 12 and 1 or 0
                    if direction ~= 0 then
                        local offset = groupScroll:GetVerticalScroll() + direction * elapsed * 210
                        groupScroll:SetVerticalScroll(math.max(0, math.min(groupScroll:GetVerticalScrollRange(), offset)))
                    end
                end
                MarkTarget()
            end)
            df:Show()
        end

        CancelDrag = function()
            if not dragged then return end
            dragFrameCache:SetScript("OnUpdate", nil)
            dragFrameCache:Hide()
            if marked then marked.line:Hide(); marked = nil end
            dragged = nil
        end

        EndDrag = function()
            if not dragged then return end
            local index, slot = MarkTarget()
            local bar = dragged
            CancelDrag()
            if index then MoveBar(bar, index, slot) end
        end
    end

    -- Toolbar

    local buttonRow = CreateFrame("Frame", nil, page)
    buttonRow:SetPoint("TOPLEFT", 0, TOOLBAR_TOP)
    buttonRow:SetPoint("TOPRIGHT", page, "TOPRIGHT", -PAGE_INSET, TOOLBAR_TOP)
    buttonRow:SetHeight(24)
    UI.CreatePagePanels(page, buttonRow, PAGE_INSET, TOOLBAR_TOP, LIST_W)

    local editTools = CreateFrame("Frame", nil, buttonRow)
    editTools:SetAllPoints()
    local title = Label(editTools, "", "CDM_Font18")
    title:SetPoint("LEFT", CONTENT_X, 0)
    title:SetPoint("RIGHT")
    title:SetTextColor(CDM_C.GOLD.r, CDM_C.GOLD.g, CDM_C.GOLD.b)

    local browserFrame = CreateFrame("Frame", nil, page)
    browserFrame:SetPoint("TOPLEFT", page, "TOPLEFT", 0, -64)
    browserFrame:SetPoint("BOTTOMRIGHT", page, "BOTTOMLEFT", LIST_W - 6, 12)

    groupScroll = CreateFrame("ScrollFrame", nil, browserFrame, "ScrollFrameTemplate")
    UI.StyleScrollBar(groupScroll)
    UI.AttachCloseMenusOnScroll(groupScroll)
    groupScroll:SetPoint("TOPLEFT")
    groupScroll:SetPoint("BOTTOMRIGHT", -14, 0)
    local groupList = CreateFrame("Frame", nil, groupScroll)
    groupList:SetSize(LIST_W - 24, 1)
    groupScroll:SetScrollChild(groupList)

    local editingBar, editingScroll, pinnedTabs
    local editor = CreateFrame("Frame", nil, page)
    editor:SetPoint("TOPLEFT", page, "TOPLEFT", CONTENT_X, -58)
    editor:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -PAGE_INSET, 16)
    local settingsPanel = CreateFrame("Frame", nil, editor)
    settingsPanel:SetAllPoints()

    local settingsPlaceholder = settingsPanel:CreateFontString(nil, "OVERLAY", "CDM_Font14")
    settingsPlaceholder:SetPoint("TOP", 0, -30)
    settingsPlaceholder:SetText(L["Select a group to edit placement, or a bar to edit its appearance."])
    UI.SetTextMuted(settingsPlaceholder)

    local panelManager = Shared.CreateRightPanelManager(settingsPanel, settingsPlaceholder, DestroyFrame)
    local RegisterPanelDropdown = panelManager.RegisterDropdown
    local preview = ns.CreateBuffBarPreview(editor, true)
    preview:SetPoint("TOPLEFT", 0, 0)
    preview:SetPoint("TOPRIGHT", -18, 0)

    local function LayoutSettingsPanel()
        settingsPanel:ClearAllPoints()
        settingsPanel:SetPoint("TOPLEFT", 0, preview:IsShown() and -116 or -12)
        settingsPanel:SetPoint("BOTTOMRIGHT")
    end

    local function ResetPreview()
        DestroyFrame(pinnedTabs)
        pinnedTabs = nil
        editingBar, editingScroll = nil, nil
        preview:SetBar(nil)
        preview:Hide()
        LayoutSettingsPanel()
    end

    local function CreatePanelContent(height, reuseContent)
        if not reuseContent then ResetPreview() end
        return panelManager.CreateScrollContent(height, reuseContent)
    end

    local function ClearPanel()
        ResetPreview()
        panelManager.Clear()
    end

    local function MakeDropdown(parent)
        return RegisterPanelDropdown(
            UI.CreateDropdown(parent))
    end

    local function NewForm(rc)
        local cursor = { x = 0, y = 0 }
        local function DropdownRow(col, text)
            local label = Label(rc, text)
            label:SetPoint("TOPLEFT", col.x, col.y - 12)
            label:SetWidth(SLIDER_LABEL_W)
            local dd = MakeDropdown(rc)
            dd:SetSize(SLIDER_W, 28)
            dd:SetPoint("TOPLEFT", col.x + SLIDER_LABEL_W + 4, col.y - 6)
            col.y = col.y - 38
            return dd, label
        end

        return {
            cursor = cursor,
            Section = function(build)
                build(cursor)
                cursor.y = cursor.y - 12
            end,
            MaxDepth = function() return -cursor.y end,
            Header = function(col, text)
                if col.y < 0 then col.y = col.y - 8 end
                local h = rc:CreateFontString(nil, "ARTWORK", "CDM_Font14")
                h:SetPoint("TOPLEFT", col.x, col.y)
                h:SetWidth(COL_W)
                h:SetJustifyH("LEFT")
                h:SetWordWrap(false)
                h:SetText(text)
                h:SetTextColor(CDM_C.GOLD.r, CDM_C.GOLD.g, CDM_C.GOLD.b, 1)
                col.y = col.y - 24
            end,
            Label = function(col, text, muted, small)
                local fs = rc:CreateFontString(nil, "OVERLAY",
                    small and "CDM_Font12" or "CDM_Font14")
                fs:SetPoint("TOPLEFT", col.x, col.y)
                fs:SetWidth(COL_W)
                fs:SetJustifyH("LEFT")
                fs:SetText(text)
                if muted then UI.SetTextMuted(fs) end
                col.y = col.y - math.max(small and 20 or 22, math.ceil(fs:GetStringHeight()) + 6)
                return fs
            end,
            Slider = function(col, label, minV, maxV, cur, onChange)
                local s = CreateSlider(rc, label, minV, maxV, cur, onChange)
                s:SetPoint("TOPLEFT", col.x, col.y)
                col.y = col.y - 46
                return s
            end,
            Check = function(col, label, checked, onChange)
                local c = UI.CreateModernCheckbox(rc, label, checked, onChange)
                c:SetPoint("TOPLEFT", col.x, col.y)
                col.y = col.y - 32
                return c
            end,
            Dropdown = function(col, text, options, getV, setV, defaultText)
                local dd = DropdownRow(col, text)
                dd:SetDefaultText(defaultText)
                UI.SetupValueDropdown(dd, options, getV, function(val)
                    setV(val)
                    dd:SetDefaultText(UI.GetOptionLabel(options, val, val))
                end)
                return dd
            end,
            PositionDropdown = function(col, text, getV, setV, defaultText)
                local dd, label = DropdownRow(col, text)
                dd:SetDefaultText(defaultText)
                UI.SetupPositionDropdown(dd, getV, setV)
                return dd, label
            end,
            ColorRow = function(col, label, initial, onChange)
                local fs = rc:CreateFontString(nil, "OVERLAY", "CDM_Font14")
                fs:SetPoint("TOPLEFT", col.x, col.y)
                fs:SetWidth(170)
                fs:SetJustifyH("LEFT")
                fs:SetText(label)
                local picker = UI.CreateSimpleColorPicker(rc, initial, onChange, true)
                picker:SetPoint("TOPLEFT", col.x + COL_W - 20, col.y + 2)
                col.y = col.y - 28
                return picker
            end,
            Gap = function(col, amount)
                col.y = col.y - (amount or 10)
            end,
            DropdownRow = DropdownRow,
        }
    end

    -- Group settings: placement only. Bars carry their own visuals.
    ShowGroupSettings = function(groupIndex)
        local groups = GetGroups()
        local gd = groups and groups[groupIndex]
        if not gd then ClearPanel(); return end

        local _, rc = CreatePanelContent(400)
        local C = NewForm(rc)

        if #(gd.bars or {}) == 0 then
            local empty = Label(rc, L["No bars in this group yet."], "CDM_Font18")
            empty:SetPoint("TOPLEFT", 0, -6)
            local hint = Label(rc, L["Create a timer or stack bar from tracked buffs, or a charge bar from a learned spell."], "CDM_Font12")
            hint:SetPoint("TOPLEFT", 0, -32)
            UI.SetTextMuted(hint)
            local divider = rc:CreateTexture(nil, "ARTWORK")
            UI.StyleDivider(divider)
            divider:SetPoint("TOPLEFT", 0, -56)
            divider:SetPoint("TOPRIGHT", 0, -56)
            C.cursor.y = -62
        end
        local col = C.cursor
        C.Header(col, L["Placement"])

        C.Dropdown(col, L["Grow Direction"], GROW_OPTIONS,
            function() return gd.grow or "DOWN" end,
            function(val) gd.grow = val; SaveAndRefresh() end,
            UI.GetOptionLabel(GROW_OPTIONS, gd.grow or "DOWN", L["Down"]))

        C.Gap(col, 12)
        C.Slider(col, L["Spacing"], -1, 50, gd.spacing or 1, function(v)
            gd.spacing = UI.RoundToInt(v); SaveAndRefresh()
        end)

        C.Header(col, L["Anchor"])

        local anchorTargets = UI.AnchorTargets.buffBarGroup

        local anchorLabel, anchorDropdown, relLabel, relDropdown
        local xSlider, ySlider
        local UpdateAnchorVisibility

        C.Dropdown(col, L["Anchor To"], anchorTargets,
            function() return gd.anchorTarget or "screen" end,
            function(val)
                local prev = gd.anchorTarget or "screen"
                gd.anchorTarget = val
                gd.anchorPoint = gd.anchorPoint or "CENTER"
                gd.anchorRelativeTo = gd.anchorRelativeTo or "CENTER"
                if val ~= prev then
                    gd.offsetX, gd.offsetY = 0, 0
                    xSlider:UpdateUIValue(0)
                    ySlider:UpdateUIValue(0)
                end
                SaveAndRefresh()
                UpdateAnchorVisibility()
            end,
            UI.GetOptionLabel(anchorTargets, gd.anchorTarget or "screen", L["Screen"]))

        local yAfterTarget = col.y

        anchorDropdown, anchorLabel = C.PositionDropdown(col, L["Anchor Point"],
            function() return gd.anchorPoint or "CENTER" end,
            function(val) gd.anchorPoint = val; SaveAndRefresh() end,
            gd.anchorPoint or "CENTER")

        relDropdown, relLabel = C.PositionDropdown(col, L["Relative Point"],
            function() return gd.anchorRelativeTo or "CENTER" end,
            function(val) gd.anchorRelativeTo = val; SaveAndRefresh() end,
            gd.anchorRelativeTo or "CENTER")

        local yAfterConditional = col.y

        C.Gap(col, 12)
        xSlider = C.Slider(col, L["X Offset"], -840, 840, gd.offsetX or 0, function(v)
            gd.offsetX = UI.RoundToInt(v); SaveAndRefresh()
        end)
        ySlider = C.Slider(col, L["Y Offset"], -470, 470, gd.offsetY or 0, function(v)
            gd.offsetY = UI.RoundToInt(v); SaveAndRefresh()
        end)

        UpdateAnchorVisibility = function()
            local isScreen = (gd.anchorTarget or "screen") == "screen"
            anchorLabel:SetShown(not isScreen)
            anchorDropdown:SetShown(not isScreen)
            relLabel:SetShown(not isScreen)
            relDropdown:SetShown(not isScreen)
            if not isScreen then
                anchorDropdown:SetDefaultText(gd.anchorPoint or "CENTER")
                relDropdown:SetDefaultText(gd.anchorRelativeTo or "CENTER")
            end
            -- Collapse the gap the hidden dropdowns leave behind.
            local sliderY = (isScreen and yAfterTarget or yAfterConditional) - 12
            xSlider:ClearAllPoints()
            xSlider:SetPoint("TOPLEFT", col.x, sliderY)
            ySlider:ClearAllPoints()
            ySlider:SetPoint("TOPLEFT", col.x, sliderY - 46)
            rc:SetHeight(math.abs(sliderY - 92) + 24)
        end
        UpdateAnchorVisibility()
        if ns.RegisterAnchorPositionUpdater then
            ns.RegisterAnchorPositionUpdater("buff_bar_group_" .. groupIndex, function(x, y)
                if selectedGroupIndex ~= groupIndex or not page:IsShown() then return end
                xSlider:UpdateUIValue(x)
                ySlider:UpdateUIValue(y)
            end)
        end
    end

    local function PasteAppearance(bar)
        for _, field in ipairs(M.BAR_VISUAL_KEYS) do bar[field.key] = copiedStyle[field.key] end
        for _, field in ipairs(M.BAR_COLOR_KEYS) do bar[field.key] = M.CopyColor(copiedStyle[field.key]) end
        bar.hideBorder = copiedStyle.hideBorder
        bar.showSpark = copiedStyle.showSpark
        bar.timerDecimals = copiedStyle.timerDecimals
        if bar.barType == M.TYPE_CHARGE and copiedStyle.barType == M.TYPE_CHARGE then
            bar.chargeSpacing = copiedStyle.chargeSpacing
            bar.rechargingColor = M.CopyColor(copiedStyle.rechargingColor)
            bar.tickWidth = copiedStyle.tickWidth
            bar.tickColor = M.CopyColor(copiedStyle.tickColor)
        elseif bar.barType == M.TYPE_STACK and copiedStyle.barType == M.TYPE_STACK then
            bar.tickValues = copiedStyle.tickValues
            bar.tickWidth = copiedStyle.tickWidth
            bar.tickColor = M.CopyColor(copiedStyle.tickColor)
            bar.colorThresholds = CDM:DeepCopy(copiedStyle.colorThresholds)
        end
    end

    ShowBarSettings = function(bar, groupIndex, scrollOffset)
        if not bar then ClearPanel(); return end
        M.NormalizeBar(bar)

        local reuseContent = editingBar == bar
        if reuseContent and scrollOffset == nil then scrollOffset = editingScroll:GetVerticalScroll() end
        local scrollFrame, rc = CreatePanelContent(400, reuseContent)
        local contentHeightFloor = reuseContent and rc:GetHeight() or 0
        editingBar, editingScroll = bar, scrollFrame
        preview:SetBar(bar)
        preview:Show()
        if not reuseContent then LayoutSettingsPanel() end

        local function Save()
            SaveAndRefresh()
            preview:Refresh()
        end
        local function Write(key, value) bar[key] = value; Save() end
        local function WriteColor(key, r, g, b, a)
            bar[key] = { r = r, g = g, b = b, a = a or 1 }
            Save()
        end

        local isStack = bar.barType == M.TYPE_STACK
        local isCharge = bar.barType == M.TYPE_CHARGE

        local tabHost = CreateFrame("Frame", nil, rc)
        tabHost:SetPoint("TOPLEFT", 0, 0)
        tabHost:SetPoint("TOPRIGHT", rc, "TOPRIGHT", 0, 0)
        tabHost:SetHeight(240)

        local tabDefs = {
            { id = "appearance", label = L["Appearance"] },
            { id = "text", label = L["Text"] },
        }
        if isCharge then
            tabDefs[#tabDefs + 1] = { id = "custom", label = L["Charge Settings"] }
        elseif isStack then
            tabDefs[#tabDefs + 1] = { id = "custom", label = L["Stack Settings"] }
        elseif barSettingsTab == "custom" then
            barSettingsTab = "appearance"
            scrollOffset = 0
            contentHeightFloor = 0
        end
        local subTabs = UI.CreateSubTabBar(tabHost, tabDefs, barSettingsTab, nil, false, true)
        DestroyFrame(pinnedTabs)
        pinnedTabs = subTabs.barFrame
        pinnedTabs:SetParent(editor)
        pinnedTabs:ClearAllPoints()
        pinnedTabs:SetPoint("TOPLEFT", 0, -68)
        pinnedTabs:SetPoint("TOPRIGHT", -20, -68)

        local tabPages = subTabs.subPages
        for _, pg in pairs(tabPages) do
            pg:ClearAllPoints()
            pg:SetPoint("TOPLEFT", tabHost, "TOPLEFT", 0, 0)
            pg:SetPoint("TOPRIGHT", tabHost, "TOPRIGHT", 0, 0)
            pg:SetHeight(1)
        end

        local pageHeights = {}
        local ResizeToTab

        -- Close menus before their anchor disappears and resize the scroll child.
        local function SelectTab(id)
            if id == barSettingsTab then return end
            panelManager.CloseDropdownMenus()
            subTabs.selectTab(id)
            barSettingsTab = id
            contentHeightFloor = 0
            scrollFrame:SetVerticalScroll(0)
            if ResizeToTab then ResizeToTab(id) end
        end

        for _, def in ipairs({ "appearance", "text", "custom" }) do
            local btn = subTabs.tabButtons[def]
            if btn then
                btn:SetScript("OnClick", function() SelectTab(def) end)
            end
        end

        local function BuildPage(id, build)
            local pg = tabPages[id]
            if not pg then return end
            local C = NewForm(pg)
            build(C)
            local h = C.MaxDepth() + 16
            pg:SetHeight(h)
            pageHeights[id] = h
        end

        BuildPage("appearance", function(C)
            local col = C.cursor
            C.Header(col, L["Size & Icon"])
            C.Slider(col, L["Bar Width"], 0, 600, bar.width or 0, function(v)
                local value = UI.RoundToInt(v)
                if value > 0 and value < 60 then value = 60 end
                Write("width", value)
            end)
            C.Label(col, L["0 = automatic width"], true, true)
            C.Slider(col, L["Bar Height"], 4, 40, bar.height or 20, function(v)
                Write("height", UI.RoundToInt(v))
            end)
            local iconPosition = C.DropdownRow(col, L["Icon Position"])
            iconPosition:SetDefaultText(UI.GetOptionLabel(ICON_POS_OPTIONS, bar.iconPosition or "LEFT", L["Left"]))
            UI.SetupValueDropdown(iconPosition, ICON_POS_OPTIONS,
                function() return bar.iconPosition or "LEFT" end,
                function(val)
                    bar.iconPosition = val
                    Save()
                    ShowBarSettings(bar, groupIndex, scrollFrame:GetVerticalScroll())
                end)
            if bar.iconPosition ~= "HIDDEN" then
                C.Slider(col, L["Icon-Bar Gap"], -1, 20, bar.iconGap or 1, function(v)
                    Write("iconGap", UI.RoundToInt(v))
                end)
            end

            C.Header(col, L["Style"])
            local paste = Action(tabPages.appearance, L["Paste"], 66, function()
                if not copiedStyle then return end
                PasteAppearance(bar)
                Save()
                ShowBarSettings(bar, groupIndex)
            end)
            paste:SetPoint("TOPLEFT", COL_W - 66, col.y + 28)
            paste:SetEnabled(copiedStyle ~= nil)
            local copy = Action(tabPages.appearance, L["Copy"], 66, function()
                copiedStyle = CDM:DeepCopy(bar)
                paste:Enable()
            end)
            copy:SetPoint("RIGHT", paste, "LEFT", -6, 0)
            C.Gap(col, 6)
            if isCharge then
                C.Label(col, L["Charge Bar"], true)
            else
                local barType = C.DropdownRow(col, L["Bar Type"])
                barType:SetDefaultText(UI.GetOptionLabel(BUFF_TYPE_OPTIONS, bar.barType, L["Timer Bar"]))
                UI.SetupValueDropdown(barType, BUFF_TYPE_OPTIONS,
                    function() return bar.barType end,
                    function(value)
                        if value == bar.barType then return end
                        bar.barType = value
                        M.NormalizeBar(bar)
                        Save()
                        RefreshAll()
                        ShowBarSettings(bar, groupIndex)
                    end)
            end
            local dd = C.DropdownRow(col, L["Bar Texture"])
            dd:SetDefaultText(bar.texture or "Solid")
            UI.SetupMediaDropdown(dd, "statusbar",
                function() return bar.texture or "Solid" end,
                function(name) bar.texture = name; Save() end,
                function(name) dd:SetDefaultText(name or "Solid") end)
            C.Gap(col, 8)
            C.ColorRow(col, isCharge and L["Ready Color"] or L["Bar Color"], bar.barColor,
                function(r, g, b, a) WriteColor("barColor", r, g, b, a) end)
            if isCharge then
                C.ColorRow(col, L["Recharging Color"], bar.rechargingColor,
                    function(r, g, b, a) WriteColor("rechargingColor", r, g, b, a) end)
            end
            C.ColorRow(col, L["Background Color"], bar.bgColor,
                function(r, g, b, a) WriteColor("bgColor", r, g, b, a) end)
            C.Gap(col, 6)
            local border = C.Check(col, L["Hide Border"], bar.hideBorder == true,
                function(checked) Write("hideBorder", checked) end)
            border:SetWidth(184)
            if isCharge then return end
            local spark = UI.CreateModernCheckbox(tabPages.appearance, L["Show Spark"], bar.showSpark == true,
                function(checked) Write("showSpark", checked) end)
            spark:SetWidth(184)
            spark:SetPoint("LEFT", border, "RIGHT", 10, 0)
        end)

        BuildPage("text", function(C)
            local col = C.cursor
            C.Header(col, isCharge and L["Charge Count"] or L["Stack Count"])
            local shownStack = bar.showApplications ~= false
            C.Check(col, isCharge and L["Show Charge Count"] or L["Show Stack Count"], shownStack, function(checked)
                bar.showApplications = checked
                Save()
                ShowBarSettings(bar, groupIndex, scrollFrame:GetVerticalScroll())
            end)
            if shownStack then
                C.Slider(col, L["Font Size"], 6, 32, bar.applicationsFontSize or 15,
                    function(v) Write("applicationsFontSize", UI.RoundToInt(v)) end)
                C.ColorRow(col, L["Color"], bar.applicationsColor,
                    function(r, g, b, a) WriteColor("applicationsColor", r, g, b, a) end)
                C.PositionDropdown(col, L["Position"],
                    function() return bar.applicationsPosition or "CENTER" end,
                    function(val) bar.applicationsPosition = val; Save() end,
                    bar.applicationsPosition or "CENTER")
                C.Gap(col, 12)
                C.Slider(col, L["X Offset"], -50, 50, bar.applicationsOffsetX or 0,
                    function(v) Write("applicationsOffsetX", UI.RoundToInt(v)) end)
                C.Slider(col, L["Y Offset"], -20, 20, bar.applicationsOffsetY or 0,
                    function(v) Write("applicationsOffsetY", UI.RoundToInt(v)) end)
            end

            if not isStack then
                C.Header(col, isCharge and L["Recharge Timer"] or L["Duration"])
                C.Check(col, isCharge and L["Show Recharge Timer"] or L["Show Duration Text"], bar.showDuration ~= false, function(checked)
                    bar.showDuration = checked
                    Save()
                    ShowBarSettings(bar, groupIndex, scrollFrame:GetVerticalScroll())
                end)
                if bar.showDuration ~= false then
                    C.Slider(col, L["Font Size"], 6, 32, bar.durationFontSize or 15,
                        function(v) Write("durationFontSize", UI.RoundToInt(v)) end)
                    C.ColorRow(col, L["Color"], bar.durationColor,
                        function(r, g, b, a) WriteColor("durationColor", r, g, b, a) end)
                    if not isCharge then
                        C.PositionDropdown(col, L["Position"],
                            function() return bar.durationPosition or "RIGHT" end,
                            function(val) bar.durationPosition = val; Save() end,
                            bar.durationPosition or "RIGHT")
                        C.Gap(col, 12)
                        C.Slider(col, L["X Offset"], -50, 50, bar.durationOffsetX or -2,
                            function(v) Write("durationOffsetX", UI.RoundToInt(v)) end)
                    end
                    C.Slider(col, L["Y Offset"], -20, 20, bar.durationOffsetY or 0,
                        function(v) Write("durationOffsetY", UI.RoundToInt(v)) end)
                    C.Gap(col, 8)
                    local decimals = bar.timerDecimals ~= false
                    C.Check(col, L["Show Decimals"], decimals, function(checked)
                        bar.timerDecimals = checked
                        Save()
                        ShowBarSettings(bar, groupIndex, scrollFrame:GetVerticalScroll())
                    end)
                    if decimals then
                        C.Slider(col, L["Decimal Threshold"], 3, 120, bar.decimalThreshold or 5,
                            function(v) Write("decimalThreshold", UI.RoundToInt(v)) end)
                    end
                end
            end
        end)

        -- ---- Custom: behaviour unique to this bar type ----
        BuildPage("custom", function(C)
            if isCharge then
                local col = C.cursor
                C.Header(col, L["Charges"])
                local thickness
                local function UpdateDividerState()
                    local enabled = bar.chargeSpacing == 0
                    thickness:SetAlpha(enabled and 1 or 0.45)
                    thickness.Slider:SetEnabled(enabled)
                    if not enabled then thickness.Input:ClearFocus() end
                    thickness.Input:SetEnabled(enabled)
                end
                C.Slider(col, L["Segment Spacing"], 0, 20, bar.chargeSpacing, function(v)
                    Write("chargeSpacing", UI.RoundToInt(v))
                    UpdateDividerState()
                end)
                C.Label(col, L["Dividers are shown when segment spacing is zero."], true, true)
                C.Gap(col, 14)
                thickness = C.Slider(col, L["Divider Thickness"], 0, 6, bar.tickWidth,
                    function(v) Write("tickWidth", UI.RoundToInt(v)) end)
                UpdateDividerState()
                C.ColorRow(col, L["Divider Color"], bar.tickColor,
                    function(r, g, b, a) WriteColor("tickColor", r, g, b, a) end)
            elseif isStack then
                C.Section(function(col)
                    C.Header(col, L["Stack Fill"])
                    C.Slider(col, L["Max Stacks"], 1, 100, bar.maxStacks or 1,
                        function(v) Write("maxStacks", UI.RoundToInt(v)) end)
                    C.Check(col, L["Always Show Bar"], bar.alwaysShow ~= false,
                        function(checked) Write("alwaysShow", checked) end)
                    C.Label(col, L["Keep an empty bar visible when the buff is not active."], true, true)
                end)

                bar.colorThresholds = bar.colorThresholds or {}
                local thresholds = bar.colorThresholds

                C.Section(function(col)
                    C.Header(col, L["Threshold Colors"])
                    C.Label(col, L["The bar recolors once it reaches this many stacks."], true, true)

                    local pg = tabPages.custom
                    for ti = 1, #thresholds do
                        local t = thresholds[ti]
                        if type(t) == "table" then
                            local atLabel = pg:CreateFontString(nil, "OVERLAY", "CDM_Font14")
                            atLabel:SetText(L["At"])
                            atLabel:SetPoint("TOPLEFT", col.x, col.y - 4)

                            local stacksInput = UI.CreateEditBox(pg)
                            stacksInput:SetSize(44, 22)
                            stacksInput:SetPoint("LEFT", atLabel, "RIGHT", 8, 0)
                            stacksInput:SetAutoFocus(false)
                            stacksInput:SetNumeric(true)
                            stacksInput:SetMaxLetters(3)
                            stacksInput:SetText(tostring(t.stacks or 1))
                            stacksInput:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
                            stacksInput:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
                            stacksInput:SetScript("OnEditFocusLost", function(self)
                                local n = tonumber(self:GetText())
                                if n and n > 0 then
                                    t.stacks = math.floor(n)
                                else
                                    self:SetText(tostring(t.stacks or 1))
                                end
                                Save()
                            end)

                            local suffix = pg:CreateFontString(nil, "OVERLAY", "CDM_Font14")
                            suffix:SetText(L["stacks"])
                            suffix:SetPoint("LEFT", stacksInput, "RIGHT", 6, 0)

                            if type(t.color) ~= "table" then
                                t.color = { r = 1, g = 0.6, b = 0, a = 1 }
                            end
                            local picker = UI.CreateSimpleColorPicker(pg, t.color, function(r, g, b, a)
                                t.color = { r = r, g = g, b = b, a = a or 1 }
                                Save()
                            end, true)
                            picker:SetPoint("LEFT", suffix, "RIGHT", 10, 0)

                            local delBtn = UI.CreateTextButton(pg)
                            delBtn:SetSize(22, 20)
                            delBtn:SetPoint("LEFT", picker, "RIGHT", 10, 0)
                            delBtn:SetText("X")
                            local capturedIndex = ti
                            delBtn:SetScript("OnClick", function()
                                table.remove(thresholds, capturedIndex)
                                Save()
                                ShowBarSettings(bar, groupIndex, scrollFrame:GetVerticalScroll())
                            end)

                            col.y = col.y - 28
                        end
                    end

                    local addBtn = UI.CreateTextButton(pg)
                    addBtn:SetSize(120, 22)
                    addBtn:SetPoint("TOPLEFT", col.x, col.y)
                    addBtn:SetText(L["Add Threshold"])
                    addBtn:SetScript("OnClick", function()
                        local maxStacks = bar.maxStacks or 1
                        local suggested = #thresholds == 0
                            and math.max(1, math.floor(maxStacks / 2))
                            or math.min(maxStacks, (thresholds[#thresholds].stacks or 1) + 1)
                        thresholds[#thresholds + 1] = {
                            stacks = suggested,
                            color = { r = 1, g = 0.6, b = 0, a = 1 },
                        }
                        Save()
                        ShowBarSettings(bar, groupIndex, scrollFrame:GetVerticalScroll())
                    end)
                    col.y = col.y - 32
                end)

                C.Section(function(col)
                    local pg = tabPages.custom
                    C.Header(col, L["Tick Marks"])
                    local tickLabel = pg:CreateFontString(nil, "OVERLAY", "CDM_Font14")
                    tickLabel:SetText(L["At stacks:"])
                    tickLabel:SetPoint("TOPLEFT", col.x, col.y - 4)

                    local tickInput = UI.CreateEditBox(pg)
                    tickInput:SetSize(110, 22)
                    tickInput:SetPoint("LEFT", tickLabel, "RIGHT", 8, 0)
                    tickInput:SetAutoFocus(false)
                    tickInput:SetMaxLetters(60)
                    tickInput:SetText(bar.tickValues or "")
                    tickInput:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
                    tickInput:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
                    tickInput:SetScript("OnEditFocusLost", function(self)
                        bar.tickValues = self:GetText()
                        Save()
                    end)
                    col.y = col.y - 26

                    C.Label(col, L["comma separated, e.g. 5,10,15"], true, true)
                    C.Slider(col, L["Tick Width"], 0, 6, bar.tickWidth or 1,
                        function(v) Write("tickWidth", UI.RoundToInt(v)) end)
                    C.ColorRow(col, L["Tick Color"], bar.tickColor,
                        function(r, g, b, a) WriteColor("tickColor", r, g, b, a) end)
                end)
            end
        end)

        ResizeToTab = function(id)
            local h = (pageHeights[id] or 0)
            tabHost:SetHeight(math.max(1, h))
            -- Keep enough canvas below the current viewport when controls collapse.
            rc:SetHeight(math.max(contentHeightFloor, h + 16))
        end

        -- The helper already selected `barSettingsTab` at construction and its
        -- own SelectTab early-returns on an unchanged id, so calling the
        -- wrapper here would no-op and never size the scroll child. Size it
        -- directly instead; the wrapper only matters for later tab clicks.
        local wanted = barSettingsTab
        if not tabPages[wanted] then
            wanted = "appearance"
            SelectTab(wanted)
        else
            ResizeToTab(wanted)
        end
        if scrollOffset then
            scrollFrame:SetVerticalScroll(math.min(scrollOffset, math.max(0, rc:GetHeight() - scrollFrame:GetHeight())))
        end
    end

    local function CreatePicker()
        local window = CreateFrame("Frame", nil, page)
        window:SetAllPoints(editor)
        window:Hide()
        local pickerTitle = Label(window, L["Create Bar"], "CDM_Font18")
        pickerTitle:SetPoint("LEFT", buttonRow, "LEFT", CONTENT_X, 0)
        pickerTitle:SetTextColor(CDM_C.GOLD.r, CDM_C.GOLD.g, CDM_C.GOLD.b)

        local target, sourceDB, spec, barType
        local tracked, chosen, buttons = {}, {}, {}
        local destination = UI.CreateDropdown(window)
        destination:SetPoint("TOPLEFT", 0, -38)
        destination:SetPoint("TOPRIGHT", -188, -38)
        Label(window, L["Group"]):SetPoint("TOPLEFT", 0, -14)

        local function SetGroup(index)
            target = GetGroups()[index]
            destination:OverrideText(target.name or L["Group"])
        end

        local rule = window:CreateTexture(nil, "ARTWORK")
        UI.StyleDivider(rule)
        rule:SetPoint("TOPLEFT", 0, -84)
        rule:SetPoint("TOPRIGHT", 0, -84)
        local heading = Label(window, L["Tracked Buffs"])
        heading:SetPoint("TOPLEFT", 0, -100)
        local notice = Label(window, "", "CDM_Font12")
        notice:SetPoint("TOPRIGHT", 0, -101)
        UI.SetTextMuted(notice)

        local scroll = CreateFrame("ScrollFrame", nil, window, "ScrollFrameTemplate")
        UI.StyleScrollBar(scroll)
        scroll:SetPoint("TOPLEFT", 0, -126)
        scroll:SetPoint("BOTTOMRIGHT", -18, 0)
        local list = CreateFrame("Frame", nil, scroll)
        list:SetSize(math.max(1, scroll:GetWidth()), 1)
        scroll:SetScrollChild(list)
        scroll:HookScript("OnSizeChanged", function(_, width) list:SetWidth(math.max(1, width)) end)
        local message = Label(scroll, "")
        message:SetPoint("CENTER")
        message:SetWidth(360)
        message:SetWordWrap(true)
        message:SetJustifyH("CENTER")
        UI.SetTextMuted(message)

        local cancel = Action(window, L["Cancel"], 80, ClosePicker)
        cancel:SetPoint("RIGHT", buttonRow, "RIGHT")
        pickerTitle:SetPoint("RIGHT", cancel, "LEFT", -12, 0)

        local CreateBars, PopulateList
        local manual = CreateFrame("Frame", nil, window)
        manual:SetPoint("TOPLEFT", 0, -122)
        manual:SetPoint("TOPRIGHT", 0, -122)
        manual:SetHeight(26)
        local idLabel = Label(manual, L["Spell ID"])
        idLabel:SetPoint("LEFT")
        local input = UI.CreateEditBox(manual)
        input:SetSize(112, 24)
        input:SetPoint("LEFT", idLabel, "RIGHT", 12, 0)
        input:SetAutoFocus(false)
        input:SetNumeric(true)
        input:SetMaxLetters(9)
        local function AddByID()
            local entry = ChargeEntry(tonumber(input:GetText()))
            if not entry then
                notice:SetText(L["Enter a learned spell with charges."])
                return
            end
            CreateBars({ [entry.spellID] = true }, entry)
        end
        input:SetScript("OnEnterPressed", AddByID)
        input:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
        Action(manual, L["Add"], 76, AddByID):SetPoint("LEFT", input, "RIGHT", 8, 0)

        local function Candidates()
            if barType == M.TYPE_CHARGE then return ChargeSpells() end
            return CDM.GetBuffBarTrackedSpells()
        end

        local total = 0
        local function UpdateSelection()
            total = 0
            for i, entry in ipairs(tracked) do
                local active = chosen[entry.spellID] == true
                if active then total = total + 1 end
                buttons[i].selection:SetShown(active)
            end
            notice:SetText("")
        end

        local types = UI.CreateDropdown(window)
        types:SetPoint("TOPRIGHT", 0, -38)
        types:SetWidth(172)
        Label(window, L["Bar Type"]):SetPoint("TOPLEFT", window, "TOPRIGHT", -172, -14)
        UI.SetupValueDropdown(types, BAR_TYPE_OPTIONS, function() return barType end, function(value, label)
            local changedSource = (barType == M.TYPE_CHARGE) ~= (value == M.TYPE_CHARGE)
            barType = value
            types:OverrideText(label)
            if changedSource then
                tracked = Candidates()
                wipe(chosen)
                PopulateList()
            end
        end)

        local function AcquireButton(i)
            if buttons[i] then return buttons[i] end
            local button = CreateFrame("Button", nil, list)
            buttons[i] = button
            button:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_H)
            button:SetPoint("TOPRIGHT", 0, -(i - 1) * ROW_H)
            button:SetHeight(ROW_H)
            button.selection = Shared.CreateSelectionBackground(button)
            button:SetHighlightTexture("Interface\\Buttons\\WHITE8X8")
            button:GetHighlightTexture():SetVertexColor(1, 1, 1, 0.08)
            button.icon = button:CreateTexture(nil, "ARTWORK")
            button.icon:SetSize(22, 22)
            button.icon:SetPoint("LEFT", 6, 0)
            button.name = Label(button, "")
            button.name:SetPoint("LEFT", 36, 0)
            button.added = Label(button, L["Already added"], "CDM_Font12")
            button.added:SetPoint("RIGHT", -34, 0)
            UI.SetTextMuted(button.added)
            local add = UI.CreateViewerAddButton(button, true)
            add:SetSize(28, 28)
            add:SetPoint("RIGHT")
            add:HookScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                if chosen[button.entry.spellID] and total > 1 then
                    GameTooltip:SetText(string.format(L["Create %d selected bars"], total))
                else
                    GameTooltip:SetText(string.format(L["Create bar for %s"], button.entry.name))
                end
                GameTooltip:Show()
            end)
            add:HookScript("OnLeave", function() GameTooltip:Hide() end)
            add:SetScript("OnClick", function()
                GameTooltip:Hide()
                local id = button.entry.spellID
                CreateBars(chosen[id] and chosen or { [id] = true })
            end)
            button:SetScript("OnClick", function(self)
                local id = self.entry.spellID
                chosen[id] = not chosen[id]
                UpdateSelection()
            end)
            return button
        end

        PopulateList = function()
            local charge = barType == M.TYPE_CHARGE
            heading:SetText(charge and L["Charge Spells"] or L["Tracked Buffs"])
            manual:SetShown(charge)
            input:SetText("")
            scroll:SetPoint("TOPLEFT", 0, charge and -158 or -126)
            for i, entry in ipairs(tracked) do
                local button = AcquireButton(i)
                button.entry = entry
                button.name:SetText(entry.name)
                button.icon:SetTexture(entry.icon or 134400)
                CDM_C.ApplyIconTexCoord(button.icon, CDM_C.GetEffectiveZoomAmount())
                local added = M.IsSpellConfigured(entry.spellID, spec, barType)
                button.added:SetShown(added)
                button.name:SetPoint("RIGHT", added and -132 or -34, 0)
                button:Show()
            end
            for i = #tracked + 1, #buttons do buttons[i]:Hide() end
            list:SetHeight(math.max(1, #tracked * ROW_H))
            scroll:SetVerticalScroll(0)
            message:SetShown(#tracked == 0)
            message:SetText(charge and L["No learned charge spells found."] or L["Enable buffs in the Bars section of Blizzard's Cooldown Manager to see them here."])
            UpdateSelection()
        end

        window:HookScript("OnHide", function()
            editor:Show()
            title:Show()
            addBar:Enable()
            UI.CloseAllDropdownMenus()
            target, sourceDB = nil, nil
        end)

        CreateBars = function(selection, manualEntry)
            local index
            for i, group in ipairs(GetGroups()) do
                if group == target then index = i; break end
            end
            if not index or not page:IsShown() or CDM.db ~= sourceDB or currentSpecID ~= spec
                or M.GetSpecID() ~= spec then window:Hide(); return end

            local current = manualEntry and { manualEntry } or Candidates()
            local pending, available = {}, {}
            for _, entry in ipairs(current) do
                available[entry.spellID] = true
                if selection[entry.spellID] then
                    pending[#pending + 1] = M.CreateBar(entry.spellID, entry.name, barType)
                end
            end
            for id, selected in pairs(selection) do
                if selected and not available[id] then
                    tracked = current
                    wipe(chosen)
                    PopulateList()
                    notice:SetText(barType == M.TYPE_CHARGE and L["Select charge spells again."] or L["Tracked buffs changed. Select buffs again."])
                    return
                end
            end
            if not pending[1] then return end
            target.bars = target.bars or {}
            for _, bar in ipairs(pending) do target.bars[#target.bars + 1] = bar end
            window:Hide()
            SaveAndRefresh()
            SelectBar(pending[1], index)
        end

        function window:Open(index)
            sourceDB, spec, barType = CDM.db, currentSpecID, M.TYPE_TIMER
            local options = {}
            for i, group in ipairs(GetGroups()) do
                options[i] = { value = i, label = group.name or L["Group"] }
            end
            local selected = index
            SetGroup(index)
            UI.SetupValueDropdown(destination, options, function() return selected end, function(i)
                selected = i
                SetGroup(i)
            end)
            tracked = CDM.GetBuffBarTrackedSpells()
            wipe(chosen)
            types:OverrideText(L["Timer Bar"])
            PopulateList()
            editor:Hide()
            title:Hide()
            addBar:Disable()
            self:Show()
        end
        return window
    end

    ShowPicker = function(index)
        FinishNaming(false)
        panelManager.CloseDropdownMenus()
        if not GetGroups()[index] then return end
        if picker and picker:IsShown() then ClosePicker() end
        picker = picker or CreatePicker()
        picker:Open(index)
    end

    local function RefreshSelection()
        if selectedBar then
            ShowBarSettings(selectedBar, selectedBarGroupIndex)
        elseif selectedGroupIndex then
            ShowGroupSettings(selectedGroupIndex)
        else
            ClearPanel()
        end
    end

    local function SelectGroup(index)
        FinishNaming(false)
        ClosePicker()
        browserGroupIndex = index
        selectedGroupIndex = index
        selectedBar, selectedBarGroupIndex = nil, nil
        RefreshAll()
        RefreshSelection()
    end

    function page.OpenSearchSection(id, kind)
        ClosePicker()
        local groups = GetGroups()
        if not groups or not groups[1] then return end
        if id == "group" then
            SelectGroup(selectedGroupIndex or selectedBarGroupIndex or 1)
            return
        end
        local function Matches(bar)
            return bar and (not kind or bar.barType == kind)
        end
        if not Matches(selectedBar) then
            for index, group in ipairs(groups) do
                for _, bar in ipairs(group.bars or {}) do
                    if Matches(bar) then
                        selectedBar, selectedBarGroupIndex = bar, index
                        selectedGroupIndex, browserGroupIndex = nil, index
                        break
                    end
                end
                if Matches(selectedBar) then break end
            end
        end
        if not Matches(selectedBar) then return end
        barSettingsTab = id
        collapsed[groups[selectedBarGroupIndex]] = nil
        RefreshAll()
        RefreshSelection()
    end

    local naming = CreateFrame("Frame", nil, buttonRow)
    naming:SetAllPoints()
    naming:Hide()
    local nameBox = UI.CreateEditBox(naming)
    nameBox:SetSize(300, 24)
    nameBox:SetPoint("LEFT")
    nameBox:SetMaxLetters(40)
    local confirm = Action(naming, L["Create"], 100, function() FinishNaming(true) end, true)
    confirm:SetPoint("LEFT", nameBox, "RIGHT", 8, 0)
    local cancel = Action(naming, L["Cancel"], 88, function() FinishNaming(false) end)
    cancel:SetPoint("LEFT", confirm, "RIGHT", 6, 0)

    FinishNaming = function(apply)
        if not naming:IsShown() then return end
        local name = nameBox:GetText():match("^%s*(.-)%s*$")
        if apply and name == "" then nameBox:SetFocus(); return end
        nameBox:ClearFocus()
        naming:Hide()
        editTools:Show()
        if not apply or currentDB ~= CDM.db or currentSpecID ~= M.GetSpecID() then return end
        local groups = GetGroups()
        local index = #groups + 1
        groups[index] = M.CreateGroup(groups, name)
        SaveAndRefresh()
        SelectGroup(index)
    end
    nameBox:SetScript("OnEnterPressed", function() FinishNaming(true) end)
    nameBox:SetScript("OnEscapePressed", function() FinishNaming(false) end)

    local function BeginNaming()
        local groups = GetGroups()
        ClosePicker()
        editTools:Hide()
        naming:Show()
        local number = #groups + 1
        local names = {}
        for _, group in ipairs(groups) do names[group.name or ""] = true end
        while names[L["BAR"] .. number] do number = number + 1 end
        nameBox:SetText(L["BAR"] .. number)
        nameBox:SetFocus()
        nameBox:HighlightText()
    end

    local addGroup = Action(editTools, L["+ Group"], 88, BeginNaming)
    addGroup:SetPoint("LEFT")
    addBar = Action(editTools, L["+ New Bar"], 88, function()
        ShowPicker(browserGroupIndex)
    end, true)
    addBar:SetPoint("LEFT", addGroup, "RIGHT", 8, 0)
    local bolt = editTools:CreateTexture(nil, "ARTWORK")
    bolt:SetTexture("Interface\\AddOns\\CDM\\Media\\Textures\\HeaderBolt.png")
    bolt:SetSize(24, 24)
    bolt:SetVertexColor(0.5, 0.5, 0.5, 1)
    bolt:SetPoint("CENTER", editTools, "LEFT", LIST_W, 0)

    local function DeleteGroup(index)
        local groups = GetGroups()
        local gd = groups and groups[index]
        if not gd then return end
        local sourceDB, sourceSpec = CDM.db, currentSpecID
        local function Delete()
            if not page:IsShown() or CDM.db ~= sourceDB or currentSpecID ~= sourceSpec
                or GetGroups()[index] ~= gd then return end
            FinishNaming(false)
            table.remove(groups, index)
            local destination = EnsureGroups()[1]
            destination.bars = destination.bars or {}
            for _, bar in ipairs(gd.bars or {}) do destination.bars[#destination.bars + 1] = bar end
            if selectedGroupIndex == index then
                selectedGroupIndex = 1
            elseif selectedGroupIndex and selectedGroupIndex > index then
                selectedGroupIndex = selectedGroupIndex - 1
            end
            if selectedBarGroupIndex == index then
                selectedBarGroupIndex = 1
            elseif selectedBarGroupIndex and selectedBarGroupIndex > index then
                selectedBarGroupIndex = selectedBarGroupIndex - 1
            end
            if browserGroupIndex == index then
                browserGroupIndex = 1
            elseif browserGroupIndex and browserGroupIndex > index then
                browserGroupIndex = browserGroupIndex - 1
            end
            SaveAndRefresh()
            RefreshAll()
            RefreshSelection()
        end
        local count = #(gd.bars or {})
        if count > 0 then
            local dialog = StaticPopupDialogs["CDM_CONFIRM_DELETE_BARGROUP"]
            local destination = groups[index == 1 and 2 or 1]
            dialog.text = string.format(L["Delete group? Its %d bar(s) move to %s."],
                count, destination and destination.name or L["BAR1"])
            dialog._pendingDelete = Delete
            StaticPopup_Show("CDM_CONFIRM_DELETE_BARGROUP")
        else
            Delete()
        end
    end

    local function RemoveRow(row)
        FinishNaming(false)
        ClosePicker()
        GameTooltip:Hide()
        if not row.bar then
            DeleteGroup(row.index)
            return
        end
        local bar, index, slot = row.bar, row.index, row.slot
        if not M.RemoveBar(bar, currentSpecID) then return end
        SaveAndRefresh()
        if selectedBar == bar then
            local bars = GetGroups()[index].bars
            local nextBar = bars[slot] or bars[slot - 1]
            if nextBar then SelectBar(nextBar, index) else SelectGroup(index) end
        else
            RefreshAll()
            if selectedGroupIndex == index then RefreshSelection() end
        end
    end

    local renameBox
    local function RenameGroup(row)
        if row.bar or renameBox then return end
        FinishNaming(false)
        ClosePicker()
        local group = GetGroups()[row.index]
        if not group then return end
        GameTooltip:Hide()
        local function Done(name)
            renameBox = nil
            row.title:Show()
            if not name or currentDB ~= CDM.db or currentSpecID ~= M.GetSpecID()
                or GetGroups()[row.index] ~= group then return end
            name = name:match("^%s*(.-)%s*$")
            if name == "" or name == group.name then return end
            group.name = name
            row.title:SetText(name)
            if selectedGroupIndex == row.index then title:SetText(name) end
            SaveAndRefresh()
        end
        renameBox = Shared.SetupRenameEditBox(row, row.title, row.delete, row.title,
            row.title:GetText(), Done, Done)
        renameBox:SetMaxLetters(40)
        renameBox:SetFocus()
        renameBox:HighlightText()
    end

    local BuildBrowser
    local function AcquireRow(n)
        if rows[n] then return rows[n] end
        local row = CreateFrame("Button", nil, groupList)
        rows[n] = row
        row:RegisterForDrag("LeftButton")
        row.selection = Shared.CreateSelectionBackground(row)
        row.background = row:CreateTexture(nil, "BACKGROUND")
        row.background:SetAllPoints()
        row:SetHighlightTexture("Interface\\Buttons\\WHITE8X8")
        row:GetHighlightTexture():SetVertexColor(1, 1, 1, 0.06)
        row.line = row:CreateTexture(nil, "OVERLAY")
        row.line:SetHeight(2)
        row.line:SetColorTexture(CDM_C.GOLD.r, CDM_C.GOLD.g, CDM_C.GOLD.b)
        row.line:Hide()
        row.expand = CreateFrame("Button", nil, row)
        row.expand:SetSize(24, 26)
        row.expand:SetPoint("LEFT")
        row.chevron = Shared.CreateHeaderChevron(row.expand)
        row.chevron.SetBrightness(0.8)
        row.expand:SetScript("OnClick", function()
            local group = GetGroups()[row.index]
            collapsed[group] = not collapsed[group]
            BuildBrowser(true)
        end)
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(Shared.SPELL_ICON_SIZE, Shared.SPELL_ICON_SIZE)
        row.icon:SetPoint("LEFT", Shared.SPELL_ROW_PAD, 0)
        row.title = Label(row, "", "CDM_Font12")
        row.delete = CreateFrame("Button", nil, row)
        row.delete:SetSize(16, 16)
        row.delete:SetPoint("RIGHT", -6, 0)
        row.delete:SetFrameLevel(row:GetFrameLevel() + 2)
        row.cross = Shared.StyleQuietDeleteButton(row.delete, 20)
        row.delete:HookScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(row.bar and L["Remove Bar"] or L["Delete Group"])
            GameTooltip:Show()
        end)
        row.delete:HookScript("OnLeave", function() GameTooltip:Hide() end)
        row.delete:SetScript("OnClick", function() RemoveRow(row) end)
        row.title:SetPoint("RIGHT", row.delete, "LEFT", -4, 0)
        row:SetScript("OnClick", function(self)
            if self.bar then SelectBar(self.bar, self.index) else SelectGroup(self.index) end
        end)
        row:SetScript("OnDoubleClick", function(self)
            if not self.bar then RenameGroup(self) end
        end)
        row:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            if self.bar and self.bar.spellID then
                GameTooltip:SetSpellByID(self.bar.spellID)
                GameTooltip:AddLine(UI.GetOptionLabel(BAR_TYPE_OPTIONS, self.bar.barType, L["Timer Bar"]))
                GameTooltip:AddLine(L["Drag to reorder or move to another group."], 0.7, 0.7, 0.7)
            else
                GameTooltip:SetText(self.title:GetText())
                GameTooltip:AddLine(L["Click to edit placement. Double-click to rename."], 0.7, 0.7, 0.7)
            end
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)
        row:SetScript("OnDragStart", function(self)
            if self.bar then GameTooltip:Hide(); StartDrag(self.bar) end
        end)
        row:SetScript("OnDragStop", EndDrag)
        return row
    end

    BuildBrowser = function(keepScroll)
        -- Recycled rows may represent a different group after a move or collapse.
        if renameBox then renameBox:ClearFocus() end
        local n, height, revealTop, revealBottom = 0, 0, nil, nil
        local function Bind(index, bar, slot)
            n = n + 1
            local row = AcquireRow(n)
            local isBar = bar ~= nil
            local crossSize = isBar and 20 or 18
            row.cross:SetSize(crossSize, crossSize)
            if not bar and n > 1 then height = height + Shared.GROUP_GAP end
            local rowHeight = bar and Shared.SPELL_ROW_H or Shared.GROUP_HEADER_H
            row:SetPoint("TOPLEFT", 0, -height)
            row:SetPoint("TOPRIGHT", 0, -height)
            row:SetHeight(rowHeight)
            row.index, row.bar, row.slot = index, bar, slot
            local active = bar and selectedBar == bar or not bar and selectedGroupIndex == index
            if not bar and collapsed[GetGroups()[index]] and selectedBarGroupIndex == index then
                active = true
            end
            row.selection:SetShown(active)
            row.background:SetColorTexture(0.05, 0.05, 0.055, bar and 0 or 0.95)
            row.expand:SetShown(not bar)
            row.icon:SetShown(isBar)
            row.title:SetPoint("LEFT", bar and Shared.SPELL_ROW_PAD + Shared.SPELL_ICON_SIZE + 6 or 24, 0)
            row.title:SetFontObject(bar and "CDM_Font12" or "CDM_Font14")
            if active then revealTop, revealBottom = height, height + rowHeight end
            if bar and not active then UI.SetTextSubtle(row.title) else UI.SetTextWhite(row.title) end
            height = height + rowHeight
            row:Show()
            return row
        end

        groupList:SetWidth(math.max(1, groupScroll:GetWidth() - 4))
        for index, group in ipairs(GetGroups()) do
            local bars = group.bars or {}
            local header = Bind(index)
            header.title:SetText(group.name or L["BAR"] .. index)
            header.chevron.SetExpanded(not collapsed[group])
            if not collapsed[group] then
                for slot, bar in ipairs(bars) do
                    M.NormalizeBar(bar)
                    local row = Bind(index, bar, slot)
                    row.title:SetText(BarName(bar))
                    row.icon:SetTexture((bar.spellID and GetSpellTexture(bar.spellID)) or 134400)
                    CDM_C.ApplyIconTexCoord(row.icon, CDM_C.GetEffectiveZoomAmount())
                end
            end
        end
        for i = n + 1, #rows do
            rows[i]:Hide()
            rows[i].bar = nil
        end
        height = math.max(1, height)
        local visible = math.min(math.max(1, browserFrame:GetHeight()), height)
        groupList:SetHeight(height)
        local offset = math.min(groupScroll:GetVerticalScroll(), height - visible)
        if revealTop and not keepScroll then
            offset = math.max(revealBottom - visible, math.min(offset, revealTop))
        end
        groupScroll:SetVerticalScroll(offset)
    end

    RefreshAll = function()
        local groups, created = EnsureGroups()
        if not groups then ClearPanel(); return end
        if created then SaveAndRefresh() end
        if selectedBar then
            local found = false
            for index, group in ipairs(groups) do
                for _, bar in ipairs(group.bars or {}) do
                    if bar == selectedBar then
                        selectedBarGroupIndex, browserGroupIndex = index, index
                        found = true
                    end
                end
            end
            if not found then
                selectedBar, selectedBarGroupIndex = nil, nil
                ClearPanel()
            end
        elseif selectedGroupIndex then
            browserGroupIndex = selectedGroupIndex
        end
        if not browserGroupIndex or not groups[browserGroupIndex] then
            browserGroupIndex = 1
            if not selectedBar then
                selectedGroupIndex = 1
                for index, group in ipairs(groups) do
                    if group.bars and group.bars[1] then
                        selectedBar, selectedBarGroupIndex = group.bars[1], index
                        selectedGroupIndex, browserGroupIndex = nil, index
                        break
                    end
                end
            end
        end
        local group = groups[browserGroupIndex]
        title:SetText(selectedBar and BarName(selectedBar) or group and group.name or L["Group"])
        BuildBrowser()
        if preview:IsShown() then preview:Refresh() end
    end

    local lastBrowserWidth
    groupScroll:HookScript("OnSizeChanged", function(_, width)
        if width == lastBrowserWidth then return end
        lastBrowserWidth = width
        RefreshAll()
    end)

    page:SetScript("OnMouseUp", function() EndDrag() end)

    page:HookScript("OnHide", function()
        if renameBox then renameBox:ClearFocus() end
        FinishNaming(false)
        ClosePicker()
        StaticPopup_Hide("CDM_CONFIRM_DELETE_BARGROUP")
        StaticPopupDialogs["CDM_CONFIRM_DELETE_BARGROUP"]._pendingDelete = nil
        GameTooltip:Hide()
        panelManager.CloseDropdownMenus()
        CancelDrag()
    end)

    page:HookScript("OnShow", function()
        local spec = GetSpecialization()
        local newSpecID = spec and GetSpecializationInfo(spec) or nil
        if newSpecID ~= currentSpecID or CDM.db ~= currentDB then
            FinishNaming(false)
            copiedStyle = nil
            currentSpecID = newSpecID
            currentDB = CDM.db
            selectedGroupIndex = nil
            selectedBar = nil
            selectedBarGroupIndex = nil
            browserGroupIndex = nil
            groupScroll:SetVerticalScroll(0)
            ClearPanel()
        end
        RefreshAll()
        RefreshSelection()
    end)

    function ns.SelectBuffBarGroup(groupIndex)
        if page:IsShown() then
            SelectGroup(groupIndex)
            return
        end
        -- OnShow applies this unless the spec or profile changed.
        browserGroupIndex = groupIndex
        selectedGroupIndex = groupIndex
        selectedBar, selectedBarGroupIndex = nil, nil
    end
end

API:RegisterConfigTab("bars", L["Bars"], CreateBarsTab, 8)
