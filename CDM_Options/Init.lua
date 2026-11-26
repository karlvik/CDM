local AddonName = "CDM"
local Runtime = _G[AddonName]
if not Runtime then return end
local API = Runtime.API
Runtime._OptionsNS = Runtime._OptionsNS or {}
local ns = Runtime._OptionsNS
local CDM = Runtime
local L = Runtime.L

local CDM_C = CDM.CONST or {}
local EXPRESSWAY_FONT = CDM_C.FONT_PATH or "Interface\\AddOns\\CDM\\Media\\Fonts\\Expressway.TTF"

local function CreateExpresswayFont(name, source, fallbackSize)
    local font = _G[name] or CreateFont(name)
    local _, size, flags = source:GetFont()
    font:SetFont(EXPRESSWAY_FONT, size or fallbackSize, flags or "")
    font:SetTextColor(source:GetTextColor())
    font:SetShadowColor(source:GetShadowColor())
    font:SetShadowOffset(source:GetShadowOffset())
    return font
end

CreateExpresswayFont("CDM_GameFontNormal", GameFontNormal, 12)
CreateExpresswayFont("CDM_GameFontHighlight", GameFontHighlight, 12)
CreateExpresswayFont("CDM_GameFontDisable", GameFontDisable, 12)
CreateExpresswayFont("CDM_GameFontNormalSmall", GameFontNormalSmall, 10)
CreateExpresswayFont("CDM_GameFontHighlightSmall", GameFontHighlightSmall, 10)

local function PrintProfileActionError(errCode)
    if errCode == "combat_blocked" then
        print("|cffff0000[CDM]|r " .. L["Cannot open config while in combat"])
        return
    end
    print("|cffff0000[CDM]|r " .. tostring(errCode or L["Invalid profile data"]))
end

local Font12 = _G["CDM_Font12"] or CreateFont("CDM_Font12")
Font12:SetFont(EXPRESSWAY_FONT, 12, "")
if CDM_C.ApplyShadow then
    CDM_C.ApplyShadow(Font12)
end

local Font14 = _G["CDM_Font14"] or CreateFont("CDM_Font14")
Font14:SetFont(EXPRESSWAY_FONT, 14, "")
if CDM_C.ApplyShadow then
    CDM_C.ApplyShadow(Font14)
end

local Font18 = _G["CDM_Font18"] or CreateFont("CDM_Font18")
Font18:SetFont(EXPRESSWAY_FONT, 18, "")
if CDM_C.ApplyShadow then
    CDM_C.ApplyShadow(Font18)
end

local Font24 = _G["CDM_Font24"] or CreateFont("CDM_Font24")
Font24:SetFont(EXPRESSWAY_FONT, 24, "")
if CDM_C.ApplyShadow then
    CDM_C.ApplyShadow(Font24)
end

StaticPopupDialogs["CDM_COPY_URL"] = {
    text = L["Copy this URL:"],
    button1 = L["Close"],
    hasEditBox = true,
    editBoxWidth = 280,
    OnShow = function(self, data)
        self.EditBox:SetText(data.url)
        self.EditBox:HighlightText()
        self.EditBox:SetFocus()
    end,
    EditBoxOnEscapePressed = function(self)
        self:GetParent():Hide()
    end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

StaticPopupDialogs["CDM_CONFIRM_RESET_PROFILE"] = {
    text = L["Reset the current profile to default settings?"],
    button1 = L["Reset"],
    button2 = L["Cancel"],
    OnAccept = function()
        local ok, errCode = API:ResetProfile()
        if not ok then
            PrintProfileActionError(errCode)
        end
    end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

StaticPopupDialogs["CDM_CONFIRM_COPY_PROFILE"] = {
    text = L["Copy all settings from \"%s\" into the current profile?"],
    button1 = L["Copy"],
    button2 = L["Cancel"],
    OnAccept = function(self, data)
        if data and data.name then
            local ok, errCode = API:CopyProfile(data.name)
            if not ok then
                PrintProfileActionError(errCode)
            end
        end
    end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

StaticPopupDialogs["CDM_CONFIRM_DELETE_PROFILE"] = {
    text = L["Delete profile \"%s\"?"],
    button1 = L["Delete"],
    button2 = L["Cancel"],
    OnAccept = function(self, data)
        if data and data.name then
            local ok, errCode = API:DeleteProfile(data.name)
            if not ok then
                PrintProfileActionError(errCode)
                return
            end
            if ns.RefreshProfilesTab then
                ns.RefreshProfilesTab()
            end
        end
    end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

ns.ConfigTabs = ns.ConfigTabs or {}

function API:RegisterConfigTab(id, label, createFunc, navOrder)
    ns.ConfigTabs[id] = {
        id = id,
        label = label,
        createFunc = createFunc,
        navOrder = navOrder or 99,
    }
end
