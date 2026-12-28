local AddonName = "CDM"
local CDM = _G[AddonName]
local BORDER = CDM.BORDER
local LSM = LibStub("LibSharedMedia-3.0", true)
local CDM_C = CDM.CONST

local GetFrameData = CDM.GetFrameData
local IsSafeNumber = CDM.IsSafeNumber
local GetColorForSpellID = CDM.GetColorForSpellID
local GetBaseSpellID = CDM.GetBaseSpellID
local GetSpellIDCandidates = CDM.GetSpellIDCandidates

local math_floor = math.floor
local math_max = math.max
local math_abs = math.abs
local GetTime = GetTime
local canaccessvalue = canaccessvalue
local select = select
local ipairs = ipairs
local ReadCooldown = C_Spell.GetSpellCooldown
local GetSpellCharges = C_Spell.GetSpellCharges
local GetSpellCooldownDuration = C_Spell.GetSpellCooldownDuration
local GetSpellChargeDuration = C_Spell.GetSpellChargeDuration
local GetConfigValue = CDM_C.GetConfigValue

local issecretvalue = issecretvalue

local GetAuraDuration = C_UnitAuras and C_UnitAuras.GetAuraDuration
local GetAuraDataByAuraInstanceID = C_UnitAuras and C_UnitAuras.GetAuraDataByAuraInstanceID

local function IsSecretValue(v)
    return issecretvalue and issecretvalue(v) or false
end

local function GetSpellCooldown(id)
    if not IsSafeNumber(id) then return end
    local info = ReadCooldown(id)
    if IsSecretValue(info) or not info or IsSecretValue(info.isActive) or IsSecretValue(info.isOnGCD) then return end
    return info
end

-- Whether Blizzard itself put the linked aura's time on the cooldown.
local function IsBlizzardAuraDisplay(frame)
    if not IsSecretValue(frame.cooldownUseAuraDisplayTime) and frame.cooldownUseAuraDisplayTime == true then return true end
    local fromAura = frame.wasSetFromAura
    return not IsSecretValue(fromAura) and fromAura == true
end

-- Whether the icon's linked aura is up. Current clients still track the aura
-- (auraInstanceID) but often leave the spell cooldown on the icon. Only
-- nil-check auraInstanceID: it can be secret, and comparing it taints.
local function IsAuraDisplayActive(frame)
    return IsBlizzardAuraDisplay(frame) or frame.auraInstanceID ~= nil
end
CDM.IsAuraDisplayActive = IsAuraDisplayActive

-- Puts the tracked aura's time on the cooldown when Blizzard left the spell
-- cooldown there. Callers guard with cdmInternalWrite.
local function WriteLinkedAuraTime(frame, cd)
    if IsBlizzardAuraDisplay(frame) then return end
    local iid, unit = frame.auraInstanceID, frame.auraDataUnit
    if iid == nil or unit == nil then return end
    if GetAuraDuration then
        local ok, dur = pcall(GetAuraDuration, unit, iid)
        if ok and dur then
            cd:SetCooldownFromDurationObject(dur)
            cd:SetUseAuraDisplayTime(true)
            return
        end
    end
    if GetAuraDataByAuraInstanceID then
        local ok, data = pcall(GetAuraDataByAuraInstanceID, unit, iid)
        if ok and not IsSecretValue(data) and data then
            local duration, expiration = data.duration, data.expirationTime
            if not IsSecretValue(duration) and not IsSecretValue(expiration)
                and duration and expiration and duration > 0 then
                cd:SetCooldown(expiration - duration, duration)
                cd:SetUseAuraDisplayTime(true)
            end
        end
    end
end

local VIEWERS = CDM_C.VIEWERS
local VIEWERS_WITH_OVERRIDE = CDM_C.VIEWERS_WITH_OVERRIDE
local Pixel = CDM.Pixel
local Snap = Pixel.Snap

function CDM.StyleSolidBarSpark(spark, statusBar, height, border)
    spark:SetTexture(CDM_C.TEX_WHITE8X8)
    spark:SetTexCoord(0, 1, 0, 1)
    spark:SetDesaturated(false)
    spark:SetVertexColor(1, 1, 1, 0.8)
    spark:SetBlendMode("ADD")
    local backdrop = border and border:GetBackdrop()
    local inset = 0
    if backdrop then
        inset = math_max(0, (backdrop.edgeSize or 0) - Snap(GetConfigValue("borderOffsetY", 0)))
    end
    -- Keep the solid line inside the border while the engine positions the fill edge.
    spark:SetSize(Snap(2), math_max(Pixel.GetSize(), Snap(height) - inset * 2))
    local fillTexture = statusBar:GetStatusBarTexture()
    spark:ClearAllPoints()
    spark:SetPoint("CENTER", fillTexture or statusBar, fillTexture and "RIGHT" or "LEFT", 0, 0)
end

local styleBorderCtx = { active = false, version = 0, force = false }
local iconBorderCtx = { active = false, version = 0 }
local barBorderCtx = { active = false, version = 0 }

local VIEWER_DESC = {
    [VIEWERS.ESSENTIAL] = {
        sizeKey      = "sizeEssRow1",
        sizeKey2     = "sizeEssRow2",
        cdFontKey    = "cooldownFontSize",
        cdFontKey2   = "essRow2CooldownFontSize",
        cdColorKey   = "cooldownColor",
        chargeKey    = "chargeFontSize",
        chargeKey2   = "essRow2ChargeFontSize",
        chargeColorKey = "chargeColor",
        chargePosKey  = "chargePosition",
        chargeOXKey   = "chargeOffsetX",
        chargeOYKey   = "chargeOffsetY",
        isCooldown   = true,
        hasOverride  = true,
        hasKeybind   = true,
        hookType     = "cooldown",
    },
    [VIEWERS.UTILITY] = {
        sizeKey      = "sizeUtility",
        cdFontKey    = "utilityCooldownFontSize",
        cdColorKey   = "cooldownColor",
        chargeKey    = "utilityChargeFontSize",
        chargeColorKey = "utilityChargeColor",
        chargePosKey  = "utilityChargePosition",
        chargeOXKey   = "utilityChargeOffsetX",
        chargeOYKey   = "utilityChargeOffsetY",
        isCooldown   = true,
        hasOverride  = true,
        hasKeybind   = true,
        hookType     = "cooldown",
        hasUtilVisibility = true,
    },
    [VIEWERS.BUFF] = {
        sizeKey      = "sizeBuff",
        cdFontKey    = "buffCooldownFontSize",
        cdColorKey   = "buffCooldownColor",
        isBuff       = true,
        hasCount     = true,
        hookType     = "buff",
    },
    [VIEWERS.BUFF_BAR] = {
        hookType     = "bar",
    },
}

function CDM.RegisterViewerDesc(name, desc)
    VIEWER_DESC[name] = desc
end

local function ResolveIconSize(desc, row)
    local d = CDM.defaults
    if desc.widthKey then
        return GetConfigValue(desc.widthKey, d[desc.widthKey]),
               GetConfigValue(desc.heightKey, d[desc.heightKey])
    end
    local key = (desc.sizeKey2 and row == 2) and desc.sizeKey2 or desc.sizeKey
    local size = GetConfigValue(key, d[key])
    return size.w, size.h
end

local function GetAspectPreservingTexCoord(frameW, frameH, zoomPadding)
    if not frameH or frameH <= 0 then return 0, 1, 0, 1 end
    local padding = zoomPadding or 0
    local texWidth = 1 - (padding * 2)

    local aspectRatio = frameW / frameH
    local xRatio = aspectRatio < 1 and aspectRatio or 1
    local yRatio = aspectRatio > 1 and 1 / aspectRatio or 1

    local left   = -0.5 * texWidth * xRatio + 0.5
    local right  =  0.5 * texWidth * xRatio + 0.5
    local top    = -0.5 * texWidth * yRatio + 0.5
    local bottom =  0.5 * texWidth * yRatio + 0.5

    return left, right, top, bottom
end

function CDM_C.ApplyIconTexCoord(texture, zoomAmount, frameW, frameH)
    if not texture or not texture.SetTexCoord then return end
    local padding = (type(zoomAmount) == "number") and zoomAmount or 0
    if frameW and frameH and frameW > 0 and frameH > 0 then
        local left, right, top, bottom = GetAspectPreservingTexCoord(frameW, frameH, padding)
        texture:SetTexCoord(left, right, top, bottom)
    elseif padding > 0 then
        texture:SetTexCoord(padding, 1 - padding, padding, 1 - padding)
    else
        texture:SetTexCoord(0, 1, 0, 1)
    end
end

local styleCache = {}
local lastStyleCacheVersion = -1
local DEFAULT_WHITE_COLOR = { r = 1, g = 1, b = 1, a = 1 }

function CDM_C.GetEffectiveZoomAmount()
    if lastStyleCacheVersion < 0 then
        if not CDM_C.GetConfigValue("zoomIcons", true) then return 0 end
        local v = CDM_C.GetConfigValue("zoomAmount", 0.08)
        return (type(v) == "number") and v or 0.08
    end
    if not styleCache.zoomIcons then return 0 end
    local v = styleCache.zoomAmount
    return (type(v) == "number") and v or 0.08
end

local cdFont = _G["CDM_CDFont"] or CreateFont("CDM_CDFont")
local cdFontBuff = _G["CDM_CDFont_Buff"] or CreateFont("CDM_CDFont_Buff")
local BLIZZARD_ICON_OVERLAY_ATLAS = "UI-HUD-CoolDownManager-IconOverlay"
local BLIZZARD_ICON_MASK_ATLAS = "UI-HUD-CoolDownManager-Mask"
local BLIZZARD_ICON_OVERLAY_TEXTURE_FILE_ID = 6707800
local DEFAULT_COOLDOWN_ICON_SWIPE_TEXTURE = "Interface\\HUD\\UI-HUD-CoolDownManager-Icon-Swipe"

local function CfgValue(db, defaults, key, fallback)
    if db and db[key] ~= nil then return db[key] end
    if defaults[key] ~= nil then return defaults[key] end
    return fallback
end

local function RefreshStyleCache()
    local targetVersion = CDM.styleCacheVersion or 0
    if lastStyleCacheVersion == targetVersion then return end
    lastStyleCacheVersion = targetVersion

    local db = CDM.db
    local defaults = CDM.defaults or {}

    styleCache.zoomIcons = CfgValue(db, defaults, "zoomIcons", false)
    styleCache.zoomAmount = CfgValue(db, defaults, "zoomAmount", 0.08)
    styleCache.hideIconOverlay = CfgValue(db, defaults, "hideIconOverlay", true)
    styleCache.hideIconOverlayTexture = CfgValue(db, defaults, "hideIconOverlayTexture", true)
    styleCache.swipeColor = CfgValue(db, defaults, "swipeColor", CDM_C.SWIPE_COLOR)
    styleCache.hideGCDSwipe = CfgValue(db, defaults, "hideGCDSwipe", false)
    styleCache.textFont = CfgValue(db, defaults, "textFont", "Expressway")
    local rawOutline = CfgValue(db, defaults, "textFontOutline", "OUTLINE")
    styleCache.textFontOutline = CDM_C.ResolveOutlineFlags(rawOutline)

    styleCache.cooldownFontSize = CfgValue(db, defaults, "cooldownFontSize", 12)
    styleCache.cooldownColor = CfgValue(db, defaults, "cooldownColor", DEFAULT_WHITE_COLOR)
    styleCache.trinketsCooldownFontSize = CfgValue(db, defaults, "trinketsCooldownFontSize", 12)
    styleCache.essRow2CooldownFontSize = CfgValue(db, defaults, "essRow2CooldownFontSize", 15)
    styleCache.utilityCooldownFontSize = CfgValue(db, defaults, "utilityCooldownFontSize", 15)

    styleCache.chargeFontSize = CfgValue(db, defaults, "chargeFontSize", 12)
    styleCache.utilityChargeFontSize = CfgValue(db, defaults, "utilityChargeFontSize", 12)
    styleCache.essRow2ChargeFontSize = CfgValue(db, defaults, "essRow2ChargeFontSize", 15)
    styleCache.chargeColor = CfgValue(db, defaults, "chargeColor", DEFAULT_WHITE_COLOR)
    styleCache.chargePosition = CfgValue(db, defaults, "chargePosition", "BOTTOMRIGHT")
    styleCache.chargeOffsetX = CfgValue(db, defaults, "chargeOffsetX", 0)
    styleCache.chargeOffsetY = CfgValue(db, defaults, "chargeOffsetY", 0)
    styleCache.utilityChargeColor = CfgValue(db, defaults, "utilityChargeColor", DEFAULT_WHITE_COLOR)
    styleCache.utilityChargePosition = CfgValue(db, defaults, "utilityChargePosition", "BOTTOMRIGHT")
    styleCache.utilityChargeOffsetX = CfgValue(db, defaults, "utilityChargeOffsetX", 0)
    styleCache.utilityChargeOffsetY = CfgValue(db, defaults, "utilityChargeOffsetY", 0)
    styleCache.essRow2ChargeColor = CfgValue(db, defaults, "essRow2ChargeColor", DEFAULT_WHITE_COLOR)
    styleCache.essRow2ChargePosition = CfgValue(db, defaults, "essRow2ChargePosition", "BOTTOMRIGHT")
    styleCache.essRow2ChargeOffsetX = CfgValue(db, defaults, "essRow2ChargeOffsetX", 0)
    styleCache.essRow2ChargeOffsetY = CfgValue(db, defaults, "essRow2ChargeOffsetY", 0)

    styleCache.countFontSize = CfgValue(db, defaults, "countFontSize", 12)
    styleCache.countColor = CfgValue(db, defaults, "countColor", DEFAULT_WHITE_COLOR)

    styleCache.buffCooldownFontSize = CfgValue(db, defaults, "buffCooldownFontSize", 12)
    styleCache.buffCooldownColor = CfgValue(db, defaults, "buffCooldownColor", DEFAULT_WHITE_COLOR)

    styleCache.countPositionMain = CfgValue(db, defaults, "countPositionMain", "TOP")
    styleCache.countOffsetXMain = CfgValue(db, defaults, "countOffsetXMain", 0)
    styleCache.countOffsetYMain = CfgValue(db, defaults, "countOffsetYMain", 0)
    styleCache.borderColor = CfgValue(db, defaults, "borderColor", DEFAULT_WHITE_COLOR)

    styleCache.hideDebuffBorder = CfgValue(db, defaults, "hideDebuffBorder", false)
    styleCache.hidePandemicIndicator = CfgValue(db, defaults, "hidePandemicIndicator", false)
    styleCache.hideCooldownBling = CfgValue(db, defaults, "hideCooldownBling", false)

    local pandemicCustomizationEnabled = CfgValue(db, defaults, "pandemicCustomizationEnabled", false) == true
    local pandemicStylingActive = styleCache.hidePandemicIndicator == true
        and pandemicCustomizationEnabled
    styleCache.pandemicBorderEnabled = pandemicStylingActive and (CfgValue(db, defaults, "pandemicBorderEnabled", false) == true) or false
    styleCache.pandemicBorderColor   = CfgValue(db, defaults, "pandemicBorderColor", DEFAULT_WHITE_COLOR)

    styleCache.chargeShowEdge  = CfgValue(db, defaults, "chargeShowEdge", false) == true
    styleCache.chargeHideSwipe = CfgValue(db, defaults, "chargeHideSwipe", false) == true
    styleCache.buffBarWidth = CfgValue(db, defaults, "buffBarWidth", 0)
    styleCache.buffBarHeight = CfgValue(db, defaults, "buffBarHeight", 20)
    styleCache.buffBarSpacing = CfgValue(db, defaults, "buffBarSpacing", 2)
    styleCache.buffBarGrowDirection = CfgValue(db, defaults, "buffBarGrowDirection", "DOWN")
    styleCache.buffBarIconPosition = CfgValue(db, defaults, "buffBarIconPosition", "LEFT")
    styleCache.buffBarIconGap = CfgValue(db, defaults, "buffBarIconGap", 2)
    styleCache.buffBarShowName = CfgValue(db, defaults, "buffBarShowName", false)
    styleCache.buffBarNameMaxChars = CfgValue(db, defaults, "buffBarNameMaxChars", 0)
    styleCache.buffBarShowDuration = CfgValue(db, defaults, "buffBarShowDuration", true)
    styleCache.buffBarTexture = CfgValue(db, defaults, "buffBarTexture", "Blizzard")
    styleCache.buffBarColor = CfgValue(db, defaults, "buffBarColor", { r = 0.4, g = 0.6, b = 0.9, a = 1 })
    styleCache.buffBarBackgroundColor = CfgValue(db, defaults, "buffBarBackgroundColor", { r = 0.1, g = 0.1, b = 0.1, a = 0.8 })
    styleCache.buffBarDualMode = CfgValue(db, defaults, "buffBarDualMode", false)
    styleCache.buffBarNameFontSize = CfgValue(db, defaults, "buffBarNameFontSize", 12)
    styleCache.buffBarNameColor = CfgValue(db, defaults, "buffBarNameColor", { r = 1, g = 1, b = 1, a = 1 })
    styleCache.buffBarNameOffsetX = CfgValue(db, defaults, "buffBarNameOffsetX", 4)
    styleCache.buffBarNameOffsetY = CfgValue(db, defaults, "buffBarNameOffsetY", 0)
    styleCache.buffBarDurationFontSize = CfgValue(db, defaults, "buffBarDurationFontSize", 12)
    styleCache.buffBarDurationColor = CfgValue(db, defaults, "buffBarDurationColor", { r = 1, g = 1, b = 1, a = 1 })
    styleCache.buffBarDurationPosition = CfgValue(db, defaults, "buffBarDurationPosition", "RIGHT")
    styleCache.buffBarDurationOffsetX = CfgValue(db, defaults, "buffBarDurationOffsetX", -4)
    styleCache.buffBarDurationOffsetY = CfgValue(db, defaults, "buffBarDurationOffsetY", 0)
    styleCache.buffBarShowApplications = CfgValue(db, defaults, "buffBarShowApplications", true)
    styleCache.buffBarApplicationsFontSize = CfgValue(db, defaults, "buffBarApplicationsFontSize", 15)
    styleCache.buffBarApplicationsColor = CfgValue(db, defaults, "buffBarApplicationsColor", { r = 1, g = 1, b = 1, a = 1 })
    styleCache.buffBarApplicationsPosition = CfgValue(db, defaults, "buffBarApplicationsPosition", "CENTER")
    styleCache.buffBarApplicationsOffsetX = CfgValue(db, defaults, "buffBarApplicationsOffsetX", 0)
    styleCache.buffBarApplicationsOffsetY = CfgValue(db, defaults, "buffBarApplicationsOffsetY", 0)

    styleCache.assistFontSize = CfgValue(db, defaults, "assistFontSize", 15)
    styleCache.assistColor = CfgValue(db, defaults, "assistColor", DEFAULT_WHITE_COLOR)
    styleCache.assistPosition = CfgValue(db, defaults, "assistPosition", "TOPRIGHT")
    styleCache.assistOffsetX = CfgValue(db, defaults, "assistOffsetX", 0)
    styleCache.assistOffsetY = CfgValue(db, defaults, "assistOffsetY", 0)

    styleCache.isOneBorderMode = Pixel.IsOneBorderMode()
    styleCache.isBorderActive = CfgValue(db, defaults, "borderFile", "1 Pixel") ~= "None"
    styleCache.borderSize = CfgValue(db, defaults, "borderSize", 1)

    CDM_C.RefreshBaseFontCache()
    styleCache.fontPath = CDM_C.GetBaseFontPath()

    cdFont:SetFont(styleCache.fontPath, Pixel.FontSize(styleCache.cooldownFontSize), styleCache.textFontOutline)
    cdFontBuff:SetFont(styleCache.fontPath, Pixel.FontSize(styleCache.buffCooldownFontSize), styleCache.textFontOutline)

    styleCache.cooldownDecimalThreshold = CfgValue(db, defaults, "cooldownDecimalThreshold")
    styleCache.cooldownColorThreshold = CfgValue(db, defaults, "cooldownColorThreshold")
    styleCache.cooldownColorThresholdColor = CfgValue(db, defaults, "cooldownColorThresholdColor")

    CDM.CooldownFormatter.Rebuild(styleCache)
end

CDM.RefreshStyleCache = RefreshStyleCache



local function StyleCooldownTextElement(text, fontPath, fontSize, fontOutline, color, init)
    if not text then return end
    color = color or DEFAULT_WHITE_COLOR
    if init then
        text:SetIgnoreParentScale(true)
        text:ClearAllPoints()
        text:SetPoint("CENTER", 0, 0)
        text:SetJustifyH("CENTER")
        text:SetJustifyV("MIDDLE")
        text:SetShadowOffset(0, 0)
        text:SetDrawLayer("OVERLAY", 7)
    end
    text:SetFont(fontPath, Pixel.FontSize(fontSize), fontOutline)
    text:SetTextColor(color.r, color.g, color.b, color.a or 1)
end

local function SafeEquals(v, expected)
    return (type(v) ~= "number" or canaccessvalue(v)) and v == expected
end

local function ApplyOverlayVisibility(hideAtlas, hideTexture, ...)
    for i = 1, select("#", ...) do
        local region = select(i, ...)
        if region and region.IsObjectType and region:IsObjectType("Texture") then
            if SafeEquals(region:GetAtlas(), BLIZZARD_ICON_OVERLAY_ATLAS) then
                if hideAtlas then
                    region:SetAlpha(0)
                    region:Hide()
                else
                    region:SetAlpha(1)
                    region:Show()
                end
            elseif SafeEquals(region:GetTexture(), BLIZZARD_ICON_OVERLAY_TEXTURE_FILE_ID) then
                if hideTexture then
                    region:SetAlpha(0)
                    region:Hide()
                else
                    region:SetAlpha(1)
                    region:Show()
                end
            end
        end
    end
end

local function StyleCooldownFontStringsInRegions(fontPath, fontSize, fontOutline, color, init, ...)
    for i = 1, select("#", ...) do
        local region = select(i, ...)
        if region and region.IsObjectType and region:IsObjectType("FontString") then
            StyleCooldownTextElement(region, fontPath, fontSize, fontOutline, color, init)
        end
    end
end

local function GetEffectiveCooldownSpellID(frame)
    if not frame then return nil end
    if frame.slotID and frame.itemID and CDM_C.GetTrinketSentinelForSlot then
        return CDM_C.GetTrinketSentinelForSlot(frame.slotID)
    end
    local info = frame.cooldownInfo
    if not info then return nil end
    local id = info.overrideTooltipSpellID or info.overrideSpellID or info.spellID
    return IsSafeNumber(id) and id or nil
end

local function GetCastSpellID(frame)
    if not frame then return nil end
    local info = frame.cooldownInfo
    if IsSecretValue(info) or not info then return nil end
    local id = info.overrideSpellID
    if not IsSafeNumber(id) then id = info.spellID end
    return IsSafeNumber(id) and id or nil
end

local chargeAlphaCurve
local function SetChargeAlpha(widget, value)
    if not IsSecretValue(value) then
        widget:SetAlpha((value == 0 or value == "0") and 0 or 1)
        return
    end
    -- SetAlpha accepts the color channel, not the restricted scalar itself.
    if not chargeAlphaCurve then
        chargeAlphaCurve = C_CurveUtil.CreateColorCurve()
        chargeAlphaCurve:SetType(Enum.LuaCurveType.Step)
        chargeAlphaCurve:AddPoint(0, CreateColor(1, 1, 1, 0))
        chargeAlphaCurve:AddPoint(1, CreateColor(1, 1, 1, 1))
    end
    widget:SetAlpha(chargeAlphaCurve:Evaluate(value).a)
end

local function UpdateChargeAlpha(frame, text, value)
    if CDM.db.hideZeroCharges == false then
        text:SetAlpha(1)
        return
    end
    if IsSecretValue(value) then
        -- Custom trackers can also display item counts on this label.
        local spellID = GetCastSpellID(frame)
        local charges = spellID and GetSpellCharges(spellID)
        if IsSecretValue(charges) or not charges then
            text:SetAlpha(1)
            return
        end
        value = charges.currentCharges
    end
    SetChargeAlpha(text, value)
end

local function RefreshViewerChargeAlpha(frame)
    if not CDM.CanAccessViewerObject(frame) then return end
    local holder = frame.ChargeCount
    if not holder or not holder.Current then return end
    if CDM.db.hideZeroCharges == false then
        holder:SetAlpha(1)
        return
    end
    -- A refresh can clear the cache before replacing the old label.
    -- Keep its alpha until the viewer supplies the next count.
    local value = frame.cooldownChargesCount
    if IsSecretValue(value) then
        local info = frame.cachedSpellChargeInfo
        if IsSecretValue(info) then return end
        if not info or (not IsSecretValue(info.maxCharges) and info.maxCharges and info.maxCharges <= 1) then
            -- A pooled item can switch to a cast count, which Blizzard
            -- hides at zero itself. An empty cache is not a switch.
            local casts = frame.cachedSpellCastCount
            if IsSecretValue(casts) or (IsSafeNumber(casts) and casts > 0) then
                holder:SetAlpha(1)
            end
            return
        end
    elseif value == nil then
        return
    end
    -- Keep the visibility independent of font and text color updates.
    SetChargeAlpha(holder, value)
end

local function StyleChargeCount(frame, frameData, text)
    if CDM.is122 and frame.RefreshSpellChargeInfo then
        if not frameData.cdmChargeTextHooked then
            frameData.cdmChargeTextHooked = true
            hooksecurefunc(frame, "RefreshSpellChargeInfo", RefreshViewerChargeAlpha)
        end
        RefreshViewerChargeAlpha(frame)
        text:SetIgnoreParentScale(true)
        return
    end
    if not frameData.cdmChargeTextHooked then
        frameData.cdmChargeTextHooked = true
        hooksecurefunc(text, "SetText", function(self, value)
            if CDM.is122 then
                UpdateChargeAlpha(frame, self, value)
            elseif CDM.db.hideZeroCharges ~= false and type(value) == "number" and C_StringUtil and C_StringUtil.TruncateWhenZero then
                self:SetText(C_StringUtil.TruncateWhenZero(value))
            end
        end)
    end
    if CDM.is122 then
        UpdateChargeAlpha(frame, text, frame.cooldownChargesCount)
    elseif frame.RefreshSpellChargeInfo then
        -- Legacy clients blank the string itself. Reapply the cached count
        -- when the setting changes without waiting for another charge event.
        local count = frame.cooldownChargesCount
        if IsSecretValue(count) or type(count) == "number" then text:SetText(count) end
    end
    text:SetIgnoreParentScale(true)
end

local function WriteOverrideDesat(frame, spellID, cdInfo)
    local hasChargeSource = frame.HasVisualDataSource_Charges and frame:HasVisualDataSource_Charges()
    if IsSecretValue(hasChargeSource) then return end
    local desatValue = 0
    if not hasChargeSource and spellID then
        local info = cdInfo or GetSpellCooldown(spellID)
        if info and info.isActive and info.isOnGCD ~= true then
            desatValue = 1
        end
    end
    frame.Icon:SetDesaturation(desatValue)
end

local function ApplySwipeStyle(cd)
    local sc = styleCache.swipeColor or CDM_C.SWIPE_COLOR
    cd:SetSwipeColor(sc.r, sc.g, sc.b, sc.a)
    cd:SetDrawEdge(false)
end

local function FindAuraOverlayEntry(frame)
    local map = CDM._auraOverlayEnabled
    if not map then return nil end
    local cdID = frame and frame.cooldownID
    if cdID and map[cdID] then return map[cdID] end
    return nil
end

-- "Default" overlays use Blizzard's gold swipe while the aura is up.
local function ApplyOverlaySwipeStyle(frame, cd, entry)
    if entry.auraDefaultStyle and IsAuraDisplayActive(frame) then
        local ac = CDM_C.AURA_SWIPE_COLOR
        cd:SetSwipeColor(ac.r, ac.g, ac.b, ac.a)
        cd:SetDrawEdge(false)
    else
        ApplySwipeStyle(cd)
    end
end

local function ApplyAuraOverlayActive(frame, frameData, entry)
    frame.Cooldown:SetReverse(not entry.auraDefaultStyle)
    frame.Cooldown:SetAlpha(1)
    frameData.cdmInternalWrite = true
    WriteLinkedAuraTime(frame, frame.Cooldown)
    frame.Cooldown:SetUseAuraDisplayTime(true)
    frame.Cooldown:SetDrawSwipe(true)
    frameData.cdmInternalWrite = false
    ApplyOverlaySwipeStyle(frame, frame.Cooldown, entry)
    if frame.Icon then
        frame.Icon:SetDesaturation(0)
    end

    -- No color: the icon's Glow Overrides color, else the global glow color.
    if entry.auraGlowEnabled then
        CDM.Glow:RequestBuffGlow(frame, true, entry.glowStateColor, nil, entry.glowType)
        frameData.cdmAuraGlowActive = true
    elseif frameData.cdmAuraGlowActive then
        CDM.Glow:RequestBuffGlow(frame, false)
        frameData.cdmAuraGlowActive = false
    end

    frameData.cdmAuraOverrideActive = true
end

local function ApplyAuraOverlayInactive(frame, frameData)
    frameData.cdmInternalWrite = true
    frame.Cooldown:SetUseAuraDisplayTime(false)
    frameData.cdmInternalWrite = false
    frame.Cooldown:SetDrawSwipe(false)
    if frame.Icon then
        frame.Icon:SetDesaturation(1)
    end

    if frameData.cdmAuraGlowActive then
        CDM.Glow:RequestBuffGlow(frame, false)
        frameData.cdmAuraGlowActive = false
    end

    frameData.cdmAuraOverrideActive = true
end

local function ClearAuraOverlay(frame, frameData)
    if frameData.cdmAuraOverrideActive then
        frame.Cooldown:SetAlpha(1)
        frame.Cooldown:SetReverse(false)
        frameData.cdmInternalWrite = true
        frame.Cooldown:SetUseAuraDisplayTime(false)
        frameData.cdmInternalWrite = false
        ApplySwipeStyle(frame.Cooldown)
        if frame.Icon then
            frame.Icon:SetDesaturation(0)
        end
        frameData.cdmAuraOverrideActive = false
    end
    if frameData.cdmAuraGlowActive then
        CDM.Glow:RequestBuffGlow(frame, false)
        frameData.cdmAuraGlowActive = false
    end
end

local function ApplyPandemicCDMStyle(frame, frameData)
    if frameData.cdmPandemicActive then return end
    if not styleCache.pandemicBorderEnabled then return end
    frameData.cdmPandemicActive = true

    BORDER:ApplyPandemicBorderColor(frame, styleCache.pandemicBorderColor)
end

local function ClearPandemicCDMStyle(frame, frameData)
    if not frameData.cdmPandemicActive then return end
    frameData.cdmPandemicActive = false

    BORDER:ClearPandemicBorderColor(frame)
end

local function ClearStateGlow(frame, frameData)
    if frameData.cdmStateGlowActive then
        if not frameData.cdmAuraGlowActive then
            CDM.Glow:RequestBuffGlow(frame, false)
        end
        frameData.cdmStateGlowActive = false
    end
end

local function ApplyStateGlow(frame, frameData, entry)
    if frameData.cdmStateGlowActive and frameData.cdmBuffGlowOverrideColor == entry.glowStateColor
        and frameData.cdmBuffGlowOverrideType == entry.glowType then
        local host = frameData.cdmBuffGlowHost
        if host and host:IsShown() and host:GetWidth() >= 1 and GetFrameData(host).cdmGlowActive then
            return
        end
    end
    CDM.Glow:RequestBuffGlow(frame, true, entry.glowStateColor, nil, entry.glowType)
    frameData.cdmStateGlowActive = true
end

-- Returns decisionKnown, shouldGlow. Ready and On Cooldown ignore the GCD.
local function GetStateGlowDecision(frame, frameData, entry, spellID, cdInfo)
    local state = entry and entry.glowState
    if not state then
        return true, false
    end
    -- Aura Glow and the state glow share one glow slot; Aura Glow wins.
    if frameData.cdmAuraGlowActive then
        return true, false
    end

    if state == "always" then
        return true, true
    elseif state == "active" then
        return true, IsAuraDisplayActive(frame)
    elseif state == "inactive" then
        return true, not IsAuraDisplayActive(frame)
    end

    if not spellID then
        return false, false
    end
    local info = cdInfo or GetSpellCooldown(spellID)
    if not info then return false, false end
    local onCooldown = info.isActive and not info.isOnGCD

    if state == "cooldown" then
        return true, onCooldown and true or false
    end
    -- "ready": the aura overlay replaces the cooldown display while shown.
    if frameData.cdmAuraOverrideActive then
        return true, false
    end
    if onCooldown then return true, false end
    local usable = C_Spell.IsSpellUsable(spellID)
    if IsSecretValue(usable) then return false, false end
    return true, usable == true
end

local function SyncStateGlow(frame, frameData, entry, spellID, cdInfo)
    local decisionKnown, shouldGlow = GetStateGlowDecision(frame, frameData, entry, spellID, cdInfo)
    if not decisionKnown then
        return
    end

    if shouldGlow then
        ApplyStateGlow(frame, frameData, entry)
    else
        ClearStateGlow(frame, frameData)
    end
end

local COOLDOWN_VIEWERS = { VIEWERS.ESSENTIAL, VIEWERS.UTILITY }

function CDM.RefreshViewerChargeAlphas()
    for _, name in ipairs(COOLDOWN_VIEWERS) do
        local viewer = _G[name]
        if viewer and viewer.itemFramePool then
            for frame in CDM.EnumerateViewerFrames(viewer) do
                if frame.RefreshSpellChargeInfo and GetFrameData(frame).cdmChargeTextHooked then
                    RefreshViewerChargeAlpha(frame)
                end
            end
        end
    end
end

local function RefreshStateGlowForAllFrames()
    local set = CDM._stateGlowCooldownIDs
    if not set or not next(set) then return end

    local map = CDM._auraOverlayEnabled
    for _, vName in ipairs(COOLDOWN_VIEWERS) do
        local viewer = _G[vName]
        if viewer and viewer.itemFramePool then
            for frame in CDM.EnumerateViewerFrames(viewer) do
                local cdID = frame.cooldownID
                if cdID and set[cdID] then
                    SyncStateGlow(frame, GetFrameData(frame), map[cdID], GetCastSpellID(frame))
                end
            end
        end
    end
end

local stateGlowOwner = {}
EventRegistry:RegisterCallback("CDM.PlayerPowerChanged", RefreshStateGlowForAllFrames, stateGlowOwner)
CDM:RegisterEvent("SPELL_UPDATE_USABLE", RefreshStateGlowForAllFrames)
CDM:RegisterEvent("SPELL_UPDATE_COOLDOWN", RefreshStateGlowForAllFrames)

function CDM:ApplyAuraOverride(frame, cachedEntry)
    if not frame then return end
    local frameData = GetFrameData(frame)
    local vName = frameData.cdmViewerName
    if not vName or not VIEWERS_WITH_OVERRIDE[vName] then return end
    if frameData.isProcessingOverride then return end

    frameData.isProcessingOverride = true

    local spellID = GetCastSpellID(frame)
    if not spellID then
        ClearAuraOverlay(frame, frameData)
        ClearStateGlow(frame, frameData)
        frameData.isProcessingOverride = false
        return
    end

    local entry = cachedEntry or FindAuraOverlayEntry(frame)
    local auraActive = IsAuraDisplayActive(frame)
    frameData.cdmLastAuraActive = auraActive

    local cdInfo
    if entry and entry.auraOverlay and auraActive then
        ApplyAuraOverlayActive(frame, frameData, entry)
    elseif entry and entry.auraOverlay and entry.auraDesaturateInactive then
        ApplyAuraOverlayInactive(frame, frameData)
    else
        ClearAuraOverlay(frame, frameData)
        cdInfo = GetSpellCooldown(spellID)
        WriteOverrideDesat(frame, spellID, cdInfo)
    end

    SyncStateGlow(frame, frameData, entry, spellID, cdInfo)

    frameData.isProcessingOverride = false
end

function CDM:ApplyBuffVisualState(frame)
    if not frame then return end

    if styleCache.hideDebuffBorder and frame.DebuffBorder then
        frame.DebuffBorder:Hide()
    end
end

function CDM:ProcessBuffViewerOverrides(frame)
    if not frame then return end
    local frameData = GetFrameData(frame)
    if frameData.isProcessingBuffOverride then return end

    frameData.isProcessingBuffOverride = true
    self:ApplyBuffVisualState(frame)
    frameData.isProcessingBuffOverride = false
end

local function EnsureCooldownStateInit(frame, frameData)
    if not frame or not frame.Cooldown then return end

    if not frameData.cdmCooldownInitDone then
        frame.Cooldown:SetDrawEdge(false)
        frameData.cdmCooldownInitDone = true
    end

    local styleVersion = CDM.styleCacheVersion or 0
    if frameData.cdmLastCooldownStyleVer == styleVersion then return end
    frameData.cdmLastCooldownStyleVer = styleVersion

    local sc = styleCache.swipeColor or CDM_C.SWIPE_COLOR
    frame.Cooldown:SetSwipeColor(sc.r, sc.g, sc.b, sc.a)

    if styleCache.zoomIcons then
        frame.Cooldown:SetSwipeTexture(CDM_C.TEX_WHITE8X8)
    else
        frame.Cooldown:SetSwipeTexture(DEFAULT_COOLDOWN_ICON_SWIPE_TEXTURE)
    end

    local hasCharges = frame.HasVisualDataSource_Charges
        and frame:HasVisualDataSource_Charges() or false
    if hasCharges then
        frame.Cooldown:SetDrawEdge(styleCache.chargeShowEdge)
        frame.Cooldown:SetDrawSwipe(not styleCache.chargeHideSwipe)
    else
        frame.Cooldown:SetDrawEdge(false)
    end
end

local function EnsureFrameHooks(frame, frameData, hookType)
    if not frame then return end

    if hookType ~= "bar" then
        EnsureCooldownStateInit(frame, frameData)
    end

    if (hookType == "buff" or hookType == "bar") and frame.DebuffBorder and not frameData.debuffBorderHooked then
        frameData.debuffBorderHooked = true
        hooksecurefunc(frame.DebuffBorder, "Show", function(self)
            if not CDM.CanAccessViewerObject(self) then return end
            if styleCache.hideDebuffBorder and not frameData.isProcessingBuffOverride then
                self:Hide()
            end
        end)
    end

    if (hookType == "cooldown" or hookType == "bar") and frame.CooldownFlash and not frameData.cooldownFlashHooked then
        frameData.cooldownFlashHooked = true
        hooksecurefunc(frame.CooldownFlash, "Show", function(self)
            if not CDM.CanAccessViewerObject(self) then return end
            if styleCache.hideCooldownBling then
                self:Hide()
                if self.FlashAnim then
                    self.FlashAnim:Stop()
                end
            end
        end)
    end

    if frame.ShowPandemicStateFrame and not frameData.pandemicHooked then
        frameData.pandemicHooked = true
        CDM.PandemicGlow:HookFrame(frame)
        hooksecurefunc(frame, "ShowPandemicStateFrame", function(self)
            if not CDM.CanAccessViewerObject(self) then return end
            local selfData = GetFrameData(self)
            if styleCache.hidePandemicIndicator and self.PandemicIcon and not selfData.isProcessingBuffOverride then
                self.PandemicIcon:Hide()
            end
            ApplyPandemicCDMStyle(self, selfData)
            CDM.PandemicGlow:SetState(self, true)
        end)
        hooksecurefunc(frame, "HidePandemicStateFrame", function(self)
            if not CDM.CanAccessViewerObject(self) then return end
            CDM.PandemicGlow:SetState(self, false)
            local fd = GetFrameData(self)
            if not fd.cdmPandemicActive then return end
            ClearPandemicCDMStyle(self, fd)
        end)
    end
end

local function InvalidateUtilCache()
    if CDM.InvalidateUtilityVisibleCountCache then
        CDM:InvalidateUtilityVisibleCountCache()
    end
end

local function SetupUtilityVisibilityHooks(frame, frameData)
    if not frame or frameData.cdmUtilityVisibilityHooked or not frame.HookScript then
        return
    end

    frameData.cdmUtilityVisibilityHooked = true
    frame:HookScript("OnShow", InvalidateUtilCache)
    frame:HookScript("OnHide", InvalidateUtilCache)
end

local function ApplyIconTextureLayout(texture, frame, iconWidth, iconHeight, zoomAmount)
    CDM_C.ApplyIconTexCoord(texture, zoomAmount, iconWidth, iconHeight)
    texture:ClearAllPoints()
    texture:SetAllPoints(frame)
    Pixel.DisableTextureSnap(texture)
end

local function RemoveBlizzardIconMask(iconTexture, frameData, flagName)
    if not (iconTexture and iconTexture.RemoveMaskTexture and iconTexture.GetNumMaskTextures and frameData) then
        return
    end

    if frameData[flagName] then
        return
    end

    for i = 1, iconTexture:GetNumMaskTextures() do
        local mask = iconTexture:GetMaskTexture(i)
        if mask and SafeEquals(mask:GetAtlas(), BLIZZARD_ICON_MASK_ATLAS) then
            iconTexture:RemoveMaskTexture(mask)
            frameData[flagName] = true
            frameData[flagName .. "Source"] = mask
            break
        end
    end
end

local function RestoreBlizzardIconMask(iconTexture, frameData, flagName)
    if not (iconTexture and iconTexture.AddMaskTexture and frameData) then
        return
    end
    if not frameData[flagName] then
        return
    end
    local source = frameData[flagName .. "Source"]
    if source then
        iconTexture:AddMaskTexture(source)
    end
    frameData[flagName] = false
    frameData[flagName .. "Source"] = nil
end

local function EnsureIconBorder(store, host, borderKey, ctx)
    local bf = store[borderKey]

    if not ctx.active then
        if bf and bf.border then
            bf.border:Hide()
        end
        return
    end

    if not bf then
        bf = CreateFrame("Frame", nil, host)
        bf:SetAllPoints()
        store[borderKey] = bf
    end

    local versionKey = borderKey .. "Version"
    local needRefresh = ctx.force or store[versionKey] ~= ctx.version or not bf.border

    if needRefresh then
        BORDER:CreateBorder(bf, { forceUpdate = true })
        store[versionKey] = ctx.version
        local inner = bf.border
        if inner and inner.SetBackdropBorderColor then
            local color = BORDER:ResolveCurrentBorderColor(store)
            inner:SetBackdropBorderColor(color.r, color.g, color.b, 1)
        end
    elseif bf.border and not bf.border:IsShown() then
        bf.border:Show()
    end
end

local RefreshKeybindForFrame

function CDM:ApplyStyle(frame, vName, forceUpdate)
    if not frame then return end

    local frameData = GetFrameData(frame)
    frameData.cdmViewerName = vName
    if frameData.buffCustomText and vName ~= VIEWERS.BUFF and not frameData.cdmCooldownBuffSpellID then
        frameData.buffCustomText:Hide()
    end
    local fullUpdate = forceUpdate or not frameData.hooksInitialized or frameData.cdmLastStyledVName ~= vName
    local styleVersion = CDM.styleCacheVersion or 0
    local borderStyleVersion = CDM.borderStyleVersion or 0

    if not styleCache.fontPath then
        RefreshStyleCache()
    end

    local desc = VIEWER_DESC[vName]
    local isBuff = desc and desc.isBuff
    local isCooldown = desc and desc.isCooldown

    local groupData
    if isCooldown then
        local groupIdx = CDM.CheckCdGroupMatch and CDM.CheckCdGroupMatch(frame)
        if groupIdx then
            local sets = CDM.CooldownGroupSets
            groupData = sets and sets.groups and sets.groups[groupIdx]
        end
    end

    local borderActive = styleCache.isBorderActive

    local iconWidth, iconHeight
    if groupData then
        iconWidth = Snap(groupData.iconWidth or 30)
        iconHeight = Snap(groupData.iconHeight or 30)
    elseif desc and (desc.sizeKey or desc.widthKey) then
        local w, h = ResolveIconSize(desc, frameData.cdmRow)
        iconWidth = Snap(w)
        iconHeight = Snap(h)
    else
        iconWidth = Snap(30)
        iconHeight = Snap(30)
    end

    local fontSpellID = isCooldown and GetEffectiveCooldownSpellID(frame) or nil

    -- Own version gate: a threshold change leaves geometry and spell identical,
    -- so both needsVisualUpdate and fullUpdate skip. nil here is the detach.
    if frame.Cooldown and frameData.cdmLastFormatterVer ~= styleVersion then
        frameData.cdmLastFormatterVer = styleVersion
        frame.Cooldown:SetCountdownFormatter(CDM.CooldownFormatter.Get())
    end

    local needsVisualUpdate = fullUpdate
        or frameData.cdmLastStyleVersion ~= styleVersion
        or frameData.cdmLastStyledW ~= iconWidth
        or frameData.cdmLastStyledH ~= iconHeight
        or frameData.cdmLastFontSpellID ~= fontSpellID

    if not needsVisualUpdate then
        local actualW = frame:GetWidth() or 0
        local actualH = frame:GetHeight() or 0
        needsVisualUpdate = (actualW > 1 and math_abs(actualW - iconWidth) > 0.01)
                         or (actualH > 1 and math_abs(actualH - iconHeight) > 0.01)
    end

    if needsVisualUpdate then
        frame:SetSize(iconWidth, iconHeight)

        local glow = frame.SpellActivationAlert
        if glow and CDM.CanAccessViewerObject(glow) then
            glow:SetFrameLevel(frame:GetFrameLevel() + 5)
            if CDM.Glow and CDM.Glow.HideBlizzardGlow then
                CDM.Glow:HideBlizzardGlow(frame)
            else
                glow:SetAlpha(0)
                glow:Hide()
            end
        end

        local zoomIcons = styleCache.zoomIcons
        local zoomAmount = zoomIcons and styleCache.zoomAmount or 0
        local tex = frame.Icon
        local hasTexture = tex ~= nil and (type(tex) ~= "number" or canaccessvalue(tex))

        if hasTexture then
            ApplyIconTextureLayout(tex, frame, iconWidth, iconHeight, zoomAmount)
        end

        if frame.Cooldown then
            frame.Cooldown:ClearAllPoints()
            frame.Cooldown:SetAllPoints(frame)

            frame.Cooldown:SetCountdownFont(isBuff and "CDM_CDFont_Buff" or "CDM_CDFont")
        end

        local hideAtlas = styleCache.hideIconOverlay
        local hideTexture = styleCache.hideIconOverlayTexture
        if fullUpdate
            or frameData.cdmOverlayAtlasHidden ~= hideAtlas
            or frameData.cdmOverlayTextureHidden ~= hideTexture then
            ApplyOverlayVisibility(hideAtlas, hideTexture, frame:GetRegions())
            frameData.cdmOverlayAtlasHidden = hideAtlas
            frameData.cdmOverlayTextureHidden = hideTexture
        end

        if hideTexture then
            local iconTex = frame.Icon
            if iconTex then
                RemoveBlizzardIconMask(iconTex, frameData, "cdmIconMaskRemoved")
            end
        elseif frameData.cdmIconMaskRemoved then
            RestoreBlizzardIconMask(frame.Icon, frameData, "cdmIconMaskRemoved")
        end

        styleBorderCtx.active = borderActive
        styleBorderCtx.version = borderStyleVersion
        styleBorderCtx.force = forceUpdate
        EnsureIconBorder(frameData, frame, "borderFrame", styleBorderCtx)

        if isCooldown then
            if frame.ChargeCount then
                frame.ChargeCount:SetFrameStrata("MEDIUM")
                frame.ChargeCount:SetFrameLevel(frame:GetFrameLevel() + 7)
            end

            local chargeText = frame.ChargeCount and frame.ChargeCount.Current
            if chargeText then StyleChargeCount(frame, frameData, chargeText) end
        end

        if isBuff then
            if frame.Applications then
                frame.Applications:SetFrameStrata("MEDIUM")
                frame.Applications:SetFrameLevel(frame:GetFrameLevel() + 7)
            end

            local countText = frame.Applications and frame.Applications.Applications
            if countText then
                local fontPath = styleCache.fontPath
                local textFontOutline = styleCache.textFontOutline
                countText:SetIgnoreParentScale(true)
                countText:SetFont(fontPath, Pixel.FontSize(styleCache.countFontSize), textFontOutline)
                countText:SetTextColor(styleCache.countColor.r, styleCache.countColor.g, styleCache.countColor.b, styleCache.countColor.a or 1)
                countText:SetDrawLayer("OVERLAY", 7)
                countText:SetShadowOffset(0, 0)

                if desc and desc.hasCount then
                    countText:ClearAllPoints()
                    countText:SetPoint(styleCache.countPositionMain, frame, styleCache.countPositionMain,
                        styleCache.countOffsetXMain, styleCache.countOffsetYMain)
                end

                frameData.countStyle = nil
            end

        end

        do
            local fontPath = styleCache.fontPath
            local textFontOutline = styleCache.textFontOutline
            local effectiveCdFontSize, effectiveCdColor
            local effectiveChargeFS, effectiveChargeColor
            local effectiveChargePos, effectiveChargeOX, effectiveChargeOY

            if isCooldown then
                local spellID = fontSpellID

                local isRow2 = frameData.cdmRow == 2
                local colorKey = (isRow2 and desc.chargeColorKey2) or desc.chargeColorKey
                local posKey = (isRow2 and desc.chargePosKey2) or desc.chargePosKey
                local oxKey = (isRow2 and desc.chargeOXKey2) or desc.chargeOXKey
                local oyKey = (isRow2 and desc.chargeOYKey2) or desc.chargeOYKey
                local viewerChargeColor = colorKey and styleCache[colorKey] or styleCache.chargeColor
                local viewerChargePos = posKey and styleCache[posKey] or styleCache.chargePosition
                local viewerChargeOX = oxKey and styleCache[oxKey] or styleCache.chargeOffsetX
                local viewerChargeOY = oyKey and styleCache[oyKey] or styleCache.chargeOffsetY

                if groupData then
                    effectiveCdFontSize = groupData.cooldownFontSize or 12
                    effectiveCdColor = groupData.cooldownColor
                    effectiveChargeFS = groupData.chargeFontSize or 15
                    effectiveChargeColor = groupData.chargeColor
                    effectiveChargePos = groupData.chargePosition or "BOTTOMRIGHT"
                    effectiveChargeOX = groupData.chargeOffsetX or 0
                    effectiveChargeOY = groupData.chargeOffsetY or 0

                    local spellOv = CDM.GetCooldownGroupSpellOverride(groupData, spellID)
                    if spellOv and spellOv.textOverride then
                        effectiveCdFontSize = spellOv.cooldownFontSize or effectiveCdFontSize
                        effectiveCdColor = spellOv.cooldownColor or effectiveCdColor
                        effectiveChargeFS = spellOv.chargeFontSize or effectiveChargeFS
                        effectiveChargeColor = spellOv.chargeColor or effectiveChargeColor
                        effectiveChargePos = spellOv.chargePosition or effectiveChargePos
                        effectiveChargeOX = spellOv.chargeOffsetX or effectiveChargeOX
                        effectiveChargeOY = spellOv.chargeOffsetY or effectiveChargeOY
                    end

                    effectiveCdColor = effectiveCdColor or styleCache.cooldownColor
                    effectiveChargeColor = effectiveChargeColor or viewerChargeColor
                else
                    local ov = spellID and CDM:GetUngroupedCooldownOverride(spellID)
                    if ov and ov.textOverride then
                        local db = CDM.db
                        effectiveCdFontSize = ov.cooldownFontSize or (db and db.cooldownFontSize or 15)
                        effectiveCdColor = ov.cooldownColor or (db and db.cooldownColor) or styleCache.cooldownColor
                        effectiveChargeFS = ov.chargeFontSize or (db and db.chargeFontSize or 15)
                        effectiveChargeColor = ov.chargeColor or viewerChargeColor
                        effectiveChargePos = ov.chargePosition or viewerChargePos
                        effectiveChargeOX = ov.chargeOffsetX or viewerChargeOX
                        effectiveChargeOY = ov.chargeOffsetY or viewerChargeOY
                    else
                        local cdFontKey = (desc.cdFontKey2 and isRow2) and desc.cdFontKey2 or desc.cdFontKey
                        effectiveCdFontSize = styleCache[cdFontKey]
                        effectiveCdColor = styleCache[desc.cdColorKey]
                        local chargeFontKey = (desc.chargeKey2 and isRow2) and desc.chargeKey2 or desc.chargeKey
                        effectiveChargeFS = chargeFontKey and styleCache[chargeFontKey] or styleCache.chargeFontSize
                        effectiveChargeColor = viewerChargeColor
                        effectiveChargePos = viewerChargePos
                        effectiveChargeOX = viewerChargeOX
                        effectiveChargeOY = viewerChargeOY
                    end
                end
            else
                local cdFontKey = desc and ((desc.cdFontKey2 and frameData.cdmRow == 2) and desc.cdFontKey2 or desc.cdFontKey) or "cooldownFontSize"
                effectiveCdFontSize = styleCache[cdFontKey]
                effectiveCdColor = styleCache[desc and desc.cdColorKey or "cooldownColor"]
            end

            local cooldownText = frame.Cooldown and (frame.Cooldown.Text or frame.Cooldown.text)
            StyleCooldownTextElement(cooldownText, fontPath, effectiveCdFontSize, textFontOutline, effectiveCdColor, fullUpdate)

            if frame.Cooldown then
                StyleCooldownFontStringsInRegions(
                    fontPath, effectiveCdFontSize, textFontOutline, effectiveCdColor,
                    fullUpdate, frame.Cooldown:GetRegions()
                )
            end

            if frame.Time then
                StyleCooldownTextElement(frame.Time, fontPath, effectiveCdFontSize, textFontOutline, effectiveCdColor, fullUpdate)
            end
            if frame.Duration then
                StyleCooldownTextElement(frame.Duration, fontPath, effectiveCdFontSize, textFontOutline, effectiveCdColor, fullUpdate)
            end

            if isCooldown then
                local chargeText = frame.ChargeCount and frame.ChargeCount.Current
                local function StyleChargeText(text)
                    if not text then return end
                    text:ClearAllPoints()
                    Pixel.SetPoint(text, effectiveChargePos, frame, effectiveChargePos, effectiveChargeOX, effectiveChargeOY)
                    text:SetIgnoreParentScale(true)
                    text:SetFont(fontPath, Pixel.FontSize(effectiveChargeFS), textFontOutline)
                    text:SetTextColor(effectiveChargeColor.r, effectiveChargeColor.g, effectiveChargeColor.b, effectiveChargeColor.a or 1)
                    if fullUpdate then
                        text:SetDrawLayer("OVERLAY", 7)
                        text:SetShadowOffset(0, 0)
                    end
                end
                StyleChargeText(chargeText)

                if frameData.cdmCooldownBuffSpellID then
                    if frame.Applications then
                        frame.Applications:SetFrameStrata("MEDIUM")
                        frame.Applications:SetFrameLevel(frame:GetFrameLevel() + 7)
                    end
                    local applicationsText = frame.Applications and frame.Applications.Applications
                    if applicationsText ~= chargeText then
                        StyleChargeText(applicationsText)
                    end
                end
            end
        end

        frameData.cdmLastStyleVersion = styleVersion
        frameData.cdmLastStyledW = iconWidth
        frameData.cdmLastStyledH = iconHeight
        frameData.cdmLastStyledVName = vName
        frameData.cdmLastFontSpellID = fontSpellID
    end

    if isBuff and frame.Cooldown then
        frame.Cooldown:SetReverse(true)
    end

    if desc and desc.hasKeybind then
        local KB = CDM.Keybinds
        if KB and KB.IsEnabled and KB:IsEnabled() then
            RefreshKeybindForFrame(frame, frameData, KB, KB:GetCacheVersion(), styleVersion)
        elseif frameData.cdmKeybindContainer then
            frameData.cdmKeybindContainer:Hide()
        end
    end

    if isBuff then
        if fullUpdate and desc then
            EnsureFrameHooks(frame, frameData, desc.hookType)
        end

        self:ProcessBuffViewerOverrides(frame)

        local borderInner = frameData.borderFrame and frameData.borderFrame.border
        if borderInner and borderInner.SetBackdropBorderColor then
            local sid = GetCastSpellID(frame) or (frame.isCustomBuff and IsSafeNumber(frame.spellID) and frame.spellID) or nil
            local catID = frameData.buffCategorySpellID
            if fullUpdate
               or frameData.cdmLastBuffBorderSpellID ~= sid
               or frameData.cdmLastBuffBorderCatID ~= catID
               or frameData.cdmLastBuffBorderColorVer ~= borderStyleVersion
               or frameData.cdmLastBuffBorderStyleVer ~= styleVersion then
                frameData.cdmLastBuffBorderSpellID = sid
                frameData.cdmLastBuffBorderCatID = catID
                frameData.cdmLastBuffBorderColorVer = borderStyleVersion
                frameData.cdmLastBuffBorderStyleVer = styleVersion

                local configColor = styleCache.borderColor
                local r, g, b = configColor.r, configColor.g, configColor.b

                local customColor
                local candidates = GetSpellIDCandidates(self, frame)
                for _, id in ipairs(candidates) do
                    customColor = GetColorForSpellID(id)
                    if customColor then break end
                end

                if customColor then
                    r, g, b = customColor.r or r, customColor.g or g, customColor.b or b
                end

                BORDER:CommitResolvedBorderColor(frame, frameData, r, g, b)
            end
        end
    else
        if fullUpdate and desc then
            EnsureFrameHooks(frame, frameData, desc.hookType)
        end
        if desc and desc.hasUtilVisibility then
            SetupUtilityVisibilityHooks(frame, frameData)
        end
    end

    if desc and desc.hasOverride then
        if fullUpdate then
            local iconTex = frame.Icon
            if iconTex and not frameData.cdmDesatHooked then
                frameData.cdmDesatHooked = true
                hooksecurefunc(iconTex, "SetDesaturated", function()
                    if not CDM.CanAccessViewerObject(frame) then return end
                    local fd = GetFrameData(frame)
                    if fd.isProcessingOverride then return end

                    local entry = FindAuraOverlayEntry(frame)
                    if not entry
                       and not IsBlizzardAuraDisplay(frame)
                       and not fd.cdmAuraOverrideActive
                       and not fd.cdmStateGlowActive then
                        return
                    end

                    local sid = GetCastSpellID(frame)
                    local cdInfo

                    if entry then
                        local auraActive = IsAuraDisplayActive(frame)
                        if auraActive ~= fd.cdmLastAuraActive then
                            fd.cdmLastAuraActive = auraActive
                            CDM:ApplyAuraOverride(frame)
                        elseif fd.cdmAuraOverrideActive then
                            if fd.cdmLastAuraActive then
                                ApplyAuraOverlayActive(frame, fd, entry)
                            else
                                ApplyAuraOverlayInactive(frame, fd)
                            end
                        elseif sid then
                            fd.isProcessingOverride = true
                            cdInfo = GetSpellCooldown(sid)
                            WriteOverrideDesat(frame, sid, cdInfo)
                            fd.isProcessingOverride = false
                        end
                    elseif sid then
                        fd.isProcessingOverride = true
                        cdInfo = GetSpellCooldown(sid)
                        WriteOverrideDesat(frame, sid, cdInfo)
                        fd.isProcessingOverride = false
                    end

                    if frame.cooldownID then
                        if entry and entry.glowState then
                            SyncStateGlow(frame, fd, entry, sid, cdInfo)
                        elseif fd.cdmStateGlowActive then
                            ClearStateGlow(frame, fd)
                        end
                    end
                end)
            end

            local cd = frame.Cooldown
            if cd and not frameData.cdmCooldownHooked then
                frameData.cdmCooldownHooked = true

                -- Blizzard rewrites the spell cooldown on every refresh; while the
                -- linked aura is up, put the aura time back on overlay icons.
                local function ReapplyOverlay(self, fd, entry)
                    local auraActive = IsAuraDisplayActive(frame)
                    if auraActive ~= fd.cdmLastAuraActive then
                        CDM:ApplyAuraOverride(frame, entry)
                    elseif auraActive then
                        fd.cdmInternalWrite = true
                        WriteLinkedAuraTime(frame, self)
                        fd.cdmInternalWrite = false
                        ApplyOverlaySwipeStyle(frame, self, entry)
                    else
                        ApplySwipeStyle(self)
                    end
                end

                if cd.SetCooldownFromDurationObject then
                    hooksecurefunc(cd, "SetCooldownFromDurationObject", function(self)
                        local fd = GetFrameData(frame)
                        if fd.cdmInternalWrite or not CDM.CanAccessViewerObject(frame) then return end
                        local entry = FindAuraOverlayEntry(frame)
                        if entry and entry.auraOverlay then
                            ReapplyOverlay(self, fd, entry)
                        end
                    end)
                end

                hooksecurefunc(cd, "SetCooldown", function(self)
                    local fd = GetFrameData(frame)
                    if fd.cdmInternalWrite or not CDM.CanAccessViewerObject(frame) then return end

                    local entry = FindAuraOverlayEntry(frame)
                    if entry and entry.auraOverlay then
                        ReapplyOverlay(self, fd, entry)
                        return
                    end

                    local sid = GetCastSpellID(frame)
                    if not sid then
                        ApplySwipeStyle(self)
                        return
                    end

                    local hasCharges = frame.HasVisualDataSource_Charges
                        and frame:HasVisualDataSource_Charges() or false

                    fd.cdmInternalWrite = true
                    if hasCharges then
                        local chargeDur = GetSpellChargeDuration(sid)
                        if chargeDur then
                            self:SetUseAuraDisplayTime(false)
                            self:SetCooldownFromDurationObject(chargeDur)
                        end
                        self:SetDrawSwipe(not styleCache.chargeHideSwipe)
                    else
                        local needsAuraOverride = IsBlizzardAuraDisplay(frame)
                        local needsGCDOverride = false
                        if not needsAuraOverride and styleCache.hideGCDSwipe then
                            local cdInfo = GetSpellCooldown(sid)
                            if cdInfo and cdInfo.isOnGCD then
                                needsGCDOverride = true
                            end
                        end

                        if needsAuraOverride then
                            local cdDur = GetSpellCooldownDuration(sid, styleCache.hideGCDSwipe)
                            self:SetUseAuraDisplayTime(false)
                            if cdDur then
                                self:SetCooldownFromDurationObject(cdDur)
                            else
                                self:Clear()
                            end
                        elseif needsGCDOverride then
                            local realDur = GetSpellCooldownDuration(sid, true)
                            self:SetUseAuraDisplayTime(false)
                            if realDur then
                                self:SetCooldownFromDurationObject(realDur)
                            else
                                self:Clear()
                            end
                        end
                    end

                    ApplySwipeStyle(self)
                    if hasCharges and styleCache.chargeShowEdge then
                        self:SetDrawEdge(true)
                    end
                    fd.cdmInternalWrite = false
                end)

                hooksecurefunc(cd, "Clear", function(self)
                    local fd = GetFrameData(frame)
                    if fd.cdmInternalWrite or not CDM.CanAccessViewerObject(frame) then return end

                    local entry = FindAuraOverlayEntry(frame)
                    if entry and entry.auraOverlay then return end

                    local sid = GetCastSpellID(frame)
                    if not sid then return end

                    local cdInfo = GetSpellCooldown(sid)
                    if not (cdInfo and cdInfo.isActive) then return end

                    local hasCharges = frame.HasVisualDataSource_Charges
                        and frame:HasVisualDataSource_Charges() or false

                    local cdDur
                    if hasCharges then
                        cdDur = GetSpellChargeDuration(sid)
                    else
                        cdDur = GetSpellCooldownDuration(sid, styleCache.hideGCDSwipe)
                    end
                    if not cdDur then return end

                    fd.cdmInternalWrite = true
                    self:SetUseAuraDisplayTime(false)
                    self:SetCooldownFromDurationObject(cdDur)
                    if hasCharges then
                        self:SetDrawSwipe(not styleCache.chargeHideSwipe)
                    end
                    ApplySwipeStyle(self)
                    if hasCharges and styleCache.chargeShowEdge then
                        self:SetDrawEdge(true)
                    end
                    fd.cdmInternalWrite = false
                end)
            end
        end

        local overlayEntry = FindAuraOverlayEntry(frame)
        if fullUpdate or overlayEntry then
            self:ApplyAuraOverride(frame, overlayEntry)
        end
    end

    if isCooldown and self.ApplyCooldownCustomIcon then
        self:ApplyCooldownCustomIcon(frame)
    end

    if self.ApplySpellAppearanceOverrides then self:ApplySpellAppearanceOverrides(frame, vName) end

    if fullUpdate then
        frameData.hooksInitialized = true
    end
end

RefreshKeybindForFrame = function(frame, frameData, KB, kbCacheVer, styleVersion)
    if not frameData.cdmKeybindContainer then
        local container = CreateFrame("Frame", nil, frame)
        container:SetAllPoints()
        frameData.cdmKeybindContainer = container
        frameData.cdmKeybindFS = container:CreateFontString(nil, "OVERLAY")
        frameData.cdmKeybindFS:SetDrawLayer("OVERLAY", 7)
        frameData.cdmKeybindFS:SetShadowOffset(0, 0)
    end
    frameData.cdmKeybindContainer:SetFrameLevel(frame:GetFrameLevel() + 7)
    frameData.cdmKeybindContainer:Show()

    local baseSpellID = GetBaseSpellID(frame)
    local kbFS = frameData.cdmKeybindFS
    kbFS:SetIgnoreParentScale(true)
    kbFS:ClearAllPoints()
    kbFS:SetPoint(styleCache.assistPosition, frame, styleCache.assistPosition,
                  styleCache.assistOffsetX, styleCache.assistOffsetY)
    local kbFontPath = styleCache.fontPath or CDM_C.GetBaseFontPath()
    local kbOutline = styleCache.textFontOutline
    kbFS:SetFont(kbFontPath, Pixel.FontSize(styleCache.assistFontSize), kbOutline)
    kbFS:SetTextColor(styleCache.assistColor.r, styleCache.assistColor.g, styleCache.assistColor.b, styleCache.assistColor.a or 1)

    local kbText = baseSpellID and KB:GetKeybindText(baseSpellID) or nil
    if not kbText and frame.itemID then
        kbText = KB:GetKeybindTextForItem(frame.itemID)
    end
    if not kbText and frame.spellID then
        kbText = KB:GetKeybindText(frame.spellID)
    end
    if kbText then
        kbFS:SetText(kbText)
        kbFS:Show()
    else
        kbFS:SetText("")
        kbFS:Hide()
    end
end

function CDM:RefreshViewerKeybindText()
    local KB = self.Keybinds
    if not KB or not KB.IsEnabled or not KB:IsEnabled() then return end

    if not styleCache.fontPath then
        RefreshStyleCache()
    end

    local kbCacheVer = KB:GetCacheVersion()
    local styleVersion = self.styleCacheVersion or 0
    local viewers = { VIEWERS.ESSENTIAL, VIEWERS.UTILITY }

    for _, vName in ipairs(viewers) do
        local viewer = _G[vName]
        if viewer and viewer.itemFramePool then
            for frame in CDM.EnumerateViewerFrames(viewer) do
                local frameData = GetFrameData(frame)
                if frameData and frameData.cdmKeybindContainer then
                    RefreshKeybindForFrame(frame, frameData, KB, kbCacheVer, styleVersion)
                end
            end
        end
    end

    for _, name in ipairs(CDM_C.TRACKER_FRAME_ACCESSORS) do
        local accessor = self[name]
        local frames = accessor and accessor()
        if frames then
            for _, frame in ipairs(frames) do
                local frameData = GetFrameData(frame)
                if frameData and frameData.cdmKeybindContainer then
                    RefreshKeybindForFrame(frame, frameData, KB, kbCacheVer, styleVersion)
                end
            end
        end
    end
end

local function ShouldShowBuffBarElement(dbKey)
    return styleCache[dbKey] ~= false
end

local function InstallBuffBarVisibilityShowHook(frameData, hookKey, textElement, dbKey)
    if not textElement or frameData[hookKey] then
        return
    end

    frameData[hookKey] = true
    hooksecurefunc(textElement, "Show", function(self)
        if not CDM.CanAccessViewerObject(self) then return end
        if ShouldShowBuffBarElement(dbKey) then
            return
        end
        self:Hide()
        self:SetAlpha(0)
    end)
end

function CDM:ApplyBarStyle(frame, vName, iconPositionOverride, frameWidthOverride, frameHeightOverride)
    if not frame then return end

    local frameData = GetFrameData(frame)
    frameData.cdmViewerName = vName

    if not styleCache.fontPath then
        RefreshStyleCache()
    end

    local styleVersion = CDM.styleCacheVersion or 0
    local iconPosition = iconPositionOverride or styleCache.buffBarIconPosition
    local targetFrameWidth = frameWidthOverride or (frame.GetWidth and frame:GetWidth()) or 0
    local targetFrameHeight = frameHeightOverride or (frame.GetHeight and frame:GetHeight()) or 0
    local barStyleNeedsUpdate = not frameData.cdmBarStyled
        or frameData.cdmLastBarStyleVersion ~= styleVersion
        or frameData.cdmLastBarW ~= targetFrameWidth
        or frameData.cdmLastBarH ~= targetFrameHeight
        or frameData.cdmLastBarIconPosition ~= iconPosition

    local borderVersion = CDM.borderStyleVersion or 0

    local bar = frame.Bar

    if not frameData.cdmBarHidesDone then
        if frame.DebuffBorder then
            frame.DebuffBorder:Hide()
        end
        EnsureFrameHooks(frame, frameData, "bar")
        if frameData.borderFrame then
            frameData.borderFrame:Hide()
        end

        if bar then
            if bar.BarBG then
                bar.BarBG:Hide()
                bar.BarBG:SetAlpha(0)
            end

            if bar.Pip then
                bar.Pip:Hide()
                bar.Pip:SetAlpha(0)
                if not frameData.cdmPipHooked then
                    frameData.cdmPipHooked = true
                    hooksecurefunc(bar.Pip, "Show", function(self)
                        if not CDM.CanAccessViewerObject(self) then return end
                        self:Hide()
                        self:SetAlpha(0)
                    end)
                end
            end
        end
        frameData.cdmBarHidesDone = true
    end

    if not frameData.cdmBarContentHooked and frame.SetBarContent then
        frameData.cdmBarContentHooked = true
        hooksecurefunc(frame, "SetBarContent", function()
            if not CDM.CanAccessViewerObject(frame) then return end
            local fd = GetFrameData(frame)
            if not fd then return end
            fd.cdmBarStyled = false
            if fd.cdmLastBarIconPosition == "HIDDEN" then
                if frame.Icon then frame.Icon:Hide() end
                local bar = frame.Bar
                if bar then
                    bar:ClearAllPoints()
                    Pixel.SetPoint(bar, "LEFT", frame, "LEFT", 0, 0)
                    Pixel.SetPoint(bar, "RIGHT", frame, "RIGHT", 0, 0)
                end
            end
        end)
    end

    if not barStyleNeedsUpdate then
        return
    end

    local barHeight = (targetFrameHeight and targetFrameHeight > 0) and targetFrameHeight or styleCache.buffBarHeight
    local iconGap = Snap(styleCache.buffBarIconGap or 0)
    local showName = styleCache.buffBarShowName
    local showDuration = styleCache.buffBarShowDuration
    local barTextureName = styleCache.buffBarTexture
    local barColor = styleCache.buffBarColor
    local bgColor = styleCache.buffBarBackgroundColor
    local fontPath = styleCache.fontPath
    local textFontOutline = styleCache.textFontOutline
    local zoomIcons = styleCache.zoomIcons
    local zoomAmount = zoomIcons and styleCache.zoomAmount or 0
    local nameFontSize = styleCache.buffBarNameFontSize
    local nameMaxChars = styleCache.buffBarNameMaxChars
    local nameColor = styleCache.buffBarNameColor
    local nameOffsetX = styleCache.buffBarNameOffsetX
    local nameOffsetY = styleCache.buffBarNameOffsetY
    local durationFontSize = styleCache.buffBarDurationFontSize
    local durationColor = styleCache.buffBarDurationColor
    local durationPosition = styleCache.buffBarDurationPosition
    local durationOffsetX = styleCache.buffBarDurationOffsetX
    local durationOffsetY = styleCache.buffBarDurationOffsetY
    local showApplications = styleCache.buffBarShowApplications
    local appFontSize = styleCache.buffBarApplicationsFontSize
    local appColor = styleCache.buffBarApplicationsColor
    local appPosition = styleCache.buffBarApplicationsPosition
    local appOffsetX = styleCache.buffBarApplicationsOffsetX
    local appOffsetY = styleCache.buffBarApplicationsOffsetY

    local barTexture = (LSM and LSM:Fetch("statusbar", barTextureName)) or "Interface\\TargetingFrame\\UI-StatusBar"

    local iconFrame = frame.Icon
    local iconSize = barHeight

    frameData.cdmLastBarIconPosition = iconPosition

    if iconFrame then
        if iconPosition == "HIDDEN" then
            if frameData.iconBorderFrame and frameData.iconBorderFrame.border then
                frameData.iconBorderFrame.border:Hide()
            end
            iconFrame:Hide()
        else
            iconFrame:Show()
            iconFrame:SetSize(iconSize, iconSize)

            iconFrame:ClearAllPoints()
            if iconPosition == "RIGHT" then
                Pixel.SetPoint(iconFrame, "RIGHT", frame, "RIGHT", 0, 0)
            else
                Pixel.SetPoint(iconFrame, "LEFT", frame, "LEFT", 0, 0)
            end

            local iconTex = iconFrame.Icon
            if iconTex then
                if iconTex.ClearAllPoints then
                    iconTex:ClearAllPoints()
                    if styleCache.isOneBorderMode then
                        local onePx = Pixel.GetSize()
                        local configuredSize = styleCache.borderSize or 1
                        local borderPixels = math_max(1, math_floor(configuredSize / onePx))
                        local inset = math_max(0, (borderPixels * onePx) - onePx)
                        iconTex:SetPoint("TOPLEFT", iconFrame, "TOPLEFT", inset, -inset)
                        iconTex:SetPoint("BOTTOMRIGHT", iconFrame, "BOTTOMRIGHT", -inset, inset)
                    else
                        iconTex:SetAllPoints(iconFrame)
                    end
                end
                RemoveBlizzardIconMask(iconTex, frameData, "cdmBarIconMaskRemoved")
                CDM_C.ApplyIconTexCoord(iconTex, zoomAmount, iconSize, iconSize)
                Pixel.DisableTextureSnap(iconTex)
            end

            ApplyOverlayVisibility(styleCache.hideIconOverlay, styleCache.hideIconOverlayTexture, iconFrame:GetRegions())

            iconBorderCtx.active = styleCache.isBorderActive
            iconBorderCtx.version = borderVersion
            EnsureIconBorder(frameData, iconFrame, "iconBorderFrame", iconBorderCtx)
            if frameData.iconBorderFrame and not frameData.iconBorderFrameLevelSet then
                frameData.iconBorderFrame:SetFrameLevel(iconFrame:GetFrameLevel() + 2)
                frameData.iconBorderFrameLevelSet = true
            end
        end
    end
    if bar then
        bar:ClearAllPoints()
        bar:SetHeight(barHeight)

        if iconPosition == "HIDDEN" then
            Pixel.SetPoint(bar, "LEFT", frame, "LEFT", 0, 0)
            Pixel.SetPoint(bar, "RIGHT", frame, "RIGHT", 0, 0)
        elseif iconPosition == "RIGHT" then
            Pixel.SetPoint(bar, "LEFT", frame, "LEFT", 0, 0)
            Pixel.SetPoint(bar, "RIGHT", iconFrame or frame, iconFrame and "LEFT" or "RIGHT", iconFrame and -iconGap or 0, 0)
        else
            Pixel.SetPoint(bar, "LEFT", iconFrame or frame, iconFrame and "RIGHT" or "LEFT", iconFrame and iconGap or 0, 0)
            Pixel.SetPoint(bar, "RIGHT", frame, "RIGHT", 0, 0)
        end

        bar:SetStatusBarTexture(barTexture)
        bar:SetStatusBarColor(barColor.r, barColor.g, barColor.b, barColor.a or 1)

        if not frameData.barBackground then
            frameData.barBackground = bar:CreateTexture(nil, "BACKGROUND", nil, -1)
        end
        frameData.barBackground:ClearAllPoints()
        frameData.barBackground:SetAllPoints(bar)
        Pixel.DisableTextureSnap(frameData.barBackground)
        frameData.barBackground:SetTexture(barTexture)
        frameData.barBackground:SetVertexColor(bgColor.r, bgColor.g, bgColor.b, bgColor.a or 0.8)

        local nameText = bar.Name
        local durationText = bar.Duration
        local wantsNameText = showName and nameText
        local wantsDurationText = showDuration and durationText

        if wantsNameText or wantsDurationText then
            if not frameData.barTextContainer then
                frameData.barTextContainer = CreateFrame("Frame", nil, bar)
                frameData.barTextContainer:SetAllPoints(bar)
                frameData.barTextContainer:SetFrameLevel(bar:GetFrameLevel() + 6)
            end
            frameData.barTextContainer:Show()

            if nameText then
                InstallBuffBarVisibilityShowHook(frameData, "cdmNameHooked", nameText, "buffBarShowName")
                nameText:SetParent(frameData.barTextContainer)
                if showName then
                    nameText:SetAlpha(1)
                    nameText:Show()
                    nameText:SetIgnoreParentScale(true)
                    nameText:SetFont(fontPath, Pixel.FontSize(nameFontSize), textFontOutline)
                    nameText:SetTextColor(nameColor.r, nameColor.g, nameColor.b, nameColor.a or 1)
                    nameText:SetShadowOffset(0, 0)
                    nameText:SetDrawLayer("OVERLAY", 7)
                    nameText:SetWordWrap(false)
                    nameText:SetNonSpaceWrap(false)
                    nameText:ClearAllPoints()
                    Pixel.SetPoint(nameText, "LEFT", bar, "LEFT", nameOffsetX, nameOffsetY)
                    if nameMaxChars and nameMaxChars > 0 then
                        nameText:SetWidth(nameMaxChars * Pixel.FontSize(nameFontSize) * 0.55)
                    else
                        Pixel.SetPoint(nameText, "RIGHT", bar, "RIGHT", -30, nameOffsetY)
                        nameText:SetWidth(0)
                    end
                else
                    nameText:Hide()
                    nameText:SetAlpha(0)
                end
            end

            if durationText then
                InstallBuffBarVisibilityShowHook(frameData, "cdmDurationHooked", durationText, "buffBarShowDuration")
                durationText:SetParent(frameData.barTextContainer)
                if showDuration then
                    durationText:SetAlpha(1)
                    durationText:Show()
                    durationText:SetIgnoreParentScale(true)
                    durationText:SetFont(fontPath, Pixel.FontSize(durationFontSize), textFontOutline)
                    durationText:SetTextColor(durationColor.r, durationColor.g, durationColor.b, durationColor.a or 1)
                    durationText:SetShadowOffset(0, 0)
                    durationText:SetDrawLayer("OVERLAY", 7)
                    durationText:SetJustifyH(durationPosition)
                    durationText:ClearAllPoints()
                    if durationPosition == "CENTER" then
                        Pixel.SetPoint(durationText, "CENTER", frame, "CENTER", durationOffsetX, durationOffsetY)
                    else
                        Pixel.SetPoint(durationText, durationPosition, bar, durationPosition, durationOffsetX, durationOffsetY)
                    end
                else
                    durationText:Hide()
                    durationText:SetAlpha(0)
                end
            end
        else
            if frameData.barTextContainer then frameData.barTextContainer:Hide() end
            if bar.Name then bar.Name:Hide(); bar.Name:SetAlpha(0) end
            if bar.Duration then bar.Duration:Hide(); bar.Duration:SetAlpha(0) end
        end

        local appText = iconFrame and iconFrame.Applications
        if appText then
            local canShowApplications = showApplications
            if canShowApplications then
                if not frameData.barAppTextContainer then
                    frameData.barAppTextContainer = CreateFrame("Frame", nil, bar)
                    frameData.barAppTextContainer:SetAllPoints(bar)
                    frameData.barAppTextContainer:SetFrameLevel(bar:GetFrameLevel() + 6)
                end

                frameData.barAppTextContainer:Show()
                InstallBuffBarVisibilityShowHook(frameData, "cdmAppHooked", appText, "buffBarShowApplications")
                appText:SetParent(frameData.barAppTextContainer)
                appText:SetAlpha(1)
                appText:Show()
                appText:SetIgnoreParentScale(true)
                appText:SetFont(fontPath, Pixel.FontSize(appFontSize), textFontOutline)
                appText:SetTextColor(appColor.r, appColor.g, appColor.b, appColor.a or 1)
                appText:SetShadowOffset(0, 0)
                appText:SetDrawLayer("OVERLAY", 7)
                appText:SetJustifyH("CENTER")
                appText:SetSize(0, 0)
                appText:ClearAllPoints()
                if appPosition == "CENTER" then
                    Pixel.SetPoint(appText, "CENTER", frame, "CENTER", appOffsetX, appOffsetY)
                else
                    Pixel.SetPoint(appText, "CENTER", bar, appPosition, appOffsetX, appOffsetY)
                end
            else
                if frameData.barAppTextContainer then frameData.barAppTextContainer:Hide() end
                appText:Hide()
                appText:SetAlpha(0)
            end
        end

        barBorderCtx.active = styleCache.isBorderActive
        barBorderCtx.version = borderVersion
        EnsureIconBorder(frameData, frame, "barBorderFrame", barBorderCtx)
        if frameData.barBorderFrame then
            frameData.barBorderFrame:ClearAllPoints()
            frameData.barBorderFrame:SetAllPoints(bar)
            if frame.GetFrameStrata then
                frameData.barBorderFrame:SetFrameStrata(frame:GetFrameStrata())
            end
            frameData.barBorderFrame:SetFrameLevel((bar:GetFrameLevel() or 0) + 1)
        end
    end

    frameData.cdmLastBarStyleVersion = styleVersion
    frameData.cdmLastBarW = targetFrameWidth
    frameData.cdmLastBarH = targetFrameHeight

    frameData.cdmBarStyled = true
end

CDM:RegisterRefreshCallback("pandemicCDMStyle", function()
    for _, viewerName in ipairs(CDM_C.ALL_VIEWER_NAMES) do
        local viewer = _G[viewerName]
        if viewer and viewer.itemFramePool then
            for itemFrame in CDM.EnumerateViewerFrames(viewer) do
                local fd = GetFrameData(itemFrame)
                if fd.cdmPandemicActive then
                    ClearPandemicCDMStyle(itemFrame, fd)
                    ApplyPandemicCDMStyle(itemFrame, fd)
                end
            end
        end
    end
end, 30, { "STYLE" })
