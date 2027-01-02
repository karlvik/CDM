local CDM = _G["CDM"]
if not CDM then return end
local ns, L = CDM._OptionsNS, CDM.L
local Search = {}
ns.SettingsSearch = Search

-- Keep routes independent of widgets. Pages are lazy and their editors
-- replace the controls whenever the selection changes.
local function Catalog(add, spec)
    local _, playerClass = UnitClass("player")
    local function Section(page, tab, title, kind)
        return function(header, ...)
            add(page, tab, title, kind, header, ...)
        end
    end

    local layout = Section("layout")
    layout(nil, "Add Group", "Add Buff Group")
    for _, view in ipairs({ "essential", "utility", "buffs" }) do
        local name = ({ essential = "Essential", utility = "Utility", buffs = "Buffs" })[view]
        local viewer = Section("layout", view, name)
        viewer(nil, "Spacing")
        if view == "essential" then
            viewer(nil, "Max Per Row", "Row 1 Width", "Row 1 Height", "Row 2 Width", "Row 2 Height")
            for _, header in ipairs({ "Cooldown", "Charges" }) do
                viewer(header, "Color", "Row 1 Font Size", "Row 2 Font Size")
            end
        else
            viewer(nil, "Icon Width", "Icon Height")
            viewer("Cooldown", "Color", "Font Size")
            viewer(view == "buffs" and "Stacks (Charges)" or "Charges", "Color", "Font Size")
            viewer("Anchor", "Anchor To", "X Offset", "Y Offset")
            if view == "utility" then
                viewer(nil, "Wrap Utility Bar", "Max Per Row", "Unlock Utility Bar", "Display Vertical")
            else
                viewer(nil, "Grow Direction")
                viewer("Anchor", "Anchor Point", "Relative Point")
            end
        end
        viewer(view == "buffs" and "Stacks (Charges)" or "Charges", "Position", "X Offset", "Y Offset")
    end

    local style = Section("border")
    style("Global Font", "Font", "Font Outline")
    style("Formatting", "Show decimals below", "Color below (seconds)", "Color", "Hide zero charges")
    style("Border Settings", "Border Texture", "Border Color", "Border Size", "Border Offset X", "Border Offset Y")
    style("Cooldown Swipe", "Hide GCD Swipe", "Swipe Color", "Swipe Opacity")
    style("Press Overlay", "Enable Press Overlay", "Color Tint", "Tint Color")
    style("Keybindings", "Enable Keybind Text", "Font Size", "Color", "Position", "X Offset", "Y Offset")

    local glow = Section("glow")
    glow("Glow Settings", "Glow Type", "Glow Color", "Custom Color")
    glow("Pixel Glow Settings", "Lines", "Frequency", "Length (0=auto)", "Thickness", "X Offset", "Y Offset", "Border")
    glow("Autocast Glow Settings", "Particles", "Frequency", "Scale", "X Offset", "Y Offset")
    glow("Button Glow Settings", "Frequency (0=default)")
    glow("Proc Glow Settings", "Duration (x10)", "X Offset", "Y Offset")
    glow("Pandemic Display", "Hide Blizzard's Pandemic Indicator (animated refresh window border)",
        "Enable Pandemic Customization", "Custom Pandemic Border", "Color", "Pandemic Glow", "Glow Style",
        "Glow Color", "Custom Color", "Glow Opacity", "Glow Scale", "Glow Layer", "Lines", "Thickness",
        "Background Enabled", "Background Color", "Spark Count", "Glow Intensity")

    local totem = Section("resources", "totembar", "Totem Bar")
    totem(nil, "Enable Totem Bar for this class")
    totem("Layout", "Orientation", "Growth Direction", "Icon Width", "Icon Height", "Spacing", "Font Size", "Border Color")
    totem("Position", "X Offset", "Y Offset")

    local cast = Section("castbar")
    cast(nil, "Enable Cast Bar", "Show Preview", "Hide Blizzard Cast Bar")
    cast("Dimensions", "Width (0 = Auto)", "Match Utility Width", "Height")
    cast("Icon/Ticks", "Show Spell Icon", "Icon Position:", "Icon-Bar Gap", "Show Channel Ticks",
        "Highlight Last Tick", "Tick Width")
    if spec == 1467 then
        cast("Icon/Ticks", "Mass Disintegrate Clip Warning")
        cast("Warning Text", "Font Size", "X Offset", "Y Offset")
    end
    cast("Bar Texture", "Use Blizzard Atlas Textures", "Show Spark", "Bar Texture:", "Background Texture:",
        "Background Color", "Cast Color", "Class Color", "Channel Color", "Uninterruptible Color")
    cast("Position", "Anchor To:", "Anchor Point:", "Target Point:", "X Offset", "Y Offset")
    cast("Text", "Font Size", "Show Spell Name", "Max Name Length (0 = Full)", "Name X Offset", "Name Y Offset",
        "Show Timer", "Show Total Duration (e.g. 0.5/1.5)", "Timer X Offset", "Timer Y Offset")
    if playerClass == "EVOKER" or spec == 250 or spec == 269 then
        cast("Empowered Stages", "Wind Up Color", "Stage 1 Color", "Stage 2 Color", "Stage 3 Color", "Hold At Max Color")
    end

    local manage = Section("profiles")
    manage(nil, "Current Profile", "New Profile", "Copy From",
        "Default Profile for New Characters", "Auto-switch profile per specialization")
    manage("Current Profile", "Rename", "Reset Profile", "Delete Profile")
    manage("Import", "Import", "Import Ayije")
    manage("Export", "Export", "Export all Profiles")

    local group = Section("bars", "group", "Group")
    group(nil, "Grow Direction", "Spacing", "Add Group")
    group("Anchor", "Anchor To", "Anchor Point", "Relative Point", "X Offset", "Y Offset")
    local bar = Section("bars", "appearance", "Appearance")
    bar("Size & Icon", "Bar Width", "Bar Height", "Icon Position", "Icon-Bar Gap")
    bar("Texture & Colors", "Bar Texture", "Bar Color", "Background Color", "Hide Border", "Show Spark")
    local stacks = Section("bars", "text", "Text")
    stacks("Stack Count", "Show Stack Count", "Font Size", "Color", "Position", "X Offset", "Y Offset")
    local timer = Section("bars", "text", "Text", "timer")
    timer("Duration", "Show Duration Text", "Font Size", "Color", "Position", "X Offset", "Y Offset",
        "Show Decimals", "Decimal Threshold")
    local stack = Section("bars", "custom", "Stack Settings", "stack")
    stack("Stack Fill", "Max Stacks", "Always Show Bar")
    stack("Threshold Colors", "Add Threshold")
    stack("Tick Marks", "At stacks:", "Tick Width", "Tick Color")

    local charges = Section("bars", "custom", "Charge Settings", "charge")
    charges("Charges", "Segment Spacing", "Divider Thickness", "Divider Color")
    local chargeStyle = Section("bars", "appearance", "Appearance", "charge")
    chargeStyle("Style", "Ready Color", "Recharging Color")
    local chargeText = Section("bars", "text", "Text", "charge")
    chargeText("Charge Count", "Show Charge Count")
    chargeText("Recharge Timer", "Show Recharge Timer", "Show Decimals", "Decimal Threshold")

    local resources = Section("resources")
    resources(nil, "Enabled", "Resource")
    local appearance = Section("resources", "appearance", "Appearance")
    appearance("Colors", "Bar Color", "Background")
    appearance("Border", "Show Border", "Border Thickness", "Border Color")
    appearance("Textures", "Bar Texture:", "Background Texture:", "Smooth Fill")
    appearance("Ticks", "Show Tick", "Tick Color", "Thickness", "Tick Placement")
    local position = Section("resources", "layout", "Layout")
    position("Size", "Height", "Width (0 = Auto)", "Spacing (-1 = No Spacing)")
    position("Position", "Anchor To:", "X Offset", "Y Offset", "Bar Spacing", "Stack Direction:",
        "Bar Anchor Point:", "Target Point:")
    local text = Section("resources", "text", "Text")
    text("Tag (Value Text)", "Enable Tag", "Font Size", "Tag Anchor:", "Tag Color", "Tag X Offset", "Tag Y Offset")
    local conditions = Section("resources", "conditions", "Conditions")
    conditions(nil, "+ Add Rule", "Target:", "+ Add Check", "Alpha", "Bar Color", "Background", "Tag Color")
    position("Visibility", "Use visibility filters", "Combat", "Hide when mounted", "Specialization")
    local manaLoad = Section("resources", "load", "Load", "Mana")
    manaLoad("Visibility", "Use visibility filters", "Combat", "Hide when mounted", "Hide in Cat or Bear Form", "Specialization")

    local recharge
    for _, class in ipairs({ "General", playerClass }) do
        for _, key in ipairs(CDM.CLASS_BARS and CDM.CLASS_BARS[class] or {}) do
            local specific = Section("resources", "appearance", "Appearance", key)
            if not recharge and ns.ResourceRechargeBars[key] then
                recharge = true
                specific(nil, "Tick Width")
                local cooldown = Section("resources", "text", "Text", key)
                cooldown("Cooldown Text", "Enable Cooldown Text", "Font Size", "Text Color")
            end
            if key == "Stagger" then
                specific("Colors", "Base Color", "Bar Ceiling (% HP)", "Threshold (% HP)")
            elseif key == "HolyPower" then
                specific("Holy Power Effects", "Change color on Divine Purpose", "Divine Purpose Color")
            elseif key == "Essence" then
                specific("Essence Effects", "Change color on Essence Burst", "Essence Burst Color")
            elseif key == "IgnorePain" then
                specific("Textures", "Hide Icon")
            elseif key == "Mana" or key == "TipOfTheSpear" then
                local tag = Section("resources", "text", "Text", key)
                tag("Tag (Value Text)", key == "Mana" and "Display as %" or "Show aura time")
            end
        end
    end
end

local aliases = {
    keybind = "hotkey shortcut binding", gcd = "global cooldown", opacity = "alpha transparency",
    alpha = "opacity transparency", color = "colour tint", anchor = "position move",
    offset = "position move", cooldown = "cd timer", font = "text typeface",
    pandemic = "refresh window", buff = "aura", castbar = "casting",
    swipe = "sweep", import = "restore", export = "backup", spacing = "gap padding",
}

local lower = strlower or string.lower
local function Normalize(s)
    return (lower(s):gsub("[%s%p]+", " "):gsub("^ ", ""):gsub(" $", ""))
end

local index, indexedSpec
local function BuildIndex(spec)
    local entries, sections = {}, {}
    Catalog(function(page, tab, title, kind, header, ...)
        local path = ns.ConfigTabs[page].label
        -- The two panels share a tab, but a pandemic query should only
        -- qualify settings on the pandemic side.
        local context = page == "glow" and "glow" or Normalize(path)
        if page == "layout" then context = context .. " " .. Normalize(L["Cooldowns"]) .. " cooldowns" end
        local function Add(key, section, routeHeader, routeKind)
            local label, english = L[key], Normalize(key)
            local direct, extra = "", ""
            for word, synonyms in pairs(aliases) do
                if english:find(word, 1, true) then direct = direct .. " " .. synonyms end
                if context:find(word, 1, true) then extra = extra .. " " .. synonyms end
            end
            entries[#entries + 1] = {
                page = page, tab = tab, kind = routeKind, header = routeHeader, title = title,
                label = label, path = path, name = Normalize(label), english = english,
                section = section, context = context, direct = direct, extra = extra,
            }
        end
        local function Section(key, routeHeader, routeKind)
            if not key then return end
            local full = path .. " > " .. L[key]
            if not sections[full] then
                sections[full] = true
                Add(key, true, routeHeader, routeKind)
            end
            path = full
            context = context .. " " .. Normalize(L[key]) .. " " .. Normalize(key)
        end
        if not sections[path] then
            sections[path] = true
            entries[#entries + 1] = {
                page = page, section = true, wholePage = true, label = path, path = L["Page"],
                name = Normalize(path), english = page == "layout" and "cooldowns" or Normalize(path),
                context = "", direct = page == "layout" and Normalize(L["Cooldowns"]) or "", extra = "",
            }
        end
        Section(title)
        Section(header, header, kind)
        for i = 1, select("#", ...) do
            Add(select(i, ...), false, header, kind)
        end
    end, spec)
    index, indexedSpec = entries, spec
end

local function Score(entry, query, terms)
    local score, own = 0, false
    for _, term in ipairs(terms) do
        local pos = entry.name:find(term, 1, true) or entry.english:find(term, 1, true)
        if pos then
            own = true
            score = score + (pos == 1 and 14 or 10)
        elseif entry.direct:find(term, 1, true) then
            own = true
            score = score + 5
        elseif entry.context:find(term, 1, true) then
            score = score + 3
        elseif not entry.extra:find(term, 1, true) then
            return
        end
    end
    -- A location narrows a query, but never lists every control beneath it.
    if not own then return end
    if entry.name == query or entry.english == query then
        score = score + 100
    elseif entry.name:find(query, 1, true) or entry.english:find(query, 1, true) then
        score = score + 20
    end
    return score + (entry.section and 2 or 0)
end

function Search.Find(input)
    local query = Normalize(input or "")
    if query == "" then return {} end
    local spec = CDM:GetCurrentSpecID()
    if not index or indexedSpec ~= spec then BuildIndex(spec) end
    local matches, scores, terms = {}, {}, {}
    for term in query:gmatch("%S+") do terms[#terms + 1] = term end
    for _, entry in ipairs(index) do
        local score = Score(entry, query, terms)
        if score then
            scores[entry] = score
            matches[#matches + 1] = entry
        end
    end
    table.sort(matches, function(a, b)
        if scores[a] ~= scores[b] then return scores[a] > scores[b] end
        if #a.label ~= #b.label then return #a.label < #b.label end
        if a.path ~= b.path then return a.path < b.path end
        return a.label < b.label
    end)
    return matches
end

-- Resolve labels only on selection. A repeated label (e.g. Font Size)
-- belongs to the nearest preceding section in the same column.
local function FindTarget(root, entry)
    if entry.page == "layout" and not entry.tab and root.viewerDropdown
        and (entry.label == L["Add Group"] or entry.label == L["Add Buff Group"]) then
        return root.viewerDropdown.Text
    end
    if entry.page == "resources" and not entry.tab and root.controls then
        if entry.label == L["Resource"] then return root.controls.resourceDropdown end
    end
    local targets, heading, fallback = {}
    local header = entry.header and L[entry.header]
    local alternative = entry.title and L[entry.title]
    if entry.page == "glow" then alternative = L["Glow Type"] end
    if entry.page == "castbar" then alternative = L["Mass Disintegrate Clip Warning"] end
    if entry.label == L["Display Vertical"] or entry.label == L["Unlock Utility Bar"]
        or entry.page == "layout" and entry.tab == "utility" and entry.label == L["Max Per Row"] then
        alternative = L["Wrap Utility Bar"]
    end
    local function Visit(frame)
        if not frame:IsVisible() or frame:IsProtected() then return end
        for _, region in ipairs({ frame:GetRegions() }) do
            if region:IsObjectType("FontString") and region:IsVisible() and region:GetTop() then
                local value = region:GetText()
                if not (issecretvalue and issecretvalue(value)) then
                    if value == entry.label then targets[#targets + 1] = region end
                    if header and value == header then heading = region end
                    if alternative and value == alternative then fallback = region end
                end
            end
        end
        for _, child in ipairs({ frame:GetChildren() }) do Visit(child) end
    end
    Visit(root)
    if not heading then
        if entry.page == "glow" and entry.header ~= "Pandemic Display" then return fallback end
        return targets[1] or fallback
    end
    local best, distance = heading, math.huge
    for _, target in ipairs(targets) do
        local dy = heading:GetTop() - target:GetTop()
        local delta = dy + math.abs(heading:GetLeft() - target:GetLeft())
        if dy >= 0 and delta < distance then best, distance = target, delta end
    end
    return best
end

local marker, generation
local function Reveal(target, token)
    local parent = target:GetParent()
    local frame = parent
    while frame do
        if frame:IsObjectType("ScrollFrame") then
            local offset = frame:GetVerticalScroll() + frame:GetTop() - target:GetTop() - 60
            frame:SetVerticalScroll(math.max(0, math.min(offset, frame:GetVerticalScrollRange())))
            break
        end
        frame = frame:GetParent()
    end
    if not marker then
        marker = CreateFrame("Frame", nil, parent)
        local fill = marker:CreateTexture(nil, "OVERLAY")
        fill:SetAllPoints()
        fill:SetColorTexture(1, 0.82, 0, 0.28)
    end
    marker:SetParent(parent)
    marker:SetPoint("TOPLEFT", target, -4, 3)
    marker:SetPoint("BOTTOMRIGHT", target, 4, -3)
    marker:Show()
    C_Timer.After(1.6, function()
        if token ~= generation then return end
        marker:Hide()
        marker:ClearAllPoints()
        marker:SetParent(UIParent)
    end)
end

function Search.Open(entry)
    if not entry or InCombatLockdown() then return end
    local page = ns.OpenSearchPage(entry.page)
    if not page then return end
    local token = {}
    generation = token
    if marker then
        marker:Hide()
        marker:ClearAllPoints()
        marker:SetParent(UIParent)
    end
    if entry.wholePage then return end
    local root = page
    if entry.page == "layout" and entry.tab then
        if entry.tab == "buffs" then ns.SelectBuffViewer() else ns.SelectCooldownBar(entry.tab) end
    elseif page.OpenSearchSection and (entry.tab or entry.header or entry.page == "resources") then
        root = page.OpenSearchSection(entry.tab, entry.kind, entry.header) or page
    end
    -- Wait for the new scroll child's bounds before positioning the marker.
    C_Timer.After(0, function()
        if generation ~= token or InCombatLockdown() or not root:IsVisible() then return end
        local target = FindTarget(root, entry)
        if target then Reveal(target, token) end
    end)
end

local activeBox, activeList, listening

function Search.GoToPage(id)
    return activeList and activeList.GoToPage(id)
end

function Search.Close()
    if not activeBox then return false end
    activeBox:Hide()
    return true
end

local function ClickOutside()
    if not activeBox or activeBox:IsMouseOver() then return end
    if activeList.IsInteracting() then return end
    Search.Close()
end

function Search.CreateHeaderControl(header, anchorBtn)
    local UI = ns.ConfigUI
    local button = CreateFrame("Button", nil, header)
    button:SetSize(26, 32)
    button:SetPoint("RIGHT", anchorBtn, "LEFT")
    local icon = button:CreateTexture(nil, "ARTWORK")
    icon:SetSize(24, 24)
    icon:SetPoint("CENTER")
    icon:SetTexture("Interface\\AddOns\\CDM\\Media\\Textures\\HeaderSearch.png")

    local box = UI.CreateEditBox(header, "CDM_Font12", true)
    box:Hide()
    box:SetSize(164, 22)
    box:SetPoint("RIGHT", anchorBtn, "LEFT", -6, 0.5)
    box:SetTextInsets(6, 6, 0, 0)
    box:SetMaxLetters(80)
    box:SetAltArrowKeyMode(false)
    box:SetTextColor(1, 1, 1, 1)
    local hint = UI.AttachPlaceholder(box, L["Search settings"])
    hint:ClearAllPoints()
    hint:SetFontObject("CDM_Font12")
    hint:SetTextColor(1, 1, 1, 1)
    hint:SetPoint("LEFT", 6, 0)
    local list
    button:SetScript("OnClick", function()
        UI.CloseAllDropdownMenus()
        if not list then list = Search.Bind(box) end
        if not listening then
            CDM:RegisterEvent("GLOBAL_MOUSE_DOWN", ClickOutside)
            listening = true
        end
        activeBox, activeList = box, list
        button:Hide()
        box:Show()
        box:SetFocus()
    end)
    header:HookScript("OnHide", function() box:Hide() end)
    box:HookScript("OnHide", function()
        if activeBox == box then activeBox, activeList = nil, nil end
        button:Show()
    end)
end

-- Show all matching destinations in the content area. A page may rebuild
-- its editor, so only bind widgets for the currently displayed context.
function Search.Bind(box)
    local UI = ns.ConfigUI
    local panel = CreateFrame("Frame", nil, ns.ConfigContent)
    panel:SetPoint("TOPLEFT", 4 - ns.ConfigContentEdges.left, 0)
    panel:SetPoint("BOTTOMRIGHT", ns.ConfigContentEdges.right, 0)
    panel:SetFrameLevel(ns.ConfigContent:GetFrameLevel() + 60)
    panel:EnableMouse(true)
    panel:Hide()
    local background = panel:CreateTexture(nil, "BACKGROUND")
    background:SetAllPoints()
    background:SetColorTexture(0.026, 0.026, 0.032, 1)
    UI.OutlinePanel(panel, background)
    local body, scroll = UI.CreateScrollableTab(panel, nil, 1, 650)
    local rows, items, pages, starts = {}, {}, {}, {}
    local selected, token, updating = 1
    local sliders, checks, swatches = {}, {}, {}
    local restore = {}
    local function ResetControls()
        token = {}
        for i = #restore, 1, -1 do
            restore[i]()
            restore[i] = nil
        end
        for _, row in ipairs(rows) do
            if row.control then
                row.control.source = nil
                row.control:Hide()
                row.control = nil
            end
            row.label:Show()
        end
    end

    local function Jump(entry)
        Search.Close()
        Search.Open(entry)
    end

    local Activate
    local function Row(i)
        if rows[i] then return rows[i] end
        local row = CreateFrame("Button", nil, body)
        row:SetScript("OnClick", function() Activate(i) end)
        rows[i] = row
        row:SetSize(570, 56)
        row.heading = row:CreateFontString(nil, "OVERLAY", "CDM_Font14")
        row.heading:SetTextColor(1, 0.82, 0)
        row.label = row:CreateFontString(nil, "OVERLAY", "CDM_Font14")
        row.label:SetPoint("LEFT", 18, 0)
        row.label:SetWidth(470)
        row.label:SetJustifyH("LEFT")
        row.jump = UI.CreateTextButton(row)
        row.jump:SetSize(72, 26)
        row.jump:SetText(L["Open"])
        row.jump:SetPoint("RIGHT", -6, 0)
        row.jump:SetScript("OnClick", function() Jump(row.entry) end)
        local gold = CDM.CONST.GOLD
        local fill = row:CreateTexture(nil, "BACKGROUND")
        fill:SetAllPoints()
        fill:SetColorTexture(gold.r, gold.g, gold.b, 0.12)
        local arrow = row:CreateFontString(nil, "OVERLAY", "CDM_Font18")
        arrow:SetPoint("LEFT", 4, 0)
        arrow:SetText(">")
        arrow:SetTextColor(gold.r, gold.g, gold.b)
        function row.SetSelected(on)
            fill:SetShown(on)
            arrow:SetShown(on)
            local label = row.control and (row.control.Label or row.control.label) or row.label
            if label then
                if on then label:SetTextColor(gold.r, gold.g, gold.b) else UI.SetTextWhite(label) end
            end
        end
        return row
    end

    -- Forward changes through the original widget so its validation, refresh
    -- scope and dependent controls behave exactly as on the owning page.
    local function BindControl(row, source)
        local range = source.searchRange
        local control
        if range and source.Slider.Slider:IsEnabled() then
            local factor = range[5] or 1
            local value = source.Slider:GetValue() / factor
            control = sliders[row.entry]
            if not control then
                local function Write(v)
                    local original = control and control.source
                    if original and original:IsVisible() then
                        original.Slider:SetValue(v * factor)
                    end
                end
                if range[3] then
                    control = UI.CreateModernSliderPrecise(body, row.entry.label, range[1], range[2],
                        value, range[3], range[4], Write)
                else
                    control = UI.CreateModernSlider(body, row.entry.label, range[1], range[2], value, Write)
                end
                sliders[row.entry] = control
            end
            control:UpdateUIValue(value)
        elseif source.searchSwatch and source.searchSwatch.button:IsMouseEnabled() then
            local swatch = source.searchSwatch
            control = swatches[row.entry]
            if not control then
                control = UI.CreateColorSwatch(body, row.entry.label, swatch.key, swatch.scope)
                swatches[row.entry] = control
            end
        elseif source.checkbox and source.checkbox:IsEnabled() then
            control = checks[row.entry]
            if not control then
                control = UI.CreateModernCheckbox(body, row.entry.label, false, function()
                    local original = control.source
                    if not original or not original:IsVisible() then return end
                    original.checkbox:Click()
                    control:SetChecked(original:GetChecked())
                    local current = token
                    C_Timer.After(0, function()
                        if token == current and panel:IsVisible() then panel.Refresh() end
                    end)
                end)
                checks[row.entry] = control
            end
            control:SetChecked(source:GetChecked())
        end
        if not control then return end
        control.source = source
        control:ClearAllPoints()
        control:SetParent(row)
        control:SetPoint("LEFT", row, "LEFT", 18, range and -6 or 0)
        control:Show()
        row.control = control
        row.label:Hide()
        row.SetSelected(row == rows[selected])
    end

    local active
    function panel.Refresh()
        ResetControls()
        local first = active
        if not first or not panel:IsVisible() or InCombatLockdown() then return end
        local page = ns.OpenSearchPage(first.page)
        if not page then return end
        -- Editing a specific bar requires seeing its name and selection.
        -- Never auto-select the first available bar just from typing.
        if first.page == "bars" or first.page == "resources" and first.tab then return end
        if first.page == "layout" and first.tab then
            if first.tab == "buffs" then ns.SelectBuffViewer() else ns.SelectCooldownBar(first.tab) end
        end
        local current = token
        C_Timer.After(0, function()
            if token ~= current or not panel:IsVisible() or InCombatLockdown() then return end
            for i, entry in ipairs(items) do
                if entry.page == first.page and entry.tab == first.tab and not entry.section
                    and (not entry.kind or entry.kind == first.kind) then
                    local root = page
                    if entry.header and not entry.tab and page.OpenSearchSection then
                        root = page.OpenSearchSection(nil, nil, entry.header, restore) or page
                    end
                    local target = FindTarget(root, entry)
                    if target and target:GetText() == entry.label then
                        BindControl(rows[i], target:GetParent())
                    end
                end
            end
        end)
    end

    Activate = function(i)
        local entry = items[i]
        if not entry then return end
        if rows[selected] then rows[selected].SetSelected(false) end
        selected = i
        rows[i].SetSelected(true)
        if not active or active.page ~= entry.page or active.tab ~= entry.tab or active.kind ~= entry.kind then
            active = entry
            panel.Refresh()
        end
    end

    local function Select(i)
        if not items[i] then return end
        updating = true
        Activate(i)
        local y = rows[i].y
        local top = scroll:GetVerticalScroll()
        if y < top or y + 80 > top + scroll:GetHeight() then
            scroll:SetVerticalScroll(math.min(y, scroll:GetVerticalScrollRange()))
        end
        updating = false
    end

    -- Mouse down precedes the result and sidebar buttons' click handlers.
    function panel.IsInteracting()
        if not panel:IsVisible() then return false end
        if ns.IsSearchPageHovered(starts) then return true end
        if ColorPickerFrame and ColorPickerFrame:IsVisible() and ColorPickerFrame:IsMouseOver() then return true end
        local bar = scroll.ScrollBar
        if bar and bar:IsVisible() and bar:IsMouseOver() then return true end
        if scroll:IsMouseOver() then
            for i = 1, #items do
                local row = rows[i]
                local input = row.control and row.control.Input
                if row:IsMouseOver() or (input and input:IsMouseOver()) then
                    if row.control then Activate(i) end
                    return true
                end
            end
        end
        return false
    end

    function panel.GoToPage(id)
        if not panel:IsVisible() or not starts[id] then return false end
        Select(starts[id])
        return true
    end

    scroll:HookScript("OnVerticalScroll", function(_, value)
        if updating or not panel:IsVisible() then return end
        for i = #items, 1, -1 do
            if rows[i].y <= value + 8 then
                Activate(i)
                break
            end
        end
    end)

    local function Update()
        local query = box:GetText()
        updating = true
        ResetControls()
        active = nil
        for _, row in ipairs(rows) do row:Hide() end
        if Normalize(query) == "" then
            panel:Hide()
            updating = false
            return
        end
        panel:Show()
        -- Preserve the rank of the first match for each page and section.
        items, pages, starts = {}, {}, {}
        local byPage = {}
        for _, entry in ipairs(Search.Find(query)) do
            local page = byPage[entry.page]
            if not page then
                page = { id = entry.page, paths = {} }
                byPage[entry.page] = page
                pages[#pages + 1] = page
            end
            local path = entry.wholePage and entry.label or entry.path
            if not page.paths[path] then
                page.paths[path] = {}
                page[#page + 1] = path
            end
            local group = page.paths[path]
            group[#group + 1] = entry
        end
        local y = 0
        for _, page in ipairs(pages) do
            starts[page.id] = #items + 1
            for _, path in ipairs(page) do
                for j, entry in ipairs(page.paths[path]) do
                    items[#items + 1] = entry
                    local row = Row(#items)
                    row.entry, row.y = entry, y
                    row.heading:SetShown(j == 1)
                    if j == 1 then
                        row.heading:SetText(path)
                        row.heading:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -y)
                        y = y + 23
                    end
                    row:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -y)
                    row.label:SetText(entry.label)
                    row.SetSelected(false)
                    row:Show()
                    y = y + 60
                end
            end
        end
        panel.empty:SetShown(#items == 0)
        body:SetHeight(math.max(1, y))
        scroll:GetScrollChild():SetHeight(y + 40)
        scroll:SetVerticalScroll(0)
        -- Avoid constructing intermediate editors while the query is changing.
        local current = token
        C_Timer.After(0.15, function()
            if token == current and panel:IsVisible() then Activate(1) end
        end)
        selected = 1
        updating = false
    end

    panel.empty = panel:CreateFontString(nil, "OVERLAY", "CDM_Font14")
    panel.empty:SetPoint("CENTER")
    panel.empty:SetText(L["No settings found"])
    box:HookScript("OnTextChanged", Update)
    box:HookScript("OnHide", function()
        panel:Hide()
        ResetControls()
        box:ClearFocus()
        box:SetText("")
    end)
    box:SetScript("OnEscapePressed", Search.Close)
    box:SetScript("OnEnterPressed", function()
        if panel:IsVisible() and items[selected] then Jump(items[selected]) end
    end)
    box:SetScript("OnArrowPressed", function(_, key)
        if key == "UP" then Select(selected - 1) elseif key == "DOWN" then Select(selected + 1) end
    end)
    return panel
end
