local Runtime = _G["CDM"]
if not Runtime then return end
local API = Runtime.API
local ns = Runtime._OptionsNS
local CDM_C = Runtime and Runtime.CONST or {}
local UI = ns.ConfigUI
local L = Runtime.L
local GetCursorPosition = GetCursorPosition

ns.GroupEditorShared = ns.GroupEditorShared or {}
local Shared = ns.GroupEditorShared

local EMPTY_KEYS = {}
local CLASS_LIST = {}
local CLASS_SPECS = {}

for i = 1, GetNumClasses() do
    local className, classTag, classID = GetClassInfo(i)
    if classTag then
        local color = RAID_CLASS_COLORS[classTag]
        CLASS_LIST[#CLASS_LIST + 1] = {
            classTag = classTag,
            className = className,
            classID = classID,
            r = color and color.r or 1,
            g = color and color.g or 1,
            b = color and color.b or 1,
        }
        local specs = {}
        for j = 1, GetNumSpecializationsForClassID(classID) do
            local specID, specName = GetSpecializationInfoForClassID(classID, j)
            if specID then
                specs[#specs + 1] = { specID = specID, specName = specName }
            end
        end
        CLASS_SPECS[classTag] = specs
    end
end

table.sort(CLASS_LIST, function(a, b) return a.className < b.className end)

function Shared.GetClassCatalog()
    return CLASS_LIST, CLASS_SPECS
end

Shared.GROW_OPTIONS = {
    { label = "Right", value = "RIGHT" },
    { label = "Left", value = "LEFT" },
    { label = "Up", value = "UP" },
    { label = "Down", value = "DOWN" },
    { label = "Center Horizontal", value = "CENTER_H" },
    { label = "Center Vertical", value = "CENTER_V" },
}

function Shared.GetGrowLabel(growValue)
    return UI.GetOptionLabel(Shared.GROW_OPTIONS, growValue, growValue or "RIGHT")
end

function Shared.IsUsableSpellID(spellID)
    return API.IsSafeNumber(spellID) and spellID > 0 and spellID == math.floor(spellID)
end

function Shared.GetDisplaySpellID(spellID)
    if C_Spell.GetSpellTexture(spellID) then return spellID end
    local base = API.NormalizeToBase and API.NormalizeToBase(spellID)
    if base and base ~= spellID then return base end
    return spellID
end

function Shared.GetUniqueGroupName(groups, baseName)
    if not groups then return baseName end
    local nameSet = {}
    for _, group in ipairs(groups) do
        if group.name then
            nameSet[group.name] = true
        end
    end
    if not nameSet[baseName] then return baseName end
    for i = 1, 99 do
        local candidate = baseName .. " (" .. i .. ")"
        if not nameSet[candidate] then
            return candidate
        end
    end
    return baseName .. " (" .. time() .. ")"
end

local function AreEquivalentSpellIDs(leftSpellID, rightSpellID)
    if not Shared.IsUsableSpellID(leftSpellID) or not Shared.IsUsableSpellID(rightSpellID) then
        return false
    end
    return leftSpellID == rightSpellID
end

function Shared.MarkEquivalentSpellIDs(targetSet, spellID)
    if type(targetSet) ~= "table" or not Shared.IsUsableSpellID(spellID) then return end
    targetSet[spellID] = true
end

function Shared.HasEquivalentSpellID(targetSet, spellID)
    if type(targetSet) ~= "table" or not Shared.IsUsableSpellID(spellID) then
        return false
    end
    return targetSet[spellID] or false
end

function Shared.RemoveSpellFromGroupList(spellList, spellID)
    if type(spellList) ~= "table" or not Shared.IsUsableSpellID(spellID) then
        return nil
    end
    for i = #spellList, 1, -1 do
        if AreEquivalentSpellIDs(spellList[i], spellID) then
            return table.remove(spellList, i)
        end
    end
    return nil
end

function Shared.AddSpellToGroupList(spellList, spellID)
    if type(spellList) ~= "table" or not Shared.IsUsableSpellID(spellID) then
        return nil
    end
    Shared.RemoveSpellFromGroupList(spellList, spellID)
    spellList[#spellList + 1] = spellID
    return spellID
end

function Shared.InsertSpellInGroupList(spellList, spellID, insertIndex)
    if type(spellList) ~= "table" or not Shared.IsUsableSpellID(spellID) then
        return nil
    end
    local previousIndex
    for i = #spellList, 1, -1 do
        if AreEquivalentSpellIDs(spellList[i], spellID) then
            previousIndex = i
            table.remove(spellList, i)
            break
        end
    end
    insertIndex = tonumber(insertIndex) or (#spellList + 1)
    if previousIndex and previousIndex < insertIndex then
        insertIndex = insertIndex - 1
    end
    insertIndex = math.max(1, math.min(insertIndex, #spellList + 1))
    table.insert(spellList, insertIndex, spellID)
    return spellID
end

local function GetOverrideStorageKey(spellID, normalizeToBase)
    if API.GetBuffOverrideStorageKey then
        return API:GetBuffOverrideStorageKey(spellID)
    end
    if not Shared.IsUsableSpellID(spellID) then
        return nil
    end
    local baseID = normalizeToBase and normalizeToBase(spellID)
    return Shared.IsUsableSpellID(baseID) and baseID or spellID
end

function Shared.EnsureResolvedOverrideEntry(overrideMap, spellID, normalizeToBase)
    if type(overrideMap) ~= "table" or not Shared.IsUsableSpellID(spellID) then
        return nil
    end
    if API.EnsureBuffOverrideEntry then
        return API:EnsureBuffOverrideEntry(overrideMap, spellID)
    end
    local storageKey = GetOverrideStorageKey(spellID, normalizeToBase)
    if not Shared.IsUsableSpellID(storageKey) then
        return nil
    end
    if type(overrideMap[storageKey]) ~= "table" then
        overrideMap[storageKey] = {}
    end
    return overrideMap[storageKey]
end

function Shared.GetMergedOverrideEntry(overrideMap, spellID)
    if API.GetMergedBuffOverrideEntry then
        return API:GetMergedBuffOverrideEntry(overrideMap, spellID)
    end
    return nil
end

function Shared.ExtractMergedOverrideEntry(overrideMap, spellID)
    if API.ExtractMergedBuffOverrideEntry then
        return API:ExtractMergedBuffOverrideEntry(overrideMap, spellID)
    end
    return nil
end

function Shared.StoreMergedOverrideEntry(overrideMap, spellID, incoming, normalizeToBase)
    if type(overrideMap) ~= "table" or type(incoming) ~= "table" or not Shared.IsUsableSpellID(spellID) then
        return
    end
    if API.StoreMergedBuffOverrideEntry then
        API:StoreMergedBuffOverrideEntry(overrideMap, spellID, incoming)
        return
    end
    local storageKey = GetOverrideStorageKey(spellID, normalizeToBase)
    if Shared.IsUsableSpellID(storageKey) then
        overrideMap[storageKey] = incoming
    end
end

function Shared.CreateRightPanelManager(rightPanel, placeholder, destroyFrame)
    local rightContentFrame = nil
    local rightScrollFrame = nil
    local rightPanelDropdowns = {}

    local function CloseDropdownMenus()
        if UI and UI.CloseAllDropdownMenus then
            UI.CloseAllDropdownMenus()
        end
        for _, dropdown in ipairs(rightPanelDropdowns) do
            if dropdown and dropdown.CloseMenu then
                dropdown:CloseMenu()
            end
        end
    end

    local function Reset(showPlaceholder)
        CloseDropdownMenus()
        table.wipe(rightPanelDropdowns)
        if rightContentFrame then
            destroyFrame(rightContentFrame)
            rightContentFrame = nil
        end
        if rightScrollFrame then
            destroyFrame(rightScrollFrame)
            rightScrollFrame = nil
        end
        placeholder:SetShown(showPlaceholder)
    end

    return {
        SpellScroll = function(key)
            if rightContentFrame and rightContentFrame.spellKey == key then
                return rightScrollFrame:GetVerticalScroll()
            end
        end,
        RegisterDropdown = function(dropdown)
            if dropdown then
                rightPanelDropdowns[#rightPanelDropdowns + 1] = dropdown
            end
            return dropdown
        end,
        CreateScrollContent = function(minHeight, reuseContent)
            -- Opt-in callers build inside child frames and keep the scroll geometry intact.
            if reuseContent and rightScrollFrame and rightContentFrame then
                CloseDropdownMenus()
                table.wipe(rightPanelDropdowns)
                UI.ClearChildren(rightContentFrame)
                return rightScrollFrame, rightContentFrame
            end
            Reset(false)

            local sf = CreateFrame("ScrollFrame", nil, rightPanel, "ScrollFrameTemplate")
            UI.StyleScrollBar(sf)
            sf:SetAllPoints()
            sf:Show()
            sf:HookScript("OnVerticalScroll", CloseDropdownMenus)
            sf:HookScript("OnHide", CloseDropdownMenus)
            rightScrollFrame = sf

            local rc = CreateFrame("Frame", nil, sf)
            rc:SetWidth(sf:GetWidth() > 0 and sf:GetWidth() - 20 or 400)
            rc:SetHeight(minHeight or 400)
            sf:SetScrollChild(rc)
            -- Tabs can be built before their anchored width is available.
            local function UpdateContentWidth()
                local width = sf:GetWidth()
                if width > 20 then
                    rc:SetWidth(width - 20)
                end
            end
            sf:HookScript("OnSizeChanged", UpdateContentWidth)
            sf:HookScript("OnShow", UpdateContentWidth)
            UpdateContentWidth()
            rc:Show()
            rightContentFrame = rc
            return sf, rc
        end,
        Clear = function()
            Reset(true)
        end,
        CloseDropdownMenus = CloseDropdownMenus,
    }
end

function Shared.CreateDragDropController(config)
    local dragState = {
        active = false,
        spellID = nil,
        sourceGroup = nil,
        dragFrame = nil,
    }
    local dropTargets = config.editor.targets
    local dragFrameCache = nil
    local insertMarker = nil

    local function HideInsertMarker()
        if insertMarker then insertMarker:Hide() end
    end

    local function HideHighlights()
        for _, target in ipairs(dropTargets) do
            if target.frame.highlight then
                target.frame.highlight:Hide()
            end
        end
        HideInsertMarker()
    end

    local function GetOrCreateInsertMarker()
        if insertMarker then return insertMarker end
        insertMarker = CreateFrame("Frame", nil, UIParent)
        insertMarker:SetHeight(2)
        insertMarker:SetFrameStrata("TOOLTIP")
        local line = insertMarker:CreateTexture(nil, "OVERLAY")
        line:SetAllPoints()
        line:SetColorTexture(1, 0.82, 0, 1)
        insertMarker.line = line
        local left = insertMarker:CreateTexture(nil, "OVERLAY")
        left:SetSize(6, 6)
        left:SetPoint("CENTER", insertMarker, "LEFT")
        left:SetColorTexture(1, 0.82, 0, 1)
        insertMarker.firstCap = left
        local right = insertMarker:CreateTexture(nil, "OVERLAY")
        right:SetSize(6, 6)
        right:SetPoint("CENTER", insertMarker, "RIGHT")
        right:SetColorTexture(1, 0.82, 0, 1)
        insertMarker.secondCap = right
        return insertMarker
    end

    local function Accepts(target)
        if not target.frame:IsVisible() then return false end
        if target.owner ~= config then
            return config.canTransfer(dragState.spellID, dragState.sourceGroup, target.groupIndex)
        end
        return not target.canDrop or target.canDrop(dragState.spellID, dragState.sourceGroup)
    end

    local function FindHoveredTarget()
        local fallback
        local insertionFallback
        local hasHorizontalTargets = false
        for _, target in ipairs(dropTargets) do
            local isValid = Accepts(target)
            if isValid and target.frame:IsMouseOver() then
                if (target.splitInsertion or target.horizontalInsertion) and target.insertIndex then
                    local cursorX, cursorY = GetCursorPosition()
                    local centerX, centerY = target.frame:GetCenter()
                    local before
                    if target.horizontalInsertion then
                        before = (cursorX / UIParent:GetEffectiveScale()) < (centerX or 0)
                    else
                        before = (cursorY / UIParent:GetEffectiveScale()) >= (centerY or 0)
                    end
                    target.resolvedInsertIndex = target.insertIndex + (before and 0 or 1)
                    target.markerAfter = not before
                    return target
                end
                if target.showInsertion and target.insertIndex then
                    insertionFallback = insertionFallback or target
                end
                fallback = fallback or target
            end
            if isValid and target.horizontalInsertion then
                hasHorizontalTargets = true
            end
        end

        -- Icon spacing is part of the horizontal drop lane. Resolve gaps to the
        -- nearest icon instead of treating them as an append-to-end drop.
        if fallback and hasHorizontalTargets then
            local cursorX, cursorY = GetCursorPosition()
            local scale = UIParent:GetEffectiveScale()
            cursorX, cursorY = cursorX / scale, cursorY / scale
            local nearest, nearestDistance
            for _, target in ipairs(dropTargets) do
                local isValid = Accepts(target)
                if isValid and target.highlightFrame == fallback.frame then
                    local centerX, centerY = target.frame:GetCenter()
                    local height = target.frame:GetHeight() or 0
                    if centerX and centerY and math.abs(cursorY - centerY) <= (height / 2 + 8) then
                        local distance = math.abs(cursorX - centerX)
                        if not nearestDistance or distance < nearestDistance then
                            nearest, nearestDistance = target, distance
                        end
                    end
                end
            end
            if nearest then
                local centerX = nearest.frame:GetCenter()
                local before = cursorX < (centerX or 0)
                nearest.resolvedInsertIndex = nearest.insertIndex + (before and 0 or 1)
                nearest.markerAfter = not before
                return nearest
            end
        end
        return insertionFallback or fallback
    end

    local function UpdateTargetVisuals(target)
        local highlightFrame = target and (target.highlightFrame or target.frame)
        for _, candidate in ipairs(dropTargets) do
            if candidate.frame.highlight then
                candidate.frame.highlight:SetShown(candidate.frame == highlightFrame)
            end
        end

        local label = target and target.label
        if type(label) == "function" then
            label = label(dragState.sourceGroup, dragState.spellID)
        end
        if dragFrameCache and dragFrameCache.destination then
            dragFrameCache.destination:SetText(label or "")
            dragFrameCache.destination:SetShown(label ~= nil)
        end

        if not target or not target.showInsertion then
            HideInsertMarker()
            return
        end

        local marker = GetOrCreateInsertMarker()
        marker:ClearAllPoints()
        marker.firstCap:ClearAllPoints()
        marker.secondCap:ClearAllPoints()
        if target.horizontalInsertion then
            marker:ClearAllPoints()
            marker:SetWidth(2)
            local point = target.markerAfter and "RIGHT" or "LEFT"
            marker:SetPoint("TOP", target.frame, "TOP" .. point, 0, 0)
            marker:SetPoint("BOTTOM", target.frame, "BOTTOM" .. point, 0, 0)
            marker.firstCap:SetPoint("CENTER", marker, "TOP")
            marker.secondCap:SetPoint("CENTER", marker, "BOTTOM")
        else
            marker:SetHeight(2)
            local point = target.markerAfter and "BOTTOM" or "TOP"
            marker:SetPoint("TOPLEFT", target.frame, point .. "LEFT", 0, 1)
            marker:SetPoint("TOPRIGHT", target.frame, point .. "RIGHT", 0, 1)
            marker.firstCap:SetPoint("CENTER", marker, "LEFT")
            marker.secondCap:SetPoint("CENTER", marker, "RIGHT")
        end
        marker:Show()
    end

    local function GetOrCreateDragFrame(spellID)
        if not dragFrameCache then
            dragFrameCache = CreateFrame("Frame", nil, UIParent)
            dragFrameCache:SetSize(28, 28)
            dragFrameCache:SetFrameStrata("TOOLTIP")
            local icon = dragFrameCache:CreateTexture(nil, "ARTWORK")
            icon:SetAllPoints()
            dragFrameCache.icon = icon
            local destination = dragFrameCache:CreateFontString(nil, "OVERLAY", "CDM_Font12")
            destination:SetPoint("TOPLEFT", dragFrameCache, "BOTTOMRIGHT", 6, -3)
            destination:SetJustifyH("LEFT")
            destination:SetTextColor(1, 0.82, 0)
            destination:SetShadowColor(0, 0, 0, 1)
            destination:SetShadowOffset(1, -1)
            dragFrameCache.destination = destination
            dragFrameCache:SetAlpha(0.8)
        end
        local tex
        local trinketSlot = CDM_C.GetTrinketSlotFromSentinel and CDM_C.GetTrinketSlotFromSentinel(spellID)
            or CDM_C.GetNativeTrinketSlotFromSentinel and CDM_C.GetNativeTrinketSlotFromSentinel(spellID)
        if trinketSlot then
            local itemID = GetInventoryItemID("player", trinketSlot)
            tex = itemID and C_Item.GetItemIconByID(itemID)
        else
            tex = C_Spell.GetSpellTexture(Shared.GetDisplaySpellID(spellID))
        end
        if tex then
            dragFrameCache.icon:SetTexture(tex)
        else
            dragFrameCache.icon:SetColorTexture(0.3, 0.3, 0.3)
        end
        CDM_C.ApplyIconTexCoord(dragFrameCache.icon, CDM_C.GetEffectiveZoomAmount())
        return dragFrameCache
    end

    return {
        RegisterDropTarget = function(frame, groupIndex, options)
            options = options or {}
            dropTargets[#dropTargets + 1] = {
                owner = config,
                frame = frame,
                groupIndex = groupIndex,
                label = options.label,
                insertIndex = options.insertIndex,
                showInsertion = options.showInsertion,
                splitInsertion = options.splitInsertion,
                horizontalInsertion = options.horizontalInsertion,
                highlightFrame = options.highlightFrame,
                canDrop = options.canDrop,
            }
        end,
        ClearDropTargets = function()
            for i = #dropTargets, 1, -1 do
                if dropTargets[i].owner == config then table.remove(dropTargets, i) end
            end
        end,
        StartDrag = function(spellID, sourceGroup, sourceFrame)
            if dragState.active then return end
            dragState.active = true
            dragState.spellID = spellID
            dragState.sourceGroup = sourceGroup
            dragState.sourceFrame = sourceFrame
            if sourceFrame then
                dragState.sourceAlpha = sourceFrame:GetAlpha()
                sourceFrame:SetAlpha(0.35)
            end

            local df = GetOrCreateDragFrame(spellID)
            dragState.dragFrame = df
            df:Show()
            local cachedScale = UIParent:GetEffectiveScale()
            df:SetScript("OnUpdate", function()
                local x, y = GetCursorPosition()
                df:ClearAllPoints()
                df:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x / cachedScale, y / cachedScale)
                UpdateTargetVisuals(FindHoveredTarget())
            end)
        end,
        EndDrag = function()
            if not dragState.active then return end

            local spellID = dragState.spellID
            local sourceGroup = dragState.sourceGroup

            if dragState.dragFrame then
                dragState.dragFrame:SetScript("OnUpdate", nil)
                dragState.dragFrame:Hide()
                dragState.dragFrame = nil
            end

            local target = FindHoveredTarget()
            local targetGroupIndex = target and target.groupIndex or nil
            local targetInsertIndex = target and (target.resolvedInsertIndex or target.insertIndex) or nil
            local hitDropTarget = target ~= nil

            HideHighlights()

            dragState.active = false
            dragState.spellID = nil
            dragState.sourceGroup = nil
            if dragState.sourceFrame then
                dragState.sourceFrame:SetAlpha(dragState.sourceAlpha or 1)
            end
            dragState.sourceFrame = nil
            dragState.sourceAlpha = nil

            if target and target.owner ~= config then
                config.transfer(spellID, sourceGroup, targetGroupIndex, targetInsertIndex)
            elseif config.onDrop then
                config.onDrop(spellID, sourceGroup, targetGroupIndex, hitDropTarget, targetInsertIndex)
            end
        end,
        CancelDrag = function()
            if not dragState.active then return end
            if dragState.dragFrame then
                dragState.dragFrame:SetScript("OnUpdate", nil)
                dragState.dragFrame:Hide()
                dragState.dragFrame = nil
            end
            HideHighlights()
            if dragState.sourceFrame then
                dragState.sourceFrame:SetAlpha(dragState.sourceAlpha or 1)
            end
            dragState.active = false
            dragState.spellID = nil
            dragState.sourceGroup = nil
            dragState.sourceFrame = nil
            dragState.sourceAlpha = nil
        end,
    }
end

local HEADER_SCROLL_LEFT_PAD = 54
local GROUP_ROW_W = 226
local HEADER_GROUP_H = 28
local DELETE_BUTTON_WIDTH = 16
local DELETE_BUTTON_INSET = 6
local HEADER_CHEVRON_W = 18
local HEADER_NAME_X = 6
local HEADER_FADE_ALPHA = 0.18
local GUIDE_X = 9
local GROUP_ICON_INDENT = 16
local SPELL_ROW_INSET = 1
local SPELL_ROW_PAD = 8
local SPELL_ROW_H = 32
local SPELL_ICON_SIZE = 28

local SELECTED_ROW_BG_COLOR = { 0.8, 0.8, 0.8, 0.13 }
local DELETE_IDLE_COLOR = { 0.5, 0.5, 0.5, 1 }
local DELETE_HOVER_COLOR = { 1, 0.267, 0.267, 1 }

local function CreateSelectionBackground(frame)
    local bg = frame:CreateTexture(nil, "BACKGROUND", nil, 1)
    bg:SetAllPoints()
    bg:SetColorTexture(unpack(SELECTED_ROW_BG_COLOR))
    bg:Hide()
    return bg
end

local function CreateHeaderChevron(frame, gold)
    local arrow = frame:CreateTexture(nil, "OVERLAY")
    arrow:SetTexture("Interface\\AddOns\\CDM\\Media\\Textures\\RightArrow")
    arrow:SetSize(12, 12)
    arrow:SetPoint("CENTER")
    local chevron = {}
    function chevron.SetExpanded(expanded)
        if expanded then
            arrow:SetTexCoord(0, 1, 1, 1, 0, 0, 1, 0)
        else
            arrow:SetTexCoord(0, 1, 0, 1)
        end
    end
    function chevron.SetBrightness(value)
        if gold then
            arrow:SetVertexColor(value, value * 0.82, 0, 1)
        else
            arrow:SetVertexColor(value, value, value, 1)
        end
    end
    return chevron
end

Shared.GROUP_ROW_W = GROUP_ROW_W
Shared.CreateHeaderChevron = CreateHeaderChevron
Shared.CreateSelectionBackground = CreateSelectionBackground
Shared.SPELL_ICON_SIZE = SPELL_ICON_SIZE
Shared.SPELL_ROW_PAD = SPELL_ROW_PAD
Shared.GROUP_HEADER_H = HEADER_GROUP_H
Shared.GROUP_GAP = 8
Shared.CUSTOM_GROUP_GAP = 6
Shared.SPELL_ROW_H = SPELL_ROW_H
Shared.SPELL_ROW_INSET = SPELL_ROW_INSET

-- Grey cross that turns red on hover, so destructive buttons stay out of the
-- way until the cursor is on them.
function Shared.StyleQuietDeleteButton(button, iconSize, tooltipText)
    local icon = UI.ApplyCrossIcon(button)
    icon:SetSize(iconSize, iconSize)
    icon:SetVertexColor(unpack(DELETE_IDLE_COLOR))
    button:SetScript("OnEnter", function(self)
        icon:SetVertexColor(unpack(DELETE_HOVER_COLOR))
        if tooltipText then
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(tooltipText)
            GameTooltip:Show()
        end
    end)
    button:SetScript("OnLeave", function()
        icon:SetVertexColor(unpack(DELETE_IDLE_COLOR))
        if tooltipText then GameTooltip:Hide() end
    end)
    return icon
end

-- Expansion is sparse (nil means open), so shift it explicitly alongside the dense group list.
function Shared.MoveGroup(groups, expanded, from, to)
    local step = from < to and 1 or -1
    local state = expanded[from]
    for i = from, to - step, step do expanded[i] = expanded[i + step] end
    expanded[to] = state
    table.insert(groups, to, table.remove(groups, from))
    return function(index)
        if index == from then return to end
        if index and index >= math.min(from, to) and index <= math.max(from, to) then
            return index - step
        end
        return index
    end
end

function Shared.CreateGroupDrag(section, scroll, move)
    local headers = {}
    local line = section:CreateTexture(nil, "OVERLAY")
    line:SetSize(GROUP_ROW_W, 2)
    line:SetColorTexture(1, 0.82, 0)
    line:Hide()
    local source, target

    local function Update(_, elapsed)
        target = nil
        line:Hide()
        if not scroll:IsMouseOver() then return end
        local _, y = GetCursorPosition()
        y = y / section:GetEffectiveScale()
        if elapsed then
            local direction = y > scroll:GetTop() - 20 and -1 or y < scroll:GetBottom() + 20 and 1 or 0
            if direction ~= 0 then
                local offset = scroll:GetVerticalScroll() + direction * elapsed * 300
                scroll:SetVerticalScroll(math.max(0, math.min(scroll:GetVerticalScrollRange(), offset)))
            end
        end
        if y > section:GetTop() or y < section:GetBottom() then return end
        local slot = 1
        for i, row in ipairs(headers) do
            if y > (row:GetTop() + row:GetBottom()) / 2 then break end
            slot = i + 1
        end
        target = slot > source and slot - 1 or slot
        if target == source then return end
        line:ClearAllPoints()
        if headers[slot] then
            line:SetPoint("TOPLEFT", headers[slot], "TOPLEFT", 0, slot == 1 and 0 or 5)
        else
            line:SetPoint("BOTTOMLEFT", section, "BOTTOMLEFT", HEADER_SCROLL_LEFT_PAD, 3)
        end
        line:Show()
    end

    local function Cancel(button)
        button:SetScript("OnUpdate", nil)
        button:GetParent():SetAlpha(1)
        source, target = nil, nil
        line:Hide()
    end

    return function(header, index)
        if index == 1 then table.wipe(headers) end
        headers[index] = header.row
        local button = header.selectBtn
        button:SetScript("OnDragStart", function()
            source = index
            header.row:SetAlpha(0.5)
            button:SetScript("OnUpdate", Update)
        end)
        button:SetScript("OnDragStop", function()
            if source ~= index then return end
            Update(button)
            local to = target
            Cancel(button)
            if to and to ~= index then move(index, to) end
        end)
        button:SetScript("OnHide", function()
            if source == index then Cancel(button) end
        end)
    end
end

local function CreateGroupLine(parent, vertical, alpha, startAlpha)
    local line = parent:CreateTexture(nil, "ARTWORK")
    UI.SetPixelLine(line, vertical)
    local r, g, b = 0.35, 0.35, 0.38
    if startAlpha then
        line:SetColorTexture(1, 1, 1, 1)
        line:SetGradient(vertical and "VERTICAL" or "HORIZONTAL", CreateColor(r, g, b, startAlpha), CreateColor(r, g, b, alpha))
    else
        line:SetColorTexture(r, g, b, alpha)
    end
    return line
end

function Shared.CreateExpandableHeader(parent)
    local row = CreateFrame("Frame", nil, parent)
    row:SetSize(GROUP_ROW_W, HEADER_GROUP_H)
    local fade = row:CreateTexture(nil, "BACKGROUND")
    fade:SetPoint("TOPLEFT", row, "TOPLEFT", -HEADER_CHEVRON_W / 2, -2)
    fade:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 2)
    fade:SetTexture([[Interface\AddOns\CDM\Media\Textures\SidebarSelectionGradient.tga]])
    -- Map the texture's opaque top edge to the right of the header.
    fade:SetTexCoord(0, 1, 1, 1, 0, 0, 1, 0)
    fade:SetAlpha(HEADER_FADE_ALPHA)

    local right = CreateGroupLine(row, true, 0.75)
    right:SetPoint("TOPRIGHT", fade, "TOPRIGHT")
    right:SetPoint("BOTTOMRIGHT", fade, "BOTTOMRIGHT")
    for _, edge in ipairs({ "TOP", "BOTTOM" }) do
        local line = CreateGroupLine(row, false, 0.75, 0)
        line:SetPoint(edge .. "LEFT", fade, edge .. "LEFT")
        line:SetPoint(edge .. "RIGHT", right, edge .. "LEFT")
    end

    local nameText = row:CreateFontString(nil, "OVERLAY", "CDM_Font14")
    nameText:SetJustifyH("LEFT")
    nameText:SetWordWrap(false)

    local expandBtn = CreateFrame("Button", nil, row)
    expandBtn:SetPoint("TOPRIGHT", row, "TOPLEFT")
    expandBtn:SetPoint("BOTTOMRIGHT", row, "BOTTOMLEFT")
    expandBtn:SetWidth(HEADER_CHEVRON_W)
    local chevron = CreateHeaderChevron(expandBtn, true)
    chevron.SetBrightness(1)

    local deleteBtn = CreateFrame("Button", nil, row)
    deleteBtn:SetPoint("TOPRIGHT", -SPELL_ROW_INSET - DELETE_BUTTON_INSET, 0)
    deleteBtn:SetPoint("BOTTOMRIGHT", -SPELL_ROW_INSET - DELETE_BUTTON_INSET, 0)
    deleteBtn:SetWidth(DELETE_BUTTON_WIDTH)
    Shared.StyleQuietDeleteButton(deleteBtn, 20, L["Delete Group"])

    local selectBtn = CreateFrame("Button", nil, row)
    selectBtn:SetPoint("TOPLEFT")
    selectBtn:SetPoint("BOTTOMRIGHT", deleteBtn, "BOTTOMLEFT")
    selectBtn:RegisterForClicks("LeftButtonUp")
    selectBtn:RegisterForDrag("LeftButton")

    local badge = row:CreateFontString(nil, "OVERLAY", "CDM_Font12")
    badge:SetText(L["BUFF"])
    badge:SetTextColor(0, 1, 1)
    badge:SetPoint("RIGHT", deleteBtn, "LEFT", -5, 0)

    UI.SetTextWhite(nameText)
    selectBtn:SetScript("OnEnter", function() fade:SetAlpha(0.24) end)
    selectBtn:SetScript("OnLeave", function() fade:SetAlpha(HEADER_FADE_ALPHA) end)

    return {
        row = row,
        badge = badge,
        nameText = nameText,
        deleteBtn = deleteBtn,
        selectBtn = selectBtn,
        expandBtn = expandBtn,
        chevron = chevron,
    }
end

function Shared.ConfigureExpandableHeader(header, yOff, isExpanded, displayName, isBuff)
    header.row:ClearAllPoints()
    header.row:SetPoint("TOPLEFT", HEADER_SCROLL_LEFT_PAD, yOff)
    header.chevron.SetExpanded(isExpanded)
    header.badge:SetShown(isBuff)

    local right = isBuff and header.badge or header.deleteBtn
    local name = header.nameText
    name:ClearAllPoints()
    name:SetPoint("LEFT", HEADER_NAME_X, 0)
    name:SetPoint("RIGHT", right, "LEFT", -6, 0)
    name:SetText(displayName)
end

function Shared.SetSpellRowSelected(widget, isSelected)
    widget.updateHover()
    widget.selectedBg:SetShown(isSelected and true or false)
end

function Shared.SetupRenameEditBox(headerRow, bgLeft, rightAnchor, nameText, currentName, onCommit, onCancel)
    nameText:Hide()
    local editBox = UI.CreateEditBox(headerRow)
    editBox:SetPoint("LEFT", bgLeft, "LEFT", 4, 0)
    editBox:SetPoint("RIGHT", rightAnchor, "LEFT", -4, 0)
    editBox:SetHeight(18)
    editBox:SetTextInsets(4, 4, 0, 0)
    editBox:SetText(currentName)
    editBox:SetAutoFocus(true)
    editBox:HighlightText()
    editBox:SetFrameLevel(headerRow:GetFrameLevel() + 3)

    local committed = false
    local function DoCommit(self)
        if committed then return end
        committed = true
        local newName = self:GetText()
        self:SetScript("OnEditFocusLost", nil)
        self:Hide()
        if newName and newName ~= "" then
            onCommit(newName)
        else
            onCancel()
        end
    end
    editBox:SetScript("OnEnterPressed", DoCommit)
    editBox:SetScript("OnEscapePressed", function(self)
        if committed then return end
        committed = true
        self:SetScript("OnEditFocusLost", nil)
        self:Hide()
        onCancel()
    end)
    editBox:SetScript("OnEditFocusLost", DoCommit)
    return editBox
end

function Shared.AddGroupCopyActions(rootDescription, onDuplicate, onCopyToSpec)
    rootDescription:CreateButton(L["Duplicate"], onDuplicate)
    local copyMenu = rootDescription:CreateButton(L["Copy to"])
    for _, classInfo in ipairs(CLASS_LIST) do
        local color = RAID_CLASS_COLORS[classInfo.classTag]
        local coloredName = color and color:WrapTextInColorCode(classInfo.className) or classInfo.className
        local classMenu = copyMenu:CreateButton(coloredName)
        local specs = CLASS_SPECS[classInfo.classTag]
        if specs then
            for _, specInfo in ipairs(specs) do
                classMenu:CreateButton(specInfo.specName, function()
                    onCopyToSpec(specInfo.specID)
                end)
            end
        end
    end
end

function Shared.GetConfiguredBorderColor()
    if Runtime.GetConfiguredBorderColor then
        return Runtime.GetConfiguredBorderColor()
    end
    return 0, 0, 0, 1
end

function Shared.ApplyConfiguredBorderColor(borderFrame)
    if not (borderFrame and borderFrame.SetBackdropBorderColor) then return end
    local r, g, b, a = Shared.GetConfiguredBorderColor()
    borderFrame:SetBackdropBorderColor(r, g, b, a)
end

function Shared.RenderSpellPicker(config)
    local _, rc = config.createRightScrollContent(config.minHeight or 400)

    local header = rc:CreateFontString(nil, "ARTWORK", "CDM_Font18")
    header:SetPoint("TOPLEFT", 0, 0)
    header:SetText(config.headerText)
    header:SetTextColor(config.headerColor.r, config.headerColor.g, config.headerColor.b, 1)

    if config.isCacheMissing then
        local msg = rc:CreateFontString(nil, "OVERLAY", "CDM_Font14")
        msg:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -20)
        msg:SetText(config.cacheMissingText)
        UI.SetTextMuted(msg)
    elseif #(config.spells or EMPTY_KEYS) == 0 then
        local msg = rc:CreateFontString(nil, "OVERLAY", "CDM_Font14")
        msg:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -20)
        msg:SetText(config.emptyText)
        UI.SetTextMuted(msg)
    else
        local yOff = -34
        for _, entry in ipairs(config.spells) do
            local row = CreateFrame("Button", nil, rc)
            row:SetSize(300, 30)
            row:SetPoint("TOPLEFT", 0, yOff)

            local iconTex = row:CreateTexture(nil, "ARTWORK")
            iconTex:SetSize(24, 24)
            iconTex:SetPoint("LEFT", 0, 0)
            if entry.icon then
                iconTex:SetTexture(entry.icon)
            end

            local label = row:CreateFontString(nil, "OVERLAY", "CDM_Font14")
            label:SetPoint("LEFT", iconTex, "RIGHT", 6, 0)
            label:SetPoint("RIGHT", row, "RIGHT", 0, 0)
            label:SetJustifyH("LEFT")
            if config.currentSpecID == config.playerSpecID and entry.isKnown == false then
                label:SetTextColor(0.5, 0.5, 0.5, 1)
            end
            label:SetText(entry.name)

            local sid = entry.spellID
            local cdID = entry.cdID
            row:SetScript("OnClick", function()
                config.onSelect(sid, cdID)
            end)

            yOff = yOff - 30
        end

        rc:SetHeight(math.abs(yOff) + 10)
    end

    local doneBtn = UI.CreateTextButton(rc)
    doneBtn:SetSize(80, 22)
    doneBtn:SetPoint("TOPRIGHT", rc, "TOPRIGHT", 0, 0)
    doneBtn:SetText(config.doneText or "Back")
    doneBtn:SetScript("OnClick", config.onDone)

    return rc
end

Shared.LEFT_INSET = 35
Shared.LEFT_WIDTH = 240
Shared.SCROLL_LEFT_PAD = 54
Shared.RIGHT_X = 35 + 240 + 40
Shared.SLIDER_LABEL_W = 120
Shared.SLIDER_W = 200

function Shared.DestroyFrame(frame)
    if not frame then return end
    frame:Hide()
    frame:SetParent(nil)
end

function Shared.CreateSlider(parent, label, minVal, maxVal, currentVal, onChange)
    return UI.CreateModernSlider(parent, label, minVal, maxVal, currentVal, onChange, Shared.SLIDER_LABEL_W, Shared.SLIDER_W)
end

function Shared.SaveVisualRefresh(scope)
    API:Refresh(scope)
end

function Shared.BuildStackThresholdWidgets(rc, yOff, cfg)
    local ov = cfg.existingOv or {}
    local function write(key, value)
        local entry = cfg.ensureOv()
        if entry then entry[key] = value end
        cfg.save()
    end
    local function writeColor(key, r, g, b)
        write(key, { r = r, g = g, b = b })
    end

    local enabled = ov.stackTextThresholdEnabled == true
    local checkbox = UI.CreateModernCheckbox(rc, L["Stack color"], enabled, function(checked)
        write("stackTextThresholdEnabled", checked or nil)
        if cfg.onToggle then cfg.onToggle() end
    end)
    checkbox:SetPoint("TOPLEFT", 0, yOff)
    yOff = yOff - 30
    if enabled then
        local threshold = ov.stackTextThreshold or 2
        local label = rc:CreateFontString(nil, "OVERLAY", "CDM_Font14")
        label:SetPoint("TOPLEFT", 0, yOff)
        label:SetText(L["Condition:"] .. " " .. L[">="])
        local input = UI.CreateEditBox(rc)
        input:SetSize(60, 22)
        input:SetPoint("LEFT", label, "RIGHT", 12, 0)
        input:SetNumeric(true)
        input:SetMaxLetters(7)
        input:SetText(tostring(threshold))
        input:SetScript("OnEditFocusLost", function(self)
            local value = math.max(1, math.floor(tonumber(self:GetText()) or threshold))
            self:SetText(tostring(value))
            if value == threshold then return end
            threshold = value
            write("stackTextThreshold", value)
        end)
        input:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
        input:SetScript("OnEscapePressed", function(self)
            self:SetText(tostring(threshold))
            self:ClearFocus()
        end)
        yOff = yOff - 30
        local colorLabel = rc:CreateFontString(nil, "OVERLAY", "CDM_Font14")
        colorLabel:SetPoint("TOPLEFT", 0, yOff)
        colorLabel:SetText(L["Threshold Color"])
        local picker = UI.CreateSimpleColorPicker(rc,
            ov.stackTextThresholdColor or { r = 1, g = 0, b = 0 },
            function(r, g, b) writeColor("stackTextThresholdColor", r, g, b) end, false)
        picker:SetPoint("LEFT", colorLabel, "RIGHT", 6, 0)
        yOff = yOff - 30
    end
    return yOff
end

function Shared.SpellScrollContent(manager, create, key)
    local scroll = manager.SpellScroll(key)
    local sf, rc = create(700)
    rc.spellKey = key
    if scroll and scroll > 0 then
        C_Timer.After(0, function()
            if sf:IsVisible() then sf:SetVerticalScroll(math.min(scroll, sf:GetVerticalScrollRange())) end
        end)
    end
    return rc
end

local collapsed = { text = true, alerts = true }

local function Sections(ov, buff, spec, id, trinket)
    ov = ov or EMPTY_KEYS
    local general = ov.customIcon or ov.ignoreRange or (trinket and ov.suppressGCD == false)
        or (not trinket and ov.suppressGCD) or ov.hideVisuals or ov.placeholder or ov.hidePlaceholder
        or (buff and API:GetSpellBorderColor(spec, id))
    local aura = ov.replaceBuffCooldownID or ov.replaceBuffSpellID or ov.showAuraOverlay
    local glow = ov.glowState or ov.glowColorOverride or ov.glowTypeOverride
        or (buff and (API:GetSpellGlowEnabled(spec, id) or API:GetSpellStackGlow(spec, id)
            or API:GetSpellGlowType(spec, id) or API:GetSpellGlowColor(spec, id)))
    local text = ov.textOverride or ov.customTextEnabled or ov.hideCooldown or ov.hideStacks
        or ov.stackTextShowSingle or ov.stackTextThresholdEnabled
    return general, aura, glow, text, ov.soundEnabled or ov.ttsEnabled
end

function Shared.SpellResetButton(parent, y, callback)
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(24, 24)
    button:SetPoint("TOPRIGHT", -2, y + 2)
    button:SetNormalTexture("Interface\\AddOns\\CDM\\Media\\Textures\\ResetIcon")
    local icon = button:GetNormalTexture()
    icon:SetAlpha(0.8)
    button:SetScript("OnEnter", function(self)
        icon:SetAlpha(1)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(L["Reset"])
        GameTooltip:Show()
    end)
    local function ClearHover(self)
        icon:SetAlpha(0.8)
        if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    end
    button:SetScript("OnLeave", ClearHover)
    button:SetScript("OnHide", ClearHover)
    button:SetScript("OnClick", function(self)
        ClearHover(self)
        callback()
    end)
    return button
end

function Shared.SpellChoice(rc, y, label, options, value, register, changed)
    local title = rc:CreateFontString(nil, "ARTWORK", "CDM_Font14")
    title:SetPoint("TOPLEFT", 0, y - 5)
    title:SetText(label)
    local dropdown = register(UI.CreateDropdown(rc))
    dropdown:SetSize(180, 23)
    dropdown:SetPoint("TOPLEFT", 122, y)
    dropdown:SetDefaultText(UI.GetOptionLabel(options, value, options[1].label))
    UI.SetupValueDropdown(dropdown, options, function() return value end, function(v, name)
        value = v
        dropdown:SetDefaultText(name)
        changed(v)
    end)
    return y - 32
end

function Shared.CreateSpellEditor(rc, y, icon, cfg)
    local panel = {}
    local id, spec, buff = cfg.id, cfg.spec, cfg.buff
    local labels = {}
    local textHost = CreateFrame("Frame", nil, icon)
    textHost:SetAllPoints()
    textHost:SetFrameLevel((icon.border or icon):GetFrameLevel() + 1)
    local timer = textHost:CreateFontString(nil, "OVERLAY")
    timer:SetPoint("CENTER")
    local count = textHost:CreateFontString(nil, "OVERLAY")
    local font = CDM_C.GetBaseFontPath() or _G["CDM_Font14"]:GetFont()
    local outline = CDM_C.ResolveOutlineFlags(Runtime.db.textFontOutline or "OUTLINE")
    local function Sample(fs, value, size, color)
        color = color or CDM_C.WHITE
        fs:SetFont(font, size, outline)
        fs:SetTextColor(color.r, color.g, color.b, color.a or 1)
        fs:SetText(value)
    end
    local function Preview(ov, glow)
        local d = cfg.defaults
        local text = ov.textOverride and ov or EMPTY_KEYS
        local prefix = buff and "count" or "charge"
        local function Value(key, fallback)
            return text[key] or d[key] or fallback
        end
        Sample(timer, ov.hideCooldown and "" or "8", Value("cooldownFontSize", 12), Value("cooldownColor"))
        local pos = Value(prefix .. "Position", "BOTTOMRIGHT")
        count:ClearAllPoints()
        count:SetPoint(pos, icon, pos, Value(prefix .. "OffsetX", 0), Value(prefix .. "OffsetY", 0))
        local countColor = Value(prefix .. "Color")
        if buff and ov.stackTextThresholdEnabled and (tonumber(ov.stackTextThreshold) or 2) <= 2 then
            countColor = ov.stackTextThresholdColor or { r = 1, g = 0, b = 0 }
        end
        Sample(count, ov.hideStacks and "" or "2", Value(prefix .. "FontSize", 15), countColor)
        if ov.customIcon and Runtime.ResolveBuffCustomIconTexture then
            local texture = Runtime.ResolveBuffCustomIconTexture(ov)
            if texture then icon.previewTexture:SetTexture(texture) end
        end
        if Runtime.Glow and icon:IsVisible() then
            local color = buff and API:GetSpellGlowColor(spec, id) or (ov.glowColorOverride and ov.glowColor)
            local kind = buff and API:GetSpellGlowType(spec, id) or (ov.glowTypeOverride and ov.glowType)
            Runtime.Glow:RequestBuffGlow(icon, not not (glow or (ov.showAuraOverlay and ov.auraGlowEnabled)),
                color, nil, kind)
        end
    end
    icon:HookScript("OnHide", function()
        if Runtime.Glow then Runtime.Glow:RequestBuffGlow(icon, false) end
    end)

    function panel.Update()
        local ov = cfg.read() or EMPTY_KEYS
        local general, aura, glow, text, alerts = Sections(ov, buff, spec, id, cfg.trinket)
        local active = { general = general, aura = aura, glow = glow, text = text, alerts = alerts }
        for key, header in pairs(labels) do
            header:SetText((collapsed[key] and "+  " or "-  ") .. header.title
                .. (active[key] and "  |cffffcf40*|r" or ""))
        end
        Preview(ov, glow)
    end
    icon:HookScript("OnShow", panel.Update)
    function panel.Save()
        cfg.save()
        panel.Update()
        cfg.queue()
    end
    function panel.Section(key, title, offset)
        local button = CreateFrame("Button", nil, rc)
        button:SetPoint("TOPLEFT", 0, offset)
        button:SetPoint("TOPRIGHT", -2, offset)
        button:SetHeight(31)
        local label = button:CreateFontString(nil, "ARTWORK", "CDM_Font18")
        label:SetPoint("LEFT")
        label:SetTextColor(1, 0.82, 0)
        label.title = title
        labels[key] = label
        button:SetScript("OnClick", function()
            collapsed[key] = not collapsed[key]
            cfg.refresh()
        end)
        button:SetScript("OnEnter", function() label:SetTextColor(1, 1, 1) end)
        button:SetScript("OnLeave", function() label:SetTextColor(1, 0.82, 0) end)
        return offset - 36, not collapsed[key]
    end

    local detail = rc:CreateFontString(nil, "ARTWORK", "CDM_Font12")
    detail:SetPoint("TOPLEFT", 0, y - 4)
    detail:SetText(cfg.itemLabel or (L["Spell ID:"] .. " " .. (cfg.displayID or id)))
    UI.SetTextMuted(detail)
    return panel, y - 28
end

function Shared.SpellGlowStyle(rc, y, kind, color, register, setType, setColor, refresh)
    local options = { { label = L["Inherit"] } }
    for _, opt in ipairs(UI.GlowTypeOptions) do options[#options + 1] = opt end
    y = Shared.SpellChoice(rc, y, L["Glow Type"], options, kind, register, setType)
    local label = rc:CreateFontString(nil, "ARTWORK", "CDM_Font14")
    label:SetPoint("TOPLEFT", 0, y - 3)
    label:SetText(L["Glow Color"])
    local reset = Shared.SpellResetButton(rc, y, function() setColor(nil) refresh() end)
    local function Update(active)
        reset:SetShown(not not active)
        label:SetAlpha(active and 1 or 0.6)
    end
    local picker = UI.CreateSimpleColorPicker(rc, color or Runtime.db.glowColor or CDM_C.WHITE, function(r, g, b)
        setColor({ r = r, g = g, b = b })
        Update(true)
    end, false, function() setColor(nil) Update(false) end, color ~= nil)
    picker:SetPoint("TOPLEFT", 122, y)
    Update(color)
    return y - 30
end

function Shared.BuildSpellAlerts(rc, yOff, existingOv, ensureOv, registerDropdown, save, refresh, cooldown)
    local soundChecked = existingOv and existingOv.soundEnabled or false
    local soundCheckbox = UI.CreateModernCheckbox(
        rc,
        L["Play Sound"],
        soundChecked,
        function(checked)
            local ov = ensureOv()
            if not ov then return end
            ov.soundEnabled = checked or nil
            if checked then
                ov.ttsEnabled = nil
                ov.ttsOnShow = nil
                ov.ttsOnHide = nil
                ov.ttsOnShowEnabled = nil
                ov.ttsOnHideEnabled = nil
                if not ov.soundOnShowEnabled and not ov.soundOnHideEnabled then
                    ov.soundOnShowEnabled = true
                end
            else
                ov.soundOnShow = nil
                ov.soundOnHide = nil
                ov.soundOnShowEnabled = nil
                ov.soundOnHideEnabled = nil
            end
            save()
            refresh()
        end
    )
    soundCheckbox:SetPoint("TOPLEFT", 0, yOff)
    yOff = yOff - 36

    if soundChecked then
        local ov = existingOv or {}

        local soundOnShowEnabled = ov.soundOnShowEnabled or false
        local soundOnShowCheckbox
        soundOnShowCheckbox = UI.CreateModernCheckbox(rc, cooldown and L["On Cooldown"] or L["On Show"], soundOnShowEnabled,
            function(checked)
                local o = ensureOv()
                if not o then return end
                if not checked and not o.soundOnHideEnabled then
                    soundOnShowCheckbox:SetChecked(true)
                    return
                end
                o.soundOnShowEnabled = checked
                if not checked then o.soundOnShow = nil end
                save()
                refresh()
            end
        )
        soundOnShowCheckbox:SetPoint("TOPLEFT", 20, yOff)
        yOff = yOff - 30

        if soundOnShowEnabled then
            local showDropdown = registerDropdown(
                UI.CreateDropdown(rc)
            )
            showDropdown:SetWidth(220)
            showDropdown:SetPoint("TOPLEFT", 26, yOff)
            showDropdown:SetDefaultText(ov.soundOnShow or L["None"])
            UI.SetupMediaDropdown(showDropdown, "sound",
                function() return ov.soundOnShow or "None" end,
                function(name)
                    local o = ensureOv()
                    local val = (name ~= "None") and name or nil
                    if o then o.soundOnShow = val end
                    ov.soundOnShow = val
                    showDropdown:SetDefaultText(name)
                    save()
                end
            )
            yOff = yOff - 40
        end

        local soundOnHideEnabled = ov.soundOnHideEnabled or false
        local soundOnHideCheckbox
        soundOnHideCheckbox = UI.CreateModernCheckbox(rc, cooldown and L["Ready"] or L["On Hide"], soundOnHideEnabled,
            function(checked)
                local o = ensureOv()
                if not o then return end
                if not checked and not o.soundOnShowEnabled then
                    soundOnHideCheckbox:SetChecked(true)
                    return
                end
                o.soundOnHideEnabled = checked
                if not checked then o.soundOnHide = nil end
                save()
                refresh()
            end
        )
        soundOnHideCheckbox:SetPoint("TOPLEFT", 20, yOff)
        yOff = yOff - 30

        if soundOnHideEnabled then
            local hideDropdown = registerDropdown(
                UI.CreateDropdown(rc)
            )
            hideDropdown:SetWidth(220)
            hideDropdown:SetPoint("TOPLEFT", 26, yOff)
            hideDropdown:SetDefaultText(ov.soundOnHide or L["None"])
            UI.SetupMediaDropdown(hideDropdown, "sound",
                function() return ov.soundOnHide or "None" end,
                function(name)
                    local o = ensureOv()
                    local val = (name ~= "None") and name or nil
                    if o then o.soundOnHide = val end
                    ov.soundOnHide = val
                    hideDropdown:SetDefaultText(name)
                    save()
                end
            )
            yOff = yOff - 40
        end
    end

    local ttsChecked = existingOv and existingOv.ttsEnabled or false
    local ttsCheckbox = UI.CreateModernCheckbox(
        rc,
        L["Text to Speech"],
        ttsChecked,
        function(checked)
            local ov = ensureOv()
            if not ov then return end
            ov.ttsEnabled = checked or nil
            if checked then
                ov.soundEnabled = nil
                ov.soundOnShow = nil
                ov.soundOnHide = nil
                ov.soundOnShowEnabled = nil
                ov.soundOnHideEnabled = nil
                if not ov.ttsOnShowEnabled and not ov.ttsOnHideEnabled then
                    ov.ttsOnShowEnabled = true
                end
            else
                ov.ttsOnShow = nil
                ov.ttsOnHide = nil
                ov.ttsOnShowEnabled = nil
                ov.ttsOnHideEnabled = nil
            end
            save()
            refresh()
        end
    )
    ttsCheckbox:SetPoint("TOPLEFT", 0, yOff)
    yOff = yOff - 36

    if ttsChecked then
        local ov = existingOv or {}

        local voiceBtn = UI.CreateTextButton(rc)
        voiceBtn:SetSize(120, 22)
        voiceBtn:SetText(L["Voice Settings"])
        voiceBtn:SetPoint("LEFT", ttsCheckbox, "LEFT", 200, 0)
        voiceBtn:SetScript("OnClick", function()
            if ChatConfigFrame then
                ChatConfigFrame:Show()
                if ChatConfigFrameChatTabManager and VOICE_WINDOW_ID then
                    ChatConfigFrameChatTabManager:UpdateSelection(VOICE_WINDOW_ID)
                end
            end
        end)

        local ttsOnShowEnabled = ov.ttsOnShowEnabled or false
        local ttsOnShowCheckbox
        ttsOnShowCheckbox = UI.CreateModernCheckbox(rc, cooldown and L["On Cooldown"] or L["On Show"], ttsOnShowEnabled,
            function(checked)
                local o = ensureOv()
                if not o then return end
                if not checked and not o.ttsOnHideEnabled then
                    ttsOnShowCheckbox:SetChecked(true)
                    return
                end
                o.ttsOnShowEnabled = checked or nil
                if not checked then o.ttsOnShow = nil end
                save()
                refresh()
            end
        )
        ttsOnShowCheckbox:SetPoint("TOPLEFT", 20, yOff)
        yOff = yOff - 30

        if ttsOnShowEnabled then
            local ttsShowBox = UI.CreateEditBox(rc)
            ttsShowBox:SetSize(140, 22)
            ttsShowBox:SetPoint("TOPLEFT", 26, yOff)
            ttsShowBox:SetMaxLetters(200)
            ttsShowBox:SetText(ov.ttsOnShow or "")
            ttsShowBox:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
            ttsShowBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
            ttsShowBox:SetScript("OnEditFocusLost", function(self)
                local o = ensureOv()
                local val = self:GetText()
                val = (val ~= "") and val or nil
                if o then o.ttsOnShow = val end
                ov.ttsOnShow = val
                save()
            end)
            local ttsShowHint = rc:CreateFontString(nil, "OVERLAY", "CDM_Font12")
            ttsShowHint:SetText(L["(empty = spell name)"])
            UI.SetTextMuted(ttsShowHint)
            ttsShowHint:SetPoint("LEFT", ttsShowBox, "RIGHT", 6, 0)
            yOff = yOff - 28
        end

        local ttsOnHideEnabled = ov.ttsOnHideEnabled or false
        local ttsOnHideCheckbox
        ttsOnHideCheckbox = UI.CreateModernCheckbox(rc, cooldown and L["Ready"] or L["On Hide"], ttsOnHideEnabled,
            function(checked)
                local o = ensureOv()
                if not o then return end
                if not checked and not o.ttsOnShowEnabled then
                    ttsOnHideCheckbox:SetChecked(true)
                    return
                end
                o.ttsOnHideEnabled = checked or nil
                if not checked then o.ttsOnHide = nil end
                save()
                refresh()
            end
        )
        ttsOnHideCheckbox:SetPoint("TOPLEFT", 20, yOff)
        yOff = yOff - 30

        if ttsOnHideEnabled then
            local ttsHideBox = UI.CreateEditBox(rc)
            ttsHideBox:SetSize(140, 22)
            ttsHideBox:SetPoint("TOPLEFT", 26, yOff)
            ttsHideBox:SetMaxLetters(200)
            ttsHideBox:SetText(ov.ttsOnHide or "")
            ttsHideBox:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
            ttsHideBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
            ttsHideBox:SetScript("OnEditFocusLost", function(self)
                local o = ensureOv()
                local val = self:GetText()
                val = (val ~= "") and val or nil
                if o then o.ttsOnHide = val end
                ov.ttsOnHide = val
                save()
            end)
            local ttsHideHint = rc:CreateFontString(nil, "OVERLAY", "CDM_Font12")
            ttsHideHint:SetText(L["(empty = spell name)"])
            UI.SetTextMuted(ttsHideHint)
            ttsHideHint:SetPoint("LEFT", ttsHideBox, "RIGHT", 6, 0)
            yOff = yOff - 28
        end
    end

    return yOff
end

function Shared.BuildTextOverrideWidgets(rc, y, cfg)
    local f, defaults = cfg.fields, cfg.defaults
    local ov = cfg.existingOv or EMPTY_KEYS
    local values = {}
    local resets = {}
    local function write(key, value)
        local entry = cfg.ensureOv()
        if not entry then return end
        -- Disabled legacy overrides can still have saved values. Don't reactivate
        -- those fields when the user changes just one setting.
        if not entry.textOverride then
            for _, field in pairs(f) do entry[field] = nil end
        end
        entry[key], values[key] = value, value
        entry.textOverride = nil
        for _, field in pairs(f) do
            if entry[field] ~= nil then entry.textOverride = true break end
        end
        resets[key](value ~= nil)
        cfg.save()
    end
    local function field(key, label, offset)
        local reset = Shared.SpellResetButton(rc, offset, function()
            write(key, nil)
            cfg.onToggle()
        end)
        resets[key] = function(active)
            reset:SetShown(active)
            label:SetAlpha(active and 1 or 0.6)
        end
        resets[key](values[key] ~= nil)
    end
    for _, key in pairs(f) do
        if ov.textOverride then values[key] = ov[key] end
    end
    local function slider(key, title, low, high, fallback)
        local control = UI.CreateModernSlider(rc, title, low, high, values[key] or defaults[key] or fallback,
            function(v) write(key, v) end, 112, 145)
        control:SetPoint("TOPLEFT", 0, y)
        field(key, control.Label, y - 10)
        y = y - 44
    end
    local function color(key, title)
        local label = rc:CreateFontString(nil, "ARTWORK", "CDM_Font14")
        label:SetPoint("TOPLEFT", 0, y - 3)
        label:SetText(title)
        local picker = UI.CreateSimpleColorPicker(rc, values[key] or defaults[key] or CDM_C.WHITE,
            function(r, g, b, a)
                write(key, { r = r, g = g, b = b, a = cfg.colorAlpha and (a or 1) or nil })
            end, cfg.colorAlpha, function() write(key, nil) end, values[key] ~= nil)
        picker:SetPoint("TOPLEFT", 122, y)
        field(key, label, y)
        y = y - 30
    end
    local stacks = f.chargeSize == "countFontSize"
    y = y - 10
    slider(f.cdSize, L["Cooldown Size"], 6, 32, 12)
    color(f.cdColor, L["Cooldown Color"])
    y = y - 10
    slider(f.chargeSize, stacks and L["Stack Size"] or L["Charge Size"], 6, 32, 15)
    color(f.chargeColor, stacks and L["Stack Color"] or L["Charge Color"])
    local label = rc:CreateFontString(nil, "ARTWORK", "CDM_Font14")
    label:SetText(L["Position"])
    label:SetPoint("TOPLEFT", 0, y - 4)
    local dropdown = cfg.createDropdown(rc)
    dropdown:SetWidth(140)
    dropdown:SetPoint("TOPLEFT", 122, y)
    local function Position() return values[f.chargePos] or defaults[f.chargePos] or "BOTTOMRIGHT" end
    dropdown:SetDefaultText(Position())
    UI.SetupPositionDropdown(dropdown, Position, function(v) write(f.chargePos, v) end)
    field(f.chargePos, label, y)
    y = y - 32
    y = y - 10
    slider(f.chargeX, L["X Offset"], -20, 20, 0)
    slider(f.chargeY, L["Y Offset"], -20, 20, 0)
    return y
end

function Shared.CreateQueueLeftPanelRefresh(containerFrame, getRefreshAllFn)
    local queued = false
    return function(delay)
        if queued then return end
        queued = true
        C_Timer.After(delay or 0.1, function()
            queued = false
            if containerFrame:IsShown() and getRefreshAllFn() then
                getRefreshAllFn()()
            end
        end)
    end
end

local function ResolveWidgetRoot(widget)
    if type(widget) ~= "table" then
        return widget
    end
    return widget.root or widget.row or widget.frame
end

function Shared.CreateWidgetPool(factory, reset)
    local active = {}
    local inactive = {}

    local function ReleaseInternal(widget)
        if not widget then return end
        if reset then
            reset(widget)
        end
        local root = ResolveWidgetRoot(widget)
        if root then
            root:Hide()
            root:ClearAllPoints()
        end
        inactive[#inactive + 1] = widget
    end

    return {
        Acquire = function(_, parent)
            local widget = table.remove(inactive)
            if not widget then
                widget = factory(parent)
            end

            local root = ResolveWidgetRoot(widget)
            if root and root:GetParent() ~= parent then
                root:SetParent(parent)
            end
            if root then
                root:Show()
            end

            active[#active + 1] = widget
            return widget
        end,
        ReleaseAll = function(_)
            for i = #active, 1, -1 do
                local widget = active[i]
                active[i] = nil
                ReleaseInternal(widget)
            end
        end,
    }
end

function Shared.CreateViewerSettingsCallbacks(queueFn)
    local owners = {}
    local evRegistry = EventRegistry

    local function Register()
        if not (evRegistry and evRegistry.RegisterCallback) then return end
        if owners[1] then return end
        local o1, o2, o3, o4 = {}, {}, {}, {}
        owners[1], owners[2], owners[3], owners[4] = o1, o2, o3, o4
        evRegistry:RegisterCallback("CooldownViewerSettings.OnShow", function() queueFn(0.2) end, o1)
        evRegistry:RegisterCallback("CooldownViewerSettings.OnHide", function() queueFn(0.2) end, o2)
        evRegistry:RegisterCallback("CooldownViewerSettings.OnDataChanged", function() queueFn(0.2) end, o3)
        evRegistry:RegisterCallback("CooldownViewerSettings.OnPendingChanges", function() queueFn(0.3) end, o4)
    end

    local function Unregister()
        if not (evRegistry and evRegistry.UnregisterCallback) then return end
        if not owners[1] then return end
        evRegistry:UnregisterCallback("CooldownViewerSettings.OnShow", owners[1])
        evRegistry:UnregisterCallback("CooldownViewerSettings.OnHide", owners[2])
        evRegistry:UnregisterCallback("CooldownViewerSettings.OnDataChanged", owners[3])
        evRegistry:UnregisterCallback("CooldownViewerSettings.OnPendingChanges", owners[4])
        table.wipe(owners)
    end

    return Register, Unregister
end

function Shared.CreateGroupEditorPools(parent, config)
    local CDM = Runtime
    local iconSize = SPELL_ICON_SIZE
    local rowHeight = SPELL_ROW_H
    local highlightAlpha = config and config.highlightAlpha or 0.2
    local resetBorder = config and config.resetBorder

    local headerPool = Shared.CreateWidgetPool(function(p)
        local header = Shared.CreateExpandableHeader(p)
        header.root = header.row
        return header
    end, function(header)
        header.nameText:Show()
        header.selectBtn:SetScript("OnClick", nil)
        header.deleteBtn:SetScript("OnClick", nil)
        header.expandBtn:SetScript("OnClick", nil)
    end)

    local groupContainerPool = Shared.CreateWidgetPool(function(p)
        local gc = CreateFrame("Frame", nil, p)
        gc:SetSize(GROUP_ROW_W, 10)
        local guide = CreateGroupLine(gc, true, 0.4, 0)
        guide:SetPoint("TOPRIGHT", gc, "TOPLEFT", GUIDE_X, 0)
        guide:SetPoint("BOTTOMRIGHT", gc, "BOTTOMLEFT", GUIDE_X, 4 + (rowHeight - iconSize) / 2)
        local hl = CreateFrame("Frame", nil, gc, "BackdropTemplate")
        hl:SetAllPoints()
        hl:SetBackdrop({ edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
        hl:SetBackdropBorderColor(1, 0.82, 0, math.max(0.65, highlightAlpha))
        hl:SetFrameLevel(gc:GetFrameLevel() + 3)
        hl:Hide()
        gc.highlight = hl
        return { root = gc, highlight = hl, guide = guide }
    end, function(widget)
        widget.highlight:Hide()
    end)

    local emptyRowPool = Shared.CreateWidgetPool(function(p)
        local f = CreateFrame("Frame", nil, p)
        f:SetSize(GROUP_ROW_W, rowHeight)
        local t = f:CreateFontString(nil, "OVERLAY", "CDM_Font14")
        t:SetPoint("LEFT", SPELL_ROW_INSET + GROUP_ICON_INDENT, 0)
        return { root = f, text = t }
    end, function(widget)
        widget.text:SetText("")
    end)

    local spellRowPool = Shared.CreateWidgetPool(function(p)
        local row = CreateFrame("Frame", nil, p)
        row:SetSize(GROUP_ROW_W - SPELL_ROW_INSET * 2, rowHeight)

        local hoverBg = row:CreateTexture(nil, "BACKGROUND")
        hoverBg:SetAllPoints()
        hoverBg:SetColorTexture(1, 1, 1, 0.04)
        hoverBg:Hide()
        local selectedBg = CreateSelectionBackground(row)

        local iconContainer = CreateFrame("Frame", nil, row)
        iconContainer:SetSize(iconSize, iconSize)
        iconContainer:SetPoint("LEFT", GROUP_ICON_INDENT, 0)
        local iconTex = iconContainer:CreateTexture(nil, "ARTWORK")
        iconTex:SetAllPoints()
        CDM_C.ApplyIconTexCoord(iconTex, CDM_C.GetEffectiveZoomAmount())

        if CDM.BORDER and CDM.BORDER.CreateBorder then
            CDM.BORDER:CreateBorder(iconContainer)
            if CDM.BORDER.activeBorders then
                CDM.BORDER.activeBorders[iconContainer] = nil
            end
        end

        local removeBtn = CreateFrame("Button", nil, row)
        removeBtn:SetSize(DELETE_BUTTON_WIDTH, 16)
        removeBtn:SetPoint("RIGHT", -DELETE_BUTTON_INSET, 0)
        removeBtn:SetFrameLevel(row:GetFrameLevel() + 2)
        local removeBtnIcon = Shared.StyleQuietDeleteButton(removeBtn, 20, L["Remove from group"])

        local nameText = row:CreateFontString(nil, "OVERLAY", "CDM_Font14")
        nameText:SetJustifyH("LEFT")
        nameText:SetWordWrap(false)

        UI.SetTextWhite(nameText)

        local clickBtn = CreateFrame("Button", nil, row)
        clickBtn:SetAllPoints()
        clickBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        clickBtn:RegisterForDrag("LeftButton")

        local function UpdateHover()
            local hovered = row:IsVisible() and row:IsMouseOver()
            hoverBg:SetShown(hovered)
            removeBtnIcon:SetShown(hovered)
        end
        clickBtn:SetScript("OnEnter", function(self)
            if not nameText:IsTruncated() then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(nameText:GetText())
            GameTooltip:Show()
        end)
        clickBtn:SetScript("OnLeave", function(self)
            if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
        end)
        for _, child in ipairs({ clickBtn, removeBtn }) do
            child:HookScript("OnEnter", UpdateHover)
            child:HookScript("OnLeave", UpdateHover)
        end
        row:HookScript("OnShow", UpdateHover)

        return {
            root = row,
            selectedBg = selectedBg,
            iconContainer = iconContainer,
            iconTex = iconTex,
            removeBtn = removeBtn,
            updateHover = UpdateHover,
            nameText = nameText,
            clickBtn = clickBtn,
        }
    end, function(widget)
        if GameTooltip:IsOwned(widget.clickBtn) then GameTooltip:Hide() end
        if GameTooltip:IsOwned(widget.removeBtn) then GameTooltip:Hide() end
        Shared.SetSpellRowSelected(widget, false)
        widget.removeBtn:Hide()
        widget.removeBtn:SetScript("OnClick", nil)
        widget.clickBtn:SetScript("OnClick", nil)
        widget.clickBtn:SetScript("OnDragStart", nil)
        widget.clickBtn:SetScript("OnDragStop", nil)
        widget.nameText:SetText("")
        widget.iconTex:SetTexture(nil)
        widget.iconTex:SetDesaturated(false)
        widget.iconTex:SetAlpha(1)
        widget.iconTex:SetVertexColor(1, 1, 1)
        UI.SetBuffBadge(widget.iconContainer, false)
        if widget.iconContainer.border then
            widget.iconContainer.border:SetAlpha(1)
            if resetBorder then
                resetBorder(widget.iconContainer.border)
            end
        end
    end)

    return headerPool, groupContainerPool, emptyRowPool, spellRowPool
end

function Shared.AcquireEmptyRow(pool, parent, text)
    local widget = pool:Acquire(parent)
    widget.root:SetPoint("TOPLEFT", 0, 0)
    widget.text:SetText(text)
    UI.SetTextFaint(widget.text)
    return widget
end

function Shared.CreateGroupEditorHelpers(config)
    local CDM = Runtime
    local dbKey = config.dbKey
    local ungroupedDbKey = config.ungroupedDbKey
    local getCurrentSpecID = config.getCurrentSpecID
    local setCurrentSpecID = config.setCurrentSpecID
    local setPlayerSpecID = config.setPlayerSpecID
    local normalizeToBase = config.normalizeToBase
    local extraCloneFields = config.extraCloneFields

    local function RefreshCurrentSpecID()
        local si = GetSpecialization()
        local newPlayerSpec = si and GetSpecializationInfo(si) or nil
        setPlayerSpecID(newPlayerSpec)
        setCurrentSpecID(newPlayerSpec)
    end

    local function EnsureGroups()
        local specID = getCurrentSpecID()
        if not specID then return nil end
        if not CDM.db[dbKey] then CDM.db[dbKey] = {} end
        if not CDM.db[dbKey][specID] then CDM.db[dbKey][specID] = {} end
        return CDM.db[dbKey][specID]
    end

    local function GetSpecGroups()
        local specID = getCurrentSpecID()
        if not specID then return nil end
        local tbl = CDM.db[dbKey]
        return tbl and tbl[specID]
    end

    local function EnsureUngroupedOverrides()
        local specID = getCurrentSpecID()
        if not specID then return nil end
        if not CDM.db[ungroupedDbKey] then CDM.db[ungroupedDbKey] = {} end
        if not CDM.db[ungroupedDbKey][specID] then CDM.db[ungroupedDbKey][specID] = {} end
        return CDM.db[ungroupedDbKey][specID]
    end

    local function GetUngroupedOverride(spellID)
        local specID = getCurrentSpecID()
        if not specID then return nil end
        local specOv = CDM.db[ungroupedDbKey] and CDM.db[ungroupedDbKey][specID]
        return Shared.GetMergedOverrideEntry(specOv, spellID)
    end

    local function HelpersEnsureResolvedOverrideEntry(overrideMap, spellID)
        return Shared.EnsureResolvedOverrideEntry(overrideMap, spellID, normalizeToBase)
    end

    local function HelpersExtractMergedOverrideEntry(overrideMap, spellID)
        return Shared.ExtractMergedOverrideEntry(overrideMap, spellID)
    end

    local function HelpersStoreMergedOverrideEntry(overrideMap, spellID, incoming)
        Shared.StoreMergedOverrideEntry(overrideMap, spellID, incoming, normalizeToBase)
    end

    local function HelpersEnsureSpellOverride(groupIndex, spellID)
        local groups = GetSpecGroups()
        if not groups or not groups[groupIndex] then return nil end
        local gd = groups[groupIndex]
        if not gd.spellOverrides then gd.spellOverrides = {} end
        return HelpersEnsureResolvedOverrideEntry(gd.spellOverrides, spellID)
    end

    local function HelpersEnsureUngroupedOverrideEntry(spellID)
        local specOv = EnsureUngroupedOverrides()
        if not specOv then return nil end
        return HelpersEnsureResolvedOverrideEntry(specOv, spellID)
    end

    local function HelpersCreateLayoutOnlyGroupClone(groups, groupData)
        local clone = {
            name = Shared.GetUniqueGroupName(groups, groupData.name or "Group"),
            spells = {},
            grow = groupData.grow,
            spacing = groupData.spacing,
            iconWidth = groupData.iconWidth,
            iconHeight = groupData.iconHeight,
            cooldownFontSize = groupData.cooldownFontSize,
            anchorTarget = groupData.anchorTarget,
            anchorPoint = groupData.anchorPoint,
            anchorRelativeTo = groupData.anchorRelativeTo,
            offsetX = groupData.offsetX,
            offsetY = groupData.offsetY,
        }
        if groupData.cooldownColor then
            clone.cooldownColor = { r = groupData.cooldownColor.r, g = groupData.cooldownColor.g, b = groupData.cooldownColor.b, a = groupData.cooldownColor.a }
        end
        if extraCloneFields then
            for _, key in ipairs(extraCloneFields) do
                local val = groupData[key]
                if type(val) == "table" and val.r ~= nil then
                    clone[key] = { r = val.r, g = val.g, b = val.b, a = val.a }
                else
                    clone[key] = val
                end
            end
        end
        return clone
    end

    local function HelpersCopyGroupSettingsToSpec(groupData, targetSpecID)
        if not CDM.db[dbKey] then CDM.db[dbKey] = {} end
        if not CDM.db[dbKey][targetSpecID] then CDM.db[dbKey][targetSpecID] = {} end
        local targetGroups = CDM.db[dbKey][targetSpecID]
        targetGroups[#targetGroups + 1] = HelpersCreateLayoutOnlyGroupClone(targetGroups, groupData)
    end

    local function HelpersDuplicateGroup(groupData, specGroups)
        specGroups[#specGroups + 1] = HelpersCreateLayoutOnlyGroupClone(specGroups, groupData)
        return #specGroups
    end

    return {
        RefreshCurrentSpecID = RefreshCurrentSpecID,
        EnsureGroups = EnsureGroups,
        GetSpecGroups = GetSpecGroups,
        EnsureUngroupedOverrides = EnsureUngroupedOverrides,
        GetUngroupedOverride = GetUngroupedOverride,
        EnsureResolvedOverrideEntry = HelpersEnsureResolvedOverrideEntry,
        ExtractMergedOverrideEntry = HelpersExtractMergedOverrideEntry,
        StoreMergedOverrideEntry = HelpersStoreMergedOverrideEntry,
        EnsureSpellOverride = HelpersEnsureSpellOverride,
        EnsureUngroupedOverrideEntry = HelpersEnsureUngroupedOverrideEntry,
        CreateLayoutOnlyGroupClone = HelpersCreateLayoutOnlyGroupClone,
        CopyGroupSettingsToSpec = HelpersCopyGroupSettingsToSpec,
        DuplicateGroup = HelpersDuplicateGroup,
    }
end

-- Centered title with a divider for whatever the settings panel is editing.
-- Returns the y offset where the panel's controls start.
function Shared.CreatePanelTitle(parent, text, yOff)
    yOff = yOff or 0
    local title = parent:CreateFontString(nil, "ARTWORK", "CDM_Font24")
    title:SetPoint("TOPLEFT", 0, yOff)
    title:SetPoint("TOPRIGHT", 0, yOff)
    title:SetJustifyH("CENTER")
    title:SetWordWrap(false)
    title:SetText(text)
    title:SetTextColor(CDM_C.GOLD.r, CDM_C.GOLD.g, CDM_C.GOLD.b, 1)

    local divider = parent:CreateTexture(nil, "ARTWORK")
    UI.StyleBorderLine(divider)
    divider:SetPoint("TOPLEFT", 0, yOff - 36)
    divider:SetPoint("TOPRIGHT", 0, yOff - 36)

    return yOff - 50, title
end

-- Icon and name row at the top of a spell's settings panel. Returns the y
-- offset where the panel's controls start and the bordered icon frame.
local SPELL_HEADER_ICON = 36
-- Leave room for glow effects outside the icon at the scroll frame edges.
local SPELL_HEADER_INSET = 12
function Shared.CreateSpellPanelHeader(parent, texture, name, yOff)
    yOff = (yOff or 0) - SPELL_HEADER_INSET
    local iconContainer = CreateFrame("Frame", nil, parent)
    iconContainer:SetSize(SPELL_HEADER_ICON, SPELL_HEADER_ICON)
    iconContainer:SetPoint("TOPLEFT", SPELL_HEADER_INSET, yOff)
    local iconTex = iconContainer:CreateTexture(nil, "ARTWORK")
    iconContainer.previewTexture = iconTex
    iconTex:SetAllPoints()
    if texture then iconTex:SetTexture(texture) end
    CDM_C.ApplyIconTexCoord(iconTex, CDM_C.GetEffectiveZoomAmount())
    local border = Runtime.BORDER
    if border and border.CreateBorder then
        border:CreateBorder(iconContainer)
        -- Kept out of the live border registry so style refreshes skip this preview.
        if border.activeBorders then border.activeBorders[iconContainer] = nil end
    end

    local nameText = parent:CreateFontString(nil, "ARTWORK", "CDM_Font24")
    nameText:SetPoint("LEFT", iconContainer, "RIGHT", 10, 0)
    nameText:SetPoint("RIGHT", parent, "RIGHT", -4, 0)
    nameText:SetJustifyH("LEFT")
    nameText:SetWordWrap(false)
    nameText:SetText(name)
    nameText:SetTextColor(CDM_C.GOLD.r, CDM_C.GOLD.g, CDM_C.GOLD.b, 1)

    return yOff - SPELL_HEADER_ICON - 14, iconContainer
end

-- Lays out settings top to bottom on parent, writing CDM.db keys. onToggle
-- runs after a checkbox changes, for panels whose controls depend on it.
function Shared.CreatePanelBuilder(parent, registerDropdown, onToggle)
    local db = function() return Runtime.db end
    local b = { y = 0 }

    function b.Title(text)
        b.y = Shared.CreatePanelTitle(parent, text, b.y)
    end

    function b.Header(text, small, gap)
        b.y = b.y - (gap or 0)
        local header = parent:CreateFontString(nil, "ARTWORK", small and "CDM_Font14" or "CDM_Font18")
        header:SetPoint("TOPLEFT", 0, b.y)
        header:SetText(text)
        header:SetTextColor(CDM_C.GOLD.r, CDM_C.GOLD.g, CDM_C.GOLD.b, 1)
        b.y = b.y - (small and 26 or 34)
    end

    function b.Slider(label, minV, maxV, value, onChange)
        local slider = Shared.CreateSlider(parent, label, minV, maxV, value, onChange)
        slider:SetPoint("TOPLEFT", 0, b.y)
        b.y = b.y - 50
        return slider
    end

    function b.DBSlider(label, key, minV, maxV, scope)
        return b.Slider(label, minV, maxV, db()[key], function(v)
            db()[key] = v
            API:Refresh(scope)
        end)
    end

    -- Size tables are replaced, not mutated: an unset key reads the shared default table.
    function b.SizeSlider(label, key, field)
        return b.Slider(label, 20, 100, db()[key][field], function(v)
            local current = db()[key]
            local updated = { w = current.w, h = current.h }
            updated[field] = v
            db()[key] = updated
            API:Refresh("LAYOUT")
        end)
    end

    function b.Swatch(label, key)
        local swatch = UI.CreateColorSwatch(parent, label, key, "STYLE")
        swatch:SetPoint("TOPLEFT", 0, b.y)
        b.y = b.y - 36
    end

    function b.Checkbox(label, key, scope)
        local checkbox = UI.CreateModernCheckbox(parent, label, db()[key], function(checked)
            db()[key] = checked
            API:Refresh(scope or "LAYOUT")
            if onToggle then onToggle() end
        end)
        checkbox:SetPoint("TOPLEFT", 0, b.y)
        b.y = b.y - 36
    end

    function b.Dropdown(label)
        local lbl = parent:CreateFontString(nil, "OVERLAY", "CDM_Font14")
        lbl:SetText(label)
        lbl:SetPoint("TOPLEFT", 0, b.y)
        b.y = b.y - 22
        local dropdown = registerDropdown(UI.CreateDropdown(parent))
        dropdown:SetWidth(180)
        dropdown:SetPoint("TOPLEFT", 0, b.y)
        b.y = b.y - 40
        return dropdown, lbl
    end

    function b.PositionDropdown(label, key, default, scope)
        local dropdown, lbl = b.Dropdown(label)
        dropdown:SetDefaultText(db()[key] or default or "CENTER")
        UI.SetupPositionDropdown(dropdown,
            function() return db()[key] or default end,
            function(pos)
                db()[key] = pos
                dropdown:SetDefaultText(pos)
                API:Refresh(scope or "STYLE")
            end)
        return dropdown, lbl
    end

    -- Sizes the parent to its content and returns that height.
    function b.Finish()
        local height = math.abs(b.y) + 20
        parent:SetHeight(height)
        return height
    end

    return b
end

function Shared.RenderGroupSettingsPanel(config)
    local rc = config.rc
    local gd = config.gd
    local groupIndex = config.groupIndex
    local registerDropdown = config.registerDropdown
    local save = config.saveAndRefresh
    local slider = config.createSlider
    local L = config.L
    local tf = config.textFields
    local yOff = 0

    yOff = Shared.CreatePanelTitle(rc, gd.name or ("Group " .. groupIndex), yOff)

    local growLabel = rc:CreateFontString(nil, "OVERLAY", "CDM_Font14")
    growLabel:SetText(L["Grow Direction"])
    growLabel:SetPoint("TOPLEFT", 0, yOff)
    yOff = yOff - 22

    local growDropdown = registerDropdown(UI.CreateDropdown(rc))
    growDropdown:SetWidth(180)
    growDropdown:SetPoint("TOPLEFT", 0, yOff)
    growDropdown:SetDefaultText(Shared.GetGrowLabel(gd.grow or "RIGHT"))
    UI.SetupValueDropdown(growDropdown, Shared.GROW_OPTIONS,
        function() return gd.grow or "RIGHT" end,
        function(val) gd.grow = val; save() end
    )
    yOff = yOff - 40

    if config.preSpacingSection then
        yOff = config.preSpacingSection(rc, yOff)
    end

    local spacingSlider = slider(rc, L["Spacing"], -1, 50, gd.spacing or 4, function(v)
        gd.spacing = v; save()
    end)
    spacingSlider:SetPoint("TOPLEFT", 0, yOff)
    yOff = yOff - 50

    local widthSlider = slider(rc, L["Icon Width"], 16, 100, gd.iconWidth or 30, function(v)
        gd.iconWidth = v; save()
    end)
    widthSlider:SetPoint("TOPLEFT", 0, yOff)
    yOff = yOff - 50

    local heightSlider = slider(rc, L["Icon Height"], 16, 100, gd.iconHeight or 30, function(v)
        gd.iconHeight = v; save()
    end)
    heightSlider:SetPoint("TOPLEFT", 0, yOff)
    yOff = yOff - 50

    if config.postSizeSection then
        yOff = config.postSizeSection(rc, yOff)
    end

    yOff = yOff - 10
    local textHeader = rc:CreateFontString(nil, "ARTWORK", "CDM_Font18")
    textHeader:SetPoint("TOPLEFT", 0, yOff)
    textHeader:SetText(L["Text"])
    textHeader:SetTextColor(CDM_C.GOLD.r, CDM_C.GOLD.g, CDM_C.GOLD.b, 1)
    yOff = yOff - 34

    local cdFSSlider = slider(rc, L["Cooldown Size"], 6, 32, gd.cooldownFontSize or 12, function(v)
        gd.cooldownFontSize = v; save()
    end)
    cdFSSlider:SetPoint("TOPLEFT", 0, yOff)
    yOff = yOff - 50

    local cdColorLabel = rc:CreateFontString(nil, "OVERLAY", "CDM_Font14")
    cdColorLabel:SetText(L["Color"])
    cdColorLabel:SetPoint("TOPLEFT", 0, yOff)
    local cdColorInit = gd.cooldownColor or { r = 1, g = 1, b = 1 }
    local cdColorPicker = UI.CreateSimpleColorPicker(rc, cdColorInit, function(r, g, b, a)
        if not gd.cooldownColor then gd.cooldownColor = { r = 1, g = 1, b = 1, a = 1 } end
        gd.cooldownColor.r, gd.cooldownColor.g, gd.cooldownColor.b = r, g, b
        gd.cooldownColor.a = a or 1
        save()
    end, true)
    cdColorPicker:SetPoint("LEFT", cdColorLabel, "RIGHT", 6, 0)
    yOff = yOff - 30

    local secFSSlider = slider(rc, L["Charge Size"], 6, 32, gd[tf.sizeKey] or tf.sizeDefault, function(v)
        gd[tf.sizeKey] = v; save()
    end)
    secFSSlider:SetPoint("TOPLEFT", 0, yOff)
    yOff = yOff - 50

    local secColorLabel = rc:CreateFontString(nil, "OVERLAY", "CDM_Font14")
    secColorLabel:SetText(L["Color"])
    secColorLabel:SetPoint("TOPLEFT", 0, yOff)
    local secColorInit = gd[tf.colorKey] or { r = 1, g = 1, b = 1 }
    local secColorPicker = UI.CreateSimpleColorPicker(rc, secColorInit, function(r, g, b, a)
        if not gd[tf.colorKey] then gd[tf.colorKey] = { r = 1, g = 1, b = 1, a = 1 } end
        gd[tf.colorKey].r, gd[tf.colorKey].g, gd[tf.colorKey].b = r, g, b
        gd[tf.colorKey].a = a or 1
        save()
    end, true)
    secColorPicker:SetPoint("LEFT", secColorLabel, "RIGHT", 6, 0)
    yOff = yOff - 30

    local secPosLabel = rc:CreateFontString(nil, "OVERLAY", "CDM_Font14")
    secPosLabel:SetText(L["Position"])
    secPosLabel:SetPoint("TOPLEFT", 0, yOff)
    yOff = yOff - 22

    local secPosDropdown = registerDropdown(UI.CreateDropdown(rc))
    secPosDropdown:SetWidth(180)
    secPosDropdown:SetPoint("TOPLEFT", 0, yOff)
    secPosDropdown:SetDefaultText(gd[tf.posKey] or tf.posDefault)
    UI.SetupPositionDropdown(secPosDropdown,
        function() return gd[tf.posKey] or tf.posDefault end,
        function(val) gd[tf.posKey] = val; save() end
    )
    yOff = yOff - 40

    local secXSlider = slider(rc, L["X Offset"], -20, 20, gd[tf.xKey] or 0, function(v)
        gd[tf.xKey] = v; save()
    end)
    secXSlider:SetPoint("TOPLEFT", 0, yOff)
    yOff = yOff - 50

    local secYSlider = slider(rc, L["Y Offset"], -20, 20, gd[tf.yKey] or 0, function(v)
        gd[tf.yKey] = v; save()
    end)
    secYSlider:SetPoint("TOPLEFT", 0, yOff)
    yOff = yOff - 50

    yOff = yOff - 10
    local anchorHeader = rc:CreateFontString(nil, "ARTWORK", "CDM_Font18")
    anchorHeader:SetPoint("TOPLEFT", 0, yOff)
    anchorHeader:SetText(L["Anchor"])
    anchorHeader:SetTextColor(CDM_C.GOLD.r, CDM_C.GOLD.g, CDM_C.GOLD.b, 1)
    yOff = yOff - 34

    local anchorTargetLabel = rc:CreateFontString(nil, "OVERLAY", "CDM_Font14")
    anchorTargetLabel:SetText(L["Anchor To"])
    anchorTargetLabel:SetPoint("TOPLEFT", 0, yOff)
    yOff = yOff - 22

    local UpdateAnchorVisibility
    local xSlider, ySlider
    local anchorTargetDropdown = registerDropdown(UI.CreateDropdown(rc))
    anchorTargetDropdown:SetWidth(180)
    anchorTargetDropdown:SetPoint("TOPLEFT", 0, yOff)
    local currentTarget = gd.anchorTarget or "screen"
    local anchorTargets = config.anchorTargets
    local targetLabelMap = {}
    for _, entry in ipairs(anchorTargets) do
        targetLabelMap[entry.value] = entry.label
    end
    anchorTargetDropdown:SetDefaultText(targetLabelMap[currentTarget] or targetLabelMap.screen or "Screen")
    UI.SetupValueDropdown(anchorTargetDropdown, anchorTargets,
        function() return gd.anchorTarget or "screen" end,
        function(val)
            local prev = gd.anchorTarget or "screen"
            gd.anchorTarget = val
            gd.anchorPoint = gd.anchorPoint or "CENTER"
            gd.anchorRelativeTo = gd.anchorRelativeTo or "CENTER"
            if val ~= prev then
                gd.offsetX = 0
                gd.offsetY = 0
                xSlider:UpdateUIValue(0)
                ySlider:UpdateUIValue(0)
            end
            save()
            UpdateAnchorVisibility()
        end
    )
    yOff = yOff - 40
    local yAfterTarget = yOff

    local anchorLabel = rc:CreateFontString(nil, "OVERLAY", "CDM_Font14")
    anchorLabel:SetText(L["Anchor Point"])
    anchorLabel:SetPoint("TOPLEFT", 0, yOff)
    yOff = yOff - 22

    local anchorDropdown = registerDropdown(UI.CreateDropdown(rc))
    anchorDropdown:SetWidth(180)
    anchorDropdown:SetPoint("TOPLEFT", 0, yOff)
    anchorDropdown:SetDefaultText(gd.anchorPoint or "CENTER")
    UI.SetupPositionDropdown(anchorDropdown,
        function() return gd.anchorPoint or "CENTER" end,
        function(val) gd.anchorPoint = val; save() end
    )
    yOff = yOff - 40

    local relLabel = rc:CreateFontString(nil, "OVERLAY", "CDM_Font14")
    relLabel:SetPoint("TOPLEFT", 0, yOff)
    yOff = yOff - 22

    local relDropdown = registerDropdown(UI.CreateDropdown(rc))
    relDropdown:SetWidth(180)
    relDropdown:SetPoint("TOPLEFT", 0, yOff)
    relDropdown:SetDefaultText(gd.anchorRelativeTo or "CENTER")
    UI.SetupPositionDropdown(relDropdown,
        function() return gd.anchorRelativeTo or "CENTER" end,
        function(val) gd.anchorRelativeTo = val; save() end
    )
    yOff = yOff - 40
    local yAfterConditional = yOff

    xSlider = slider(rc, L["X Offset"], -840, 840, gd.offsetX or 0, function(v)
        gd.offsetX = v; save()
    end)
    xSlider:SetPoint("TOPLEFT", 0, yOff)
    yOff = yOff - 50

    ySlider = slider(rc, L["Y Offset"], -470, 470, gd.offsetY or 0, function(v)
        gd.offsetY = v; save()
    end)
    ySlider:SetPoint("TOPLEFT", 0, yOff)
    yOff = yOff - 50

    local anchorRelLabels = config.anchorRelLabels or {}
    UpdateAnchorVisibility = function()
        local isScreen = (gd.anchorTarget or "screen") == "screen"
        anchorLabel:SetShown(not isScreen)
        anchorDropdown:SetShown(not isScreen)
        relLabel:SetShown(not isScreen)
        relDropdown:SetShown(not isScreen)
        if not isScreen then
            local target = gd.anchorTarget
            relLabel:SetText(anchorRelLabels[target] or (L["Essential Viewer Point"]))
            anchorDropdown:SetDefaultText(gd.anchorPoint or "CENTER")
            relDropdown:SetDefaultText(gd.anchorRelativeTo or "CENTER")
        end
        local sliderY = isScreen and yAfterTarget or yAfterConditional
        xSlider:ClearAllPoints(); xSlider:SetPoint("TOPLEFT", 0, sliderY)
        ySlider:ClearAllPoints(); ySlider:SetPoint("TOPLEFT", 0, sliderY - 50)
        rc:SetHeight(math.abs(sliderY - 100) + 20)
    end
    UpdateAnchorVisibility()
    return xSlider, ySlider
end
