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
    if errCode == "invalid_blizzard_tracking" then
        return L["Invalid Blizzard cooldown tracking data"]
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

local function ValidateBlizzardTracking(value)
    if value == nil then return nil end
    if type(value) ~= "table" or value.version ~= 1 or not SafeID(value.specID)
        or type(value.entries) ~= "table" then return nil, "invalid_blizzard_tracking" end
    local entryCount = 0
    for key in pairs(value.entries) do
        if type(key) ~= "number" or key < 1 or key > 4096 or key ~= math.floor(key) then
            return nil, "invalid_blizzard_tracking"
        end
        entryCount = entryCount + 1
    end
    if entryCount ~= #value.entries then return nil, "invalid_blizzard_tracking" end
    local result, seen = { version = 1, specID = value.specID, entries = {} }, {}
    for _, entry in ipairs(value.entries) do
        if type(entry) ~= "table" or not TRACKED_CATEGORIES[entry.category]
            or entry.cooldownID ~= nil and not SafeID(entry.cooldownID)
            or entry.spellID ~= nil and not SafeID(entry.spellID)
            or entry.cooldownID == nil and entry.spellID == nil then
            return nil, "invalid_blizzard_tracking"
        end
        local identity = entry.cooldownID or -entry.spellID
        if not seen[identity] then
            result.entries[#result.entries + 1] = {
                cooldownID = entry.cooldownID, spellID = entry.spellID, category = entry.category,
            }
            seen[identity] = true
        end
    end
    return result
end

local function InferGroupTracking(profileData)
    local specID = SafeID(CDM:GetCurrentSpecID())
    if not specID or type(profileData) ~= "table" then return nil end
    local categories = Enum and Enum.CooldownViewerCategory
    if not categories then return nil end
    local result, seen = { version = 1, specID = specID, entries = {} }, {}
    for _, definition in ipairs({ { "cooldownGroups", categories.Essential }, { "buffGroups", categories.TrackedBuff } }) do
        local bySpec = profileData[definition[1]]
        local groups = type(bySpec) == "table" and (bySpec[specID] or bySpec[tostring(specID)])
        if type(groups) == "table" then
            for _, group in ipairs(groups) do
                if type(group) == "table" and type(group.spells) == "table" then
                    for _, spellID in ipairs(group.spells) do
                        if SafeID(spellID) and spellID < CDM.CONST.TRINKET_SENTINEL_BASE and not seen[spellID] then
                            result.entries[#result.entries + 1] = { spellID = spellID, category = definition[2] }
                            seen[spellID] = true
                        end
                    end
                end
            end
        end
    end
    return #result.entries > 0 and result or nil
end

local function FindMissingBlizzardTracking(tracking)
    if not tracking then return {}, 0 end
    if tracking.specID ~= CDM:GetCurrentSpecID() then return nil, "spec_mismatch" end
    local settings, provider = GetBlizzardProvider()
    if not provider then return nil, "unavailable" end
    local providerEntries = ReadProviderEntries(provider)
    if not providerEntries then return nil, "unavailable" end
    local byID, bySpell = {}, {}
    for _, entry in ipairs(providerEntries) do
        byID[entry.id] = entry.info
        local spellID = SafeID(entry.info.spellID)
        local active = IsTrackedCategory(entry.info.category)
        if spellID and (not bySpell[spellID] or active) then bySpell[spellID] = entry.id end
        if type(entry.info.linkedSpellIDs) == "table" then
            for _, linkedID in ipairs(entry.info.linkedSpellIDs) do
                linkedID = SafeID(linkedID)
                if linkedID and (not bySpell[linkedID] or active) then bySpell[linkedID] = entry.id end
            end
        end
    end
    local missing, unresolved, seen = {}, 0, {}
    for _, wanted in ipairs(tracking.entries) do
        local cooldownID = wanted.cooldownID
        local info = cooldownID and byID[cooldownID]
        if wanted.spellID and (not info or SafeID(info.spellID) ~= wanted.spellID) then
            cooldownID = bySpell[wanted.spellID]
            info = cooldownID and byID[cooldownID]
        end
        if wanted.spellID and bySpell[wanted.spellID]
            and IsTrackedCategory(byID[bySpell[wanted.spellID]].category) then
            cooldownID = bySpell[wanted.spellID]
            info = byID[cooldownID]
        end
        if info and not seen[cooldownID] then
            seen[cooldownID] = true
            local current = info.category
            if current ~= nil and not (issecretvalue and issecretvalue(current))
                and not IsTrackedCategory(current) then
                local targetCategory = wanted.category
                if not wanted.cooldownID and C_CooldownViewer
                    and C_CooldownViewer.GetCooldownViewerCooldownInfo then
                    local ok, native = pcall(C_CooldownViewer.GetCooldownViewerCooldownInfo, cooldownID)
                    if ok and type(native) == "table" and IsTrackedCategory(native.category) then
                        targetCategory = native.category
                    end
                end
                missing[#missing + 1] = {
                    cooldownID = cooldownID, spellID = SafeID(info.spellID) or wanted.spellID,
                    category = targetCategory,
                }
            end
        elseif not info then unresolved = unresolved + 1 end
    end
    return missing, unresolved, settings, provider
end

function API:GetMissingBlizzardTracking(prepared)
    return FindMissingBlizzardTracking(prepared and prepared.blizzardTracking)
end

function API:AddMissingBlizzardTracking(prepared)
    if InCombatLockdown() then return false, L["Cannot open config while in combat"] end
    local missing, unresolved, settings, provider = self:GetMissingBlizzardTracking(prepared)
    if not missing then
        if unresolved == "spec_mismatch" then return false, L["Blizzard tracking belongs to another specialization."] end
        return false, L["Blizzard cooldown settings are unavailable."]
    end
    local successStatus = Enum and Enum.CooldownLayoutStatus and Enum.CooldownLayoutStatus.Success
    if not settings or not provider or not provider.SetCooldownToCategory or successStatus == nil then
        return false, L["Blizzard cooldown settings are unavailable."]
    end
    local added, failed = 0, unresolved
    for _, entry in ipairs(missing) do
        local ok, status = pcall(provider.SetCooldownToCategory, provider, entry.cooldownID, entry.category)
        if ok and status == successStatus then added = added + 1 else failed = failed + 1 end
    end
    -- Changing Blizzard's tracking from addon code taints the cooldown viewers
    -- for the rest of the session; in combat they then fail on secret values.
    -- Save without rebuilding the viewers here; the caller reloads the UI.
    if added > 0 then
        local ok = pcall(settings.SaveCurrentLayout, settings)
        if not ok then return false, L["Blizzard cooldown tracking changed but could not be saved."] end
    end
    return true, string.format(L["Added %d spells to Blizzard tracking (%d unavailable)."], added, failed), added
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

local function BuildPreparedImport(payload, existingProfiles)
    -- Ayije is the source of this fork and shares its profile schema. Accept
    -- its exact export identity only during an explicit import; retain the
    -- shared validator for metadata, setting types and all other addon names.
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

    if sourceAddon == "Ayije_CDM" then
        local borders = { Ayije_Thin = "CDM_Thin", Ayije_Empty = "CDM_Empty" }
        local border = prepared.profileData.borderFile
        if type(border) == "string" and borders[border] then
            prepared.profileData.borderFile = borders[border]
        end
    end
    prepared.sourceAddon = sourceAddon
    local tracking, trackingErr = ValidateBlizzardTracking(payload.blizzardTracking)
    if trackingErr then return nil, MapImportErrorCode(trackingErr) end
    prepared.blizzardTracking = tracking or InferGroupTracking(prepared.profileData)
    return prepared
end

local function PrepareProfileCollection(payload)
    if payload.addon ~= AddonName and payload.addon ~= "Ayije_CDM" then
        return nil, L["Profile is for a different addon"]
    end
    if payload.profile_collection_version ~= 1 then return nil, L["Invalid profile version"] end
    local version = payload.schemaVersion
    if version == nil then version = 0 end
    if type(version) ~= "number" or version < 0 or version > API:GetProfileSchemaVersion() or version ~= math.floor(version) then
        return nil, L["Invalid profile version"]
    end
    if type(payload.profiles) ~= "table" or not next(payload.profiles) then return nil, L["Invalid profile data"] end
    local prepared = {
        isCollection = true, sourceAddon = payload.addon, profileCount = 0, assignmentCount = 0,
        importedCount = 0, skippedCount = 0, nameMap = {},
        collection = { profiles = {}, profileKeys = {}, specProfiles = {}, schemaVersion = version },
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
    if payload.defaultProfile ~= nil then
        if type(payload.defaultProfile) ~= "string" then return nil, L["Invalid profile data"] end
        prepared.collection.defaultProfile = prepared.nameMap[payload.defaultProfile]
        if not prepared.collection.defaultProfile then prepared.skippedCount = prepared.skippedCount + 1 end
    end
    local tracking, trackingErr = ValidateBlizzardTracking(payload.blizzardTracking)
    if trackingErr then return nil, MapImportErrorCode(trackingErr) end
    prepared.blizzardTracking = tracking
    return prepared
end

-- Strings from other addons are converted into a CDM payload first, then go
-- through the same validation and free-name logic as a CDM import.
local function PrepareAdapterImport(adapter, encodedString)
    local converted, convertErr = adapter.Convert(encodedString)
    if not converted then return nil, convertErr end
    local prepared, err = BuildPreparedImport({
        profile_export_version = 1, addon = AddonName,
        profileName = converted.profileName, data = converted.profileData,
    })
    if not prepared then return nil, err end
    local tracking = ValidateBlizzardTracking(converted.blizzardTracking)
    if tracking then prepared.blizzardTracking = tracking end
    prepared.sourceAddon = adapter.id
    prepared.sourceLabel = adapter.label
    prepared.report = converted.report
    prepared.requiresName = true
    return prepared
end

function API:PrepareProfileImport(encodedString)
    if type(encodedString) ~= "string" or encodedString == "" then return nil, L["No import string provided"] end
    if not ProfileIO then return nil, L["Invalid profile data"] end
    local adapter = ns.ImportAdapters and ns.ImportAdapters.Find(encodedString)
    if adapter then return PrepareAdapterImport(adapter, encodedString) end
    local payload, decodeErr = ProfileIO:DecodePayload(encodedString)
    if not payload then return nil, MapImportErrorCode(decodeErr) end
    if payload.profile_collection_version ~= nil or payload.profiles ~= nil then return PrepareProfileCollection(payload) end
    return BuildPreparedImport(payload)
end

local function ApplyPreparedImport(prepared)
    local ok, importErr
    if prepared.isCollection then ok, importErr = API:ImportProfileCollectionData(prepared.collection)
    else ok, importErr = API:ImportProfileData(prepared.profileName, prepared.profileData) end
    if not ok then
        local mapped = MapImportErrorCode(importErr)
        return false, mapped or importErr or L["Failed to import profile"]
    end

    if API.MarkSpecDataDirty then
        API:MarkSpecDataDirty()
    end
    if prepared.isCollection and not prepared.blizzardTracking then
        local active = prepared.collection.profiles[CDM.activeProfileName]
        if active then prepared.blizzardTracking = InferGroupTracking(active) end
    end

    local msg
    if prepared.isCollection then
        msg = string.format(L["Imported %d profiles and %d character/spec assignments."], prepared.profileCount, prepared.assignmentCount)
    else msg = string.format(L["Imported %d settings as '%s'"], prepared.importedCount, prepared.profileName) end
    if prepared.skippedCount and prepared.skippedCount > 0 then
        msg = msg .. string.format(" (%d skipped)", prepared.skippedCount)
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

local trackingNotice
local function ShowBlizzardTrackingNotice(prepared, statusFont, importMessage)
    local missing, unresolved = API:GetMissingBlizzardTracking(prepared)
    if not missing then
        local detail = unresolved == "spec_mismatch"
            and L["Blizzard tracking belongs to another specialization. Import while using that specialization to add its spells."]
            or L["Blizzard cooldown settings are unavailable."]
        SetImportStatus(statusFont, true, importMessage .. " " .. detail)
        return false
    end
    if #missing == 0 then
        if unresolved > 0 then
            SetImportStatus(statusFont, true, importMessage .. " "
                .. string.format(L["%d exported spells are unavailable in Blizzard's cooldown settings."], unresolved))
        end
        return false
    end

    if not trackingNotice or trackingNotice.popup:GetParent() ~= ns.ConfigFrame then
        local popup = UI.CreateModalOverlay()
        local window = popup.window
        window:SetSize(450, 270)
        local title = UI.CreateHeader(window, L["Missing Blizzard tracked spells"])
        title:ClearAllPoints()
        title:SetPoint("TOPLEFT", 18, -42)
        local message = window:CreateFontString(nil, "ARTWORK", "CDM_Font14")
        message:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -12)
        message:SetWidth(414)
        message:SetJustifyH("LEFT")
        message:SetWordWrap(true)
        UI.SetTextMuted(message)
        local list = window:CreateFontString(nil, "ARTWORK", "CDM_Font14")
        list:SetPoint("TOPLEFT", message, "BOTTOMLEFT", 0, -12)
        list:SetWidth(414)
        list:SetJustifyH("LEFT")
        list:SetWordWrap(true)
        UI.SetTextMuted(list)
        local add = UI.CreateTextButton(window)
        add:SetSize(155, 26)
        add:SetPoint("BOTTOMLEFT", 18, 18)
        add:SetText(L["Add and reload"])
        local keep = UI.CreateTextButton(window)
        keep:SetSize(155, 26)
        keep:SetPoint("LEFT", add, "RIGHT", 8, 0)
        keep:SetText(L["Keep current tracking"])
        keep:SetScript("OnClick", function() popup:Hide() end)
        trackingNotice = { popup = popup, message = message, list = list, add = add }
    end

    local names = {}
    for index = 1, math.min(6, #missing) do
        local spellID = missing[index].spellID
        local name
        if spellID and C_Spell and C_Spell.GetSpellName then
            local ok, value = pcall(C_Spell.GetSpellName, spellID)
            if ok and not (issecretvalue and issecretvalue(value)) and type(value) == "string" then name = value end
        end
        names[#names + 1] = name or string.format(L["Cooldown %d"], missing[index].cooldownID)
    end
    if #missing > #names then names[#names + 1] = string.format(L["and %d more"], #missing - #names) end
    local message = string.format(
        L["This import includes %d entries that are not tracked in Blizzard's cooldown settings. Add them now? Existing tracked entries will stay enabled. Your UI reloads afterwards so Blizzard's cooldown viewer keeps working in combat."],
        #missing
    )
    if prepared.sourceAddon == "Ayije_CDM" then
        message = message .. " " .. L["Some anchors may need adjustment after importing this profile."]
    end
    trackingNotice.message:SetText(message)
    trackingNotice.list:SetText(table.concat(names, ", "))
    trackingNotice.add:SetScript("OnClick", function()
        local ok, detail, added = API:AddMissingBlizzardTracking(prepared)
        SetImportStatus(statusFont, ok, ok and (importMessage .. " " .. detail) or detail)
        trackingNotice.popup:Hide()
        if ok and added and added > 0 then
            print("|cff00ccff[CDM]|r " .. detail .. " " .. L["Reloading the UI."])
            ReloadUI()
        end
    end)
    trackingNotice.popup:Show()
    return true
end

-- Converted imports ask for the new profile's name. A taken name is refused
-- rather than overwritten.
local namePrompt
local function ShowImportNamePrompt(prepared, onConfirm)
    if not namePrompt or namePrompt.popup:GetParent() ~= ns.ConfigFrame then
        local popup = UI.CreateModalOverlay()
        local window = popup.window
        window:SetSize(400, 200)
        local title = UI.CreateHeader(window, L["Name the New Profile"])
        title:ClearAllPoints()
        title:SetPoint("TOPLEFT", 18, -42)
        local message = window:CreateFontString(nil, "ARTWORK", "CDM_Font14")
        message:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -10)
        message:SetWidth(364)
        message:SetJustifyH("LEFT")
        message:SetWordWrap(true)
        UI.SetTextMuted(message)
        local editBox = UI.CreateEditBox(window)
        editBox:SetSize(240, 22)
        editBox:SetPoint("TOPLEFT", message, "BOTTOMLEFT", 0, -12)
        editBox:SetMaxLetters(64)
        local errorText = window:CreateFontString(nil, "ARTWORK", "CDM_Font12")
        errorText:SetPoint("TOPLEFT", editBox, "BOTTOMLEFT", 0, -8)
        errorText:SetWidth(364)
        errorText:SetJustifyH("LEFT")
        errorText:SetWordWrap(true)
        local confirm = UI.CreateTextButton(window)
        confirm:SetSize(90, 26)
        confirm:SetPoint("BOTTOMRIGHT", -116, 18)
        confirm:SetText(L["Import"])
        local cancel = UI.CreateTextButton(window)
        cancel:SetSize(90, 26)
        cancel:SetPoint("BOTTOMRIGHT", -18, 18)
        cancel:SetText(L["Cancel"])
        cancel:SetScript("OnClick", function() popup:Hide() end)
        popup:HookScript("OnHide", function() editBox:ClearFocus() end)
        namePrompt = { popup = popup, message = message, editBox = editBox, errorText = errorText, confirm = confirm }
    end

    local function Submit()
        local name = strtrim(namePrompt.editBox:GetText() or "")
        if name == "" then
            namePrompt.errorText:SetText(L["Enter a profile name."])
            UI.SetTextError(namePrompt.errorText)
            return
        end
        local profiles = CDM_RebornDB and CDM_RebornDB.profiles
        if profiles and profiles[name] then
            namePrompt.errorText:SetText(string.format(L["A profile named '%s' already exists. Choose another name."], name))
            UI.SetTextError(namePrompt.errorText)
            return
        end
        namePrompt.popup:Hide()
        prepared.profileName = name
        onConfirm(prepared)
    end

    namePrompt.message:SetText(string.format(L["Converted from %s. Existing profiles are not changed."],
        prepared.sourceLabel or prepared.sourceAddon or ""))
    namePrompt.editBox:SetText(prepared.profileName or "")
    namePrompt.errorText:SetText("")
    namePrompt.editBox:SetScript("OnEnterPressed", Submit)
    namePrompt.confirm:SetScript("OnClick", Submit)
    namePrompt.popup:Show()
    namePrompt.editBox:SetFocus()
    namePrompt.editBox:HighlightText()
end

-- Lists what a converted import skipped or approximated. onClose runs once,
-- however the popup is dismissed.
local reportPopup
local function ShowImportReport(prepared, onClose)
    if not reportPopup or reportPopup.popup:GetParent() ~= ns.ConfigFrame then
        local popup = UI.CreateModalOverlay()
        local window = popup.window
        window:SetSize(520, 340)
        local title = UI.CreateHeader(window, L["Import Report"])
        title:ClearAllPoints()
        title:SetPoint("TOPLEFT", 18, -42)
        local message = window:CreateFontString(nil, "ARTWORK", "CDM_Font14")
        message:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -10)
        message:SetWidth(484)
        message:SetJustifyH("LEFT")
        message:SetWordWrap(true)
        UI.SetTextMuted(message)
        local boxFrame, editBox = UI.CreateScrollableEditBox(window, 484, 170, 440)
        boxFrame:SetPoint("TOPLEFT", message, "BOTTOMLEFT", 0, -10)
        local close = UI.CreateTextButton(window)
        close:SetSize(90, 26)
        close:SetPoint("BOTTOMRIGHT", -18, 18)
        close:SetText(L["Close"])
        close:SetScript("OnClick", function() popup:Hide() end)
        reportPopup = { popup = popup, message = message, editBox = editBox }
        popup:HookScript("OnHide", function()
            editBox:ClearFocus()
            local callback = reportPopup.onClose
            reportPopup.onClose = nil
            if callback then callback() end
        end)
    end
    local report = prepared.report
    reportPopup.message:SetText(string.format(
        L["Imported from %s as '%s'. Positions are approximate; adjust them in Anchor Mode. These settings were approximated or not imported:"],
        prepared.sourceLabel or prepared.sourceAddon or "", prepared.profileName or ""))
    reportPopup.editBox:SetText(report:ToText())
    reportPopup.editBox:SetCursorPosition(0)
    reportPopup.onClose = onClose
    reportPopup.popup:Show()
end

StaticPopupDialogs["CDM_CONFIRM_IMPORT_ALL_AYIJE_PROFILES"] = {
    text = L["Import all AyijeCDM profiles? This may add many profiles."],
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

local function CreateImportExportTab(page)
    local importHeader = UI.CreateHeader(page, L["Import Profile"])
    importHeader:SetPoint("TOPLEFT", 35, -15)

    local importDesc = page:CreateFontString(nil, "ARTWORK", "CDM_Font14")
    importDesc:SetPoint("TOPLEFT", importHeader, "BOTTOMLEFT", 0, -15)
    importDesc:SetText(L["Paste an export string to import a profile."])
    UI.SetTextMuted(importDesc)

    local supportedLabel = page:CreateFontString(nil, "ARTWORK", "CDM_Font12")
    supportedLabel:SetPoint("TOPLEFT", importDesc, "BOTTOMLEFT", 0, -4)
    supportedLabel:SetText(L["Supports CDM and AyijeCDM export strings."])
    UI.SetTextMuted(supportedLabel)

    local importBtn = UI.CreateTextButton(page)
    importBtn:SetSize(120, 26)
    importBtn:SetPoint("TOPLEFT", supportedLabel, "BOTTOMLEFT", 0, -16)
    importBtn:SetText(L["Import"])

    local ayijeBtn = UI.CreateTextButton(page)
    ayijeBtn:SetSize(190, 26)
    ayijeBtn:SetPoint("TOPLEFT", importBtn, "BOTTOMLEFT", 0, -14)
    ayijeBtn:SetText(L["Import all Ayije profiles"])

    local ayijeHint = page:CreateFontString(nil, "ARTWORK", "CDM_Font12")
    ayijeHint:SetPoint("LEFT", ayijeBtn, "RIGHT", 10, 0)
    ayijeHint:SetWidth(280)
    ayijeHint:SetJustifyH("LEFT")
    ayijeHint:SetWordWrap(true)
    ayijeHint:SetText(L["Requires AyijeCDM to be enabled and reloaded."])
    UI.SetTextMuted(ayijeHint)

    local collectionHint = page:CreateFontString(nil, "ARTWORK", "CDM_Font12")
    collectionHint:SetPoint("TOPLEFT", ayijeBtn, "BOTTOMLEFT", 0, -9)
    collectionHint:SetWidth(520)
    collectionHint:SetJustifyH("LEFT")
    collectionHint:SetWordWrap(true)
    collectionHint:SetText(L["All-profile transfers include character/spec assignments. Existing profiles are kept; imported names receive a suffix if needed."])
    UI.SetTextMuted(collectionHint)

    local importStatus = page:CreateFontString(nil, "ARTWORK", "CDM_Font14")
    importStatus:SetPoint("TOPLEFT", collectionHint, "BOTTOMLEFT", 0, -8)
    importStatus:SetWidth(520)
    importStatus:SetJustifyH("LEFT")
    importStatus:SetWordWrap(true)
    activeStatusFontString = importStatus
    ApplyImportStatus(importStatus)

    local function ShowImportResult(success, message, prepared)
        SetImportStatus(importStatus, success, message)
        if not success then return end
        local function ShowNotices()
            local showingTracking = ShowBlizzardTrackingNotice(prepared, importStatus, message)
            if not showingTracking and prepared.sourceAddon == "Ayije_CDM" then
                ShowExternalImportNotice()
            end
        end
        if prepared.report and not prepared.report:IsEmpty() then
            ShowImportReport(prepared, ShowNotices)
        else
            ShowNotices()
        end
    end

    local importPopup
    importBtn:SetScript("OnClick", function()
        if not importPopup then
            local popup = UI.CreateModalOverlay()
            local window = popup.window
            window:SetSize(500, 240)

            local title = UI.CreateHeader(window, L["Import Profile"])
            title:ClearAllPoints()
            title:SetPoint("TOPLEFT", 18, -42)

            local boxFrame, editBox = UI.CreateScrollableEditBox(window, 464, 100, 420)
            boxFrame:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -14)

            local errorText = window:CreateFontString(nil, "ARTWORK", "CDM_Font12")
            errorText:SetPoint("TOPLEFT", boxFrame, "BOTTOMLEFT", 0, -6)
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
                local function Apply(ready)
                    local success, message, applied = ApplyPreparedImport(ready)
                    ShowImportResult(success, message, applied)
                end
                if prepared.requiresName then
                    ShowImportNamePrompt(prepared, Apply)
                else
                    Apply(prepared)
                end
            end)

            local cancel = UI.CreateTextButton(window)
            cancel:SetSize(90, 26)
            cancel:SetPoint("BOTTOMRIGHT", -18, 18)
            cancel:SetText(L["Cancel"])
            cancel:SetScript("OnClick", function() popup:Hide() end)

            popup:HookScript("OnHide", function() editBox:ClearFocus() end)
            importPopup = { overlay = popup, editBox = editBox, errorText = errorText }
        end
        importPopup.editBox:SetText("")
        importPopup.errorText:SetText("")
        importPopup.overlay:Show()
        importPopup.editBox:SetFocus()
    end)

    ayijeBtn:SetScript("OnClick", function()
        StaticPopup_Show("CDM_CONFIRM_IMPORT_ALL_AYIJE_PROFILES", nil, nil, {
            onAccept = function()
                ShowImportResult(API:ImportAllAyijeProfiles())
            end,
        })
    end)

    local exportHeader = UI.CreateHeader(page, L["Export Profile"])
    exportHeader:SetPoint("TOPLEFT", importStatus, "BOTTOMLEFT", 0, -30)

    local exportDesc = page:CreateFontString(nil, "ARTWORK", "CDM_Font14")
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
                page,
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

    local exportBtn = UI.CreateTextButton(page)
    exportBtn:SetSize(120, 26)
    local rowCount = math.max(1, math.ceil(categoryCount / 3))
    local exportBtnYOffset = -12 - (rowCount * rowHeight) - 8
    exportBtn:SetPoint("TOPLEFT", exportDesc, "BOTTOMLEFT", 0, exportBtnYOffset)
    exportBtn:SetText(L["Export"])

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

    local exportAllBtn = UI.CreateTextButton(page)
    exportAllBtn:SetSize(150, 26)
    exportAllBtn:SetPoint("LEFT", exportBtn, "RIGHT", 8, 0)
    exportAllBtn:SetText(L["Export all profiles"])
    exportAllBtn:SetScript("OnClick", function()
        local exported, err = API:ExportAllProfiles()
        if exported then ShowExportString(exported)
        else print("|cffff0000[CDM]|r " .. (err or L["Export failed."])) end
    end)
end

ns.CreateImportExportTab = CreateImportExportTab
