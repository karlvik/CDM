local AddonName = "CDM"
local CDM = _G[AddonName]
local res = CDM._Res
local CDM_C = CDM.CONST

local UnitPowerMax = UnitPowerMax
local UnitPowerPercent = UnitPowerPercent
local IsSafeNumber = CDM.IsSafeNumber
local GetFrameData = CDM.GetFrameData

local POWER_TYPES = res.POWER_TYPES

local type = type

local THRESHOLD_EPS = 0.0001

local useColorCurves = CDM.is122

local function NewStepCurve()
    local curve
    if useColorCurves then
        curve = C_CurveUtil.CreateColorCurve()
    else
        curve = C_CurveUtil.CreateCurve()
    end
    curve:SetType(Enum.LuaCurveType.Step)
    return curve
end

-- Older clients only accept secret power through UnitPowerPercent's numeric
-- curve argument. On 12.2 a color curve converts Scalar to Color for the UI.
local function EvaluateColor(curves, powerType, fraction)
    if useColorCurves then
        return curves[1]:Evaluate(fraction):GetRGBA()
    end
    return UnitPowerPercent("player", powerType, false, curves[1]),
        UnitPowerPercent("player", powerType, false, curves[2]),
        UnitPowerPercent("player", powerType, false, curves[3]),
        UnitPowerPercent("player", powerType, false, curves[4])
end

local COMPARE_OPS = {
    [">="] = function(a, b) return a >= b end,
    [">"]  = function(a, b) return a > b end,
    ["<="] = function(a, b) return a <= b end,
    ["<"]  = function(a, b) return a < b end,
    ["=="] = function(a, b) return a == b end,
    ["~="] = function(a, b) return a ~= b end,
}

local function EvalCheckAtFrac(check, fracVal, powerMax, currentSpec)
    if not check then return false end

    if check.op then
        local children = check.children
        if not children or #children == 0 then return true end
        for i = 1, #children do
            if not EvalCheckAtFrac(children[i], fracVal, powerMax, currentSpec) then return false end
        end
        return true
    end

    local var = check.var
    if var == "always" then return true end
    if var == "spec" then
        local fn = COMPARE_OPS[check.cmp]
        return fn and fn(currentSpec, check.value) or false
    end
    if var == "powerFull" then
        if check.value == true then return fracVal >= 1.0 end
        return fracVal < 1.0
    end
    if var == "powerValue" then
        if type(check.value) ~= "number" then return false end
        if not powerMax or powerMax <= 0 then return false end
        local fn = COMPARE_OPS[check.cmp]
        return fn and fn(fracVal, check.value / powerMax) or false
    end
    if var == "powerPercent" then
        if type(check.value) ~= "number" then return false end
        local fn = COMPARE_OPS[check.cmp]
        return fn and fn(fracVal, check.value / 100) or false
    end
    return false
end

local function CheckUsesPowerValue(check)
    if not check then return false end
    if check.op then
        local children = check.children
        if children then
            for i = 1, #children do
                if CheckUsesPowerValue(children[i]) then return true end
            end
        end
        return false
    end
    return check.var == "powerValue"
end

local function CollectValidRules(conditions, rulesOut)
    local n = 0
    for i = 1, #conditions do
        local rule = conditions[i]
        if not rule.target and rule.overrides and rule.check then
            n = n + 1
            rulesOut[n] = rule
        end
    end
    return n
end

local function CollectThresholds(check, powerMax, out)
    if not check then return end
    if check.op then
        local children = check.children
        if children then
            for i = 1, #children do
                CollectThresholds(children[i], powerMax, out)
            end
        end
        return
    end
    local var = check.var
    if var == "powerPercent" then
        if type(check.value) == "number" then
            local frac = check.value / 100
            if frac > 0 and frac <= 1 then out[frac] = true end
        end
    elseif var == "powerValue" then
        if type(check.value) == "number" and powerMax and powerMax > 0 then
            local frac = check.value / powerMax
            if frac > 0 and frac <= 1 then out[frac] = true end
        end
    elseif var == "powerFull" then
        out[1] = true
    end
end

local function BuildEvalPoints(nValid, validRules, powerMax)
    local thresholds = {}
    for ri = 1, nValid do
        CollectThresholds(validRules[ri].check, powerMax, thresholds)
    end
    local points = { 0 }
    local seen = { [0] = true }
    for t in pairs(thresholds) do
        if not seen[t] then points[#points + 1] = t; seen[t] = true end
        local below = t - THRESHOLD_EPS
        if below > 0 and not seen[below] then points[#points + 1] = below; seen[below] = true end
        local above = t + THRESHOLD_EPS
        if above <= 1 and not seen[above] then points[#points + 1] = above; seen[above] = true end
    end
    table.sort(points)
    return points
end

local GetPowerColor = res.GetPowerColor

local function BuildCurves(cache, key, base, points, nValid, powerMax, spec)
    local needed = false
    for i = 1, nValid do
        if cache.rules[i].overrides[key] then needed = true; break end
    end
    if not needed then return false end

    local curves = cache.curves[key]
    local opacity = key == "alpha"
    local count = (useColorCurves or opacity) and 1 or 4
    if not curves then
        curves = {}
        cache.curves[key] = curves
        for j = 1, count do curves[j] = NewStepCurve() end
    else
        for j = 1, count do curves[j]:ClearPoints() end
    end

    local previous, active = nil, false
    for i = 1, #points do
        local frac = points[i]
        local value = base
        for ri = 1, nValid do
            local rule = cache.rules[ri]
            local override = rule.overrides[key]
            if override and EvalCheckAtFrac(rule.check, frac, powerMax, spec) then
                value, active = override, true
                break
            end
        end
        if value ~= previous then
            if opacity then
                if useColorCurves then
                    curves[1]:AddPoint(frac, CreateColor(1, 1, 1, value))
                else
                    curves[1]:AddPoint(frac, value)
                end
            else
                local r, g, b = value.r or base.r or 1, value.g or base.g or 1, value.b or base.b or 1
                local a = value.a or (value == base and key == "bgColor" and 0.5) or 1
                if useColorCurves then
                    curves[1]:AddPoint(frac, CreateColor(r, g, b, a))
                else
                    curves[1]:AddPoint(frac, r)
                    curves[2]:AddPoint(frac, g)
                    curves[3]:AddPoint(frac, b)
                    curves[4]:AddPoint(frac, a)
                end
            end
            previous = value
        end
    end
    return active
end

local function GetConditions(barKey)
    local conditions = CDM:GetBarSetting(barKey, "conditions")
    if not conditions or #conditions == 0 then return nil end
    return conditions
end

local function StoreAppliedColor(slot, r, g, b, a)
    if not slot then slot = {} end
    slot.r, slot.g, slot.b, slot.a = r, g, b, a
    return slot
end

local function ApplyTagColorOverride(bar, powerType, overrideColor, condState)
    local textFrame = CDM.TAGS and CDM.TAGS.textFrames and CDM.TAGS.textFrames[powerType]
    if not textFrame or not textFrame.text then return end

    if overrideColor then
        textFrame.text:SetTextColor(
            overrideColor.r, overrideColor.g, overrideColor.b, overrideColor.a or 1)
        condState.tagColor = StoreAppliedColor(condState.tagColor,
            overrideColor.r, overrideColor.g, overrideColor.b, overrideColor.a or 1)
    elseif condState.tagColor then
        local base = CDM:GetBarSetting(bar.barKey, "tagColor")
            or CDM_C.WHITE
        textFrame.text:SetTextColor(base.r, base.g, base.b, base.a or 1)
        condState.tagColor = nil
    end
end

local function ClearCondState(bar, powerType, condState, base, baseBg)
    if condState.color then
        bar:SetStatusBarColor(base.r or 1, base.g or 1, base.b or 1, base.a or 1)
        condState.color = nil
    end
    if condState.bg and bar.bg then
        bar.bg:SetVertexColor(baseBg.r or 0.2, baseBg.g or 0.2, baseBg.b or 0.2, baseBg.a or 0.5)
        condState.bg = nil
    end
    if condState.alpha then
        bar:SetAlpha(1)
        condState.alpha = nil
    end
    if condState.tagColor then
        ApplyTagColorOverride(bar, powerType, nil, condState)
    end
end

local function ApplyBarConditions(bar, powerType, current, max)
    local frameData = GetFrameData(bar)
    local versionNow = CDM._conditionsVersion or 0

    local cache = frameData.condCache
    if cache and cache.version == versionNow and cache.noConditions then return end

    local conditions = GetConditions(bar.barKey)
    local condState = frameData.condState

    if not conditions then
        if not cache then cache = { rules = {} }; frameData.condCache = cache end
        cache.version = versionNow
        cache.noConditions = true
        cache.curvesValid = false
        cache.curves = nil
        if condState then
            local base = GetPowerColor(powerType) or bar.color or CDM_C.WHITE
            local baseBg = CDM:GetBarSetting(bar.barKey, "bgColor") or res.DEFAULT_BG_COLOR
            ClearCondState(bar, powerType, condState, base, baseBg)
        end
        return
    end

    local powerMax = max
    if powerMax == nil then powerMax = UnitPowerMax("player", powerType) end
    if not IsSafeNumber(powerMax) then return end
    local currentSpec = res.GetCurrentSpecID() or 0

    if not cache then
        cache = { rules = {} }
        frameData.condCache = cache
    end

    local nValid
    local curvesValid = false

    if cache.version == versionNow
        and cache.conditions == conditions
        and (not cache.hasPowerValue or cache.powerMax == powerMax)
        and cache.spec == currentSpec
    then
        nValid = cache.nValid
        curvesValid = cache.curvesValid
    else
        nValid = CollectValidRules(conditions, cache.rules)
        local hasPV = false
        for i = 1, nValid do
            if CheckUsesPowerValue(cache.rules[i].check) then hasPV = true; break end
        end
        cache.version = versionNow
        cache.conditions = conditions
        cache.powerMax = powerMax
        cache.spec = currentSpec
        cache.nValid = nValid
        cache.hasPowerValue = hasPV
        cache.noConditions = false
        cache.curvesValid = false
    end

    if not condState then
        condState = {}
        frameData.condState = condState
    end

    if nValid == 0 then
        local base = GetPowerColor(powerType) or bar.color or CDM_C.WHITE
        local baseBg = CDM:GetBarSetting(bar.barKey, "bgColor") or res.DEFAULT_BG_COLOR
        ClearCondState(bar, powerType, condState, base, baseBg)
        cache.curvesValid = true
        return
    end

    if not curvesValid then
        cache.curves = cache.curves or {}
        local evalPoints = BuildEvalPoints(nValid, cache.rules, powerMax)

        local base = GetPowerColor(powerType) or bar.color or CDM_C.WHITE
        local baseBg = CDM:GetBarSetting(bar.barKey, "bgColor") or res.DEFAULT_BG_COLOR
        local tagSetting = CDM:GetBarSetting(bar.barKey, "tagColor")
            or CDM_C.WHITE

        cache.hasColor = BuildCurves(cache, "color", base, evalPoints, nValid, powerMax, currentSpec)
        cache.hasBg = bar.bg and BuildCurves(cache, "bgColor", baseBg, evalPoints, nValid, powerMax, currentSpec)
        cache.hasAlpha = BuildCurves(cache, "alpha", 1, evalPoints, nValid, powerMax, currentSpec)
        cache.hasTag = BuildCurves(cache, "tagColor", tagSetting, evalPoints, nValid, powerMax, currentSpec)

        cache.base = base
        cache.baseBg = baseBg

        cache.curvesValid = true
    end

    local c = cache.curves
    local fraction
    if useColorCurves then fraction = UnitPowerPercent("player", powerType, false) end

    if cache.hasColor then
        bar:SetStatusBarColor(EvaluateColor(c.color, powerType, fraction))
        condState.color = true
    elseif condState.color then
        local base = cache.base or GetPowerColor(powerType) or CDM_C.WHITE
        bar:SetStatusBarColor(base.r or 1, base.g or 1, base.b or 1, base.a or 1)
        condState.color = nil
    end

    if bar.bg then
        if cache.hasBg then
            bar.bg:SetVertexColor(EvaluateColor(c.bgColor, powerType, fraction))
            condState.bg = true
        elseif condState.bg then
            local baseBg = cache.baseBg or res.DEFAULT_BG_COLOR
            bar.bg:SetVertexColor(baseBg.r or 0.2, baseBg.g or 0.2, baseBg.b or 0.2, baseBg.a or 0.5)
            condState.bg = nil
        end
    end

    if cache.hasAlpha then
        if useColorCurves then
            local _, _, _, alpha = EvaluateColor(c.alpha, powerType, fraction)
            bar:SetAlpha(alpha)
        else
            bar:SetAlpha(UnitPowerPercent("player", powerType, false, c.alpha[1]))
        end
        condState.alpha = true
    elseif condState.alpha then
        bar:SetAlpha(1)
        condState.alpha = nil
    end

    if cache.hasTag then
        local textFrame = CDM.TAGS and CDM.TAGS.textFrames and CDM.TAGS.textFrames[powerType]
        if textFrame and textFrame.text then
            textFrame.text:SetTextColor(EvaluateColor(c.tagColor, powerType, fraction))
        end
        condState.tagColor = true
    elseif condState.tagColor then
        ApplyTagColorOverride(bar, powerType, nil, condState)
    end
end

local function GetPipRecharging(bar, powerType, pipIndex)
    if powerType == POWER_TYPES.Runes then
        return res.IsRuneRecharging and res.IsRuneRecharging(pipIndex) or false
    elseif powerType == POWER_TYPES.Essence then
        return res.IsEssenceRecharging and res.IsEssenceRecharging(pipIndex) or false
    end
    return false
end

local scratchState = {}

local function BuildBarState(powerType, current, max)
    local safe = IsSafeNumber(current) and IsSafeNumber(max)
    scratchState.powerValue = safe and current or nil
    scratchState.powerFull = safe and max and max > 0 and current >= max or false
    scratchState.powerPercent = safe and max and max > 0 and (current / max * 100) or 0
    scratchState.spec = res.GetCurrentSpecID() or 0
    scratchState.pipRecharging = false
    return scratchState
end

local function EvalLeaf(node, state)
    local var = node.var
    if var == "always" then return true end
    if var == "powerValue" then
        if not state.powerValue then return false end
        local fn = COMPARE_OPS[node.cmp]
        return fn and fn(state.powerValue, node.value) or false
    elseif var == "powerPercent" then
        if not state.powerValue then return false end
        local fn = COMPARE_OPS[node.cmp]
        return fn and fn(state.powerPercent, node.value) or false
    elseif var == "powerFull" then
        if not state.powerValue then return false end
        return state.powerFull == node.value
    elseif var == "spec" then
        local fn = COMPARE_OPS[node.cmp]
        return fn and fn(state.spec, node.value) or false
    elseif var == "pipRecharging" then
        return state.pipRecharging == node.value
    end
    return false
end

local function EvalCheck(node, state)
    if node.op then
        local children = node.children
        if not children or #children == 0 then return true end
        for i = 1, #children do
            if not EvalCheck(children[i], state) then return false end
        end
        return true
    end
    return EvalLeaf(node, state)
end

local SetStatusBarColorIfChanged = res.SetStatusBarColorIfChanged
local SetVertexColorIfChanged = res.SetVertexColorIfChanged

local function SetPipBackgroundColor(bar, color)
    SetVertexColorIfChanged(bar.bgTexture, color)
    if bar.hasPipSpacing then
        for _, pip in ipairs(bar.pips) do
            SetVertexColorIfChanged(pip.bgTexture, color)
        end
    end
end

local function ApplyPipConditions(bar, powerType, current, max)
    local frameData = GetFrameData(bar)
    local versionNow = CDM._conditionsVersion or 0

    local cache = frameData.condCache
    if cache and cache.version == versionNow and cache.noConditions then return end

    local conditions = GetConditions(bar.barKey)
    if not conditions then
        if not cache then cache = {}; frameData.condCache = cache end
        cache.version = versionNow
        cache.noConditions = true
        local condState = frameData.condState
        if condState then
            if condState.pipColorApplied and bar.pips then
                local baseColors = bar._pipBaseColors
                for i = 1, #bar.pips do
                    if condState.pipColorApplied[i] then
                        local baseColor = (baseColors and baseColors[i]) or bar.color
                        SetStatusBarColorIfChanged(bar.pips[i], baseColor)
                        condState.pipColorApplied[i] = nil
                    end
                end
                condState.pipColorApplied = nil
            end
            if condState.pipBgApplied and bar.bgTexture then
                local baseBg = CDM:GetBarSetting(bar.barKey, "bgColor") or res.DEFAULT_BG_COLOR
                SetPipBackgroundColor(bar, baseBg)
                condState.pipBgApplied = nil
            end
            if condState.pipAlpha then
                bar:SetAlpha(1)
                condState.pipAlpha = nil
            end
            ApplyTagColorOverride(bar, powerType, nil, condState)
        end
        return
    end

    local condState = frameData.condState
    if not condState then
        condState = {}
        frameData.condState = condState
    end

    local state = BuildBarState(powerType, current, max)

    local pips = bar.pips
    if pips then
        local pipColorApplied = condState.pipColorApplied
        local baseColors = bar._pipBaseColors
        local chargedFilledPips = bar._pipChargedFilled
        for i = 1, #pips do
            if chargedFilledPips and chargedFilledPips[i] then
                if pipColorApplied and pipColorApplied[i] then
                    pipColorApplied[i] = nil
                end
            else
                local pip = pips[i]
                state.pipRecharging = GetPipRecharging(bar, powerType, i)
                local matched
                for j = 1, #conditions do
                    local rule = conditions[j]
                    if not rule.target or rule.target == i then
                        if rule.overrides and rule.check and EvalCheck(rule.check, state) then
                            matched = rule.overrides
                            break
                        end
                    end
                end
                if matched and matched.color then
                    SetStatusBarColorIfChanged(pip, matched.color)
                    if not pipColorApplied then
                        pipColorApplied = {}
                        condState.pipColorApplied = pipColorApplied
                    end
                    pipColorApplied[i] = true
                elseif pipColorApplied and pipColorApplied[i] then
                    local baseColor = (baseColors and baseColors[i]) or bar.color
                    SetStatusBarColorIfChanged(pip, baseColor)
                    pipColorApplied[i] = nil
                end
            end
        end
        if pipColorApplied and not next(pipColorApplied) then
            condState.pipColorApplied = nil
        end
    end

    state.pipRecharging = false

    local barMatched
    for i = 1, #conditions do
        local rule = conditions[i]
        if not rule.target and rule.overrides and rule.check and EvalCheck(rule.check, state) then
            barMatched = rule.overrides
            break
        end
    end

    if barMatched then
        if barMatched.bgColor and bar.bgTexture then
            SetPipBackgroundColor(bar, barMatched.bgColor)
            condState.pipBgApplied = true
        elseif condState.pipBgApplied and bar.bgTexture then
            local baseBg = CDM:GetBarSetting(bar.barKey, "bgColor") or res.DEFAULT_BG_COLOR
            SetPipBackgroundColor(bar, baseBg)
            condState.pipBgApplied = nil
        end
        local newAlpha = barMatched.alpha or 1
        if condState.pipAlpha ~= newAlpha then
            bar:SetAlpha(newAlpha)
            condState.pipAlpha = newAlpha
        end
        ApplyTagColorOverride(bar, powerType, barMatched.tagColor, condState)
    else
        if condState.pipBgApplied and bar.bgTexture then
            local baseBg = CDM:GetBarSetting(bar.barKey, "bgColor") or res.DEFAULT_BG_COLOR
            SetPipBackgroundColor(bar, baseBg)
            condState.pipBgApplied = nil
        end
        if condState.pipAlpha then
            bar:SetAlpha(1)
            condState.pipAlpha = nil
        end
        ApplyTagColorOverride(bar, powerType, nil, condState)
    end
end

res.ApplyBarConditions = ApplyBarConditions
res.ApplyPipConditions = ApplyPipConditions
