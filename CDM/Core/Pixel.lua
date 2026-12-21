local AddonName = "CDM"
local CDM = _G[AddonName]
local CDM_C = CDM.CONST

local math_floor = math.floor
local math_ceil = math.ceil
local type = type
local canaccessvalue = canaccessvalue

local Pixel = {}
CDM.Pixel = Pixel

local cachedPixelSize = 1
local cachedPhysH = 0
local cachedScale = 1

local function SafeNum(v)
    if (not canaccessvalue or canaccessvalue(v)) and type(v) == "number" then
        return v
    end
end

function Pixel.Update()
    local physH = select(2, GetPhysicalScreenSize())
    local scale = UIParent and SafeNum(UIParent:GetEffectiveScale())
    if physH and physH > 0 and scale and scale > 0 then
        if physH == cachedPhysH and scale == cachedScale then
            return
        end
        cachedPhysH = physH
        cachedScale = scale
        cachedPixelSize = 768 / (physH * scale)
    end
end

-- One physical pixel in the target region's units. With no region,
-- callers doing layout in UIParent coordinates keep the cached fast path.
function Pixel.GetSize(region)
    if not region or cachedPhysH == 0 then return cachedPixelSize end
    local scale = SafeNum(region:GetEffectiveScale())
    if not scale or scale <= 0 or scale == cachedScale then return cachedPixelSize end
    return 768 / (cachedPhysH * scale)
end

local function SnapToStep(value, step)
    if not value or value == 0 then return 0 end
    local px = value / step
    if px >= 0 then
        return math_floor(px + 0.5) * step
    end
    return math_ceil(px - 0.5) * step
end

function Pixel.Snap(value)
    return SnapToStep(value, cachedPixelSize)
end

function Pixel.HalfFloor(value)
    if not value or value == 0 then return 0 end
    local px = math_floor(value / cachedPixelSize + 0.5)
    return math_floor(px / 2) * cachedPixelSize
end

function Pixel.SnapEven(value)
    if not value or value == 0 then return 0 end
    local px = value / cachedPixelSize
    if px >= 0 then
        px = math_floor(px + 0.5)
    else
        px = math_ceil(px - 0.5)
    end
    if px % 2 ~= 0 then px = px + 1 end
    return px * cachedPixelSize
end

function Pixel.SetPoint(frame, point, relativeTo, relativePoint, x, y)
    if not frame then return end
    local step = Pixel.GetSize(frame)
    frame:SetPoint(point, relativeTo, relativePoint, SnapToStep(x, step), SnapToStep(y, step))
end

function Pixel.SetSize(frame, w, h)
    if not frame then return end
    local step = Pixel.GetSize(frame)
    frame:SetSize(SnapToStep(w, step), SnapToStep(h, step))
end

-- 0 = left/bottom, 1 = right/top.
local POINT_FRACTION = {
    TOPLEFT     = { 0, 1 },   TOP    = { 0.5, 1 },   TOPRIGHT    = { 1, 1 },
    LEFT        = { 0, 0.5 }, CENTER = { 0.5, 0.5 }, RIGHT       = { 1, 0.5 },
    BOTTOMLEFT  = { 0, 0 },   BOTTOM = { 0.5, 0 },   BOTTOMRIGHT = { 1, 0 },
}

-- Snaps the resulting edge, not the offset. Pixel.SetPoint is useless when the
-- anchor frame itself sits on a half pixel (e.g. a Blizzard frame centred on an
-- odd width), since the fractional origin is inherited. Set the frame's size
-- first. Falls back to Pixel.SetPoint when geometry is secret or not laid out.
function Pixel.SetGridPoint(frame, point, relativeTo, relativePoint, x, y)
    if not frame then return end
    if type(relativeTo) == "string" then relativeTo = _G[relativeTo] end
    relativeTo = relativeTo or frame:GetParent()
    relativePoint = relativePoint or point
    x, y = x or 0, y or 0

    local objF, relF = POINT_FRACTION[point], POINT_FRACTION[relativePoint]
    local relLeft = objF and relF and relativeTo and SafeNum(relativeTo:GetLeft())
    local relBottom = relLeft and SafeNum(relativeTo:GetBottom())
    local relW = relBottom and SafeNum(relativeTo:GetWidth())
    local relH = relW and SafeNum(relativeTo:GetHeight())
    local objW = relH and SafeNum(frame:GetWidth())
    local objH = objW and SafeNum(frame:GetHeight())
    local objScale = objH and SafeNum(frame:GetEffectiveScale())
    local relScale = objScale and SafeNum(relativeTo:GetEffectiveScale())
    if not relScale or relScale <= 0 or objScale <= 0 or cachedPhysH <= 0 then
        Pixel.SetPoint(frame, point, relativeTo, relativePoint, x, y)
        return
    end

    -- Work in the frame's own units so differing effective scales stay correct.
    local ratio = relScale / objScale
    local px = 768 / (cachedPhysH * objScale)
    local left = (relLeft + relF[1] * relW) * ratio - objF[1] * objW + x
    local bottom = (relBottom + relF[2] * relH) * ratio - objF[2] * objH + y
    local dx = math_floor(left / px + 0.5) * px - left
    local dy = math_floor(bottom / px + 0.5) * px - bottom
    frame:SetPoint(point, relativeTo, relativePoint, x + dx, y + dy)
end

function Pixel.FontSize(desiredPx)
    return desiredPx * cachedScale
end

function Pixel.DisableTextureSnap(tex)
    if not tex then return end
    if not tex.SetSnapToPixelGrid and tex.GetStatusBarTexture then
        tex = tex:GetStatusBarTexture()
        if not tex then return end
    end
    if tex.SetSnapToPixelGrid then
        tex:SetSnapToPixelGrid(false)
    end
    if tex.SetTexelSnappingBias then
        tex:SetTexelSnappingBias(0)
    end
end

function Pixel.CreateSolidTexture(parent, layer, sublevel)
    local tex = parent:CreateTexture(nil, layer or "OVERLAY", nil, sublevel or 0)
    tex:SetTexture(CDM_C.TEX_WHITE8X8)
    if tex.SetHorizTile then tex:SetHorizTile(false) end
    if tex.SetVertTile then tex:SetVertTile(false) end
    Pixel.DisableTextureSnap(tex)
    return tex
end

function Pixel.IsOneBorderMode()
    local borderFile = CDM_C.GetConfigValue("borderFile", "CDM_Thin")
    if borderFile == "None" then
        return false
    end
    if borderFile == "1 Pixel" then
        return true
    end
    local borderSize = CDM_C.GetConfigValue("borderSize", 16)
    return math.max(0, math_floor(borderSize / cachedPixelSize + 0.5)) <= 1
end

if UIParent then
    Pixel.Update()
end
