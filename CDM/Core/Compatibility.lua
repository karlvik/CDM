local CDM = _G["CDM"]
local IsSecret = issecretvalue

CDM.is122 = select(4, GetBuildInfo()) >= 120200

local function CanAccess(object)
    if not CDM.is122 then return true end
    if IsSecret(object) or not object or not object.CanBeAccessedInContext then return false end
    local allowed = object:CanBeAccessedInContext()
    return not IsSecret(allowed) and allowed == true
end
CDM.CanAccessViewerObject = CanAccess

-- Restricted items cannot be styled. Leave their layout to Blizzard.
function CDM.EnumerateViewerFrames(viewer)
    if not CDM.is122 then return viewer.itemFramePool:EnumerateActive() end
    local iter, pool, key = viewer.itemFramePool:EnumerateActive()
    return function()
        repeat
            key = iter(pool, key)
        until not key or CanAccess(key)
        return key
    end
end

-- A real charge cooldown (not the recharge timer or GCD) means no uses
-- remain. Opaque counts cannot go through TruncateWhenZero on 12.2.
local function ChargeText(spellID, charges)
    local count = charges.currentCharges
    if not IsSecret(count) then
        if count and count > 0 then return count end
        return nil
    end
    if CDM.IsOnRealCooldown(spellID, true) then return nil end
    return count
end
CDM.GetChargeText = ChargeText
