local CDM = _G["CDM"]
local C = CDM.CONST
local GetFrameData = CDM.GetFrameData
local InCombatLockdown = InCombatLockdown
local _, class = UnitClass("player")
local original, hooked, pending
local styled = {}

local function SavePoints(frame)
    local points = {}
    for i = 1, frame:GetNumPoints() do
        points[i] = { frame:GetPoint(i) }
    end
    return points
end

local function RestorePoints(frame, points)
    frame:ClearAllPoints()
    for _, point in ipairs(points) do frame:SetPoint(unpack(point)) end
end

local function GetBorder(button)
    local data = GetFrameData(button)
    if not data.totemBorder then
        local border = CreateFrame("Frame", nil, button, "BackdropTemplate")
        border:SetAllPoints(button)
        border:SetBackdrop({ edgeFile = C.TEX_WHITE8X8, edgeSize = 1 })
        data.totemBorder = border
    end
    return data.totemBorder
end

function CDM:StyleTotemIcon(button, texture, cooldown, saved)
    local db = self.db
    local width, height = db.totemBarIconWidth, db.totemBarIconHeight
    if button:GetWidth() ~= width or button:GetHeight() ~= height then
        button:SetSize(width, height)
    end
    C.ApplyIconTexCoord(texture, 0.055, width, height)
    -- Blizzard renders the countdown. Never inspect the protected duration text.
    if cooldown and cooldown.SetHideCountdownNumbers then
        cooldown:SetHideCountdownNumbers(false)
        for _, region in ipairs({ cooldown:GetRegions() }) do
            if region:IsObjectType("FontString") then
                if saved and not saved.font then saved.font = { region:GetFont() } end
                region:SetFont(C.GetBaseFontPath(), db.totemBarTimerSize, C.GetBaseFontOutline())
                break
            end
        end
    end

    local border = GetBorder(button)
    local color = db.totemBarBorderColor
    border:SetBackdropBorderColor(color.r, color.g, color.b, color.a)
    border:SetFrameLevel(button:GetFrameLevel() + 3)
    border:Show()
end

function CDM:LayoutTotemButtons(frame, buttons, slots)
    local db = self.db
    local vertical = db.totemBarVertical
    local growth = vertical and db.totemBarVerticalGrowth or db.totemBarHorizontalGrowth
    local step = (vertical and db.totemBarIconHeight or db.totemBarIconWidth) + db.totemBarSpacing
    if growth == "LEFT" or growth == "UP" then step = -step end
    local start = ((growth == "CENTER" and #buttons or slots) - 1) / 2
    for i, button in ipairs(buttons) do
        local offset = (i - 1 - start) * step
        button:ClearAllPoints()
        button:SetPoint("CENTER", frame, "CENTER", vertical and 0 or offset, vertical and -offset or 0)
    end
end

local function StyleButton(button)
    local icon = button.Icon
    local texture, mask, cooldown = icon.Texture, icon.TextureMask, icon.Cooldown
    local saved = styled[button]
    if not saved then
        saved = {
            points = SavePoints(button), iconPoints = SavePoints(icon),
            buttonWidth = button:GetWidth(), buttonHeight = button:GetHeight(),
            width = icon:GetWidth(), height = icon:GetHeight(),
            coords = texture and { texture:GetTexCoord() },
            durationAlpha = button.Duration and button.Duration:GetAlpha(),
            borderShown = button.Border and button.Border:IsShown(),
            maskShown = mask and mask:IsShown(),
        }
        styled[button] = saved
        if texture and mask then texture:RemoveMaskTexture(mask) end
        if cooldown then
            if cooldown.SetSwipeTexture then pcall(cooldown.SetSwipeTexture, cooldown, "") end
            if cooldown.SetUseCircularEdge then cooldown:SetUseCircularEdge(false) end
            cooldown:SetSwipeColor(0, 0, 0, 0.8)
        end
    end
    -- OnEnter opens the tooltip. Leave Blizzard's right-click handling intact.
    if button:IsMouseMotionEnabled() then
        button:SetMouseMotionEnabled(false)
        saved.motionDisabled = true
    end
    if button.Border then button.Border:Hide() end
    if mask then mask:Hide() end
    icon:ClearAllPoints()
    icon:SetAllPoints(button)
    if button.Duration and cooldown and cooldown.SetHideCountdownNumbers then button.Duration:SetAlpha(0) end
    CDM:StyleTotemIcon(button, texture, cooldown, saved)
end

local function Restore(frame)
    local circle = C_Texture.GetAtlasInfo("CircleMask")
    for button, saved in pairs(styled) do
        if saved.motionDisabled then button:SetMouseMotionEnabled(true) end
        local icon = button.Icon
        local cd = icon.Cooldown
        GetBorder(button):Hide()
        RestorePoints(button, saved.points)
        button:SetSize(saved.buttonWidth, saved.buttonHeight)
        RestorePoints(icon, saved.iconPoints)
        icon:SetSize(saved.width, saved.height)
        if button.Border then button.Border:SetShown(saved.borderShown) end
        if button.Duration then button.Duration:SetAlpha(saved.durationAlpha) end
        if saved.coords then
            icon.Texture:SetTexCoord(unpack(saved.coords))
            if icon.TextureMask then icon.Texture:AddMaskTexture(icon.TextureMask) end
        end
        if icon.TextureMask then icon.TextureMask:SetShown(saved.maskShown) end
        if cd and cd.SetHideCountdownNumbers then
            cd:SetHideCountdownNumbers(true)
            cd:SetSwipeColor(0, 0, 0, 0.65)
            if cd.SetUseCircularEdge then cd:SetUseCircularEdge(true) end
            if circle and cd.SetSwipeTexture then
                cd:SetSwipeTexture(circle.file or circle.filename)
                cd:SetTexCoordRange({ x = circle.leftTexCoord, y = circle.topTexCoord },
                    { x = circle.rightTexCoord, y = circle.bottomTexCoord })
            end
            if saved.font and saved.font[1] then
                for _, region in ipairs({ cd:GetRegions() }) do
                    if region:IsObjectType("FontString") then
                        region:SetFont(unpack(saved.font))
                        break
                    end
                end
            end
        end
    end
    wipe(styled)
    frame:SetScale(original.scale)
    frame:SetFrameStrata(original.strata)
    RestorePoints(frame, original.points)
    original = nil
    CDM.totemBarFrame:Hide()
    frame:Update()
end

local function OnUpdate()
    if original then CDM:UpdateTotemBar() end
end

function CDM:UpdateTotemBar()
    local frame, db = _G.TotemFrame, self.db
    if not frame or not db then return end
    local classes = db.totemBarClasses
    local enabled = type(classes) == "table" and classes[class] == true
    if not enabled and not original then return end

    local buttons = {}
    local locked = InCombatLockdown()
    local protected = locked and frame:IsProtected()
    for _, child in ipairs({ frame:GetChildren() }) do
        if child.Icon and child:IsObjectType("Button") then
            if locked and (child:IsProtected() or child.Icon:IsProtected()) then protected = true end
            if child:IsShown() then buttons[#buttons + 1] = child end
        end
    end
    if protected then
        pending = true
        self.combatDirtyViewers.CDM_TotemLayout = true
        return
    end
    if not enabled then return Restore(frame) end

    if not hooked then
        hooksecurefunc(frame, "Update", OnUpdate)
        frame:HookScript("OnShow", OnUpdate)
        hooked = true
    end
    if not original then
        original = { points = SavePoints(frame), scale = frame:GetScale(), strata = frame:GetFrameStrata() }
    end
    local holder = self.totemBarFrame
    if not holder then
        holder = CreateFrame("Frame", nil, UIParent)
        self.totemBarFrame = holder
    end
    local vertical = db.totemBarVertical
    local width, height = db.totemBarIconWidth, db.totemBarIconHeight
    local length = (vertical and height or width) * 5 + db.totemBarSpacing * 4
    holder:SetSize(vertical and width or length, vertical and length or height)
    holder:ClearAllPoints()
    holder:SetPoint("CENTER", UIParent, "CENTER", db.totemBarOffsetX, db.totemBarOffsetY)
    holder:Show()

    frame:SetScale(holder:GetEffectiveScale() / frame:GetParent():GetEffectiveScale())
    frame:SetFrameStrata("MEDIUM")
    frame:ClearAllPoints()
    frame:SetPoint("CENTER", holder, "CENTER")
    for _, button in ipairs(buttons) do StyleButton(button) end
    self:LayoutTotemButtons(frame, buttons, 5)
end

CDM:RegisterCombatStateHandler(function(combat)
    if not combat and pending then
        pending = nil
        CDM.combatDirtyViewers.CDM_TotemLayout = nil
        CDM:UpdateTotemBar()
    end
end)

CDM:RegisterEvent("PLAYER_ENTERING_WORLD", function() CDM:UpdateTotemBar() end)
CDM:RegisterRefreshCallback("totemBar", function() CDM:UpdateTotemBar() end, 56, { "STYLE", "LAYOUT" })
