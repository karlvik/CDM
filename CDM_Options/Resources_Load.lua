local Runtime = _G["CDM"]
if not Runtime then return end
local API = Runtime.API
local ns = Runtime._OptionsNS
local CDM = Runtime
local UI = ns.ConfigUI
local L = Runtime.L

local COMBAT_OPTIONS = {
    { value = "nil",   label = L["Don't care"] },
    { value = "true",  label = L["In Combat"] },
    { value = "false", label = L["Out of Combat"] },
}

local function TristateToValue(str)
    if str == "true" then return true end
    if str == "false" then return false end
    return nil
end

local function ValueToTristate(val)
    if val == true then return "true" end
    if val == false then return "false" end
    return "nil"
end

local function GetLoad(classKey, barKey)
    return CDM:GetBarSettingForClass(classKey, barKey, "load")
end

local function SetLoad(classKey, barKey, load)
    if load and not next(load) then load = nil end
    CDM:SetBarSettingForClass(classKey, barKey, "load", load)
    API:Refresh("RESOURCES", "LAYOUT")
end

local function GetLoadMode(classKey, barKey)
    return CDM:GetBarSettingForClass(classKey, barKey, "loadMode") or "always"
end

local function SetLoadMode(classKey, barKey, mode)
    CDM:SetBarSettingForClass(classKey, barKey, "loadMode", mode)
    API:Refresh("RESOURCES", "LAYOUT")
end

local function SetBarEnabled(classKey, barKey, enabled)
    local mode = GetLoadMode(classKey, barKey)
    if enabled == (mode ~= "never") then return end
    -- Keep the previous visibility choice even when filters are temporarily inactive.
    if enabled then
        local previous = CDM:GetBarSettingForClass(classKey, barKey, "resumeLoadMode")
        CDM:SetBarSettingForClass(classKey, barKey, "resumeLoadMode", nil)
        SetLoadMode(classKey, barKey, previous == "conditional" and "conditional" or "always")
    else
        CDM:SetBarSettingForClass(classKey, barKey, "resumeLoadMode", mode)
        SetLoadMode(classKey, barKey, "never")
    end
end

local function BuildVisibility(rc, manager, classKey, barKey, yOff, rebuild)
    local mode = GetLoadMode(classKey, barKey)
    if mode == "never" then return yOff end
    local header = UI.CreateSectionDivider(rc, L["Visibility"])
    header:SetPoint("TOPLEFT", 0, yOff)
    yOff = yOff - 26
    local toggle = UI.CreateBrightCheckbox(rc, L["Use visibility filters"], mode == "conditional",
        function(checked)
            SetLoadMode(classKey, barKey, checked and "conditional" or "always")
            rebuild(classKey, barKey)
        end)
    toggle:SetPoint("TOPLEFT", 0, yOff)
    yOff = yOff - 36
    if mode ~= "conditional" then return yOff end

    local condContainer = CreateFrame("Frame", nil, rc)
    condContainer:SetPoint("TOPLEFT", 0, yOff)
    condContainer:SetPoint("TOPRIGHT", 0, yOff)

    local cYOff = 0
    local load = CDM:DeepCopy(GetLoad(classKey, barKey) or {})

    local function SaveLoad()
        local ld = {}
        if load.combat ~= nil then ld.combat = load.combat end
        if load.hideMounted then ld.hideMounted = true end
        if load.hideInFeralForm then ld.hideInFeralForm = true end
        if load.spec then
            local hasAny = false
            for _ in pairs(load.spec) do hasAny = true; break end
            if hasAny then ld.spec = load.spec end
        end
        SetLoad(classKey, barKey, ld)
    end

    local combatLabel = condContainer:CreateFontString(nil, "ARTWORK", "CDM_Font14")
    combatLabel:SetText(L["Combat"])
    combatLabel:SetPoint("TOPLEFT", 0, cYOff)

    local combatDD = UI.CreateDropdown(condContainer)
    UI.PositionDropdownRow(combatDD, combatLabel, condContainer, 184, cYOff, 280)
    combatDD:SetDefaultText(L["Don't care"])
    manager.RegisterDropdown(combatDD)
    UI.SetupValueDropdown(combatDD, COMBAT_OPTIONS,
        function() return ValueToTristate(load.combat) end,
        function(val)
            load.combat = TristateToValue(val)
            SaveLoad()
        end)
    cYOff = cYOff - 40

    local mountCB = UI.CreateBrightCheckbox(condContainer, L["Hide when mounted"],
        load.hideMounted == true,
        function(val)
            load.hideMounted = val or nil
            SaveLoad()
        end)
    mountCB:SetPoint("TOPLEFT", 0, cYOff)
    cYOff = cYOff - 40

    local _, playerClass = UnitClass("player")
    if barKey == "Mana" and playerClass == "DRUID" then
        local feralCB = UI.CreateBrightCheckbox(condContainer, L["Hide in Cat or Bear Form"],
            load.hideInFeralForm == true,
            function(val)
                load.hideInFeralForm = val or nil
                SaveLoad()
            end)
        feralCB:SetPoint("TOPLEFT", 0, cYOff)
        cYOff = cYOff - 40
    end

    local specs = ns.GetSpecsForBar(classKey, barKey)
    if #specs > 1 then
        local specLabel = condContainer:CreateFontString(nil, "ARTWORK", "CDM_Font14")
        specLabel:SetText(L["Specialization"])
        specLabel:SetPoint("TOPLEFT", 0, cYOff)
        cYOff = cYOff - 24

        local specTable = load.spec

        for _, specInfo in ipairs(specs) do
            local specID = specInfo.specID
            local checked = specTable == nil or (specTable[specID] == true)

            local cb = UI.CreateBrightCheckbox(condContainer, specInfo.specName, checked,
                function(val)
                    if not load.spec then
                        load.spec = {}
                        for _, si in ipairs(specs) do
                            load.spec[si.specID] = true
                        end
                    end
                    load.spec[specID] = val or nil

                    local allChecked = true
                    for _, si in ipairs(specs) do
                        if not load.spec[si.specID] then
                            allChecked = false
                            break
                        end
                    end
                    if allChecked then load.spec = nil end

                    SaveLoad()
                end)
            cb:SetPoint("TOPLEFT", 14, cYOff)
            cYOff = cYOff - 28
        end
    end

    condContainer:SetHeight(math.abs(cYOff))

    return yOff + cYOff - 10
end

ns.ResourceLoadUI = {
    BuildVisibility = BuildVisibility,
    SetBarEnabled = SetBarEnabled,
    GetLoadMode = GetLoadMode,
}
