local CDM = _G.CDM
local L = CDM.L
local clock = GetTimePreciseSec or GetTime
local bindings, session = {}, nil
local format = string.format

-- Only sample at the boundaries. This is retained addon memory, not allocations.
local function ReadMemory()
    local update = UpdateAddOnMemoryUsage or (C_AddOns and C_AddOns.UpdateAddOnMemoryUsage)
    local read = GetAddOnMemoryUsage or (C_AddOns and C_AddOns.GetAddOnMemoryUsage)
    if update and read then
        update()
        return read("CDM")
    end
end

local function Memory()
    local ok, value = pcall(ReadMemory)
    if ok and CDM.IsSafeNumber(value) then return value end
end

-- Preserve nil returns and unwind nested timings even if a callback fails.
local function Finish(s, row, depth, started, ok, ...)
    local elapsed = math.max(0, clock() - started)
    row.calls = row.calls + 1
    row.total = row.total + elapsed
    row.peak = math.max(row.peak, elapsed)
    row.self = row.self + math.max(0, elapsed - s.children[depth])
    s.depth = depth - 1
    if depth > 1 then
        s.children[depth - 1] = s.children[depth - 1] + elapsed
    end
    if not ok then
        row.errors = row.errors + 1
        error((...), 0)
    end
    return ...
end

-- Swap only addon-owned references. Outside captures the original function
-- runs directly, with no wrapper, clock read or argument packing.
function CDM.PerfBind(name, original, install)
    if not original then return end
    local function measured(...)
        local s = session
        if not s or s.stop then return original(...) end
        local row = s.rows[name]
        if not row then
            row = {name=name, calls=0, total=0, peak=0, self=0, errors=0}
            s.rows[name] = row
        end
        local depth = s.depth + 1
        s.depth, s.children[depth] = depth, 0
        local started = clock()
        return Finish(s, row, depth, started, pcall(original, ...))
    end
    bindings[#bindings + 1] = function(active)
        install(active and measured or original)
    end
end

local function BindMethod(owner, key, group)
    if owner then
        CDM.PerfBind(group .. "." .. key, owner[key], function(fn) owner[key] = fn end)
    end
end

local function Toggle(active)
    for _, bind in ipairs(bindings) do bind(active) end
end

local function Count(key)
    local counts = session.counts
    counts[key] = (counts[key] or 0) + 1
end

local function Start()
    if session and not session.stop then return L["Capture already running. Use /cedm perf stop first."] end
    session = {rows={}, counts={}, depth=0, children={}, before=Memory()}
    session.start = clock()
    Toggle(true)
    CDM.PerfCount = Count
    return L["Capture started. Use /cedm perf stop when finished."]
end

local function Stop()
    if not session or session.stop then return L["No capture running."] end
    CDM.PerfCount = nil
    Toggle(false)
    session.stop = clock()
    session.after = Memory()
    return format(L["Captured %.1f seconds. Use /cedm perf report to copy."], session.stop - session.start)
end

local function Reset()
    CDM.PerfCount = nil
    if session and not session.stop then Toggle(false) end
    session = nil
    return L["Capture cleared."]
end

local function Report()
    local s = session
    if not s then return end
    local seconds = math.max(0.001, (s.stop or clock()) - s.start)
    local lines = {
        format(L["CDM performance | %s | %.2f seconds | build %s"], s.stop and L["Stopped"] or L["Running"],
            seconds, tostring(select(4, GetBuildInfo()))),
        L["Instrumented wall time only. Average and peak include nested calls. Self excludes measured children."],
    }
    if s.before and s.after then
        lines[#lines+1] = format(L["CDM memory %.1f to %.1f KiB (%+.1f KiB)"], s.before, s.after, s.after-s.before)
    else
        lines[#lines+1] = L["Memory delta unavailable"]
    end
    local groups, rows, total = {}, {}, 0
    for _, row in pairs(s.rows) do
        if row.calls > 0 then
            rows[#rows+1] = row
            total = total + row.self
            local group = row.name:match("^[^.]+")
            groups[group] = (groups[group] or 0) + row.self
        end
    end
    table.sort(rows, function(a,b)
        if a.self == b.self then return a.name < b.name end
        return a.self > b.self
    end)
    lines[#lines+1] = format(L["Measured time %.3f ms/s"], total*1000/seconds)
    local totals = {}
    for group, elapsed in pairs(groups) do totals[#totals+1] = {group, elapsed} end
    table.sort(totals, function(a,b) return a[2] > b[2] end)
    lines[#lines+1] = L["Module   self ms/s"]
    for _, pair in ipairs(totals) do
        lines[#lines+1] = format("%s   %.3f", pair[1], pair[2]*1000/seconds)
    end
    lines[#lines+1] = L["Function   calls   calls/s   self ms/s   total ms   avg ms   peak ms   errors"]
    for _, r in ipairs(rows) do
        lines[#lines+1] = format("%s   %d   %.2f   %.3f   %.3f   %.4f   %.4f   %d",
            r.name, r.calls, r.calls/seconds, r.self*1000/seconds, r.total*1000,
            r.total*1000/r.calls, r.peak*1000, r.errors)
    end
    local keys = {}
    for key in pairs(s.counts) do keys[#keys+1] = key end
    table.sort(keys)
    lines[#lines+1] = L["Counters and event deliveries   count   per second"]
    for _, key in ipairs(keys) do
        local n = s.counts[key]
        lines[#lines+1] = format("%s   %d   %.2f", key, n, n/seconds)
    end
    return table.concat(lines, "\n")
end

local window, editor, scroll
local function ShowReport()
    local report = Report()
    if not report then return L["Use /cedm perf start first."] end
    if InCombatLockdown() then return L["Open the report after combat with /cedm perf report."] end
    if not window then
        window = CreateFrame("Frame", "CDM_PerformanceReport", UIParent, "BasicFrameTemplateWithInset")
        window:SetSize(math.min(780, UIParent:GetWidth()-40), math.min(540, UIParent:GetHeight()-40))
        window:SetPoint("CENTER")
        window:SetFrameStrata("DIALOG")
        local title = window.TitleText or window:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        if not window.TitleText then title:SetPoint("TOP", 0, -5) end
        title:SetText(L["CDM performance — Ctrl+A then Ctrl+C to copy"])
        tinsert(UISpecialFrames, window:GetName())
        scroll = CreateFrame("ScrollFrame", nil, window, "UIPanelScrollFrameTemplate")
        scroll:SetPoint("TOPLEFT", 16, -36)
        scroll:SetPoint("BOTTOMRIGHT", -36, 16)
        editor = CreateFrame("EditBox", nil, scroll)
        editor:SetMultiLine(true)
        editor:SetFontObject(ChatFontNormal)
        editor:SetAutoFocus(false)
        editor:SetWidth(window:GetWidth()-56)
        editor:SetScript("OnEscapePressed", function() window:Hide() end)
        window:SetScript("OnHide", function() editor:ClearFocus() end)
        scroll:SetScrollChild(editor)
    end
    window:Show()
    editor:SetText(report)
    editor:SetFocus()
    editor:SetCursorPosition(0)
    editor:HighlightText()
    scroll:SetVerticalScroll(0)
end

local commands = {start=Start, stop=Stop, reset=Reset, report=ShowReport}
function CDM.PerfCommand(message)
    local key, action = (message or ""):lower():match("^%s*(%S+)%s*(.-)%s*$")
    if key ~= "perf" then return false end
    if window then window:Hide() end
    local fn = commands[action]
    if fn then
        local text = fn()
        if text then print("|cffffd200CDM|r " .. text) end
    else
        print(L["/cedm perf start, stop, report, reset"])
    end
    return true
end

function CDM.SetupPerfMethods()
    CDM.SetupPerfMethods = nil
    CDM.BindRefreshPerf()
    for key, group in pairs({
        SyncCooldownMirrors="Mirror", PaintCooldownMirrors="Mirror", ApplyStyle="Style", ApplyBarStyle="Style",
        ApplyAuraOverride="Style", ProcessBuffViewerOverrides="Style", UpdateResources="Resources",
        UpdateTrinkets="Trinkets", UpdateCustomCooldowns="CustomCooldowns", UpdateCustomBuffs="CustomBuffs",
        UpdatePlayerCastBar="Cast",
    }) do BindMethod(CDM, key, group) end
    BindMethod(CDM.Glow, "RequestBuffGlow", "Glow")
    BindMethod(CDM.Glow, "RefreshActiveGlows", "Glow")
end
