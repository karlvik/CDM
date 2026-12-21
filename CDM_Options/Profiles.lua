local Runtime = _G["CDM"]
if not Runtime then return end
local API = Runtime.API
local ns = Runtime._OptionsNS
local CDM = Runtime
local UI = ns.ConfigUI
local L = Runtime.L
local switchDropdown, showRenamePrompt
local copyDropdown = nil
local defaultDropdown = nil
local profilePage = nil
local specToggle = nil
local specSection = nil
local specDropdowns = {}
local RefreshSpecDropdowns

local function MapProfileActionError(errCode, fallback)
    if errCode == "combat_blocked" then
        return L["Cannot open config while in combat"]
    end
    if errCode == "profile_exists" then
        return L["Already exists"]
    end
    if errCode == "invalid_profile_name" then
        return L["Enter a name"]
    end
    if errCode == "same_profile_name" then
        return L["Already exists"]
    end
    if errCode == "apply_failed" or errCode == "db_not_initialized" then
        return L["Failed to apply profile"]
    end
    if errCode == "profile_not_found" then
        return L["Profile not found"]
    end
    if errCode == "source_is_active" then
        return L["Cannot copy active profile"]
    end
    if errCode == "cannot_delete_active_profile" then
        return L["Cannot delete active profile"]
    end
    return fallback or L["Invalid profile data"]
end

local function PrintActionError(errCode)
    print("|cffff0000[CDM]|r " .. MapProfileActionError(errCode))
end

local function CreateRenamePrompt()
    local popup = UI.CreateModalOverlay()
    local window = popup.window
    window:SetSize(340, 168)
    local title = UI.CreateHeader(window, L["Rename Profile"])
    title:SetPoint("TOPLEFT", 18, -24)

    local edit = UI.CreateEditBox(window)
    edit:SetSize(304, 26)
    edit:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -12)
    edit:SetMaxLetters(50)
    local status = window:CreateFontString(nil, "ARTWORK", "CDM_Font12")
    status:SetPoint("TOPLEFT", edit, "BOTTOMLEFT", 0, -6)
    UI.SetTextError(status)

    local sourceName
    local function Submit()
        local name = edit:GetText():match("^%s*(.-)%s*$")
        if name == sourceName then
            popup:Hide()
            return
        end
        local ok, err = API:RenameProfile(name, sourceName)
        if ok then
            popup:Hide()
        else
            status:SetText(MapProfileActionError(err))
        end
    end

    local rename = UI.CreateTextButton(window)
    rename:SetSize(90, 26)
    rename:SetPoint("BOTTOMRIGHT", -116, 18)
    rename:SetText(L["Rename"])
    rename:SetScript("OnClick", Submit)
    local cancel = UI.CreateTextButton(window)
    cancel:SetSize(90, 26)
    cancel:SetPoint("BOTTOMRIGHT", -18, 18)
    cancel:SetText(L["Cancel"])
    local function Close() popup:Hide() end
    cancel:SetScript("OnClick", Close)
    edit:SetScript("OnEscapePressed", Close)
    edit:SetScript("OnEnterPressed", Submit)
    popup:HookScript("OnHide", function() edit:ClearFocus() end)

    return function(name)
        sourceName = name
        status:SetText("")
        edit:SetText(name)
        popup:Show()
        edit:SetFocus()
    end
end

local function AddProfileAction(row, offset, texture, label, onClick)
    local button = MenuTemplates.AttachBasicButton(row, 24, 24)
    button:SetPoint("RIGHT", offset, 0)
    button:SetNormalTexture("Interface\\AddOns\\CDM\\Media\\Textures\\" .. texture)
    local icon = button:GetNormalTexture()
    icon:ClearAllPoints()
    icon:SetPoint("CENTER")
    icon:SetSize(24, 24)
    if texture == "CloseIcon" then
        icon:SetVertexColor(1, 0.267, 0.267)
    else
        icon:SetVertexColor(1, 1, 1)
    end
    icon:SetAlpha(0.8)
    button:SetScript("OnEnter", function(self)
        icon:SetAlpha(1)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(label)
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function()
        icon:SetAlpha(0.8)
        GameTooltip:Hide()
    end)
    button:SetScript("OnClick", function()
        GameTooltip:Hide()
        switchDropdown:CloseMenu()
        onClick()
    end)
end

local function SetupSwitchDropdown(dropdown)
    dropdown:SetupMenu(function(_, rootDescription)
        local profiles = API:GetProfileList()
        local current = API:GetActiveProfileName()
        for _, name in ipairs(profiles) do
            local entry = rootDescription:CreateRadio(name, function()
                return current == name
            end, function()
                local ok, errCode = API:SetProfile(name)
                if not ok then
                    PrintActionError(errCode)
                end
            end)
            entry:AddInitializer(function(row)
                AddProfileAction(row, -28, "EditIcon", L["Rename"], function()
                    showRenamePrompt(name)
                end)
                if name == current then
                    AddProfileAction(row, -4, "ResetIcon", L["Reset Profile"], function()
                        StaticPopup_Show("CDM_CONFIRM_RESET_PROFILE")
                    end)
                else
                    AddProfileAction(row, -4, "CloseIcon", L["Delete Profile"], function()
                        StaticPopup_Show("CDM_CONFIRM_DELETE_PROFILE", name, nil, { name = name })
                    end)
                end
            end)
        end
    end, 48)
end

local function SetupProfileDropdown(dropdown, excludeCurrent, onSelect)
    dropdown:SetupMenu(function(_, rootDescription)
        local profiles = API:GetProfileList()
        local current = API:GetActiveProfileName()
        for _, name in ipairs(profiles) do
            if not excludeCurrent or name ~= current then
                rootDescription:CreateButton(name, function()
                    onSelect(name)
                end)
            end
        end
    end)
end

local function SetupSpecDropdown(dropdown, specIndex)
    local assigned = API:GetSpecProfile(specIndex) or API:GetActiveProfileName()
    dropdown:SetDefaultText(assigned)
    dropdown:SetupMenu(function(_, rootDescription)
        local profiles = API:GetProfileList()
        for _, name in ipairs(profiles) do
            rootDescription:CreateRadio(name, function()
                return (API:GetSpecProfile(specIndex) or API:GetActiveProfileName()) == name
            end, function()
                local currentSpec = GetSpecialization()
                if currentSpec and specIndex == currentSpec then
                    local ok, errCode = API:SetProfile(name)
                    if not ok then
                        PrintActionError(errCode)
                        return
                    end
                end
                API:SetSpecProfile(specIndex, name)
                RefreshSpecDropdowns()
            end)
        end
    end)
end

RefreshSpecDropdowns = function()
    for i, dd in pairs(specDropdowns) do
        SetupSpecDropdown(dd, i)
    end
end

local function SetupDefaultProfileDropdown(dropdown)
    dropdown:SetDefaultText(CDM_RebornDB.global.defaultProfile or "Default")
    dropdown:SetupMenu(function(_, rootDescription)
        local profiles = API:GetProfileList()
        local currentDefault = CDM_RebornDB.global.defaultProfile or "Default"
        for _, name in ipairs(profiles) do
            rootDescription:CreateRadio(name, function()
                return currentDefault == name
            end, function()
                CDM_RebornDB.global.defaultProfile = name
                dropdown:SetDefaultText(name)
            end)
        end
    end)
end

local function RefreshProfilesUI()
    if not profilePage then return end

    if switchDropdown then
        switchDropdown:SetDefaultText(API:GetActiveProfileName())
        SetupSwitchDropdown(switchDropdown)
    end

    if copyDropdown then
        SetupProfileDropdown(copyDropdown, true, function(name)
            StaticPopup_Show("CDM_CONFIRM_COPY_PROFILE", name, nil, { name = name })
        end)
    end

    if defaultDropdown then
        SetupDefaultProfileDropdown(defaultDropdown)
    end

    if specToggle then
        specToggle:SetChecked(API:IsSpecProfileEnabled())
    end
    if specSection then
        if API:IsSpecProfileEnabled() then
            specSection:Show()
        else
            specSection:Hide()
        end
    end
    RefreshSpecDropdowns()
end

ns.RefreshProfilesTab = RefreshProfilesUI

local function CreateProfilesTab(page)
    profilePage = page

    local h2 = UI.CreateHeader(page, L["Current Profile"])
    h2:SetPoint("TOPLEFT", 35, -15)

    switchDropdown = UI.CreateDropdown(page)
    switchDropdown:SetPoint("TOPLEFT", h2, "BOTTOMLEFT", 0, -10)
    switchDropdown:SetWidth(200)
    showRenamePrompt = CreateRenamePrompt()
    switchDropdown:SetDefaultText(API:GetActiveProfileName())
    SetupSwitchDropdown(switchDropdown)

    local importStatus = ns.CreateProfileTransfers(page, switchDropdown)

    local h3 = UI.CreateHeader(page, L["New Profile"])
    h3:SetPoint("TOPLEFT", importStatus, "BOTTOMLEFT", 0, -10)

    local newProfileRow = CreateFrame("Frame", nil, page)
    newProfileRow:SetSize(400, 28)
    newProfileRow:SetPoint("TOPLEFT", h3, "BOTTOMLEFT", 0, -10)

    local newEditBox = UI.CreateEditBox(newProfileRow)
    newEditBox:SetSize(200, 26)
    newEditBox:SetPoint("LEFT", 0, 0)
    newEditBox:SetMaxLetters(50)

    local createBtn = UI.CreateTextButton(newProfileRow)
    createBtn:SetSize(80, 26)
    createBtn:SetPoint("LEFT", newEditBox, "RIGHT", 8, 0)
    createBtn:SetText(L["Create"])

    local createStatus = newProfileRow:CreateFontString(nil, "ARTWORK", "CDM_Font14")
    createStatus:SetPoint("LEFT", createBtn, "RIGHT", 8, 0)

    createBtn:SetScript("OnClick", function()
        local name = newEditBox:GetText()
        if not name or name:match("^%s*$") then
            createStatus:SetText(L["Enter a name"])
            UI.SetTextError(createStatus)
            return
        end
        name = name:match("^%s*(.-)%s*$")
        local ok, errCode = API:NewProfile(name)
        if ok then
            newEditBox:SetText("")
            createStatus:SetText("")
        else
            createStatus:SetText(MapProfileActionError(errCode, L["Already exists"]))
            UI.SetTextError(createStatus)
        end
    end)

    newEditBox:SetScript("OnEnterPressed", function(self)
        createBtn:Click()
        self:ClearFocus()
    end)

    newEditBox:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
    end)

    local h4 = UI.CreateHeader(page, L["Copy From"])
    h4:SetPoint("TOPLEFT", newProfileRow, "BOTTOMLEFT", 0, -10)

    local copyDesc = page:CreateFontString(nil, "ARTWORK", "CDM_Font14")
    copyDesc:SetPoint("TOPLEFT", h4, "BOTTOMLEFT", 0, -10)
    copyDesc:SetText(L["Copy all settings from another profile into the current one."])
    UI.SetTextMuted(copyDesc)

    copyDropdown = UI.CreateDropdown(page)
    copyDropdown:SetPoint("TOPLEFT", copyDesc, "BOTTOMLEFT", 0, -10)
    copyDropdown:SetWidth(200)
    copyDropdown:SetDefaultText(L["Select Source..."])
    SetupProfileDropdown(copyDropdown, true, function(name)
        StaticPopup_Show("CDM_CONFIRM_COPY_PROFILE", name, nil, { name = name })
    end)

    local h6 = UI.CreateHeader(page, L["Default Profile for New Characters"])
    h6:SetPoint("TOPLEFT", copyDropdown, "BOTTOMLEFT", 0, -10)

    defaultDropdown = UI.CreateDropdown(page)
    defaultDropdown:SetPoint("TOPLEFT", h6, "BOTTOMLEFT", 0, -10)
    defaultDropdown:SetWidth(200)
    SetupDefaultProfileDropdown(defaultDropdown)

    local h7 = UI.CreateHeader(page, L["Specialization Profiles"])
    h7:SetPoint("TOPLEFT", defaultDropdown, "BOTTOMLEFT", 0, -10)

    specToggle = UI.CreateModernCheckbox(page, L["Auto-switch profile per specialization"], API:IsSpecProfileEnabled(), function(checked)
        API:SetSpecProfileEnabled(checked)
        if specSection then
            if checked then specSection:Show() else specSection:Hide() end
        end
    end)
    specToggle:SetPoint("TOPLEFT", h7, "BOTTOMLEFT", -2, -10)

    specSection = CreateFrame("Frame", nil, page)
    specSection:SetSize(600, 60)
    specSection:SetPoint("TOPLEFT", specToggle, "BOTTOMLEFT", 2, -10)

    local classId = select(3, UnitClass("player"))
    local numSpecs = C_SpecializationInfo.GetNumSpecializationsForClassID(classId)
    wipe(specDropdowns)

    for i = 1, numSpecs do
        local _, specName = GetSpecializationInfo(i)
        local col = (i - 1) * 150

        local label = specSection:CreateFontString(nil, "ARTWORK", "CDM_Font14")
        label:SetPoint("TOPLEFT", col, 0)
        label:SetText(specName or string.format(L["Spec %d"], i))
        UI.SetTextMuted(label)

        local dd = UI.CreateDropdown(specSection)
        dd:SetPoint("TOPLEFT", label, "BOTTOMLEFT", 0, -4)
        dd:SetWidth(140)
        SetupSpecDropdown(dd, i)
        specDropdowns[i] = dd
    end

    if not API:IsSpecProfileEnabled() then
        specSection:Hide()
    end
end

API:RegisterConfigTab("profiles", L["Profiles"], CreateProfilesTab, 11.5)
