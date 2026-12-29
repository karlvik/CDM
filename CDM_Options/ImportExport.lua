local AddonName = "CDM"
local Runtime = _G[AddonName]
if not Runtime then return end
local API = Runtime.API
local ns = Runtime._OptionsNS
local CDM = Runtime
local UI = ns.ConfigUI
local L = Runtime.L
local ProfileIO = CDM.ProfileIO

local ConfigKeys = ns.ConfigKeys or {}
local exportCategories = ConfigKeys.categories or {}
local exportCategoryOrder = ConfigKeys.order or {}
local METADATA_KEYS = { version = true, addon = true, timestamp = true, profileName = true }
local IMPORT_STATUS_SUCCESS_DURATION = 3

local LEGACY_MIGRATION_KEYS = {
    "totemBarIconSize",
    "sizeBuffSecondary", "sizeBuffTertiary",
    "buffSecondaryOffsetX", "buffSecondaryOffsetY",
    "buffTertiaryOffsetX", "buffTertiaryOffsetY",
    "buffSecondaryHorizontal", "buffTertiaryHorizontal",
    "countPositionSec", "countOffsetXSec", "countOffsetYSec",
    "countPositionTert", "countOffsetXTert", "countOffsetYTert",
    "resourcesBarHeight", "resourcesBar2Height", "resourcesBarWidth",
    "resourcesBarTexture", "resourcesBarBackgroundTexture",
    "resourcesBackgroundColor", "resourcesBarSpacing",
    "resourcesOffsetX", "resourcesOffsetY",
    "resourcesBar1TagFontSize", "resourcesBar1TagAnchor",
    "resourcesBar1TagOffsetX", "resourcesBar1TagOffsetY", "resourcesBar1TagColor",
    "resourcesBar2TagFontSize", "resourcesBar2TagAnchor",
    "resourcesBar2TagOffsetX", "resourcesBar2TagOffsetY", "resourcesBar2TagColor",
    "resourcesManaColor", "resourcesRageColor", "resourcesEnergyColor",
    "resourcesFocusColor", "resourcesComboPointsColor",
    "resourcesComboPointsChargedColor", "resourcesComboPointsChargedEmptyColor",
    "resourcesFeralOverflowingColor", "resourcesFeralOverflowingEmptyColor",
    "resourcesRunesReadyColor", "resourcesRunesRechargingColor",
    "resourcesRunicPowerColor", "resourcesLunarPowerColor",
    "resourcesIronfurColor", "resourcesIgnorePainColor", "resourcesIgnorePainHideIcon",
    "resourcesMaelstromColor", "resourcesInsanityColor", "resourcesFuryColor",
    "resourcesEssenceColor", "resourcesEssenceRechargingColor",
    "resourcesSoulShardsColor", "resourcesSoulShardsRechargingColor",
    "resourcesHolyPowerColor", "resourcesArcaneChargesColor", "resourcesChiColor",
    "resourcesStaggerLightColor", "resourcesStaggerModerateColor",
    "resourcesStaggerHeavyColor", "resourcesSoulFragmentsColor",
    "resourcesDevourerSoulFragmentsColor", "resourcesTipOfTheSpearColor",
    "resourcesManaPercentage", "resourcesManaSettings",
    "resourcesPrimaryResourceSettings", "resourcesSecondaryResourceSettings",
    "resourcesTagSettings", "resourcesSmoothBars", "resourcesMoveBuffsDown",
    "resourcesUnifiedBorder",
}
local importExportLastStatus = nil
local importExportStatusTimer = nil
local activeStatusFontString = nil

local function CancelImportStatusTimer()
    if importExportStatusTimer then
        importExportStatusTimer:Cancel()
        importExportStatusTimer = nil
    end
end

ns.CancelImportStatusTimer = CancelImportStatusTimer

local function ClearImportStatus(fontString)
    CancelImportStatusTimer()
    importExportLastStatus = nil
    if fontString then
        fontString:SetText("")
        UI.SetTextMuted(fontString)
    end
end

local function ApplyImportStatus(fontString)
    local status = importExportLastStatus
    CancelImportStatusTimer()
    if not fontString then
        return
    end

    if not status or not status.message then
        fontString:SetText("")
        UI.SetTextMuted(fontString)
        return
    end

    if status.expiresAt and status.expiresAt <= GetTime() then
        ClearImportStatus(fontString)
        return
    end

    fontString:SetText(status.message)
    if status.success then
        UI.SetTextSuccess(fontString)
    else
        UI.SetTextError(fontString)
    end

    if status.expiresAt then
        importExportStatusTimer = C_Timer.NewTimer(math.max(0, status.expiresAt - GetTime()), function()
            importExportStatusTimer = nil
            importExportLastStatus = nil
            if fontString then
                fontString:SetText("")
                UI.SetTextMuted(fontString)
            end
        end)
    end
end

local function SetImportStatus(fontString, success, message)
    importExportLastStatus = {
        success = success,
        message = message,
        expiresAt = success and (GetTime() + IMPORT_STATUS_SUCCESS_DURATION) or nil,
    }
    ApplyImportStatus(activeStatusFontString or fontString)
end

local function MapImportErrorCode(errCode)
    if errCode == "invalid_base64" then
        return L["Invalid Base64 encoding"]
    end
    if errCode == "decompression_failed" then
        return L["Decompression failed"]
    end
    if errCode == "combat_blocked" then
        return L["Cannot open config while in combat"]
    end
    if errCode == "invalid_profile_version" then
        return L["Invalid profile version"]
    end
    if errCode == "missing_profile_metadata" then
        return L["Missing profile metadata"]
    end
    if errCode == "wrong_addon" then
        return L["Profile is for a different addon"]
    end
    if errCode == "empty" then
        return L["No import string provided"]
    end
    if errCode == "apply_failed" then
        return L["Failed to import profile"]
    end
    return L["Invalid profile data"]
end

local TRACKED_CATEGORIES = {}
if Enum and Enum.CooldownViewerCategory then
    local category = Enum.CooldownViewerCategory
    for _, name in ipairs({ "Essential", "Utility", "TrackedBuff", "TrackedBar",
        "SpecAgnosticEssential", "SpecAgnosticTracked", "EquipSlotEssential", "EquipSlotTracked" }) do
        if category[name] then TRACKED_CATEGORIES[category[name]] = true end
    end
end

local function IsTrackedCategory(category)
    return category ~= nil and not (issecretvalue and issecretvalue(category))
        and TRACKED_CATEGORIES[category] == true
end

local function SafeID(value)
    if value == nil or issecretvalue and issecretvalue(value) then return nil end
    if type(value) ~= "number" or value ~= value or value < 1 or value > 2147483647
        or value ~= math.floor(value) then return nil end
    return value
end

local function GetBlizzardProvider()
    local settings = _G.CooldownViewerSettings
    if not settings or not settings.GetDataProvider then return nil end
    local ok, provider = pcall(settings.GetDataProvider, settings)
    if not ok then return nil end
    if not provider or not provider.GetOrderedCooldownIDs or not provider.GetCooldownInfoForID then return nil end
    return settings, provider
end

local function ReadProviderEntries(provider)
    local ok, ids = pcall(provider.GetOrderedCooldownIDs, provider)
    if not ok or type(ids) ~= "table" then return nil end
    local result = {}
    for _, cooldownID in ipairs(ids) do
        if SafeID(cooldownID) then
            local infoOK, info = pcall(provider.GetCooldownInfoForID, provider, cooldownID)
            if not infoOK then return nil end
            if type(info) == "table" then result[#result + 1] = { id = cooldownID, info = info } end
        end
    end
    return result
end

local function CaptureBlizzardTracking()
    -- Blizzard owns these choices. Store a snapshot in the export envelope,
    -- not in CDM's sparse profile or SavedVariables.
    local specID = SafeID(CDM:GetCurrentSpecID())
    local _, provider = GetBlizzardProvider()
    if not specID or not provider then return nil end
    local providerEntries = ReadProviderEntries(provider)
    if not providerEntries then return nil end
    local entries = {}
    for _, entry in ipairs(providerEntries) do
        local category = entry.info.category
        if IsTrackedCategory(category) then
            entries[#entries + 1] = {
                cooldownID = entry.id,
                spellID = category ~= Enum.CooldownViewerCategory.EquipSlotEssential
                    and SafeID(entry.info.spellID) or nil,
                category = category,
            }
        end
    end
    return { version = 1, specID = specID, entries = entries }
end

local function GetCategoryOrder()
    if exportCategoryOrder and #exportCategoryOrder > 0 then
        return exportCategoryOrder
    end

    local ordered = {}
    for categoryId in pairs(exportCategories) do
        ordered[#ordered + 1] = categoryId
    end
    table.sort(ordered)
    return ordered
end

function API:ExportProfile(categories)
    if not ProfileIO or not ProfileIO.ExportSegmentedProfile then
        return nil
    end
    local tracking = CaptureBlizzardTracking()
    if not tracking then
        print("|cffff0000[CDM Export]|r " .. L["Blizzard tracking is unavailable; the profile export will omit it."])
    end

    local exportString, errCode, errValue = ProfileIO:ExportSegmentedProfile(
        CDM.db,
        categories,
        exportCategories,
        CDM.activeProfileName,
        tracking
    )

    if exportString then
        return exportString
    end

    if errCode == "serialization_failed" then
        print("|cffff0000[CDM Export]|r " .. string.format(L["Serialization failed: %s"], tostring(errValue)))
    elseif errCode == "compression_failed" then
        print("|cffff0000[CDM Export]|r " .. string.format(L["Compression failed: %s"], tostring(errValue)))
    elseif errCode == "base64_failed" then
        print("|cffff0000[CDM Export]|r " .. string.format(L["Base64 encoding failed: %s"], tostring(errValue)))
    elseif errCode == "no_categories_selected" then
        print("|cffff0000[CDM Export]|r " .. L["Select at least one category to export."])
    end
    return nil
end

local AYIJE_SCHEMA = 40
local AYIJE_BORDERS = { Ayije_Thin = "CDM_Thin", Ayije_Empty = "CDM_Empty" }

local function ImportSchema(payload)
    local ayije = payload.addon == "Ayije_CDM"
    local version = payload.schemaVersion
    if version == nil then
        -- Earlier single-profile exports omitted the database version.
        local data = payload.data or payload
        if type(data) ~= "table" then return 0 end
        if not ayije then
            if data.hideZeroCharges ~= nil then return 48 end
            if data.castBarShowTicks ~= nil then return 47 end
            if data.buffSpacing ~= nil then return 46 end
        end
        if payload.segments or data.buffBarGroups or data.cooldownColorThresholdEnabled ~= nil
            or (ayije and payload.profile_export_version and not payload.version) then
            return AYIJE_SCHEMA
        end
        return 0
    end
    local maximum = ayije and AYIJE_SCHEMA or API:GetProfileSchemaVersion()
    if type(version) == "number" and version >= 0 and version <= maximum and version == math.floor(version) then
        return version
    end
end

local function CopyResourceBorders(profile)
    local color, size = profile.borderColor, profile.borderSize
    if color and color.r == 0 and color.g == 0 and color.b == 0 and color.a == 1 then color = nil end
    if not color and (not size or size == 1) then return end
    local settings = profile.resourceBarSettings or {}
    profile.resourceBarSettings = settings
    for class, bars in pairs(CDM.CLASS_BARS) do
        settings[class] = settings[class] or {}
        for _, key in ipairs(bars) do
            local bar = settings[class][key] or {}
            settings[class][key] = bar
            if color and not bar.borderColor then bar.borderColor = CDM:DeepCopy(color) end
            if size and size ~= 1 and not bar.borderThickness then bar.borderThickness = size end
        end
    end
end

local function ConvertAyije(payload, prepared, version)
    local source, profile = payload.data or payload, prepared.profileData
    local selected
    if type(payload.segments) == "table" then
        selected = {}
        for _, id in ipairs(payload.segments) do selected[id] = true end
    end
    -- Saved profiles omit defaults. A partial export must only inherit
    -- Ayije defaults for categories the sender actually included.
    if not selected or selected.bars then
        if profile.buffBarIconGap == nil then profile.buffBarIconGap = 1 end
        if profile.buffBarShowName == nil then profile.buffBarShowName = true end
        profile.buffBarColor = profile.buffBarColor or { r = 0.4, g = 0.6, b = 0.9, a = 1 }
        profile.buffBarBackgroundColor = profile.buffBarBackgroundColor or { r = 0.1, g = 0.1, b = 0.1, a = 0.8 }
    end
    if not selected or selected.castbar then
        if profile.hideBlizzardCastBar == nil then profile.hideBlizzardCastBar = false end
        profile.castBarShowTicks = source.castBarShowArcaneMissilesTicks == true
    end
    profile.borderFile = AYIJE_BORDERS[profile.borderFile] or profile.borderFile
    for _, key in ipairs({ "trinketsHideAura", "desaturateOutOfResources", "castBarArcaneMissiles4Piece" }) do
        if source[key] == true then prepared.skippedCount = prepared.skippedCount + 1 end
    end
    CDM:ConvertAyijeProfile(profile, version)
    if not selected or selected.resources then CopyResourceBorders(profile) end
end

local function BuildPreparedImport(payload, existingProfiles)
    local sourceAddon = payload.addon
    local importAddon = sourceAddon == "Ayije_CDM" and "Ayije_CDM" or AddonName
    local prepared, buildErr = ProfileIO:BuildImportProfile(
        payload,
        importAddon,
        CDM.defaults,
        exportCategories,
        METADATA_KEYS,
        LEGACY_MIGRATION_KEYS,
        existingProfiles or (CDM_RebornDB and CDM_RebornDB.profiles)
    )
    if not prepared then
        local code = buildErr and buildErr.code
        if code == "missing_profile_metadata" then
            return nil, MapImportErrorCode(code)
        end
        if code == "wrong_addon" then
            return nil, string.format(L["Profile is for a different addon: %s"], tostring(buildErr.addon))
        end
        return nil, MapImportErrorCode(code)
    end

    local version = ImportSchema(payload)
    if not version then return nil, L["Invalid profile version"] end
    -- Both Ayije and older CDM exports need these retired switches for
    -- migrations 48 and 49. They are no longer in CDM's export categories.
    local source = payload.data or payload
    if type(source) ~= "table" then return nil, L["Invalid profile data"] end
    if version < 48 and source.cooldownColorThresholdEnabled == true then
        prepared.profileData.cooldownColorThresholdEnabled = true
    end
    if version < 49 and source.resourcesEnabled == false then
        prepared.profileData.resourcesEnabled = false
    end
    if sourceAddon == "Ayije_CDM" then
        if not pcall(ConvertAyije, payload, prepared, version) then return nil, L["Invalid profile data"] end
        version = API:GetProfileSchemaVersion()
    end
    prepared.schemaVersion = version
    prepared.sourceAddon = sourceAddon
    return prepared
end

local function PrepareProfileCollection(payload)
    if payload.addon ~= AddonName and payload.addon ~= "Ayije_CDM" then
        return nil, L["Profile is for a different addon"]
    end
    if payload.profile_collection_version ~= 1 then return nil, L["Invalid profile version"] end
    local version = ImportSchema(payload)
    if not version then return nil, L["Invalid profile version"] end
    if type(payload.profiles) ~= "table" or not next(payload.profiles) then return nil, L["Invalid profile data"] end
    local prepared = {
        isCollection = true, sourceAddon = payload.addon, profileCount = 0, assignmentCount = 0,
        importedCount = 0, skippedCount = 0, nameMap = {},
        collection = { profiles = {}, profileKeys = {}, specProfiles = {},
            schemaVersion = payload.addon == "Ayije_CDM" and API:GetProfileSchemaVersion() or version },
    }
    local reserved, names = {}, {}
    for name in pairs(CDM_RebornDB and CDM_RebornDB.profiles or {}) do reserved[name] = true end
    for name, profile in pairs(payload.profiles) do
        if type(name) ~= "string" or name == "" or type(profile) ~= "table" then return nil, L["Invalid profile data"] end
        names[#names + 1] = name
        if #names > 1000 then return nil, L["Invalid profile data"] end
    end
    table.sort(names)
    for _, name in ipairs(names) do
        local profile, err = BuildPreparedImport({
            profile_export_version = 1, addon = payload.addon, profileName = name, data = payload.profiles[name],
            schemaVersion = version,
        }, reserved)
        if not profile then return nil, err end
        reserved[profile.profileName] = true
        prepared.nameMap[name] = profile.profileName
        prepared.collection.profiles[profile.profileName] = profile.profileData
        prepared.profileCount = prepared.profileCount + 1
        prepared.importedCount = prepared.importedCount + profile.importedCount
        prepared.skippedCount = prepared.skippedCount + profile.skippedCount
    end
    if payload.profileKeys ~= nil and type(payload.profileKeys) ~= "table"
        or payload.specProfiles ~= nil and type(payload.specProfiles) ~= "table" then return nil, L["Invalid profile data"] end
    for character, sourceName in pairs(payload.profileKeys or {}) do
        if type(character) ~= "string" or type(sourceName) ~= "string" then return nil, L["Invalid profile data"] end
        local name = prepared.nameMap[sourceName]
        if name then
            prepared.collection.profileKeys[character] = name
            prepared.assignmentCount = prepared.assignmentCount + 1
        else prepared.skippedCount = prepared.skippedCount + 1 end
    end
    for character, data in pairs(payload.specProfiles or {}) do
        if type(character) ~= "string" or type(data) ~= "table" or data.enabled ~= nil and type(data.enabled) ~= "boolean" then
            return nil, L["Invalid profile data"]
        end
        local dest = { enabled = data.enabled }
        for index = 1, 4 do
            local sourceName = data[index]
            if sourceName == nil then sourceName = data[tostring(index)] end
            if sourceName ~= nil then
                if type(sourceName) ~= "string" then return nil, L["Invalid profile data"] end
                local name = prepared.nameMap[sourceName]
                if name then dest[index] = name; prepared.assignmentCount = prepared.assignmentCount + 1
                else prepared.skippedCount = prepared.skippedCount + 1 end
            end
        end
        prepared.collection.specProfiles[character] = dest
    end
    if payload.addon == "Ayije_CDM" then
        -- An existing CDM spec assignment would otherwise override Ayije's
        -- character profile even when the source has spec switching off.
        for character in pairs(prepared.collection.profileKeys) do
            local spec = prepared.collection.specProfiles[character]
            if spec then
                spec.enabled = spec.enabled == true
            elseif CDM_RebornDB.specProfiles and CDM_RebornDB.specProfiles[character] then
                prepared.collection.specProfiles[character] = { enabled = false }
            end
        end
        prepared.collection.defaultProfile = prepared.nameMap.Default
    end
    if payload.defaultProfile ~= nil then
        if type(payload.defaultProfile) ~= "string" then return nil, L["Invalid profile data"] end
        prepared.collection.defaultProfile = prepared.nameMap[payload.defaultProfile]
        if not prepared.collection.defaultProfile then prepared.skippedCount = prepared.skippedCount + 1 end
    end
    return prepared
end

function API:PrepareProfileImport(encodedString)
    if type(encodedString) ~= "string" or encodedString == "" then return nil, L["No import string provided"] end
    if not ProfileIO then return nil, L["Invalid profile data"] end
    local payload, decodeErr = ProfileIO:DecodePayload(encodedString)
    if not payload then return nil, MapImportErrorCode(decodeErr) end
    if payload.profile_collection_version ~= nil or payload.profiles ~= nil then return PrepareProfileCollection(payload) end
    return BuildPreparedImport(payload)
end

local function ApplyPreparedImport(prepared)
    local ok, importErr
    if prepared.isCollection then ok, importErr = API:ImportProfileCollectionData(prepared.collection)
    else ok, importErr = API:ImportProfileData(prepared.profileName, prepared.profileData, prepared.schemaVersion) end
    if not ok then
        local mapped = MapImportErrorCode(importErr)
        return false, mapped or importErr or L["Failed to import profile"]
    end

    if API.MarkSpecDataDirty then
        API:MarkSpecDataDirty()
    end
    local msg
    if prepared.isCollection then
        msg = string.format(L["Imported %d profiles and %d character/spec assignments."], prepared.profileCount, prepared.assignmentCount)
    else msg = string.format(L["Imported %d settings as '%s'"], prepared.importedCount, prepared.profileName) end
    if prepared.skippedCount and prepared.skippedCount > 0 then
        msg = msg .. string.format(L[" (%d skipped)"], prepared.skippedCount)
    end
    return true, msg, prepared
end

function API:ImportProfile(encodedString)
    local prepared, prepareErr = API:PrepareProfileImport(encodedString)
    if not prepared then return false, prepareErr end
    return ApplyPreparedImport(prepared)
end

local function CollectionPayload(database, addon)
    if type(database) ~= "table" or type(database.profiles) ~= "table" then return nil end
    local global = type(database.global) == "table" and database.global or {}
    local version = global.schemaVersion
    if version == nil then version = 0 end
    return {
        profile_collection_version = 1, addon = addon, schemaVersion = version,
        profiles = database.profiles, profileKeys = database.profileKeys, specProfiles = database.specProfiles,
        defaultProfile = global.defaultProfile,
    }
end

function API:ExportAllProfiles()
    local payload = CollectionPayload(CDM_RebornDB, AddonName)
    if not payload then return nil, L["Invalid profile data"] end
    payload.blizzardTracking = CaptureBlizzardTracking()
    if not payload.blizzardTracking then
        print("|cffff0000[CDM Export]|r " .. L["Blizzard tracking is unavailable; the profile export will omit it."])
    end
    local encoded, err = ProfileIO:EncodePayload(CDM:DeepCopy(payload))
    if not encoded then return nil, MapImportErrorCode(err) end
    return encoded
end

function API:ImportAllAyijeProfiles()
    -- The source DB is read only inside this explicitly invoked action.
    local source = rawget(_G, "Ayije_CDMDB")
    local payload = CollectionPayload(source, "Ayije_CDM")
    if not payload then return false, L["Enable AyijeCDM alongside CDM and reload once to make its saved profiles available."] end
    local prepared, err = PrepareProfileCollection(payload)
    if not prepared then return false, err end
    return ApplyPreparedImport(prepared)
end

local externalImportNotice
local function ShowExternalImportNotice()
    if not externalImportNotice or externalImportNotice:GetParent() ~= ns.ConfigFrame then
        local popup = UI.CreateModalOverlay()
        local window = popup.window
        window:SetSize(360, 180)
        local title = UI.CreateHeader(window, L["Profile Imported"])
        title:ClearAllPoints()
        title:SetPoint("TOPLEFT", 18, -44)
        local message = window:CreateFontString(nil, "ARTWORK", "CDM_Font14")
        message:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -12)
        message:SetWidth(324)
        message:SetJustifyH("LEFT")
        message:SetWordWrap(true)
        message:SetText(L["Some anchors may need adjustment after importing this profile."])
        UI.SetTextMuted(message)
        local close = UI.CreateTextButton(window)
        close:SetSize(90, 26)
        close:SetPoint("BOTTOMRIGHT", -18, 18)
        close:SetText(L["Close"])
        close:SetScript("OnClick", function() popup:Hide() end)
        externalImportNotice = popup
    end
    externalImportNotice:Show()
end

StaticPopupDialogs["CDM_CONFIRM_IMPORT_ALL_AYIJE_PROFILES"] = {
    text = L["Import all AyijeCDM profiles? Existing profiles will be kept. Imported character, specialization and default assignments will take effect."],
    button1 = L["Import"],
    button2 = L["Cancel"],
    OnAccept = function(self, data)
        if data and data.onAccept then data.onAccept() end
    end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

function ns.CreateProfileTransfers(page, dropdown)
    local importBtn = UI.CreateTextButton(page)
    importBtn:SetSize(120, 26)
    importBtn:SetPoint("LEFT", dropdown, "RIGHT", 12, 0)
    importBtn:SetText(L["Import"])

    local openExport = UI.CreateTextButton(page)
    openExport:SetSize(120, 26)
    openExport:SetPoint("LEFT", importBtn, "RIGHT", 8, 0)
    openExport:SetText(L["Export"])

    local importStatus = page:CreateFontString(nil, "ARTWORK", "CDM_Font14")
    importStatus:SetPoint("TOPLEFT", dropdown, "BOTTOMLEFT", 0, -4)
    importStatus:SetWidth(520)
    importStatus:SetJustifyH("LEFT")
    importStatus:SetWordWrap(true)
    activeStatusFontString = importStatus
    ApplyImportStatus(importStatus)

    local function ShowImportResult(success, message, prepared)
        SetImportStatus(importStatus, success, message)
        if success and prepared.sourceAddon == "Ayije_CDM" then
            ShowExternalImportNotice()
        end
    end

    local importPopup
    importBtn:SetScript("OnClick", function()
        if not importPopup then
            local popup = UI.CreateModalOverlay()
            local window = popup.window
            window:SetSize(500, 290)

            local boxFrame, editBox = UI.CreateScrollableEditBox(window, 464, 100, 420)
            boxFrame:SetPoint("TOPLEFT", 18, -36)

            local supported = window:CreateFontString(nil, "ARTWORK", "CDM_Font14")
            supported:SetPoint("TOPLEFT", boxFrame, "BOTTOMLEFT", 0, -12)
            supported:SetJustifyH("LEFT")
            supported:SetText(L["Supported import strings"] .. "\n\n- " .. L["CDM"] .. "\n- " .. L["Ayije"])
            UI.SetTextMuted(supported)

            local errorText = window:CreateFontString(nil, "ARTWORK", "CDM_Font12")
            errorText:SetPoint("TOPLEFT", supported, "BOTTOMLEFT", 0, -6)
            errorText:SetWidth(464)
            errorText:SetJustifyH("LEFT")
            errorText:SetWordWrap(true)

            local confirm = UI.CreateTextButton(window)
            confirm:SetSize(90, 26)
            confirm:SetPoint("BOTTOMRIGHT", -116, 18)
            confirm:SetText(L["Import"])
            confirm:SetScript("OnClick", function()
                local prepared, err = API:PrepareProfileImport(editBox:GetText())
                if not prepared then
                    errorText:SetText(err)
                    UI.SetTextError(errorText)
                    return
                end
                popup:Hide()
                ShowImportResult(ApplyPreparedImport(prepared))
            end)

            local cancel = UI.CreateTextButton(window)
            cancel:SetSize(90, 26)
            cancel:SetPoint("BOTTOMRIGHT", -18, 18)
            cancel:SetText(L["Cancel"])
            cancel:SetScript("OnClick", function() popup:Hide() end)

            local ayijeBtn = UI.CreateTextButton(window)
            ayijeBtn:SetSize(110, 26)
            ayijeBtn:SetPoint("BOTTOMLEFT", 18, 18)
            ayijeBtn:SetText(L["Import Ayije"])

            local ayijeHint = window:CreateFontString(nil, "ARTWORK", "CDM_Font12")
            ayijeHint:SetPoint("LEFT", ayijeBtn, "RIGHT", 10, 0)
            ayijeHint:SetWidth(142)
            ayijeHint:SetJustifyH("LEFT")
            ayijeHint:SetWordWrap(true)
            ayijeHint:SetText(L["Requires AyijeCDM to be enabled and reloaded."])
            UI.SetTextMuted(ayijeHint)

            ayijeBtn:SetScript("OnClick", function()
                popup:Hide()
                StaticPopup_Show("CDM_CONFIRM_IMPORT_ALL_AYIJE_PROFILES", nil, nil, {
                    onAccept = function()
                        ShowImportResult(API:ImportAllAyijeProfiles())
                    end,
                })
            end)

            popup:HookScript("OnHide", function() editBox:ClearFocus() end)
            importPopup = { overlay = popup, editBox = editBox, errorText = errorText }
        end
        importPopup.editBox:SetText("")
        importPopup.errorText:SetText("")
        importPopup.overlay:Show()
        importPopup.editBox:SetFocus()
    end)

    local categories = UI.CreateModalOverlay()
    local window = categories.window
    openExport:SetScript("OnClick", function() categories:Show() end)

    local exportHeader = UI.CreateHeader(window, L["Export Profile"])
    exportHeader:SetPoint("TOPLEFT", 18, -32)

    local exportDesc = window:CreateFontString(nil, "ARTWORK", "CDM_Font14")
    exportDesc:SetPoint("TOPLEFT", exportHeader, "BOTTOMLEFT", 0, -15)
    exportDesc:SetText(L["Select categories to export. Blizzard tracking for this spec is included."])
    UI.SetTextMuted(exportDesc)

    local checkboxes = {}
    local sortedCategories = GetCategoryOrder()
    local categoryCount = 0
    local columnWidth = 155
    local labelWidth = 115
    local rowHeight = 36

    for i, categoryId in ipairs(sortedCategories) do
        local categoryDef = exportCategories[categoryId]
        if categoryDef then
            categoryCount = categoryCount + 1
            local checkbox = UI.CreateModernCheckbox(
                window,
                categoryDef.label,
                true,
                nil
            )

            local col = (categoryCount - 1) % 3
            local row = math.floor((categoryCount - 1) / 3)
            checkbox:SetPoint("TOPLEFT", exportDesc, "BOTTOMLEFT", col * columnWidth, -12 - (row * rowHeight))
            checkbox:SetSize(columnWidth - 10, rowHeight)
            if checkbox.label then
                checkbox.label:SetWidth(labelWidth)
                checkbox.label:SetJustifyH("LEFT")
                checkbox.label:SetWordWrap(true)
            end

            checkboxes[categoryId] = checkbox
        end
    end

    local exportBtn = UI.CreateTextButton(window)
    exportBtn:SetSize(120, 26)
    local rowCount = math.max(1, math.ceil(categoryCount / 3))
    local exportBtnYOffset = -12 - (rowCount * rowHeight) - 8
    exportBtn:SetPoint("TOPLEFT", exportDesc, "BOTTOMLEFT", 0, exportBtnYOffset)
    exportBtn:SetText(L["Export"])

    window:SetSize(500, 154 + rowCount * rowHeight)

    local exportPopup
    local function ShowExportString(exportString)
        if not exportPopup then
            local popup = UI.CreateModalOverlay()
            local window = popup.window
            window:SetSize(500, 240)

            local title = UI.CreateHeader(window, L["Export Profile"])
            title:ClearAllPoints()
            title:SetPoint("TOPLEFT", 18, -42)

            local hint = window:CreateFontString(nil, "ARTWORK", "CDM_Font14")
            hint:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
            hint:SetText(L["Export String (Ctrl+C to copy):"])
            UI.SetTextMuted(hint)

            local boxFrame, editBox = UI.CreateScrollableEditBox(window, 464, 80, 420)
            boxFrame:SetPoint("TOPLEFT", hint, "BOTTOMLEFT", 0, -8)

            local close = UI.CreateTextButton(window)
            close:SetSize(90, 26)
            close:SetPoint("BOTTOMRIGHT", -18, 18)
            close:SetText(L["Close"])
            close:SetScript("OnClick", function() popup:Hide() end)

            popup:HookScript("OnHide", function() editBox:ClearFocus() end)
            exportPopup = { overlay = popup, editBox = editBox }
        end
        categories:Hide()
        exportPopup.editBox:SetText(exportString)
        exportPopup.overlay:Show()
        exportPopup.editBox:HighlightText()
        exportPopup.editBox:SetFocus()
    end

    exportBtn:SetScript("OnClick", function()
        local selectedCategories = {}
        for categoryId, checkbox in pairs(checkboxes) do
            if checkbox:GetChecked() then
                selectedCategories[categoryId] = true
            end
        end

        local exportString = API:ExportProfile(selectedCategories)
        if exportString then
            ShowExportString(exportString)
        else
            print("|cffff0000[CDM]|r " .. L["Export failed."])
        end
    end)

    local exportAllBtn = UI.CreateTextButton(window)
    exportAllBtn:SetSize(150, 26)
    exportAllBtn:SetPoint("LEFT", exportBtn, "RIGHT", 8, 0)
    exportAllBtn:SetText(L["Export all Profiles"])
    exportAllBtn:SetScript("OnClick", function()
        local exported, err = API:ExportAllProfiles()
        if exported then ShowExportString(exported)
        else print("|cffff0000[CDM]|r " .. (err or L["Export failed."])) end
    end)

    return importStatus
end
