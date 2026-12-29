local AddonName = "CDM"

local CDM = CreateFrame("Frame")
CDM.eventHandlers = {}

_G[AddonName] = CDM

local API = {}
CDM.API = API
setmetatable(API, {
    __index = CDM,
    __newindex = function(_, key, value)
        CDM[key] = value
    end,
})

CDM.resourcesHiddenBuffSet = {}

local nativeRegisterEvent = CDM.RegisterEvent

function CDM:RegisterEvent(event, handler)
    if not self.eventHandlers[event] then
        self.eventHandlers[event] = {}
        nativeRegisterEvent(CDM, event)
    end
    if handler then
        for _, existingHandler in ipairs(self.eventHandlers[event]) do
            if existingHandler == handler then
                return
            end
        end
        table.insert(self.eventHandlers[event], handler)
    end
end

local function DispatchEvent(self, event, ...)
    --@do-not-package@
    if self.PerfCount then self.PerfCount(event) end
    --@end-do-not-package@
    local handlers = self.eventHandlers[event]
    if handlers then
        for i = 1, #handlers do
            handlers[i](event, ...)
        end
    end
end
CDM:SetScript("OnEvent", DispatchEvent)

CDM.RefreshCallbacks = {}
CDM._positionSliderUpdaters = {}

local refreshCallbackList = {}
local refreshCallbackSeq = 0

local function InsertSorted(list, entry)
    for i = 1, #list do
        local e = list[i]
        if entry.priority < e.priority or (entry.priority == e.priority and entry.seq < e.seq) then
            table.insert(list, i, entry)
            return
        end
    end
    table.insert(list, entry)
end

function CDM:RegisterRefreshCallback(id, callback, priority, scopes)
    if self.RefreshCallbacks[id] then
        self:UnregisterRefreshCallback(id)
    end

    refreshCallbackSeq = refreshCallbackSeq + 1
    local scopeSet
    if scopes then
        scopeSet = {}
        for _, s in ipairs(scopes) do scopeSet[s] = true end
    end
    local entry = {
        id = id,
        callback = callback,
        priority = priority or 50,
        seq = refreshCallbackSeq,
        scopes = scopeSet,
    }
    self.RefreshCallbacks[id] = entry
    InsertSorted(refreshCallbackList, entry)
end

function CDM:UnregisterRefreshCallback(id)
    local entry = self.RefreshCallbacks[id]
    if not entry then return end
    self.RefreshCallbacks[id] = nil
    for i = #refreshCallbackList, 1, -1 do
        if refreshCallbackList[i] == entry then
            table.remove(refreshCallbackList, i)
            break
        end
    end
end

function CDM:RegisterPositionSliderUpdater(name, callback)
    if type(name) ~= "string" or name == "" then return end
    if type(callback) ~= "function" then return end
    self._positionSliderUpdaters[name] = callback
end

function CDM:UnregisterPositionSliderUpdater(name)
    if name == nil then
        wipe(self._positionSliderUpdaters)
        return
    end
    self._positionSliderUpdaters[name] = nil
end

function CDM:NotifyPositionSliderUpdate(name, x, y, useRawSlider)
    if type(name) ~= "string" or name == "" then return end
    local callback = self._positionSliderUpdaters[name]
    if callback then
        callback(x, y, useRawSlider)
    end
end

local refreshPending = false
local refreshAll, deferredFullRefresh = false, false
local pendingScopes = {}
local scratchScopes = {}
local refreshThrottleFrame = CreateFrame("Frame")

local function ShouldRunEntry(entry, scopeSet)
    if not entry.scopes then return true end
    for scope in pairs(scopeSet) do
        if entry.scopes[scope] then return true end
    end
    return false
end

-- Isolated: one erroring entry would otherwise abort the loop and silently stop
-- every later callback. The error still surfaces via geterrorhandler.
local function RunEntry(entry)
    --@do-not-package@
    if CDM.PerfCount then CDM.PerfCount("Refresh." .. entry.id) end
    --@end-do-not-package@
    local ok, err = pcall(entry.callback)
    if not ok then
        geterrorhandler()("CDM refresh callback '" .. tostring(entry.id) .. "': " .. tostring(err))
    end
end

local function DispatchRefreshCallbacks(scopeSet)
    if scopeSet then
        for _, entry in ipairs(refreshCallbackList) do
            if ShouldRunEntry(entry, scopeSet) then
                RunEntry(entry)
            end
        end
    else
        for _, entry in ipairs(refreshCallbackList) do
            RunEntry(entry)
        end
    end
end

local function ExecuteRefreshCallbacks()
    refreshPending = false
    local scopeSet
    if not refreshAll then
        scopeSet = pendingScopes
        pendingScopes = scratchScopes
        scratchScopes = scopeSet
    end
    refreshAll = false
    if not scopeSet then wipe(pendingScopes) end
    DispatchRefreshCallbacks(scopeSet)
    if scopeSet then
        wipe(scopeSet)
    end
end

--@do-not-package@
function CDM.BindRefreshPerf()
    CDM.PerfBind("Refresh.dispatch", ExecuteRefreshCallbacks, function(fn) ExecuteRefreshCallbacks = fn end)
    CDM.PerfBind("Events.dispatch", DispatchEvent, function(fn) CDM:SetScript("OnEvent", fn) end)
    CDM.BindRefreshPerf = nil
end
--@end-do-not-package@

refreshThrottleFrame:SetScript("OnUpdate", function(self)
    if refreshPending then
        ExecuteRefreshCallbacks()
    end
    if not refreshPending then
        self:Hide()
    end
end)
refreshThrottleFrame:Hide()

local function ScheduleRefresh()
    if not refreshPending then
        refreshPending = true
        refreshThrottleFrame:Show()
    end
end

-- Spec switches and first-time setup must populate the new viewer state
-- even when the UI loads in combat.
function CDM:RefreshAllForSetup()
    deferredFullRefresh = false
    refreshAll = true
    ScheduleRefresh()
end

function CDM:Refresh(...)
    local n = select("#", ...)
    --@do-not-package@
    if CDM.PerfCount then
        CDM.PerfCount("Refresh.requests")
        if n == 0 then
            local stack = debugstack and debugstack(2, 1, 0)
            local caller = stack and stack:match("([%w_%-]+%.lua.-:%d+)") or "unknown"
            CDM.PerfCount("Refresh.caller." .. caller)
        end
    end
    --@end-do-not-package@
    if n == 0 then
        if CDM.loginFinished and InCombatLockdown() and not refreshAll then
            deferredFullRefresh = true
            --@do-not-package@
            if CDM.PerfCount then CDM.PerfCount("Refresh.deferred") end
            --@end-do-not-package@
            return
        end
        deferredFullRefresh = false
        refreshAll = true
    else
        for i = 1, n do
            pendingScopes[select(i, ...)] = true
        end
    end
    ScheduleRefresh()
end

function CDM:FlushDeferredRefresh()
    if deferredFullRefresh and not InCombatLockdown() then
        --@do-not-package@
        if CDM.PerfCount then CDM.PerfCount("Refresh.combatExit") end
        --@end-do-not-package@
        self:RefreshAllForSetup()
    end
end

function CDM.IsSafeNumber(value)
    return canaccessvalue(value) and type(value) == "number"
end

function CDM.IsOnRealCooldown(spellID, isChargeSpell)
    if not CDM.IsSafeNumber(spellID) then return false end
    local cdInfo = C_Spell.GetSpellCooldown(spellID)
    if issecretvalue(cdInfo) or not cdInfo or issecretvalue(cdInfo.isActive)
        or not cdInfo.isActive or issecretvalue(cdInfo.isOnGCD) then return false end
    if isChargeSpell then
        return cdInfo.isOnGCD == false
    end
    return cdInfo.isOnGCD ~= true
end

EventUtil.ContinueOnAddOnLoaded(AddonName, function()
    if CDM.InitializeDB then
        CDM:InitializeDB()
    end

    if CDM.OnEnable then
        CDM:OnEnable()
    end
end)
