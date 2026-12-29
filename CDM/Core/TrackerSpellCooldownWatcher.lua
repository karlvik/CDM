local AddonName = "CDM"
local CDM = _G[AddonName]

local pairs = pairs
local next = next
local type = type

local dispatchPending = false
local dispatchFrame = CreateFrame("Frame")
dispatchFrame:Hide()
local hasCooldownPending = false
local hasChargesPending = false

local ownerWatches = {}
local spellRefCounts = {}
local activeSpellCount = 0
local unwatchScratch = {}

local function DoDispatchSpellWatchers()
    dispatchPending = false

    if activeSpellCount <= 0 then
        hasCooldownPending = false
        hasChargesPending = false
        return
    end

    local cooldownsChanged = hasCooldownPending
    local chargesChanged = hasChargesPending
    hasCooldownPending = false
    hasChargesPending = false

    if not cooldownsChanged and not chargesChanged then
        return
    end

    for _, owner in pairs(ownerWatches) do
        if next(owner.spells) and owner.callback then
            owner.callback(cooldownsChanged, chargesChanged)
        end
    end
end

dispatchFrame:SetScript("OnUpdate", function(self)
    self:Hide()
    DoDispatchSpellWatchers()
end)

local function QueueDispatchSpellWatchers()
    if dispatchPending or activeSpellCount <= 0 then
        return
    end

    dispatchPending = true
    dispatchFrame:Show()
end

local function OnSpellUpdate(event)
    if activeSpellCount == 0 then return end
    if event == "SPELL_UPDATE_COOLDOWN" then
        hasCooldownPending = true
    else
        hasChargesPending = true
    end
    QueueDispatchSpellWatchers()
end

CDM:RegisterEvent("SPELL_UPDATE_COOLDOWN", OnSpellUpdate)
CDM:RegisterEvent("SPELL_UPDATE_CHARGES", OnSpellUpdate)

local function GetOrCreateOwner(ownerKey, callback)
    local owner = ownerWatches[ownerKey]
    if owner then
        if type(callback) == "function" then
            owner.callback = callback
        end
        return owner
    end

    owner = {
        spells = {},
        callback = callback,
    }
    ownerWatches[ownerKey] = owner
    return owner
end

local function RemoveOwnerIfEmpty(ownerKey)
    local owner = ownerWatches[ownerKey]
    if not owner then
        return
    end
    if next(owner.spells) then
        return
    end
    ownerWatches[ownerKey] = nil
end

function CDM.WatchSpellState(ownerKey, spellID, callback)
    if not ownerKey or not CDM.IsSafeNumber(spellID) or type(callback) ~= "function" then
        return false
    end

    local owner = GetOrCreateOwner(ownerKey, callback)
    if owner.spells[spellID] then
        return true
    end

    owner.spells[spellID] = true

    local refCount = spellRefCounts[spellID] or 0
    if refCount <= 0 then
        activeSpellCount = activeSpellCount + 1
    end
    spellRefCounts[spellID] = refCount + 1
    return true
end

function CDM.UnwatchSpellState(ownerKey, spellID)
    if not CDM.IsSafeNumber(spellID) then return false end
    local owner = ownerWatches[ownerKey]
    if not owner or not owner.spells[spellID] then
        return false
    end

    owner.spells[spellID] = nil
    RemoveOwnerIfEmpty(ownerKey)

    local refCount = spellRefCounts[spellID]
    if not refCount then
        return true
    end

    refCount = refCount - 1
    if refCount <= 0 then
        spellRefCounts[spellID] = nil
        activeSpellCount = activeSpellCount - 1
        if activeSpellCount < 0 then
            activeSpellCount = 0
        end
    else
        spellRefCounts[spellID] = refCount
    end
    return true
end

function CDM.UnwatchAllSpellStates(ownerKey)
    local owner = ownerWatches[ownerKey]
    if not owner then
        return
    end

    local count = 0
    for spellID in pairs(owner.spells) do
        count = count + 1
        unwatchScratch[count] = spellID
    end

    for i = 1, count do
        local spellID = unwatchScratch[i]
        CDM.UnwatchSpellState(ownerKey, spellID)
        unwatchScratch[i] = nil
    end
end

--@do-not-package@
CDM.PerfBind("Tracker.spells", DoDispatchSpellWatchers, function(fn) DoDispatchSpellWatchers = fn end)
--@end-do-not-package@
